"""Signing in to the loot page with Discord (bot/auth.py), against the harness's fake Discord."""
from __future__ import annotations

import asyncio
from urllib.parse import parse_qs, urlsplit

import aiohttp
import pytest
from aiohttp import web

from bot import auth as auth_module
from bot.auth import Auth, Person
from bot.web import Site, add_routes
from harness.fake_discord import FakeDiscord

BASE = "http://loot.test"


class Page:
    """The page's web app with sign-in, a browser's cookie jar, and the fake Discord behind it."""

    def __init__(self, client, fake, auth, clock, raider_role):
        self.client, self.fake, self.auth, self.clock, self.raider_role = client, fake, auth, clock, raider_role

    async def sign_in(self, member, state: str | None = None, **query) -> str:
        """Press "Sign in with Discord" and approve as `member`; returns where the browser ends up."""
        r = await self.client.get("/auth/login", allow_redirects=False)
        sent = parse_qs(urlsplit(r.headers["Location"]).query)
        params = {"code": self.fake.oauth_code(member), "state": state or sent["state"][0], **query}
        r = await self.client.get("/auth/callback", params=params, allow_redirects=False)
        assert r.status == 302
        return r.headers["Location"]

    async def listing(self):
        return await self.client.get("/loot/api/items")


@pytest.fixture
async def page(aiohttp_client, store, clock):
    fake = FakeDiscord()
    raider_role = fake.add_role("Raider")
    await fake.start()
    http = aiohttp.ClientSession()
    unreachable = {"on": False}

    async def member(user_id: int) -> Person | None:
        if unreachable["on"]:
            raise RuntimeError("Discord is down")
        m = fake.members.get(user_id)
        return Person(m.id, m.name, frozenset(m.roles)) if m else None

    auth = Auth(store, base_url=BASE, client_secret=fake.client_secret, client_id=lambda: fake.app_id,
                api=lambda: fake.url + "/api/v10", session=lambda: http, member=member,
                viewer_roles=frozenset({raider_role}), officer_role=fake.officer_role, clock=clock)
    app = web.Application()
    auth.add_routes(app)
    add_routes(app, Site(store, auth.viewer_of))
    client = await aiohttp_client(app, cookie_jar=aiohttp.CookieJar(unsafe=True))  # it keeps cookies for 127.0.0.1
    p = Page(client, fake, auth, clock, raider_role)
    p.unreachable = unreachable
    yield p
    await http.close()
    await fake.stop()


async def test_sign_in_asks_discord_only_who_you_are(page):
    r = await page.client.get("/auth/login", allow_redirects=False)
    assert r.status == 302 and r.headers["Cache-Control"] == "no-store"
    where = urlsplit(r.headers["Location"])
    assert f"{where.scheme}://{where.netloc}{where.path}" == "https://discord.com/oauth2/authorize"
    q = parse_qs(where.query)
    assert q["scope"] == ["identify"] and q["response_type"] == ["code"]
    assert q["client_id"] == [str(page.fake.app_id)] and q["redirect_uri"] == [BASE + "/auth/callback"]
    cookie = r.cookies["noctis-state"]
    assert cookie.value == q["state"][0] and len(cookie.value) >= 24
    assert cookie["httponly"] and cookie["samesite"] == "Lax" and cookie["path"] == "/"


async def test_a_raider_signs_in_and_sees_the_list(page, store):
    assert (await page.listing()).status == 401
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    assert await page.sign_in(ilsa) == "/loot/"
    r = await page.listing()
    assert r.status == 200 and (await r.json())["viewer"] == {"name": "Ilsa", "officer": False}
    # Discord's token was used once and handed back; only the session's hash is kept.
    assert page.fake.oauth_tokens == {} and len(page.fake.oauth_revoked) == 1
    row = store.conn.execute("SELECT * FROM web_sessions").fetchone()
    assert row["user_id"] == ilsa.id and row["expires_at"] - row["created_at"] == 30 * 86400
    cookie = next(c for c in page.client.session.cookie_jar if c.key == "noctis")
    assert row["token_hash"] != cookie.value and cookie.value not in str(dict(row))
    assert not any(c.key == "noctis-state" for c in page.client.session.cookie_jar)


async def test_an_officer_is_an_officer_on_the_page(page):
    seren = page.fake.add_member("Seren", roles=[page.fake.officer_role])
    await page.sign_in(seren)
    assert (await (await page.listing()).json())["viewer"] == {"name": "Seren", "officer": True}


