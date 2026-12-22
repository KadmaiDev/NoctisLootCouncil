"""The HTTP API the companion app talks to (sync-format.md, sections 2, 3 and 5).

Runs in the bot's own event loop. It only touches the database; Discord posting is done by the
bot's poster, which `on_change` wakes up, so the API works (and is tested) without Discord.

A token from /loot token stands for a Discord account, and works only while that account is an
officer: the bot asks Discord again as the token is used, at most once a minute, and a token whose
owner isn't one any more is thrown away. Tokens made on the bot's own machine (--new-token) have no
account behind them; they work until they're replaced.
"""
from __future__ import annotations

import asyncio
import json
import logging
import time
from typing import Awaitable, Callable

from aiohttp import web

from .milestones import parse_milestone_upload
from .store import Store
from .upload import BadUpload, parse_upload

log = logging.getLogger("noctis.api")

STORE_KEY: web.AppKey[Store] = web.AppKey("store", Store)
NOTIFY_KEY: web.AppKey[Callable[[], None]] = web.AppKey("notify", Callable)

OFFICER_FOR_SECONDS = 60  # how long Discord's word that someone is an officer lasts
ASK_SECONDS = 10
ACCOUNT = "discord:"  # a token's owner, when it's a Discord account

# A whole season's saved file is well under this; aiohttp's default (1 MB) might not be.
MAX_BODY = 32 * 1024 * 1024


def _error(status: int, message: str) -> web.Response:
    return web.json_response({"ok": False, "error": message}, status=status)


class Officers:
    """Whether a token's owner is still an officer. `ask` answers for a Discord account and throws when
    Discord can't be asked."""

    def __init__(self, ask: Callable[[int], Awaitable[bool]], clock: Callable[[], float] = time.monotonic):
        self.ask, self.clock = ask, clock
        self._known: dict[str, float] = {}  # owner: when Discord last said they are one

    async def still(self, owner: str) -> bool:
        known = self._known.get(owner)
        if known is not None and self.clock() - known < OFFICER_FOR_SECONDS:
            return True
        self._known.pop(owner, None)
        account = owner.removeprefix(ACCOUNT)
        if not account.isdecimal():
            return False
        asked = self.clock()
        if not await asyncio.wait_for(self.ask(int(account)), ASK_SECONDS):
            return False
        self._known[owner] = asked
        return True


OFFICERS_KEY: web.AppKey[Officers | None] = web.AppKey("officers", object)


async def _owner(request: web.Request) -> tuple[str, str] | None:
    """Whose token the request carries; None for one that doesn't count (401). A 503 when Discord
    can't say whether they're still an officer: the companion tries again later."""
    header = request.headers.get("Authorization", "")
    scheme, _, token = header.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        return None
    store, officers, token = request.app[STORE_KEY], request.app[OFFICERS_KEY], token.strip()
    owner = store.token_owner(token)
    if owner is None or officers is None or not owner[0].startswith(ACCOUNT):
        return owner
    try:
        still = await officers.still(owner[0])
    except Exception as exc:  # noqa: BLE001 - whatever Discord or the connection threw
        log.warning("Could not check that %s is still an officer: %s", owner[1], exc)
        raise web.HTTPServiceUnavailable(
            text=json.dumps({"ok": False, "error": "Discord isn't answering just now; try again in a minute"}),
            content_type="application/json") from None
    if not still:
        log.info("%s isn't an officer any more: their token is revoked", owner[1])
        store.revoke_token(token)
        return None
    return owner


async def upload(request: web.Request) -> web.Response:
    owner = await _owner(request)
    if owner is None:
        return _error(401, "bad token")
    body = await _json(request)
    if body is None:
        return _error(400, "the body isn't JSON")
    try:
        parsed = parse_upload(body)
    except BadUpload as exc:
        return _error(400, str(exc))
    result = request.app[STORE_KEY].apply_upload(parsed, owner[0], owner[1])
    log.info("Upload from %s (%s): %d new items, %d new awards, %d undone, %d skipped",
             owner[1], parsed.uploader or "?", result.new_items, result.new_awards, result.undone, result.skipped)
    request.app[NOTIFY_KEY]()
    return web.json_response({"ok": True, "new_items": result.new_items, "new_awards": result.new_awards})


async def decisions(request: web.Request) -> web.Response:
    if await _owner(request) is None:
        return _error(401, "bad token")
    store = request.app[STORE_KEY]
    answer = store.decisions()
    latest = store.companion_latest()
    if latest:
        answer["companion"] = latest  # the newest companion app, for its update notice (releases.py)
    return web.json_response(answer)


async def milestone_settings(request: web.Request) -> web.Response:
    """Whether to upload milestones, and for which guild: the companion sends nothing else."""
    if await _owner(request) is None:
        return _error(401, "bad token")
    s = request.app[STORE_KEY].milestone_settings()
    on = s.on and bool(s.guild)
    return web.json_response({"on": on, "guild": s.guild if on else None})


async def milestones_upload(request: web.Request) -> web.Response:
    owner = await _owner(request)
    if owner is None:
        return _error(401, "bad token")
    body = await _json(request)
    if body is None:
        return _error(400, "the body isn't JSON")
    try:
        parsed = parse_milestone_upload(body)
    except BadUpload as exc:
        return _error(400, str(exc))
    queued, ignored = request.app[STORE_KEY].apply_milestones(parsed, owner[1])
    if ignored:
        log.info("Milestones from %s (%s) ignored: %s", owner[1], parsed.uploader or "?", ignored)
        return web.json_response({"ok": True, "ignored": ignored, "new_milestones": 0})
    log.info("Milestones from %s (%s): %d members, %d level-ups, %d to post", owner[1], parsed.uploader or "?",
             len(parsed.members), len(parsed.levels), queued)
    request.app[NOTIFY_KEY]()
    return web.json_response({"ok": True, "new_milestones": queued})


async def health(_: web.Request) -> web.Response:
    return web.json_response({"ok": True})


async def _json(request: web.Request):
    """The body; None if it isn't JSON (or nests or counts further than Python follows)."""
    try:
        return await request.json(loads=json.loads)
    except (ValueError, RecursionError):  # JSONDecodeError and UnicodeDecodeError among them
        return None


def create_app(store: Store, notify: Callable[[], None] = lambda: None,
               officer: Callable[[int], Awaitable[bool]] | None = None) -> web.Application:
    """`officer` says whether a Discord account is an officer now. Without it (--api-only, which has no
    Discord to ask) every token works."""
    app = web.Application(client_max_size=MAX_BODY)
    app[STORE_KEY] = store
    app[NOTIFY_KEY] = notify
    app[OFFICERS_KEY] = Officers(officer) if officer else None
    app.router.add_post("/api/upload", upload)
    app.router.add_get("/api/decisions", decisions)
    app.router.add_get("/api/milestones", milestone_settings)
    app.router.add_post("/api/milestones", milestones_upload)
    app.router.add_get("/api/health", health)
    return app
