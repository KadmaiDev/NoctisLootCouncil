"""The loot page: every item on the list in one place, with filters, for raiders to suggest council
items and officers to vote, instead of a Discord post per item.

It reads and writes the same database as the Discord buttons (a suggestion or a vote is stored under
the person's Discord ID either way), and tells the bot's poster about each change through `changed`,
so what happens here still reaches Discord and the game.

Who is asking is not this module's business: `viewer_of` answers that for each request (the Discord
sign-in, or the preview tool's stand-in). Without a viewer the page's files are still served, since
they hold nothing about the guild, and everything under /loot/api/ answers 401.
"""
from __future__ import annotations

import json
import pathlib
import re
from dataclasses import dataclass
from typing import Awaitable, Callable
from urllib.parse import urlsplit

from aiohttp import web

from . import bis, importer, iteminfo, render, rules, wearable
from .model import ItemState
from .store import Store

HERE = pathlib.Path(__file__).resolve().parent
# What the page is made of: name under /loot/ -> (file, content type).
FILES = {
    "": (HERE / "static" / "loot.html", "text/html; charset=utf-8"),
    "loot.css": (HERE / "static" / "loot.css", "text/css; charset=utf-8"),
    "loot.js": (HERE / "static" / "loot.js", "text/javascript; charset=utf-8"),
    "owl.png": (HERE / "static" / "owl.png", "image/png"),
    "Philosopher-Bold.ttf": (HERE / "assets" / "Philosopher-Bold.ttf", "font/ttf"),
}
# The page loads nothing from anywhere else, and nothing may frame it or post to it from outside.
HEADERS = {
    "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; "
                               "font-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; "
                               "frame-ancestors 'none'",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
}
PRIORITY_MAX = 100  # as the Discord form's
BOSS_MAX = 80
TRASH = "Trash"  # the page's name for what no boss drops; kept as the game's upload words it, 'trash'
_ICON = re.compile(r"^[a-z0-9_]{1,80}$")


@dataclass(frozen=True)
class Viewer:
    """Who is looking: a member allowed to see the list, and whether they are an officer."""
    user_id: int
    name: str
    officer: bool = False


ViewerOf = Callable[[web.Request], Awaitable[Viewer | None]]


def _place(state: ItemState) -> tuple[str | None, str | None]:
    """(raid, boss) from the text the posts show, 'Hyjal Summit, Old Gloomlurker'."""
    source, raid = state.source_text or "", state.raid
    if raid and source.startswith(raid + ", "):
        boss = source[len(raid) + 2:]
        return raid, TRASH if boss.casefold() == TRASH.casefold() else boss
    if raid or not source:
        return raid, None
    return None, source  # Wowhead knows the boss and not the raid


_EFFECT = re.compile(r"^(?:Equip|Use|Chance on hit):")
_TIP_KEYS = {"t": str, "r": str, "c": str, "i": int, "g": int, "m": list}


def _tip(state: ItemState) -> list[dict]:
    """The item's tooltip for the page, laid out as the game's (iteminfo.parse_tooltip). For an item whose
    whole tooltip isn't kept (yet), one put together from what is: name, slot and the stats' lines."""
    try:
        kept = json.loads(state.tooltip) if state.tooltip else None
    except ValueError:
        kept = None
    if isinstance(kept, list) and kept and all(isinstance(line, dict) and isinstance(line.get("t"), str) and all(
            isinstance(v, _TIP_KEYS.get(k, type(None))) for k, v in line.items()) for line in kept):
        return kept
    lines: list[dict] = [{"t": state.name, "c": f"q{state.quality}"} if state.quality is not None else {"t": state.name}]
    kind, *rest = state.stats.split("\n") if state.stats else [""]
    for part in filter(None, kind.split(" · ")):  # 'Item Level 65 · Binds when picked up'
        lines.append({"t": part, "c": "q"} if part.startswith("Item Level ") else {"t": part})
    if state.slot:
        slot, _, what = state.slot.partition(" · ")
        lines.append({"t": slot, "r": what} if what else {"t": slot})
    for line in filter(None, rest):
        left, _, right = line.partition(" · ")  # a weapon's damage and speed
        lines.append({"t": line, "c": "q2"} if _EFFECT.match(line) else {"t": left, "r": right} if right else {"t": line})
    return lines


