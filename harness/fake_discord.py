"""A fake Discord: the slice of Discord's HTTP API and gateway that the loot bot uses, served
locally, so the real bot (discord.py and all) runs unchanged against it.

discord.py takes Discord's address from two settings, `discord.http.Route.BASE` and
`discord.gateway.DiscordWebSocket.DEFAULT_GATEWAY`; `FakeDiscord.patched()` points both here.

The fake holds one guild with text channels, roles and members. Tests act as people in it:

    fake = FakeDiscord(); await fake.start()
    seren = fake.add_member("Seren", roles=[fake.officer_role])
    with fake.patched():
        ... start the bot ...
        r = await fake.slash(seren, "loot add", item_id=18000, name="Sash of the Unseen")
        r.text                                   # the bot's (ephemeral) reply
        post = fake.channel("loot-officers").last
        await fake.click(seren, post, "Council")

Payloads follow Discord's documented shapes closely enough for discord.py to parse them; a
request the fake doesn't know is answered 404 and recorded in `fake.unknown_routes`, so a test
can fail on it instead of the bot quietly misbehaving.
"""
from __future__ import annotations

import asyncio
import contextlib
import datetime as dt
import itertools
import json
import logging
import re
from dataclasses import dataclass, field
from typing import Any, Callable

import aiohttp
import yarl
from aiohttp import web

log = logging.getLogger("fake_discord")

EPHEMERAL = 64
# Interaction response types (Discord's numbering).
CHANNEL_MESSAGE, DEFERRED_MESSAGE, DEFERRED_UPDATE, UPDATE_MESSAGE, AUTOCOMPLETE, MODAL = 4, 5, 6, 7, 8, 9
ALL_PERMISSIONS = str((1 << 50) - 1)
_attachment_ids = itertools.count(1)


def _attachment(filename: str) -> dict:
    aid = next(_attachment_ids)
    url = f"https://cdn.fake-discord.test/attachments/{aid}/{filename}"
    return {"id": str(aid), "filename": filename, "size": 0, "url": url, "proxy_url": url}


def _now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()


@dataclass
class FileUpload:
    """A file attached to a slash command's option: `slash(user, "loot import", file=FileUpload(...))`."""
    filename: str
    data: bytes
    content_type: str = "text/csv"


@dataclass
class Member:
    id: int
    name: str
    roles: list[int] = field(default_factory=list)
    bot: bool = False

    def user_payload(self) -> dict:
        return {"id": str(self.id), "username": self.name.lower(), "discriminator": "0", "global_name": self.name,
                "avatar": None, "bot": self.bot, "public_flags": 0}

    def member_payload(self, permissions: bool = False) -> dict:
        p = {"user": self.user_payload(), "roles": [str(r) for r in self.roles], "nick": None, "avatar": None,
             "joined_at": _now(), "deaf": False, "mute": False, "flags": 0, "pending": False}
        if permissions:
            p["permissions"] = ALL_PERMISSIONS
        return p


@dataclass
class Message:
    """A message as the fake stores it: the payload discord.py sees, and a few handy views."""
    payload: dict
    deleted: bool = False
    thread: "Channel | None" = None

    @property
    def id(self) -> int:
        return int(self.payload["id"])

    @property
    def content(self) -> str:
        return self.payload.get("content") or ""

    @property
    def embeds(self) -> list[dict]:
        return self.payload.get("embeds") or []

    @property
    def components(self) -> list[dict]:
        """Every component, nested ones too (layout messages put rows and text inside containers)."""
        out, todo = [], list(self.payload.get("components") or [])
        while todo:
            c = todo.pop(0)
            out.append(c)
            todo[:0] = c.get("components") or []
        return out

    @property
    def text(self) -> str:
        """Content, embed and layout text in one string, for asserting on wording."""
        parts = [self.content]
        for e in self.embeds:
            parts += [(e.get("author") or {}).get("name") or "", e.get("title") or "", e.get("description") or ""]
            parts += [f"{f.get('name')}: {f.get('value')}" for f in e.get("fields") or []]
            if e.get("footer"):
                parts.append(e["footer"].get("text") or "")
        for c in self.components:
            if c.get("type") == 10:
                parts.append(c.get("content") or "")
            elif c.get("type") == 12:  # a picture, by its alt text: the drawn item title
                parts += [f"[{'spoiler ' if i.get('spoiler') else ''}image: {i.get('description') or ''}]"
                          for i in c.get("items") or []]
        return "\n".join(p for p in parts if p)

    @property
    def attachments(self) -> list[str]:
        return [a.get("filename") or "" for a in self.payload.get("attachments") or []]

    @property
    def buttons(self) -> list[dict]:
        return [c for c in self.components if c.get("type") == 2]

    @property
    def button_labels(self) -> list[str]:
        return [b.get("label") or "" for b in self.buttons]

    @property
    def menus(self) -> list[dict]:
        return [c for c in self.components if c.get("type") == 3]

    @property
    def menu_options(self) -> list[str]:
        """The labels of the message's drop-down options, in order."""
        return [o.get("label") or "" for m in self.menus for o in m.get("options") or []]

    @property
    def ephemeral(self) -> bool:
        return bool(int(self.payload.get("flags") or 0) & EPHEMERAL)


