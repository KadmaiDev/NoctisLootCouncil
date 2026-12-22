"""Signing in to the loot page with Discord.

"Sign in with Discord" asks Discord who the person is and nothing else (scope `identify`: no email,
no list of servers). The bot then looks the account up in its own server, as it can any member, and
lets in those with one of the page's roles; the token Discord gave is handed back at once and never
kept. What stays is a session: a random token in a cookie, its hash in the database, for 30 days.

Roles are read again as the page is used (at most once a minute per person), so a role taken away in
Discord closes the page without anyone doing anything here. While Discord can't be asked, a raider can
go on reading for an hour; signing in, changing anything and everything officers see wait for it.
"""
from __future__ import annotations

import base64
import hmac
import json
import logging
import secrets
import time
from collections import deque
from dataclasses import dataclass
from typing import Awaitable, Callable
from urllib.parse import urlencode, urlsplit

import aiohttp
from aiohttp import web

from .store import Store
from .web import Viewer

log = logging.getLogger("noctis.auth")

AUTHORIZE = "https://discord.com/oauth2/authorize"  # where the browser is sent; the rest goes through `api`
SESSION_SECONDS = 30 * 86400
STATE_SECONDS = 600
ROLES_FOR_SECONDS = 60
STANDS_FOR_SECONDS = 3600  # how long a raider can go on reading while Discord can't be asked
EXCHANGES_A_MINUTE = 30  # sign-ins the bot will take to Discord; more than a guild's worth
PAGE = "/loot/"
TIMEOUT = aiohttp.ClientTimeout(total=15)


@dataclass(frozen=True)
class Person:
    """A member of the server, as the bot sees them now."""
    user_id: int
    name: str
    roles: frozenset[int]


class CantAsk(Exception):
    """Discord couldn't be asked about someone the bot has no answer for yet."""


def _to(where: str) -> web.Response:
    """Send the browser on, to an address spelt exactly as given."""
    return web.Response(status=302, headers={"Location": where, "Cache-Control": "no-store"})