async def test_only_members_with_one_of_the_roles_get_in(page, store):
    guest = page.fake.add_member("Guest")
    assert await page.sign_in(guest) == "/loot/?signin=denied"
    stranger = page.fake.add_member("Stranger", roles=[page.raider_role])
    del page.fake.members[stranger.id]  # has a Discord account, isn't in the server
    assert await page.sign_in(stranger) == "/loot/?signin=denied"
    assert (await page.listing()).status == 401
    assert store.conn.execute("SELECT COUNT(*) FROM web_sessions").fetchone()[0] == 0
    assert len(page.fake.oauth_revoked) == 2  # their tokens were handed back all the same


async def test_a_sign_in_started_elsewhere_or_refused_goes_nowhere(page):
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    assert await page.sign_in(ilsa, state="someone-elses") == "/loot/?signin=failed"
    assert ("POST", "/oauth2/token") not in page.fake.requests  # Discord wasn't even asked
    # No sign-in in progress in this browser at all.
    page.client.session.cookie_jar.clear()
    r = await page.client.get("/auth/callback", params={"code": page.fake.oauth_code(ilsa), "state": "x"},
                              allow_redirects=False)
    assert r.headers["Location"] == "/loot/?signin=failed"
    # The person pressed Cancel at Discord.
    assert await page.sign_in(ilsa, error="access_denied") == "/loot/?signin=cancelled"
    # A code Discord doesn't know (used already, or made up).
    r = await page.client.get("/auth/login", allow_redirects=False)
    state = parse_qs(urlsplit(r.headers["Location"]).query)["state"][0]
    r = await page.client.get("/auth/callback", params={"code": "made-up", "state": state}, allow_redirects=False)
    assert r.headers["Location"] == "/loot/?signin=failed"
    assert (await page.listing()).status == 401


async def test_a_role_taken_away_closes_the_page_within_a_minute(page):
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    await page.sign_in(ilsa)
    ilsa.roles.clear()
    assert (await page.listing()).status == 200  # asked a moment ago
    page.clock.t += auth_module.ROLES_FOR_SECONDS + 1
    assert (await page.listing()).status == 401
    ilsa.roles.append(page.fake.officer_role)  # and one given opens it
    page.clock.t += auth_module.ROLES_FOR_SECONDS + 1
    assert (await (await page.listing()).json())["viewer"]["officer"] is True


async def test_when_discord_cant_be_asked_the_last_answer_stands(page):
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    await page.sign_in(ilsa)
    page.unreachable["on"] = True
    page.clock.t += auth_module.ROLES_FOR_SECONDS + 1
    assert (await page.listing()).status == 200
    # Someone the bot has no answer about isn't let in, and isn't told they're no member either.
    doran = page.fake.add_member("Doran", roles=[page.raider_role])
    assert await page.sign_in(doran) == "/loot/?signin=later"
    # The bot has just started and knows nobody yet: the session stays, the page says to try again.
    page.auth._people.clear()
    r = await page.listing()
    assert r.status == 503 and "Discord isn't answering" in (await r.json())["error"]
    page.unreachable["on"] = False
    assert (await page.listing()).status == 200


async def test_signing_out_and_sessions_running_out(page, store):
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    await page.sign_in(ilsa)
    r = await page.client.post("/auth/logout", headers={"Origin": "https://elsewhere.example"})
    assert r.status == 403 and (await page.listing()).status == 200
    r = await page.client.post("/auth/logout")
    assert r.status == 200 and (await page.listing()).status == 401
    assert store.conn.execute("SELECT COUNT(*) FROM web_sessions").fetchone()[0] == 0
    await page.sign_in(ilsa)
    page.clock.t += 30 * 86400 + 1
    assert (await page.listing()).status == 401


async def test_a_person_keeps_ten_sessions(store, clock):
    tokens = []
    for _ in range(12):
        tokens.append(store.open_session(7, 3600))
        clock.t += 1
    assert [store.session_user(t) for t in tokens] == [None, None] + [7] * 10
    assert store.session_user("") is None and store.session_user("nope") is None
    other = store.open_session(8, 3600)
    clock.t += 3601
    assert store.session_user(other) is None
    store.open_session(9, 60)  # opening one clears those that ran out
    assert store.conn.execute("SELECT COUNT(*) FROM web_sessions").fetchone()[0] == 1


async def test_sign_ins_are_limited(page):
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    for _ in range(auth_module.EXCHANGES_A_MINUTE):
        assert await page.sign_in(ilsa) == "/loot/"
    assert await page.sign_in(ilsa) == "/loot/?signin=later"
    page.clock.t += 61
    assert await page.sign_in(ilsa) == "/loot/"