def _described(state: ItemState) -> dict:
    """What an item is: the part of its row that is the same for an item on the list and one only seen."""
    slot, what = wearable.kind(state.slot)
    raid, boss = _place(state)
    usable, own = wearable.classes(slot, what), wearable.classes(slot, what, lighter=False)
    return {
        "id": state.id, "name": state.name, "quality": state.quality,
        "slot": slot, "type": what, "kind": state.slot,
        # Who can equip it, and who it is made for (armour of their own kind); null when it can't be told.
        "classes": list(usable) if usable is not None else None, "own": list(own) if own is not None else None,
        "raid": raid, "boss": boss,
        "tip": _tip(state),
        "bis": bis.of(state.id),
        "url": iteminfo.page_url(state.id, state.wowhead[1], state.wowhead[0]) if state.wowhead else None,
        "icon": state.icon if state.icon and state.icon_image else None,
    }


def _settle_raids(rows: list[dict]) -> None:
    """A boss whose raid one item knows is in that raid for the others too."""
    raid_of = {r["boss"]: r["raid"] for r in rows if r["boss"] and r["raid"]}
    for r in rows:
        if r["boss"] and not r["raid"] and r["boss"] != TRASH:  # every raid has trash
            r["raid"] = raid_of.get(r["boss"])


class Site:
    def __init__(self, store: Store, viewer_of: ViewerOf, *, raids: tuple[str, ...] = (),
                 changed: Callable[[int], None] = lambda item_id: None,
                 answered: Callable[[int, int], None] = lambda channel_id, message_id: None,
                 thread_of: Callable[[int], str | None] = lambda item_id: None,
                 discuss: Callable[[int, str], Awaitable[str | None]] | None = None,
                 preview: bool = False):
        self.store = store
        self.viewer_of = viewer_of
        self.raids = raids          # the raids an officer can put a newly seen item under
        self.changed = changed      # an item's votes, suggestions or priority changed, or a newly seen one was
                                    # answered: what Discord shows is stale
        self.answered = answered    # a newly seen item was answered here: its officers' post, if it has one, can go
        self.thread_of = thread_of  # the officers' Discord thread about an item, if one is open
        self.discuss = discuss      # opens that thread (item, by whom) and returns its address
        self.preview = preview      # the preview tool's page: it shows a raider/officer switch

    # ---- what the page shows ------------------------------------------------

    def item(self, state: ItemState, viewer: Viewer, suggested: set[int], votes: dict[int, str]) -> dict:
        row = _described(state)
        last = state.last_drop_at
        row.update({
            "handling": state.handling, "in_game": state.decided_in_game, "priority": state.note,
            "suggestions": state.suggestions, "suggested": state.id in suggested,
            "dropped": state.dropped, "drops": state.drops,
            "last": rules.short_day_label(rules.night_of(last, self.store.tz)) if last is not None else None,
            "last_at": last, "found": render.ORIGIN_TEXT.get(state.origin or ""),
        })
        if viewer.officer:
            t = state.tally
            row.update({"council": t.council, "roll": t.roll, "vote": votes.get(state.id),
                        "suggested_by": list(state.suggested_by), "priority_by": state.priority_by,
                        "own_priority": state.priority,  # what they can edit: the game's own note isn't theirs
                        "thread": self.thread_of(state.id),
                        # The raid the game saw it drop in stays; the boss an officer can always say.
                        "raid_fixed": self.store.game_raid(state.id) is not None})
        return row

    def listing(self, viewer: Viewer) -> dict:
        suggested, votes = self.store.marks_of(viewer.user_id)
        items = [self.item(s, viewer, suggested, votes) for s in self.store.item_states()]
        out = {"viewer": {"name": viewer.name, "officer": viewer.officer}, "preview": self.preview,
               "needed": self.store.votes_to_decide, "classes": list(wearable.CLASSES), "items": items,
               "discussion": self.discuss is not None, "specs": bis.SPECS, "bis_date": bis.DATE}
        seen: list[dict] = []
        if viewer.officer:
            for found, _, _ in self.store.revealed_pending():
                row = _described(self.store.revealed_state(found))
                row["level"] = found.item_level
                seen.append(row)
            out.update({"seen": seen, "raids": list(self.raids)})
        _settle_raids(items + seen)
        return out

    def one(self, item_id: int, viewer: Viewer) -> dict | None:
        """An item's row after a change. Its raid comes from the whole list, as in `listing`."""
        return next((i for i in self.listing(viewer)["items"] if i["id"] == item_id), None)

    # ---- requests -------------------------------------------------------------

    async def _viewer(self, request: web.Request, officer: bool = False) -> Viewer:
        viewer = await self.viewer_of(request)
        if viewer is None:
            raise web.HTTPUnauthorized(text=json.dumps({"ok": False, "error": "sign in"}),
                                       content_type="application/json")
        if officer and not viewer.officer:
            raise web.HTTPForbidden(text=json.dumps({"ok": False, "error": "officers only"}),
                                    content_type="application/json")
        return viewer

    async def _change(self, request: web.Request, officer: bool = False) -> tuple[Viewer, int, dict]:
        """A request that changes something: who sent it, the item it names and its JSON body.

        Only the page itself may send one: a browser says where a request comes from (Origin), and a
        form on another site can't send JSON without asking first."""
        viewer = await self._viewer(request, officer)
        origin = request.headers.get("Origin")
        if origin is not None and urlsplit(origin).netloc != request.host:
            raise web.HTTPForbidden(text=json.dumps({"ok": False, "error": "wrong origin"}),
                                    content_type="application/json")
        if request.content_type != "application/json":
            raise web.HTTPUnsupportedMediaType()
        try:
            body = await request.json()
        except (json.JSONDecodeError, UnicodeDecodeError):
            body = None
        if not isinstance(body, dict):
            raise web.HTTPBadRequest(text=json.dumps({"ok": False, "error": "the body isn't a JSON object"}),
                                     content_type="application/json")
        return viewer, int(request.match_info["item"]), body

    def _row(self, item_id: int, viewer: Viewer) -> web.Response:
        row = self.one(item_id, viewer)
        if row is None:
            return _gone()
        return web.json_response({"ok": True, "item": row})

    async def items(self, request: web.Request) -> web.Response:
        return web.json_response(self.listing(await self._viewer(request)))

    async def suggest(self, request: web.Request) -> web.Response:
        viewer, item_id, _ = await self._change(request)
        state = self.store.item_state(item_id)
        if state is None:
            return _gone()
        if state.handling == rules.COUNCIL:
            return web.json_response({"ok": False, "error": "It's already a council item."}, status=409)
        self.store.toggle_suggestion(item_id, viewer.user_id, viewer.name)
        self.changed(item_id)
        return self._row(item_id, viewer)

    async def vote(self, request: web.Request) -> web.Response:
        viewer, item_id, body = await self._change(request, officer=True)
        if body.get("choice") not in rules.HANDLINGS:
            return web.json_response({"ok": False, "error": "council or roll"}, status=400)
        if not self.store.item_exists(item_id):
            return _gone()
        self.store.cast_vote(item_id, viewer.user_id, viewer.name, body["choice"])
        self.changed(item_id)
        return self._row(item_id, viewer)

    async def priority(self, request: web.Request) -> web.Response:
        viewer, item_id, body = await self._change(request, officer=True)
        text = body.get("text")
        if text is not None and not isinstance(text, str):
            return web.json_response({"ok": False, "error": "text"}, status=400)
        if not self.store.item_exists(item_id):
            return _gone()
        self.store.set_priority(item_id, " ".join((text or "").split())[:PRIORITY_MAX], viewer.name)
        self.changed(item_id)
        return self._row(item_id, viewer)

    async def place(self, request: web.Request) -> web.Response:
        """An officer says where an item drops: its raid (unless the game has seen it drop in one) and
        its boss. That is shown from then on, whatever Wowhead says; both empty goes back to what the
        game or Wowhead say."""
        viewer, item_id, body = await self._change(request, officer=True)
        state = self.store.item_state(item_id)
        if state is None:
            return _gone()
        raid, boss = body.get("raid") or None, _boss(body.get("boss"))
        if boss is None or not (raid is None or isinstance(raid, str)):
            return web.json_response({"ok": False, "error": "raid and boss"}, status=400)
        raid = self.store.game_raid(item_id) or raid
        if raid is not None and raid not in self.raids and raid != state.raid:
            return web.json_response({"ok": False, "error": "That isn't one of our raids."}, status=400)
        if boss and not raid:
            return web.json_response({"ok": False, "error": "Pick the raid as well as the boss."}, status=400)
        self.store.set_source(item_id, ", ".join(p for p in (raid, boss) if p) or None)
        self.changed(item_id)
        return self._row(item_id, viewer)

    async def discussion(self, request: web.Request) -> web.Response:
        """An officer wants an item talked over: its thread in the officers' channel, made if there is none."""
        viewer, item_id, _ = await self._change(request, officer=True)
        if self.discuss is None or not self.store.item_exists(item_id):
            return _gone()
        if await self.discuss(item_id, viewer.name) is None:
            return web.json_response({"ok": False, "error": "Discord wouldn't open a thread. The bot may need Create Public Threads in the officers' channel."}, status=502)
        return self._row(item_id, viewer)

    async def answer(self, request: web.Request) -> web.Response:
        """An officer's answer to a newly seen item: on the list (under a raid, or where Wowhead says
        it drops), or not this one. The first answer stands, here as in Discord."""
        viewer, item_id, body = await self._change(request, officer=True)
        action, raid, boss = body.get("action"), body.get("raid") or None, _boss(body.get("boss"))
        if action not in ("import", "skip") or not (raid is None or raid in self.raids) or boss is None:
            return web.json_response({"ok": False, "error": "import or skip, and one of our raids"}, status=400)
        waiting = [w for w in self.store.revealed_pending() if w[0].item_id == item_id]
        if not waiting:
            return _gone("Another officer has answered that one already.")
        found, channel, message = waiting[0]
        known = self.store.revealed_state(found)
        theirs = _place(known)[1]  # the boss Wowhead names
        if action == "import" and boss and not (known.raid or raid):
            return web.json_response({"ok": False, "error": "Pick the raid as well as the boss."}, status=400)
        if not self.store.answer_revealed(item_id, "imported" if action == "import" else "skipped", viewer.name):
            return _gone("Another officer has answered that one already.")
        if action == "import" and not self.store.item_exists(item_id):
            # Where it drops is Wowhead's to say, unless the officer says more: a raid while Wowhead
            # names none, a boss while Wowhead names none. What Wowhead does know is kept beside it.
            said = (raid and not known.raid) or (boss and not theirs)
            source = ", ".join(p for p in (known.raid or raid, theirs or boss) if p) if said else None
            self.store.import_items([(item_id, found.name, source, found.quality)], importer.REVEALED, by=viewer.name)
        self.changed(item_id)  # on the list or not, one fewer waits for the officers
        if message > 0:  # it had a post of its own in the officers' channel
            self.answered(channel, message)
        return web.json_response({"ok": True, "item": self.one(item_id, viewer)})

    async def icon(self, request: web.Request) -> web.Response:
        await self._viewer(request)
        name = request.match_info["icon"]
        image = self.store.icon_image(name) if _ICON.match(name) else None
        if image is None:
            raise web.HTTPNotFound()
        kind = "image/png" if image.startswith(b"\x89PNG") else "image/jpeg"
        return web.Response(body=image, content_type=kind,
                            headers={"Cache-Control": "private, max-age=2592000, immutable"})