@dataclass
class Channel:
    id: int
    name: str
    type: int = 0  # 0 text, 11 public thread
    parent_id: int | None = None
    owner_id: int | None = None  # threads: who opened it
    recipient: Member | None = None  # direct messages: with whom
    messages: dict[int, Message] = field(default_factory=dict)

    def payload(self, guild_id: int) -> dict:
        p = {"id": str(self.id), "type": self.type, "guild_id": str(guild_id), "name": self.name, "position": 0,
             "permission_overwrites": [], "nsfw": False, "parent_id": str(self.parent_id) if self.parent_id else None,
             "topic": None, "last_message_id": None, "rate_limit_per_user": 0, "flags": 0}
        if self.recipient is not None:
            return {"id": str(self.id), "type": 1, "last_message_id": None, "flags": 0,
                    "recipients": [self.recipient.user_payload()]}
        if self.type == 11:
            p.update(owner_id=str(self.owner_id), message_count=0, member_count=1, total_message_sent=0,
                     thread_metadata={"archived": False, "auto_archive_duration": 10080,
                                      "archive_timestamp": _now(), "locked": False})
        return p

    @property
    def posts(self) -> list[Message]:
        """Messages everyone sees (not deleted, not an ephemeral reply), oldest first."""
        return [m for m in self.messages.values() if not m.deleted and not m.ephemeral]

    @property
    def last(self) -> Message | None:
        posts = self.posts
        return posts[-1] if posts else None

    def find(self, text: str) -> Message | None:
        """The newest post whose text contains `text`."""
        for m in reversed(self.posts):
            if text in m.text:
                return m
        return None


@dataclass
class Interaction:
    """One interaction a test started, and everything the bot answered to it."""
    id: int
    token: str
    type: int
    user: Member
    payload: dict
    responses: list[dict] = field(default_factory=list)   # {"type": callback type, "data": ...}
    messages: list[Message] = field(default_factory=list)  # replies and follow-ups, in order
    done: asyncio.Event = field(default_factory=asyncio.Event)

    @property
    def modal(self) -> dict | None:
        return next((r["data"] for r in self.responses if r["type"] == MODAL), None)

    @property
    def text(self) -> str:
        return "\n".join(m.text for m in self.messages)

    @property
    def ephemeral(self) -> bool:
        return bool(self.messages) and all(m.ephemeral for m in self.messages)

    @property
    def choices(self) -> list[dict]:
        return next((r["data"].get("choices", []) for r in self.responses if r["type"] == AUTOCOMPLETE), [])