async def test_over_https_the_cookies_are_locked_to_the_host(store):
    a = Auth(store, base_url="https://loot.example.org/", client_secret="s", client_id=lambda: 5,
             api=lambda: "", session=lambda: None, member=None, viewer_roles=frozenset(), officer_role=1)
    r = await a.login(None)
    assert "redirect_uri=https%3A%2F%2Floot.example.org%2Fauth%2Fcallback" in r.headers["Location"]
    cookie = r.cookies["__Host-noctis-state"]
    assert cookie["secure"] and cookie["httponly"] and cookie["path"] == "/" and not cookie["domain"]
    assert a.cookie == "__Host-noctis"
    # Until the bot has logged in to Discord it doesn't know its own application.
    a.client_id = lambda: None
    assert (await a.login(None)).headers["Location"] == "/loot/?signin=later"


async def test_an_old_answer_is_no_officers_pass(page, store):
    """Discord down: what an officer was a while ago lets nobody change or see officers' things."""
    seren = page.fake.add_member("Seren", roles=[page.fake.officer_role])
    ilsa = page.fake.add_member("Ilsa", roles=[page.raider_role])
    store.add_item(18000, "Sash of the Unseen")

    async def vote():
        return (await page.client.post("/loot/api/items/18000/vote", json={"choice": "council"})).status

    await page.sign_in(seren)
    assert await vote() == 200
    seren.roles.clear()
    page.unreachable["on"] = True
    assert await vote() == 200  # asked a moment ago
    page.clock.t += auth_module.ROLES_FOR_SECONDS + 1
    assert await vote() == 503 and (await page.listing()).status == 503
    # Signing in again doesn't fall back on it either, nor does a raider's.
    assert await page.sign_in(seren) == "/loot/?signin=later"
    page.unreachable["on"] = False
    assert await vote() == 401
    # A raider may go on reading for a while, but not changing anything.
    page.client.session.cookie_jar.clear()
    await page.sign_in(ilsa)
    page.unreachable["on"] = True
    page.clock.t += auth_module.ROLES_FOR_SECONDS + 1
    assert (await page.listing()).status == 200
    assert (await page.client.post("/loot/api/items/18000/suggest", json={})).status == 503
    page.clock.t += auth_module.STANDS_FOR_SECONDS
    assert (await page.listing()).status == 503
    page.unreachable["on"] = False
    assert (await page.client.post("/loot/api/items/18000/suggest", json={})).status == 200


@pytest.mark.parametrize("now", ["a raider", "nobody"])
async def test_a_demotion_seen_while_another_lookup_fails_counts_for_both(page, store, now):
    """Two requests ask at once; one hears the officer isn't one any more, then the other's lookup fails."""
    seren = page.fake.add_member("Seren", roles=[page.fake.officer_role])
    store.add_item(18000, "Sash of the Unseen")
    await page.sign_in(seren)
    page.clock.t += auth_module.ROLES_FOR_SECONDS + 1
    asking: list[asyncio.Future] = []

    async def member(user_id: int):
        asking.append(asyncio.get_running_loop().create_future())
        return await asking[-1]

    page.auth.member = member

    async def vote():
        return (await page.client.post("/loot/api/items/18000/vote", json={"choice": "council"})).status

    first, second = asyncio.create_task(vote()), asyncio.create_task(vote())
    while len(asking) < 2:
        await asyncio.sleep(0.01)
    asking[0].set_result(Person(seren.id, "Seren", frozenset({page.raider_role})) if now == "a raider" else None)
    refused = 403 if now == "a raider" else 401
    done, _ = await asyncio.wait({first, second}, return_when=asyncio.FIRST_COMPLETED)
    asking[1].set_exception(RuntimeError("Discord is down"))
    assert {await first, await second} == {refused}
    assert store.conn.execute("SELECT COUNT(*) FROM votes").fetchone()[0] == 0


async def test_an_answer_asked_for_earlier_doesnt_replace_a_later_one(page):
    seren = page.fake.add_member("Seren", roles=[page.fake.officer_role])
    slow = asyncio.get_running_loop().create_future()
    officer, raider = (Person(seren.id, "Seren", frozenset({r})) for r in (page.fake.officer_role, page.raider_role))
    answers = [slow, None]

    async def member(user_id: int):
        first = answers.pop(0)
        return await first if first else raider

    page.auth.member = member
    early = asyncio.create_task(page.auth.person(seren.id))
    await asyncio.sleep(0)
    page.clock.t += 1
    assert await page.auth.person(seren.id) == raider
    slow.set_result(officer)
    assert await early == raider and await page.auth.person(seren.id) == raider