def _boss(given: object) -> str | None:
    """A boss's name as typed, tidied ('' for none); None if it isn't text. Trash, however it's
    typed, is 'trash', as the game's own uploads call it."""
    if given is None:
        return ""
    if not isinstance(given, str):
        return None
    boss = " ".join(given.split())[:BOSS_MAX]
    return "trash" if boss.casefold() == TRASH.casefold() else boss


def _gone(message: str = "That item isn't on the list any more.") -> web.Response:
    return web.json_response({"ok": False, "error": message}, status=404)


async def _file(request: web.Request) -> web.Response:
    path, kind = FILES[request.match_info.get("name", "")]
    return web.Response(body=path.read_bytes(), headers={"Content-Type": kind, "Cache-Control": "no-cache"})


async def _to_page(_: web.Request) -> web.Response:
    raise web.HTTPPermanentRedirect("/loot/")


@web.middleware
async def _headers(request: web.Request, handler):
    ours = request.path == "/loot" or request.path.startswith("/loot/")

    def dress(response: web.StreamResponse) -> None:
        if ours:
            response.headers.update(HEADERS)
            if request.path.startswith("/loot/api/"):
                response.headers["Cache-Control"] = "no-store"

    try:
        response = await handler(request)
    except web.HTTPException as exc:
        dress(exc)
        raise
    dress(response)
    return response


def add_routes(app: web.Application, site: Site) -> None:
    """Put the page under /loot/ of the bot's web app."""
    app.middlewares.append(_headers)
    app.router.add_get("/loot", _to_page)
    app.router.add_get("/loot/", _file)
    app.router.add_get("/loot/{name:loot\\.css|loot\\.js|owl\\.png|Philosopher-Bold\\.ttf}", _file)
    app.router.add_get("/loot/icon/{icon}.jpg", site.icon)
    app.router.add_get("/loot/api/items", site.items)
    app.router.add_post("/loot/api/items/{item:\\d+}/suggest", site.suggest)
    app.router.add_post("/loot/api/items/{item:\\d+}/vote", site.vote)
    app.router.add_post("/loot/api/items/{item:\\d+}/priority", site.priority)
    app.router.add_post("/loot/api/items/{item:\\d+}/discuss", site.discussion)
    app.router.add_post("/loot/api/items/{item:\\d+}/place", site.place)
    app.router.add_post("/loot/api/seen/{item:\\d+}", site.answer)
