import pytest

from bot.api import OFFICERS_KEY, create_app

from .conftest import sample_body


@pytest.fixture
async def api(aiohttp_client, store):
    calls: list[int] = []
    client = await aiohttp_client(create_app(store, lambda: calls.append(1)))
    client.notified = calls
    token = store.issue_token("discord:1", "Kadmai")
    client.auth = {"Authorization": f"Bearer {token}"}
    return client


async def test_upload_needs_a_token(api):
    r = await api.post("/api/upload", json=sample_body())
    assert r.status == 401
    r = await api.post("/api/upload", json=sample_body(), headers={"Authorization": "Bearer nope"})
    assert r.status == 401
    r = await api.get("/api/decisions", headers={"Authorization": "Basic abc"})
    assert r.status == 401


async def test_upload_and_dedupe(api):
    r = await api.post("/api/upload", json=sample_body(), headers=api.auth)
    assert r.status == 200
    assert await r.json() == {"ok": True, "new_items": 3, "new_awards": 2}
    assert api.notified == [1]
    r = await api.post("/api/upload", json=sample_body(), headers=api.auth)
    assert await r.json() == {"ok": True, "new_items": 0, "new_awards": 0}


async def test_bad_bodies(api):
    r = await api.post("/api/upload", data=b"{not json", headers={**api.auth, "Content-Type": "application/json"})
    assert r.status == 400
    r = await api.post("/api/upload", json={"items": []}, headers=api.auth)
    assert r.status == 400
    assert (await r.json())["ok"] is False
    assert api.notified == []


async def test_decisions(api, store):
    r = await api.get("/api/decisions", headers=api.auth)
    assert await r.json() == {"at": 0, "items": {}}
    await api.post("/api/upload", json=sample_body(), headers=api.auth)
    for uid in (1, 2, 3):
        store.cast_vote(16805, uid, f"O{uid}", "roll")
    r = await api.get("/api/decisions", headers=api.auth)
    body = await r.json()
    assert body["at"] > 0
    assert body["items"] == {
        "18000": {"handling": "council", "note": "Warlock priority", "name": "Sash of the Unseen"},
        "16805": {"handling": "roll", "name": "Felheart Gloves"},
    }


async def test_health_needs_no_token(api):
    r = await api.get("/api/health")
    assert r.status == 200


async def test_one_mad_number_doesnt_block_an_upload(api):
    body = sample_body()
    body["drops"].append({"id": 18000, "at": 1793070000, "src": "e" + "9" * 40, "inst": 2**80, "n": 1})
    body["awards"].append({"id": 2**80, "who": "X", "at": 1, "how": "ms"})
    r = await api.post("/api/upload", json=body, headers=api.auth)
    assert r.status == 200 and (await r.json())["new_awards"] == 2
    # A number longer than Python reads isn't JSON to the bot, rather than an error of its own.
    r = await api.post("/api/upload", data=b'{"decisions_at": ' + b"9" * 5000 + b"}", headers=api.auth)
    assert r.status == 400
    r = await api.post("/api/milestones", json={"guild": "Noctis", "scanned": 2**80}, headers=api.auth)
    assert r.status == 400


class Discord:
    """Who is an officer, as the bot would find out."""

    def __init__(self):
        self.officers, self.down, self.asked = {1}, False, 0

    async def __call__(self, user_id: int) -> bool:
        self.asked += 1
        if self.down:
            raise RuntimeError("Discord is down")
        return user_id in self.officers


@pytest.fixture
async def checked(aiohttp_client, store):
    discord = Discord()
    client = await aiohttp_client(create_app(store, officer=discord))
    now = [1000.0]
    client.app[OFFICERS_KEY].clock = lambda: now[0]
    client.discord, client.now = discord, now
    client.auth = {"Authorization": f"Bearer {store.issue_token('discord:1', 'Kadmai')}"}

    async def statuses(headers):
        return {(await client.get("/api/decisions", headers=headers)).status,
                (await client.get("/api/milestones", headers=headers)).status,
                (await client.post("/api/milestones", json={"guild": "Noctis"}, headers=headers)).status,
                (await client.post("/api/upload", json={}, headers=headers)).status}
    client.statuses = statuses
    return client


async def test_a_token_stops_working_with_the_role(checked, store):
    assert await checked.statuses(checked.auth) == {200} and checked.discord.asked == 1
    checked.discord.officers.clear()
    assert await checked.statuses(checked.auth) == {200}  # asked a moment ago
    checked.now[0] += 61
    assert await checked.statuses(checked.auth) == {401}
    # It's gone: being an officer again takes a new one.
    checked.discord.officers.add(1)
    assert await checked.statuses(checked.auth) == {401}
    again = {"Authorization": f"Bearer {store.issue_token('discord:1', 'Kadmai')}"}
    assert await checked.statuses(again) == {200}


async def test_a_token_waits_while_discord_cant_be_asked(checked):
    assert await checked.statuses(checked.auth) == {200}
    checked.discord.down = True
    assert await checked.statuses(checked.auth) == {200}
    checked.now[0] += 61
    assert await checked.statuses(checked.auth) == {503}  # try again later: not a reason to ask for a new token
    checked.discord.down = False
    assert await checked.statuses(checked.auth) == {200}


async def test_a_token_made_on_the_bots_own_machine_has_no_account(checked, store):
    checked.discord.down = True
    mine = {"Authorization": f"Bearer {store.issue_token('cli:Test', 'Test')}"}
    assert await checked.statuses(mine) == {200} and checked.discord.asked == 0
