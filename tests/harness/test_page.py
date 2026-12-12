"""The loot page on the running bot: Discord signs people in, and what they do on the page reaches
Discord and the game as a button press would."""
from __future__ import annotations

import asyncio
from urllib.parse import parse_qs, urlsplit

import aiohttp
import pytest

from bot.revealed import Revealed

from .conftest import start_bot, stop_bot
from .test_discord import add_sash


@pytest.fixture
async def paged(guild, tmp_path):
    """The bot with the page on; raiders have the role that may open it."""
    role = guild.fake.add_role("Raider")
    for raider in guild.raiders:
        raider.roles.append(role)
    rb = await start_bot(guild.fake, tmp_path / "bot.db", web_url="http://loot.test",
                         client_secret=guild.fake.client_secret, viewer_role_ids=(role,))
    yield rb
    await stop_bot(rb)


class Browser:
    """One person's browser on the page."""

    def __init__(self, guild, url: str):
        self.guild, self.url = guild, url
        self.http = aiohttp.ClientSession(cookie_jar=aiohttp.CookieJar(unsafe=True))

    async def sign_in(self, member) -> str:
        r = await self.http.get(self.url + "/auth/login", allow_redirects=False)
        state = parse_qs(urlsplit(r.headers["Location"]).query)["state"][0]
        r = await self.http.get(self.url + "/auth/callback", allow_redirects=False,
                                params={"code": self.guild.fake.oauth_code(member), "state": state})
        return r.headers["Location"]

    async def items(self) -> dict:
        r = await self.http.get(self.url + "/loot/api/items")
        assert r.status == 200, r.status
        return await r.json()

    async def post(self, path: str, **body):
        return await self.http.post(self.url + "/loot/api/" + path, json=body)


@pytest.fixture
async def browser(guild, paged):
    opened = []

    def make() -> Browser:
        opened.append(Browser(guild, paged.api_url))
        return opened[-1]
    yield make
    for b in opened:
        await b.http.close()


async def test_the_page_is_off_until_it_is_set_up(guild, running):
    async with aiohttp.ClientSession() as http:
        for path in ("/loot/", "/loot/api/items", "/auth/login"):
            assert (await http.get(running.api_url + path, allow_redirects=False)).status == 404


async def test_people_sign_in_with_discord_and_see_what_their_roles_allow(guild, paged, browser):
    await add_sash(guild)
    ilsa, seren, outsider = browser(), browser(), browser()
    assert (await ilsa.http.get(paged.api_url + "/loot/api/items")).status == 401
    assert await ilsa.sign_in(guild.raiders[0]) == "/loot/"
    assert await seren.sign_in(guild.officers[0]) == "/loot/"
    assert await outsider.sign_in(guild.fake.add_member("Passer-by")) == "/loot/?signin=denied"
    mine = await ilsa.items()
    assert mine["viewer"] == {"name": "Ilsa", "officer": False} and "seen" not in mine
    assert [i["name"] for i in mine["items"]] == ["Sash of the Unseen"] and "council" not in mine["items"][0]
    theirs = await seren.items()
    assert theirs["viewer"] == {"name": "Seren", "officer": True} and theirs["discussion"] is True
    assert (await ilsa.post("items/18000/vote", choice="council")).status == 403
    assert guild.fake.oauth_tokens == {}  # every token Discord gave was handed back


async def test_votes_on_the_page_decide_as_the_buttons_do(guild, paged, browser):
    officer, items = await add_sash(guild)
    for member in guild.officers[:2]:
        b = browser()
        await b.sign_in(member)
        assert (await b.post("items/18000/vote", choice="council")).status == 200
    await guild.wait_until(lambda: "Seren" in officer.text and "Doran" in officer.text,
                           what="the page's votes on the officers' post")
    # The third vote comes from Discord's own button: page and buttons count together.
    await guild.click(guild.officers[2], officer, "Council")
    await guild.wait_until(lambda: "COUNCIL" in items.text.upper() and "DECIDED" in officer.text.upper(),
                           what="the decision on both posts")
    assert paged.bot.store.decisions()["items"]["18000"]["handling"] == "council"
    # A raider's suggestion from the page is counted on the #loot-items button.
    other = await guild.slash(guild.officers[0], "loot add", item="18001", name="Band of the Tide", slot="Finger")
    assert other.ephemeral
    post = await guild.wait_until(lambda: guild.channel("loot-items").find("Band of the Tide"))
    ilsa = browser()
    await ilsa.sign_in(guild.raiders[0])
    r = await ilsa.post("items/18001/suggest")
    assert r.status == 200 and (await r.json())["item"]["suggested"] is True
    await guild.wait_until(lambda: post.button_labels == ["Suggest for council · 1"], what="the suggestion's count")


async def test_where_an_item_drops_set_on_the_page_reaches_the_posts(guild, paged, browser):
    officer, items = await add_sash(guild)
    assert "Molten Core, Lucifron" in officer.text
    seren = browser()
    await seren.sign_in(guild.officers[0])
    assert (await seren.items())["raids"] == ["Barrow Deeps", "Hyjal Summit", "Onyxia's Lair"]
    r = await seren.post("items/18000/place", raid="Molten Core", boss="Gehennas")  # its own raid may stay
    assert r.status == 200 and (await r.json())["item"]["boss"] == "Gehennas"
    await guild.wait_until(lambda: "Molten Core, Gehennas" in officer.text and "Molten Core, Gehennas" in items.text,
                           what="the new boss on both posts")


