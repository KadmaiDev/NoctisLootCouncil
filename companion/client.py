"""Talking to the bot's API with the standard library only (sync-format.md, sections 2 and 3)."""
from __future__ import annotations

import json
import urllib.error
import urllib.parse
import urllib.request

from . import __version__

USER_AGENT = f"NoctisLootCompanion/{__version__}"


class BotError(Exception):
    """The bot couldn't be reached, or answered with an error."""


class TokenRefused(BotError):
    """401: the token is wrong or was replaced with /loot token."""


LOCAL = ("localhost", "127.0.0.1", "::1")  # this PC: nothing leaves it, so http will do
NOT_SAFE = "it should start with https:// (ask whoever runs the bot)"


def origin(url: str) -> tuple[str, str, int] | None:
    """Which server an address is: (scheme, host, port). None if it isn't a web address."""
    try:
        parts = urllib.parse.urlsplit(url)
        port = parts.port
    except ValueError:
        return None
    if parts.scheme not in ("http", "https") or not parts.hostname:
        return None
    return parts.scheme, parts.hostname, port or (443 if parts.scheme == "https" else 80)


def safe(url: str) -> bool:
    """Whether the token may be sent there: over https, or to this PC."""
    server = origin(url)
    return server is not None and (server[0] == "https" or server[1] in LOCAL)


def same_server(url: str, other: str) -> bool:
    return origin(url) is not None and origin(url) == origin(other)


class _StayThere(urllib.request.HTTPRedirectHandler):
    """The token goes along with a redirect, so one to another server isn't followed."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not same_server(req.full_url, newurl):
            raise BotError("the bot's address sends the app on to another one (is the address right?)")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


_open = urllib.request.build_opener(_StayThere).open


def _request(method: str, url: str, token: str, body: dict | None = None, timeout: float = 60) -> dict:
    if not safe(url):
        raise BotError(f"the bot's address isn't safe to send your token to: {NOT_SAFE}")
    data = json.dumps(body, ensure_ascii=False).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": f"Bearer {token}",
        "Accept": "application/json",
        "User-Agent": USER_AGENT,
        **({"Content-Type": "application/json; charset=utf-8"} if data is not None else {}),
    })
    try:
        with _open(req, timeout=timeout) as resp:
            payload = resp.read()
    except urllib.error.HTTPError as exc:
        if exc.code == 401:
            raise TokenRefused("the bot didn't accept the token") from exc
        detail = ""
        try:
            detail = json.loads(exc.read()).get("error", "")
        except (ValueError, AttributeError, OSError):
            pass
        raise BotError(f"the bot answered {exc.code}{f': {detail}' if detail else ''}") from exc
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        reason = getattr(exc, "reason", exc)
        raise BotError(f"can't reach the bot ({reason})") from exc
    try:
        result = json.loads(payload)
    except ValueError as exc:
        raise BotError("the bot's answer wasn't JSON (is the address right?)") from exc
    if not isinstance(result, dict):
        raise BotError("the bot's answer wasn't a JSON object")
    return result


def post_upload(base_url: str, token: str, body: dict) -> dict:
    return _request("POST", f"{base_url}/api/upload", token, body)


def get_decisions(base_url: str, token: str) -> dict:
    return _request("GET", f"{base_url}/api/decisions", token, timeout=30)


def get_milestone_settings(base_url: str, token: str) -> dict:
    """{"on": bool, "guild": name or None}: whether the bot takes milestones, and whose."""
    return _request("GET", f"{base_url}/api/milestones", token, timeout=30)


def post_milestones(base_url: str, token: str, body: dict) -> dict:
    return _request("POST", f"{base_url}/api/milestones", token, body)
