"""Where the companion sends the token (companion/client.py)."""
from __future__ import annotations

import asyncio

import pytest
from aiohttp import web

from companion import client


@pytest.mark.parametrize("url, ok", [
    ("https://loot.example.org", True), ("https://loot.example.org:8443", True), ("http://127.0.0.1:8080", True),
    ("http://localhost", True), ("http://[::1]:8080", True), ("http://loot.example.org", False),
    ("http://127.0.0.1@evil.example.org", False), ("ftp://localhost", False), ("https://", False),
    ("https://x:port", False), ("", False)])
def test_the_token_goes_over_https_or_stays_on_this_pc(url, ok):
    assert client.safe(url) is ok


def test_an_unsafe_address_in_the_settings_file_is_never_asked():
    with pytest.raises(client.BotError, match="https://"):
        client.get_decisions("http://loot.example.org", "nlc_t")


async def test_a_redirect_to_another_server_doesnt_get_the_token(aiohttp_server):
    seen = []

    async def note(request):
        seen.append(request.headers.get("Authorization"))
        return web.json_response({"at": 1, "items": {}})
    theirs = web.Application()
    theirs.router.add_get("/api/decisions", note)
    other = await aiohttp_server(theirs)

    async def away(request):
        raise web.HTTPFound(str(other.make_url("/api/decisions")))

    async def along(request):
        raise web.HTTPFound("/moved")
    ours = web.Application()
    ours.router.add_get("/api/decisions", away)
    ours.router.add_get("/api/milestones", along)
    ours.router.add_get("/moved", note)
    base = str((await aiohttp_server(ours)).make_url("")).rstrip("/")
    with pytest.raises(client.BotError, match="another one"):
        await asyncio.to_thread(client.get_decisions, base, "nlc_t")
    assert seen == []
    await asyncio.to_thread(client.get_milestone_settings, base, "nlc_t")  # within the bot's own is fine
    assert seen == ["Bearer nlc_t"]