class Auth:
    def __init__(self, store: Store, *, base_url: str, client_secret: str,
                 client_id: Callable[[], int | None], api: Callable[[], str],
                 session: Callable[[], aiohttp.ClientSession],
                 member: Callable[[int], Awaitable[Person | None]],
                 viewer_roles: frozenset[int], officer_role: int,
                 clock: Callable[[], float] = time.monotonic):
        self.store = store
        self.base_url = base_url.rstrip("/")
        self.client_secret = client_secret
        self.client_id = client_id    # the application's ID, known once the bot has logged in
        self.api = api                # Discord's API address (discord.py's, so tests can point it elsewhere)
        self.session = session
        self.member = member          # the account as a member of the server; None if it isn't one
        self.viewer_roles = viewer_roles
        self.officer_role = officer_role
        self.clock = clock
        secure = self.base_url.startswith("https://")
        self.secure = secure
        # "__Host-": the browser takes the cookie only over HTTPS, for this host alone, for every path.
        self.cookie = "__Host-noctis" if secure else "noctis"
        self.state_cookie = "__Host-noctis-state" if secure else "noctis-state"
        self._people: dict[int, tuple[float, Person | None]] = {}
        self._exchanges: deque[float] = deque()

    # ---- who may look ---------------------------------------------------------

    def viewer(self, person: Person | None) -> Viewer | None:
        if person is None:
            return None
        officer = self.officer_role != 0 and self.officer_role in person.roles
        if not officer and not (person.roles & self.viewer_roles):
            return None
        return Viewer(person.user_id, person.name, officer)

    async def person(self, user_id: int, fresh: bool = False) -> Person | None:
        """The member behind an account (_asked), whenever Discord said so."""
        return (await self._asked(user_id, fresh))[1]

    async def _asked(self, user_id: int, fresh: bool = False) -> tuple[float, Person | None]:
        """When Discord was asked who the member behind an account is, and what it said: at most once a
        minute (`fresh`: now). If it can't be asked, the last answer stands for an hour, for what an old
        answer is good enough for (viewer_of); with none, or for `fresh`, CantAsk (nobody is let in, and
        nobody is told they aren't a member). The time belongs to the answer it comes with: another
        request may be asking meanwhile, so what's kept is looked at again after the wait, and the
        answer asked for last is the one that counts."""
        known = self._people.get(user_id)
        if known and not fresh and self.clock() - known[0] < ROLES_FOR_SECONDS:
            return known
        asked = self.clock()
        try:
            person = await self.member(user_id)
        except Exception as exc:  # noqa: BLE001 - whatever Discord or the connection threw
            log.warning("Could not read member %s: %s", user_id, exc)
            known = self._people.get(user_id)
            if known is None or fresh or self.clock() - known[0] >= STANDS_FOR_SECONDS:
                raise CantAsk() from exc
            return known
        known = self._people.get(user_id)
        if known and known[0] > asked:
            return known
        if len(self._people) > 5000:
            self._people.clear()
        self._people[user_id] = (asked, person)
        return asked, person

    async def viewer_of(self, request: web.Request) -> Viewer | None:
        user_id = self.store.session_user(request.cookies.get(self.cookie, ""))
        if user_id is None:
            return None
        try:
            asked, person = await self._asked(user_id)
            viewer = self.viewer(person)
            old = self.clock() - asked >= ROLES_FOR_SECONDS
            if viewer and old and (viewer.officer or request.method not in ("GET", "HEAD")):
                raise CantAsk()
            return viewer
        except CantAsk:
            # Still signed in: the page says so and the next try may do better (the bot just started, say).
            raise web.HTTPServiceUnavailable(
                text=json.dumps({"ok": False, "error": "Discord isn't answering just now. Try again in a minute."}),
                content_type="application/json") from None

    # ---- signing in -------------------------------------------------------------

    def _back(self, why: str | None = None) -> web.Response:
        """To the page, saying why nobody was signed in if so. The sign-in's own cookie is done with."""
        response = _to(PAGE + (f"?signin={why}" if why else ""))
        response.del_cookie(self.state_cookie, path="/", secure=self.secure, httponly=True, samesite="Lax")
        response.headers["Referrer-Policy"] = "no-referrer"
        return response

    async def login(self, request: web.Request) -> web.Response:
        client_id = self.client_id()
        if client_id is None:
            return self._back("later")  # the bot is still connecting
        state = secrets.token_urlsafe(24)
        query = urlencode({"client_id": str(client_id), "response_type": "code", "scope": "identify",
                           "redirect_uri": self.base_url + "/auth/callback", "state": state, "prompt": "none"})
        response = _to(f"{AUTHORIZE}?{query}")
        # Discord sends the browser back with this value; one that doesn't match the cookie was started elsewhere.
        response.set_cookie(self.state_cookie, state, max_age=STATE_SECONDS, path="/", secure=self.secure,
                            httponly=True, samesite="Lax")
        return response

    def _may_exchange(self) -> bool:
        now = self.clock()
        while self._exchanges and now - self._exchanges[0] >= 60:
            self._exchanges.popleft()
        if len(self._exchanges) >= EXCHANGES_A_MINUTE:
            return False
        self._exchanges.append(now)
        return True

    async def _who(self, code: str) -> tuple[int, str] | None:
        """The account a sign-in code stands for: (ID, name). The token is given back, not kept."""
        basic = base64.b64encode(f"{self.client_id()}:{self.client_secret}".encode()).decode()
        client = {"Authorization": f"Basic {basic}"}  # the application's ID and secret
        http, api = self.session(), self.api()
        form = {"grant_type": "authorization_code", "code": code, "redirect_uri": self.base_url + "/auth/callback"}
        async with http.post(api + "/oauth2/token", data=form, headers=client, timeout=TIMEOUT) as r:
            if r.status != 200:
                log.info("Discord refused a sign-in code: HTTP %s", r.status)
                return None
            token = (await r.json()).get("access_token")
        if not isinstance(token, str) or not token:
            return None
        try:
            async with http.get(api + "/users/@me", headers={"Authorization": f"Bearer {token}"}, timeout=TIMEOUT) as r:
                user = await r.json() if r.status == 200 else None
        finally:
            try:
                async with http.post(api + "/oauth2/token/revoke", data={"token": token}, headers=client, timeout=TIMEOUT):
                    pass
            except (aiohttp.ClientError, TimeoutError) as exc:
                log.warning("Could not hand a sign-in token back to Discord: %s", exc)
        if not isinstance(user, dict) or not str(user.get("id", "")).isdigit():
            return None
        return int(user["id"]), str(user.get("global_name") or user.get("username") or "")

    async def callback(self, request: web.Request) -> web.Response:
        state, expected = request.query.get("state", ""), request.cookies.get(self.state_cookie, "")
        code = request.query.get("code", "")
        if "error" in request.query:
            return self._back("cancelled")
        if not state or not expected or not hmac.compare_digest(state.encode(), expected.encode()) or not code:
            return self._back("failed")
        if self.client_id() is None or not self._may_exchange():
            return self._back("later")
        try:
            who = await self._who(code)
        except (aiohttp.ClientError, TimeoutError, json.JSONDecodeError, ValueError) as exc:
            log.warning("Sign-in could not reach Discord: %s", exc)
            return self._back("later")
        if who is None:
            return self._back("failed")
        user_id, name = who
        try:
            viewer = self.viewer(await self.person(user_id, fresh=True))
        except CantAsk:
            return self._back("later")
        if viewer is None:
            log.info("Sign-in by %s (%s): not a member with one of the page's roles", name, user_id)
            return self._back("denied")
        response = self._back()
        response.set_cookie(self.cookie, self.store.open_session(user_id, SESSION_SECONDS), max_age=SESSION_SECONDS,
                            path="/", secure=self.secure, httponly=True, samesite="Lax")
        log.info("%s signed in to the loot page%s", viewer.name, " (officer)" if viewer.officer else "")
        return response

    async def logout(self, request: web.Request) -> web.Response:
        origin = request.headers.get("Origin")
        if origin is not None and urlsplit(origin).netloc != request.host:
            raise web.HTTPForbidden()
        self.store.close_session(request.cookies.get(self.cookie, ""))
        response = web.json_response({"ok": True}, headers={"Cache-Control": "no-store"})
        response.del_cookie(self.cookie, path="/", secure=self.secure, httponly=True, samesite="Lax")
        return response

    def add_routes(self, app: web.Application) -> None:
        app.router.add_get("/auth/login", self.login)
        app.router.add_get("/auth/callback", self.callback)
        app.router.add_post("/auth/logout", self.logout)