class FakeDiscord:
    def __init__(self, guild_name: str = "Noctis"):
        self._ids = itertools.count(1_300_000_000_000_000_000)
        self.guild_id = self.new_id()
        self.guild_name = guild_name
        self.app_id = self.new_id()
        self.bot_user = Member(self.new_id(), "Noctis Loot", bot=True)
        self.owner = Member(self.new_id(), "Owner")
        self.roles: dict[int, str] = {self.guild_id: "@everyone"}
        self.officer_role = self.add_role("Officer")
        self.members: dict[int, Member] = {self.bot_user.id: self.bot_user, self.owner.id: self.owner}
        self.channels: dict[int, Channel] = {}
        self.commands: list[dict] = []  # as the bot registered them, with ids
        self.interactions: dict[str, Interaction] = {}  # by token
        self.unknown_routes: list[str] = []
        self.closed_dms: set[int] = set()  # members who take no direct messages
        self.cdn: dict[str, bytes] = {}  # files attached to slash commands, by attachment id
        self.requests: list[tuple[str, str]] = []  # (method, path), every REST call
        self.gateway_connections = 0
        self.identified_intents = 0
        self.forbid_deletes = False
        # "Sign in with Discord" (the loot page): codes waiting to be exchanged, tokens out, tokens handed back.
        self.client_secret = "fake-client-secret"
        self.oauth_codes: dict[str, Member] = {}
        self.oauth_tokens: dict[str, Member] = {}
        self.oauth_revoked: list[str] = []
        self.refused_deletes = 0
        self._ws: web.WebSocketResponse | None = None
        self._seq = 0
        self._changed = asyncio.Condition()
        self._runner: web.AppRunner | None = None
        self.url = ""

    # ---- the world ---------------------------------------------------------

    def new_id(self) -> int:
        return next(self._ids)

    def add_role(self, name: str) -> int:
        rid = self.new_id()
        self.roles[rid] = name
        return rid

    def direct(self, member: Member) -> Channel:
        """The bot's direct messages with a member."""
        found = next((c for c in self.channels.values() if c.recipient is member), None)
        if found is None:
            found = Channel(self.new_id(), f"dm-{member.name}", type=1, recipient=member)
            self.channels[found.id] = found
        return found

    def add_member(self, name: str, roles: list[int] | None = None) -> Member:
        m = Member(self.new_id(), name, list(roles or []))
        self.members[m.id] = m
        return m

    def oauth_code(self, member: Member) -> str:
        """The person approved "Sign in with Discord": the code Discord sends their browser back with."""
        code = f"code-{self.new_id()}"
        self.oauth_codes[code] = member
        return code

    async def _oauth(self, request: web.Request, path: str) -> web.Response:
        """The token endpoints, which take a form and the application's ID and secret."""
        import base64
        form = await request.post()
        wanted = "Basic " + base64.b64encode(f"{self.app_id}:{self.client_secret}".encode()).decode()

        def answer(status: int, data: dict) -> web.Response:
            return web.Response(status=status, body=json.dumps(data).encode(), headers={"Content-Type": "application/json"})

        if request.headers.get("Authorization") != wanted:
            return answer(401, {"error": "invalid_client"})
        if path == "/oauth2/token/revoke":
            token = str(form.get("token") or "")
            self.oauth_tokens.pop(token, None)
            self.oauth_revoked.append(token)
            return answer(200, {})
        member = self.oauth_codes.pop(str(form.get("code") or ""), None)  # a code works once
        if member is None or form.get("grant_type") != "authorization_code" or not form.get("redirect_uri"):
            return answer(400, {"error": "invalid_grant"})
        token = f"token-{self.new_id()}"
        self.oauth_tokens[token] = member
        return answer(200, {"access_token": token, "token_type": "Bearer", "expires_in": 604800, "scope": "identify"})

    def add_channel(self, name: str) -> Channel:
        ch = Channel(self.new_id(), name)
        self.channels[ch.id] = ch
        return ch

    def channel(self, name_or_id: str | int) -> Channel:
        for ch in self.channels.values():
            if ch.id == name_or_id or ch.name == name_or_id:
                return ch
        raise KeyError(name_or_id)

    def message(self, message_id: int) -> Message | None:
        for ch in self.channels.values():
            if message_id in ch.messages:
                return ch.messages[message_id]
        return None

    def delete_message(self, message: Message) -> None:
        """Someone deletes a post (the bot isn't told, as with a moderator's delete it missed)."""
        message.deleted = True

    async def delete_thread(self, thread: Channel) -> None:
        """Someone deletes a thread: the bot is told, as Discord tells it."""
        del self.channels[thread.id]
        for ch in self.channels.values():
            for m in ch.messages.values():
                if m.thread is thread:
                    m.thread = None
        await self._dispatch("THREAD_DELETE", {"id": str(thread.id), "guild_id": str(self.guild_id),
                                               "parent_id": str(thread.parent_id), "type": 11})

    def guild_payload(self) -> dict:
        return {
            "id": str(self.guild_id), "name": self.guild_name, "icon": None, "splash": None, "discovery_splash": None,
            "owner_id": str(self.owner.id), "afk_channel_id": None, "afk_timeout": 300, "verification_level": 0,
            "default_message_notifications": 0, "explicit_content_filter": 0, "mfa_level": 0, "system_channel_id": None,
            "system_channel_flags": 0, "rules_channel_id": None, "vanity_url_code": None, "description": None,
            "banner": None, "premium_tier": 0, "preferred_locale": "en-US", "public_updates_channel_id": None,
            "nsfw_level": 0, "premium_progress_bar_enabled": False, "features": [], "emojis": [], "stickers": [],
            "roles": [{"id": str(rid), "name": name, "color": 0, "colors": {"primary_color": 0}, "hoist": False,
                       "icon": None, "unicode_emoji": None, "position": 0 if rid == self.guild_id else 1,
                       "permissions": ALL_PERMISSIONS if rid == self.guild_id else "0", "managed": False,
                       "mentionable": False, "flags": 0} for rid, name in self.roles.items()],
            "joined_at": _now(), "large": False, "unavailable": False, "member_count": len(self.members),
            "voice_states": [], "members": [self.bot_user.member_payload()], "presences": [],
            "channels": [ch.payload(self.guild_id) for ch in self.channels.values() if ch.type == 0],
            "threads": [], "stage_instances": [], "guild_scheduled_events": [], "soundboard_sounds": [],
        }

    # ---- running -----------------------------------------------------------

    async def start(self, host: str = "127.0.0.1") -> str:
        app = web.Application()
        app.router.add_get("/gateway", self._gateway)
        app.router.add_route("*", "/api/v10/{path:.*}", self._rest)
        app.router.add_get("/cdn/{aid}/{name}", self._cdn)
        self._runner = web.AppRunner(app, access_log=None)
        await self._runner.setup()
        site = web.TCPSite(self._runner, host, 0)
        await site.start()
        port = site._server.sockets[0].getsockname()[1]  # type: ignore[union-attr]
        self.url = f"http://{host}:{port}"
        return self.url

    async def stop(self) -> None:
        if self._ws is not None:
            await self._ws.close()
        if self._runner:
            await self._runner.cleanup()

    @contextlib.contextmanager
    def patched(self):
        """Point discord.py at this fake while the block runs."""
        from discord.gateway import DiscordWebSocket
        from discord.http import Route
        old = Route.BASE, DiscordWebSocket.DEFAULT_GATEWAY
        Route.BASE = self.url + "/api/v10"
        DiscordWebSocket.DEFAULT_GATEWAY = yarl.URL(self.url.replace("http", "ws", 1) + "/gateway")
        try:
            yield self
        finally:
            Route.BASE, DiscordWebSocket.DEFAULT_GATEWAY = old

    async def _notify(self) -> None:
        async with self._changed:
            self._changed.notify_all()

    async def wait_until(self, check: Callable[[], Any], timeout: float = 10.0, what: str = "") -> Any:
        """Wait until check() is truthy (re-checked after every request the bot makes)."""
        async def loop():
            async with self._changed:
                while True:
                    result = check()
                    if result:
                        return result
                    await self._changed.wait()
        try:
            return await asyncio.wait_for(loop(), timeout)
        except asyncio.TimeoutError:
            raise AssertionError(f"timed out waiting for {what or check}") from None

    async def ready(self, connections_before: int = 0, timeout: float = 15.0) -> None:
        """Wait until the bot has connected (again, if it had `connections_before` connections) and
        registered its commands."""
        await self.wait_until(lambda: self.gateway_connections > connections_before and self.commands,
                              timeout, "the bot to connect")

    async def quiet(self, seconds: float = 0.3) -> None:
        """Wait until the bot has made no request for `seconds` (its poster has caught up)."""
        while True:
            n = len(self.requests)
            await asyncio.sleep(seconds)
            if len(self.requests) == n:
                return

    # ---- gateway -----------------------------------------------------------

    async def _gateway(self, request: web.Request) -> web.WebSocketResponse:
        ws = web.WebSocketResponse()
        await ws.prepare(request)
        self._ws = ws
        await ws.send_json({"op": 10, "d": {"heartbeat_interval": 41250}, "s": None, "t": None})
        async for msg in ws:
            if msg.type != aiohttp.WSMsgType.TEXT:
                continue
            frame = json.loads(msg.data)
            op = frame.get("op")
            if op == 1:  # heartbeat
                await ws.send_json({"op": 11, "d": None, "s": None, "t": None})
            elif op in (2, 6):  # identify, resume: always a fresh session
                self.identified_intents = (frame.get("d") or {}).get("intents", self.identified_intents)
                await self._dispatch("READY", {
                    "v": 10, "user": self.bot_user.user_payload(), "session_id": "fake-session",
                    "resume_gateway_url": str(self.url.replace("http", "ws", 1) + "/gateway"),
                    "guilds": [{"id": str(self.guild_id), "unavailable": True}], "private_channels": [],
                    "relationships": [], "presences": [], "geo_ordered_rtc_regions": [], "auth": {},
                    "application": {"id": str(self.app_id), "flags": 0}, "shard": [0, 1],
                })
                await self._dispatch("GUILD_CREATE", self.guild_payload())
                self.gateway_connections += 1
                await self._notify()
        if self._ws is ws:
            self._ws = None
        return ws

    def post_as(self, member: Member, channel: Channel, content: str, flags: int = 0) -> Message:
        """A message from someone other than the bot, already there when the bot looks."""
        return self._new_message(channel, {"content": content, "flags": flags}, author=member)

    async def say(self, member: Member, channel: Channel, content: str, flags: int = 0,
                  files: list[FileUpload] | None = None) -> Message:
        """A message from someone other than the bot, arriving now."""
        msg = self.post_as(member, channel, content, flags)
        for f in files or []:
            msg.payload["attachments"].append(self._uploaded(f))
        # As Discord: the gateway says who the author is in the server (their roles) beside the message.
        author = {k: v for k, v in member.member_payload().items() if k != "user"}
        await self._dispatch("MESSAGE_CREATE", {**msg.payload, "member": author})
        return msg

    def _uploaded(self, f: FileUpload) -> dict:
        """A person's file on the CDN, as an attachment."""
        aid = str(next(_attachment_ids))
        self.cdn[aid] = f.data
        url = f"{self.url}/cdn/{aid}/{f.filename}"
        return {"id": aid, "filename": f.filename, "size": len(f.data), "url": url, "proxy_url": url,
                "content_type": f.content_type}

    async def _dispatch(self, event: str, data: dict) -> None:
        if self._ws is None:
            raise AssertionError("the bot isn't connected")
        self._seq += 1
        await self._ws.send_json({"op": 0, "t": event, "s": self._seq, "d": data})

    # ---- REST --------------------------------------------------------------

    async def _rest(self, request: web.Request) -> web.Response:
        path = "/" + request.match_info["path"]
        self.requests.append((request.method, path))
        if path in ("/oauth2/token", "/oauth2/token/revoke") and request.method == "POST":
            return await self._oauth(request, path)
        bearer = request.headers.get("Authorization", "")
        if path == "/users/@me" and bearer.startswith("Bearer "):  # a person's token, not the bot's
            member = self.oauth_tokens.get(bearer[len("Bearer "):])
            status, data = (200, member.user_payload()) if member else (401, {"message": "401: Unauthorized", "code": 0})
            return web.Response(status=status, body=json.dumps(data).encode(), headers={"Content-Type": "application/json"})
        body: Any = None
        uploads: list[str] = []
        if request.can_read_body:
            if request.content_type.startswith("multipart/"):
                form = await request.post()
                body = json.loads(form.get("payload_json") or "{}")  # type: ignore[arg-type]
                uploads = [f.filename for k, f in form.items() if k.startswith("files[")]  # type: ignore[union-attr]
            else:
                raw = await request.read()
                body = json.loads(raw) if raw else None
        if isinstance(body, dict) and request.method in ("POST", "PATCH"):
            # As Discord: a component showing attachment://x needs x uploaded with the message.
            missing = set(re.findall(r'attachment://([^"]+)', json.dumps(body.get("components") or []))) - set(uploads)
            if missing:
                await self._notify()
                return web.Response(status=400, headers={"Content-Type": "application/json"}, body=json.dumps(
                    {"message": "Invalid Form Body", "code": 50035, "missing": sorted(missing)}).encode())
            body["_uploads"] = uploads
        try:
            result = await self._route(request.method, path, request.query, body)
        finally:
            await self._notify()
        if result is None:
            self.unknown_routes.append(f"{request.method} {path}")
            log.warning("fake Discord: no route for %s %s", request.method, path)
            result = 404, {"message": "404: Not Found", "code": 0}
        status, data = result
        if status == 204:
            return web.Response(status=204)
        # discord.py parses a body as JSON only if the content type is exactly this (no charset).
        return web.Response(status=status, body=json.dumps(data).encode(), headers={"Content-Type": "application/json"})

    def _error(self, status: int, code: int, message: str) -> tuple[int, dict]:
        return status, {"message": message, "code": code}

    async def _route(self, method: str, path: str, query: Any, body: Any) -> tuple[int, Any] | None:
        parts = path.strip("/").split("/")
        p = parts + [""] * 6
        if method == "GET" and path == "/users/@me":
            return 200, self.bot_user.user_payload()
        if method == "POST" and path == "/users/@me/channels":  # opening a direct message channel
            member = self.members.get(int((body or {}).get("recipient_id") or 0))
            if member is None:
                return self._error(404, 10013, "Unknown User")
            return 200, self.direct(member).payload(self.guild_id)
        if method == "GET" and p[0] == "users" and p[1].isdigit():
            member = self.members.get(int(p[1]))
            return (200, member.user_payload()) if member else self._error(404, 10013, "Unknown User")
        if method == "GET" and path == "/oauth2/applications/@me":
            return 200, {"id": str(self.app_id), "name": "Noctis Loot", "icon": None, "description": "",
                         "bot_public": False, "bot_require_code_grant": False, "owner": self.owner.user_payload(),
                         "verify_key": "0" * 64, "flags": 0, "team": None, "summary": "",
                         "interactions_endpoint_url": None, "rpc_origins": []}
        if method == "GET" and path == "/gateway/bot":
            return 200, {"url": self.url.replace("http", "ws", 1) + "/gateway", "shards": 1,
                         "session_start_limit": {"total": 1000, "remaining": 1000, "reset_after": 0,
                                                 "max_concurrency": 1}}
        if p[0] == "applications" and method == "PUT" and p[2] == "commands":  # global commands
            return 200, []
        if p[0] == "applications" and method == "PUT" and p[2] == "guilds" and p[4] == "commands":
            self.commands = [dict(c, id=str(self.new_id()), application_id=str(self.app_id),
                                  guild_id=str(self.guild_id), version=str(self.new_id()), default_member_permissions=None,
                                  type=c.get("type", 1)) for c in body or []]
            return 200, self.commands
        if p[0] == "channels":
            return self._channel_route(method, p, query, body)
        if p[0] == "guilds" and p[2] == "members" and method == "GET" and p[3].isdigit():
            member = self.members.get(int(p[3]))
            if member is None:
                return self._error(404, 10007, "Unknown Member")
            return 200, member.member_payload()
        if p[0] == "interactions" and p[3] == "callback" and method == "POST":
            return self._interaction_callback(p[2], body)
        if p[0] == "webhooks":
            return self._webhook_route(method, p, query, body)
        return None

    def _new_message(self, channel: Channel, body: dict, author: Member | None = None,
                     interaction: Interaction | None = None) -> Message:
        mid = self.new_id()
        payload = {
            "id": str(mid), "channel_id": str(channel.id), "guild_id": str(self.guild_id),
            "author": (author or self.bot_user).user_payload(), "content": body.get("content") or "",
            "timestamp": _now(), "edited_timestamp": None, "tts": False, "mention_everyone": False,
            "mentions": [], "mention_roles": [], "embeds": body.get("embeds") or [],
            "attachments": [_attachment(f) for f in body.get("_uploads") or []],
            "pinned": False, "type": 0 if interaction is None else 20, "flags": int(body.get("flags") or 0),
            "components": body.get("components") or [],
        }
        if interaction is not None:
            payload["webhook_id"] = str(self.app_id)
            payload["interaction_metadata"] = {"id": str(interaction.id), "type": interaction.type,
                                               "user": interaction.user.user_payload(),
                                               "authorizing_integration_owners": {}}
        msg = Message(payload)
        channel.messages[mid] = msg
        return msg

    def _channel_route(self, method: str, p: list[str], query: Any, body: Any) -> tuple[int, Any] | None:
        ch = self.channels.get(int(p[1])) if p[1].isdigit() else None
        if ch is None:
            return self._error(404, 10003, "Unknown Channel")
        if p[2] == "" and method == "GET":
            return 200, ch.payload(self.guild_id)
        if p[2] == "typing" and method == "POST":
            return 204, None
        if p[2] != "messages":
            return None
        if p[3] == "" and method == "POST":
            if ch.recipient is not None and ch.recipient.id in self.closed_dms:
                return self._error(403, 50007, "Cannot send messages to this user")
            return 200, self._new_message(ch, body or {}).payload
        if p[3] == "" and method == "GET":  # newest first, as Discord
            before = int(query.get("before") or 0)
            found = [m.payload for m in reversed(ch.posts) if not before or m.id < before]
            return 200, found[:int(query.get("limit") or 50)]
        msg = ch.messages.get(int(p[3])) if p[3].isdigit() else None
        if msg is None or msg.deleted:
            return self._error(404, 10008, "Unknown Message")
        if p[4] == "" and method == "GET":
            return 200, msg.payload
        if p[4] == "" and method == "PATCH":
            self._edit(msg, body or {})
            return 200, msg.payload
        if p[4] == "" and method == "DELETE":
            if self.forbid_deletes:
                self.refused_deletes += 1
                return self._error(403, 50013, "Missing Permissions")
            msg.deleted = True
            return 204, None
        if p[4] == "threads" and method == "POST":
            thread = Channel(self.new_id(), (body or {}).get("name", "thread"), type=11, parent_id=ch.id,
                             owner_id=self.bot_user.id)
            self.channels[thread.id] = thread
            msg.thread = thread
            return 201, thread.payload(self.guild_id)
        return None

    @staticmethod
    def _edit(msg: Message, body: dict) -> None:
        for key in ("content", "embeds", "components", "flags"):
            if key in body:
                msg.payload[key] = body[key] if body[key] is not None else ([] if key != "content" else "")
        if "attachments" in body:  # the attachments the edit keeps, then the new uploads
            kept = {str(a.get("id")) for a in body["attachments"] or []}
            msg.payload["attachments"] = [a for a in msg.payload.get("attachments") or [] if a["id"] in kept] + [
                _attachment(f) for f in body.get("_uploads") or []]
        msg.payload["edited_timestamp"] = _now()

    def _interaction_callback(self, token: str, body: dict) -> tuple[int, Any]:
        it = self.interactions.get(token)
        if it is None:
            return self._error(404, 10062, "Unknown interaction")
        if it.responses:
            return self._error(400, 40060, "Interaction has already been acknowledged.")
        kind, data = body.get("type"), body.get("data") or {}
        it.responses.append({"type": kind, "data": data})
        resource: dict = {"type": kind}
        message_id = None
        if kind == CHANNEL_MESSAGE:
            channel = self.channel(int(it.payload["channel_id"]))
            msg = self._new_message(channel, data, self.bot_user, it)
            it.messages.append(msg)
            resource["message"] = msg.payload
            message_id = msg.id
            it.done.set()
        elif kind == UPDATE_MESSAGE:
            target = self.message(int(it.payload["message"]["id"]))
            if target is not None:
                self._edit(target, data)
                resource["message"] = target.payload
            it.done.set()
        elif kind in (MODAL, AUTOCOMPLETE, DEFERRED_UPDATE):
            it.done.set()
        # DEFERRED_MESSAGE ("thinking"): done when the follow-up arrives.
        return 200, {"interaction": {"id": str(it.id), "type": it.type, "response_message_id":
                                     str(message_id) if message_id else None,
                                     "response_message_loading": kind == DEFERRED_MESSAGE,
                                     "response_message_ephemeral": bool(int(data.get("flags") or 0) & EPHEMERAL)},
                     "resource": resource}

    def _webhook_route(self, method: str, p: list[str], query: Any, body: Any) -> tuple[int, Any] | None:
        it = self.interactions.get(p[2])
        if it is None:
            return self._error(404, 10015, "Unknown Webhook")
        channel = self.channel(int(it.payload["channel_id"]))
        if method == "POST" and p[3] == "":
            msg = self._new_message(channel, body or {}, self.bot_user, it)
            it.messages.append(msg)
            it.done.set()
            return 200, msg.payload
        if p[3] == "messages" and p[4] == "@original":
            original = it.messages[0] if it.messages else None
            if method == "PATCH":
                if original is None:  # editing the "thinking" placeholder
                    original = self._new_message(channel, body or {}, self.bot_user, it)
                    it.messages.append(original)
                else:
                    self._edit(original, body or {})
                it.done.set()
                return 200, original.payload
            if method == "GET" and original is not None:
                return 200, original.payload
        return None

    # ---- people acting -----------------------------------------------------

    def _interaction_payload(self, kind: int, user: Member, channel: Channel, data: dict,
                             message: Message | None = None) -> Interaction:
        iid, token = self.new_id(), f"token-{self.new_id()}"
        payload = {
            "id": str(iid), "application_id": str(self.app_id), "type": kind, "data": data,
            "guild_id": str(self.guild_id), "channel_id": str(channel.id), "channel": channel.payload(self.guild_id),
            "member": user.member_payload(permissions=True), "token": token, "version": 1,
            "app_permissions": ALL_PERMISSIONS, "locale": "en-GB", "guild_locale": "en-US", "entitlements": [],
            "authorizing_integration_owners": {"0": str(self.guild_id)}, "context": 0,
            "attachment_size_limit": 10 * 1024 * 1024,
        }
        if message is not None:
            payload["message"] = message.payload
        it = Interaction(iid, token, kind, user, payload)
        self.interactions[token] = it
        return it

    async def _run(self, it: Interaction, timeout: float) -> Interaction:
        await self._dispatch("INTERACTION_CREATE", it.payload)
        try:
            await asyncio.wait_for(it.done.wait(), timeout)
        except asyncio.TimeoutError:
            raise AssertionError(f"the bot didn't answer interaction {it.payload['data']}") from None
        return it

    def _command(self, name: str) -> dict:
        for c in self.commands:
            if c["name"] == name:
                return c
        raise AssertionError(f"no /{name} command registered (have {[c['name'] for c in self.commands]})")

    @staticmethod
    def _options(spec: list[dict], values: dict, focused: str | None = None) -> list[dict]:
        out = []
        for opt in spec:
            if opt["name"] in values:
                o = {"name": opt["name"], "type": opt["type"], "value": values[opt["name"]]}
                if opt["name"] == focused:
                    o["focused"] = True
                out.append(o)
        unknown = set(values) - {o["name"] for o in spec}
        if unknown:
            raise AssertionError(f"unknown options {sorted(unknown)}")
        return out

    def _command_data(self, path: str, values: dict, focused: str | None = None) -> dict:
        names = path.split()
        cmd = self._command(names[0])
        data = {"id": cmd["id"], "name": cmd["name"], "type": 1, "guild_id": str(self.guild_id)}
        spec, target = cmd.get("options") or [], data
        for sub in names[1:]:
            sub_spec = next((o for o in spec if o["name"] == sub), None)
            if sub_spec is None:
                raise AssertionError(f"/{path}: no subcommand {sub}")
            node = {"name": sub, "type": sub_spec["type"], "options": []}
            target["options"] = [node]
            spec, target = sub_spec.get("options") or [], node
        target["options"] = self._options(spec, values, focused)
        return data

    async def slash(self, user: Member, path: str, typed_in: str | int = "", timeout: float = 10.0,
                    **values: Any) -> Interaction:
        """`/loot add item_id:18000 ...` as `slash(user, "loot add", item_id=18000, ...)`, typed in
        `typed_in` (default: #general if there is one). A Channel as a value is a channel option."""
        ch = self._typing_channel(typed_in)
        resolved: dict[str, dict] = {}
        for name, value in list(values.items()):
            if isinstance(value, FileUpload):  # as Discord: the option is the attachment's id, resolved beside it
                attachment = self._uploaded(value)
                resolved.setdefault("attachments", {})[attachment["id"]] = attachment
                values[name] = attachment["id"]
            elif isinstance(value, Channel):  # a channel option: its id, the channel resolved beside it
                resolved.setdefault("channels", {})[str(value.id)] = {
                    **value.payload(self.guild_id), "permissions": str((1 << 41) - 1)}
                values[name] = str(value.id)
        data = self._command_data(path, values)
        if resolved:
            data["resolved"] = resolved
        it = self._interaction_payload(2, user, ch, data)
        return await self._run(it, timeout)

    async def _cdn(self, request: web.Request) -> web.Response:
        data = self.cdn.get(request.match_info["aid"])
        return web.Response(body=data) if data is not None else web.Response(status=404)

    def _typing_channel(self, channel: str | int) -> Channel:
        if channel:
            return self.channel(channel)
        return next((c for c in self.channels.values() if c.name == "general"), next(iter(self.channels.values())))

    async def autocomplete(self, user: Member, path: str, focused: str, **values: Any) -> list[dict]:
        ch = self._typing_channel("")
        it = self._interaction_payload(4, user, ch, self._command_data(path, values, focused))
        await self._run(it, 10.0)
        return it.choices

    async def click(self, user: Member, message: Message, label: str, timeout: float = 10.0) -> Interaction:
        """Press the button with this label (or custom_id) on a message."""
        button = next((b for b in message.buttons if label in (b.get("label"), b.get("custom_id"))), None)
        if button is None:
            raise AssertionError(f"no button {label!r} on the message (has {message.button_labels})")
        if button.get("disabled"):
            raise AssertionError(f"button {label!r} is disabled")
        channel = self.channel(int(message.payload["channel_id"]))
        it = self._interaction_payload(3, user, channel, {"custom_id": button["custom_id"], "component_type": 2},
                                       message)
        return await self._run(it, timeout)

    async def choose(self, user: Member, message: Message, label: str, timeout: float = 10.0) -> Interaction:
        """Pick the option with this label from the message's drop-down."""
        for menu in message.menus:
            option = next((o for o in menu.get("options") or [] if o.get("label") == label), None)
            if option is not None:
                channel = self.channel(int(message.payload["channel_id"]))
                it = self._interaction_payload(3, user, channel, {"custom_id": menu["custom_id"], "component_type": 3,
                                                                  "values": [option["value"]]}, message)
                return await self._run(it, timeout)
        raise AssertionError(f"no option {label!r} on the message (has {message.menu_options})")

    async def submit(self, user: Member, opened: Interaction, *values: str, timeout: float = 10.0) -> Interaction:
        """Fill in and submit the modal the bot opened in answer to `opened`: one value per text box, in order."""
        modal = opened.modal
        if modal is None:
            raise AssertionError("the bot didn't open a form")
        boxes = iter(values)
        components = []
        for top in modal.get("components") or []:
            if top.get("type") == 1:
                components.append({"type": 1, "components": [
                    {"type": 4, "custom_id": c["custom_id"], "value": next(boxes, "")}
                    for c in top.get("components") or [] if c.get("type") == 4]})
            elif top.get("type") == 18 and (top.get("component") or {}).get("type") == 4:
                components.append({"type": 18, "component": {"type": 4, "custom_id": top["component"]["custom_id"],
                                                             "value": next(boxes, "")}})
        channel = self.channel(int(opened.payload["channel_id"]))
        it = self._interaction_payload(5, user, channel, {"custom_id": modal["custom_id"], "components": components},
                                       None)
        if "message" in opened.payload:
            it.payload["message"] = opened.payload["message"]
        return await self._run(it, timeout)