async def test_an_officer_opens_a_discussion_from_the_page(guild, paged, browser):
    await add_sash(guild)
    channel = guild.channel("loot-officers")
    seren, doran, ilsa = browser(), browser(), browser()
    await seren.sign_in(guild.officers[0])
    await doran.sign_in(guild.officers[1])
    await ilsa.sign_in(guild.raiders[0])
    assert (await seren.items())["items"][0]["thread"] is None
    assert (await ilsa.post("items/18000/discuss")).status == 403
    before = len(channel.posts)
    r = await seren.post("items/18000/discuss")
    assert r.status == 200
    line = channel.posts[-1]
    assert len(channel.posts) == before + 1 and line.thread is not None and line.thread.name == "Sash of the Unseen"
    assert line.content == ("**Sash of the Unseen**: discussion opened by Seren. "
                            "<http://loot.test/loot/#item=18000>")
    link = (await r.json())["item"]["thread"]
    assert link == f"https://discord.com/channels/{guild.guild_id}/{line.thread.id}"
    # A second officer asking gets the same thread, not another line in the channel.
    r = await doran.post("items/18000/discuss")
    assert (await r.json())["item"]["thread"] == link and len(channel.posts) == before + 1
    assert "thread" not in (await ilsa.items())["items"][0]  # the officers' thread isn't shown to raiders
    # Deleted in Discord: its line goes and the page offers to open one again.
    await guild.fake.delete_thread(line.thread)
    await guild.wait_until(lambda: line.deleted, what="the discussion's line to go")
    assert (await seren.items())["items"][0]["thread"] is None
    # The bot keeps it across a restart.
    await seren.post("items/18000/discuss")
    assert paged.bot.discussion_url(18000) is not None


async def test_a_newly_seen_epic_answered_on_the_page_loses_its_post(guild, paged, browser):
    bot = paged.bot
    bot.store.note_revealed([Revealed(278000, "Crown of the Summit", 4, 75, "Head")])
    bot.notify()
    channel = guild.channel("loot-officers")
    post = await guild.wait_until(lambda: channel.find("Crown of the Summit"), what="the newly seen post")
    seren = browser()
    await seren.sign_in(guild.officers[0])
    assert [s["name"] for s in (await seren.items())["seen"]] == ["Crown of the Summit"]
    r = await seren.post("seen/278000", action="skip")
    assert r.status == 200
    await guild.wait_until(lambda: post.deleted, what="the officers' post to go")
    assert (await seren.items())["seen"] == []


async def test_with_notices_on_discord_holds_lines_that_link_to_the_page(guild, tmp_path):
    """DISCORD_NOTICES: the posts per item go, and the channels say where the list is and what waits."""
    role = guild.fake.add_role("Raider")
    settings = {"web_url": "http://loot.test", "client_secret": guild.fake.client_secret, "viewer_role_ids": (role,)}
    officers, items = guild.channel("loot-officers"), guild.channel("loot-items")
    rb = await start_bot(guild.fake, tmp_path / "bot.db", **settings)
    try:
        officer, public = await add_sash(guild)
        rb.bot.store.note_revealed([Revealed(278000, "Crown of the Summit", 4, 75, "Head")])
        rb.bot.notify()
        seen = await guild.wait_until(lambda: officers.find("Crown of the Summit"), what="the newly seen post")
        for _ in range(200):  # the bot notes the post once Discord has answered
            if rb.bot.store.revealed_open():
                break
            await asyncio.sleep(0.01)
    finally:
        await stop_bot(rb)

    rb = await start_bot(guild.fake, tmp_path / "bot.db", notices=True, **settings)
    seren = Browser(guild, rb.api_url)
    try:
        await guild.wait_until(lambda: officer.deleted and public.deleted and seen.deleted, what="the posts to go")
        await guild.wait_until(lambda: len(officers.posts) == 2 and len(items.posts) == 1, what="the notices")
        assert items.posts[0].content.startswith("**The loot list is on the loot page:** <http://loot.test/loot/>")
        assert sorted(p.content for p in officers.posts) == [
            "**1 epic seen by other players** is waiting to go on the list or be dismissed: <http://loot.test/loot/#seen>",
            "**1 item** has no decision yet. Vote on the loot page: <http://loot.test/loot/#vote>"]
        # The page still has the epic for the officers, and answering it there takes its line away.
        await seren.sign_in(guild.officers[0])
        assert [s["name"] for s in (await seren.items())["seen"]] == ["Crown of the Summit"]
        assert (await seren.post("seen/278000", action="skip")).status == 200
        await guild.wait_until(lambda: [p.content[:10] for p in officers.posts] == ["**1 item**"],
                               what="the newly seen line to go")
        assert (await seren.items())["seen"] == []
        # A new item gets no posts: the command's reply and the vote line point at the page.
        r = await guild.slash(guild.officers[0], "loot add", item="18001", name="Band of the Tide", slot="Finger")
        assert "<http://loot.test/loot/#item=18001>" in r.text
        await guild.wait_until(lambda: [p.content[:11] for p in officers.posts] == ["**2 items**"],
                               what="the vote line to count the new item")
        assert len(items.posts) == 1
        # Decided on the page: said in #loot-items without naming what hasn't dropped for us.
        for member in guild.officers:
            b = Browser(guild, rb.api_url)
            try:
                await b.sign_in(member)
                assert (await b.post("items/18000/vote", choice="council")).status == 200
            finally:
                await b.http.close()
        news = await guild.wait_until(lambda: items.find("Decided by the officers"), what="the day's decisions")
        assert "1 item that hasn't dropped for us yet" in news.content and "Sash" not in news.content
        await guild.wait_until(lambda: [p.content[:10] for p in officers.posts] == ["**1 item**"],
                               what="the vote line to count one fewer")
    finally:
        await seren.http.close()
        await stop_bot(rb)
    assert guild.unknown_routes == [], guild.unknown_routes
