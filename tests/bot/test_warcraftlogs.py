"""Warcraft Logs reports on the loot log: the link, the API, and matching a report to its night."""
import asyncio
import base64
import datetime as dt

import pytest

from bot import raidcheck, render, warcraftlogs
from bot.upload import parse_upload
from bot.warcraftlogs import Fight, Report, WclError

from .conftest import RAID, sample_body

CODE = "8Td6NXf7AyhbpMWL"
CLASSIC = "classic.warcraftlogs.com"

# What the API answers for a report (shortened from a real one: Majordomo killed twice in a night).
REPORT = {"title": "Molten Core", "startTime": 1792572620683, "endTime": 1792589038177,
          "fights": [{"id": 12, "name": "Majordomo Executus", "endTime": 585128},
                     {"id": 26, "name": "Majordomo Executus", "endTime": 1792147}]}


def test_parse_link():
    assert warcraftlogs.parse_link(f"https://classic.warcraftlogs.com/reports/{CODE}") == (CLASSIC, CODE)
    assert warcraftlogs.parse_link(f" https://classic.warcraftlogs.com/reports/{CODE}#fight=12&type=damage-done ") \
        == (CLASSIC, CODE)
    assert warcraftlogs.parse_link(f"warcraftlogs.com/reports/{CODE}") == ("www.warcraftlogs.com", CODE)
    assert warcraftlogs.parse_link(f"https://FRESH.warcraftlogs.com/reports/{CODE}") == ("fresh.warcraftlogs.com", CODE)
    for bad in ("https://classic.warcraftlogs.com/character/eu/x/y", f"https://evil.example/reports/{CODE}",
                f"https://classic.warcraftlogs.com.evil.example/reports/{CODE}", "https://classic.warcraftlogs.com/reports/short",
                f"https://classic.warcraftlogs.com/reports/{CODE}X"):
        assert warcraftlogs.parse_link(bad) is None, bad


def test_parse_report_turns_times_into_seconds():
    r = warcraftlogs.parse_report(CLASSIC, CODE, REPORT)
    assert (r.start_at, r.end_at, r.title) == (1792572620, 1792589038, "Molten Core")
    assert r.fights == (Fight(12, "Majordomo Executus", 1792573205), Fight(26, "Majordomo Executus", 1792574412))
    assert r.url == f"https://classic.warcraftlogs.com/reports/{CODE}"
    assert warcraftlogs.fight_url(CLASSIC, CODE, 12) == f"https://classic.warcraftlogs.com/reports/{CODE}#fight=12"


class FakeResponse:
    def __init__(self, status, data=None):
        self.status, self.data = status, data

    async def __aenter__(self):
        return self

    async def __aexit__(self, *exc):
        return False

    async def json(self, content_type=None):
        return self.data


class FakeSession:
    """Warcraft Logs' token and API endpoints."""

    def __init__(self, token_status=200, reports=None, expire_first=False):
        self.token_status, self.reports, self.expire_first = token_status, reports or {}, expire_first
        self.sign_ins = 0
        self.asked: list[str] = []

    def post(self, url, *, data=None, json=None, headers=None, timeout=None):
        if url == warcraftlogs.TOKEN_URL:
            assert data == {"grant_type": "client_credentials"}
            assert headers["Authorization"] == "Basic " + base64.b64encode(b"id:secret").decode()
            self.sign_ins += 1
            return FakeResponse(self.token_status, {"access_token": f"t{self.sign_ins}"})
        self.asked.append(url)
        if self.expire_first and headers["Authorization"] == "Bearer t1":
            return FakeResponse(401)
        report = self.reports.get(json["variables"]["code"])
        if report is None:
            return FakeResponse(200, {"errors": [{"message": "This report does not exist."}],
                                      "data": {"reportData": {"report": None}}})
        return FakeResponse(200, {"data": {"reportData": {"report": report}}})


async def test_api_signs_in_once_and_asks_the_reports_own_site():
    api, session = warcraftlogs.Api("id", "secret"), FakeSession(reports={CODE: REPORT})
    assert (await api.report(session, CLASSIC, CODE)).code == CODE
    await api.report(session, CLASSIC, CODE)
    assert session.sign_ins == 1 and session.asked == ["https://classic.warcraftlogs.com/api/v2/client"] * 2


async def test_api_signs_in_again_when_the_token_stops_working():
    api, session = warcraftlogs.Api("id", "secret"), FakeSession(reports={CODE: REPORT}, expire_first=True)
    assert (await api.report(session, CLASSIC, CODE)).code == CODE
    assert session.sign_ins == 2


async def test_api_errors_are_worded_for_the_officer():
    with pytest.raises(WclError, match="private"):
        await warcraftlogs.Api("id", "secret").report(FakeSession(), CLASSIC, CODE)
    with pytest.raises(WclError, match="WCL_CLIENT_ID"):
        await warcraftlogs.Api("id", "secret").report(FakeSession(token_status=401), CLASSIC, CODE)


def report(code=CODE, start=RAID - 600, end=RAID + 3 * 3600, fights=()):
    return Report(host=CLASSIC, code=code, title="MC", start_at=start, end_at=end, fights=tuple(fights))


def test_report_links_the_nights_post_and_each_boss_to_its_kill(store):
    # sample_body: Sash at RAID+700 and Felheart Gloves at RAID+1000, both from Lucifron.
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    store.clear_log_dirty("Molten Core", "2026-10-26", store.dirty_log_groups()[0][2])
    kills = [Fight(2, "Lucifron", RAID + 200), Fight(5, "Lucifron", RAID + 650), Fight(9, "Lucifron", RAID + 5000)]
    assert store.save_report(report(fights=kills), "Seren") == [("Molten Core", "2026-10-26")]
    assert [g[:2] for g in store.dirty_log_groups()] == [("Molten Core", "2026-10-26")]  # the post gets edited
    group = store.log_group("Molten Core", "2026-10-26")
    assert group.report_url == f"https://classic.warcraftlogs.com/reports/{CODE}"
    assert group.fight_urls == {"Lucifron": f"https://classic.warcraftlogs.com/reports/{CODE}#fight=5"}
    [card] = render.log_cards(group)
    assert card.subtitle == f"2 items · [Warcraft Logs](https://classic.warcraftlogs.com/reports/{CODE})"
    assert card.body.splitlines()[0] == f"__[Lucifron](https://classic.warcraftlogs.com/reports/{CODE}#fight=5)__"


def test_the_report_that_holds_the_loot_wins(store):
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    # Onyxia later the same night, logged separately: it holds none of MC's loot.
    assert store.save_report(report(code="OnyxiaOnyxia1234", start=RAID + 4 * 3600, end=RAID + 5 * 3600)) == []
    assert store.save_report(report()) == [("Molten Core", "2026-10-26")]
    assert CODE in store.log_group("Molten Core", "2026-10-26").report_url
    # An officer linking another report that holds the loot just as well: the newer one is taken.
    store.now = lambda: 2_000_000_000
    assert store.save_report(report(code="CorrectedReport1")) == [("Molten Core", "2026-10-26")]
    assert "CorrectedReport1" in store.log_group("Molten Core", "2026-10-26").report_url


def test_a_report_linked_before_the_upload_is_used_once_the_loot_comes(store):
    assert store.save_report(report(fights=[Fight(5, "Lucifron", RAID + 650)])) == []
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    assert store.log_group("Molten Core", "2026-10-26").fight_urls["Lucifron"].endswith("#fight=5")


def test_another_nights_report_is_not_used(store):
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    assert store.save_report(report(start=RAID + 7 * 86400, end=RAID + 7 * 86400 + 3600)) == []
    assert store.log_group("Molten Core", "2026-10-26").report_url is None


# ---- the raid check's pulls -------------------------------------------------

FOREVER = "forever.warcraftlogs.com"
HEAD = {"title": "Raid", "startTime": 1792572620683, "endTime": 1792572880683, "zone": {"name": "Hyjal Summit"},
        "fights": [{"id": 3, "name": "Old Gloomlurker", "kill": False, "bossPercentage": 42.5, "startTime": 1000,
                    "endTime": 101000, "friendlyPlayers": [1, 2], "enemyNPCs": [{"id": 8}, {"id": 9}]},
                   {"id": 4, "name": "Old Gloomlurker", "kill": None, "inProgress": True, "startTime": 200000,
                    "endTime": 260000, "friendlyPlayers": [1, 2], "enemyNPCs": [{"id": 9}]}],
        "all": [{"id": 2, "startTime": 0, "endTime": 900}, {"id": 3, "startTime": 1000, "endTime": 101000}],
        "masterData": {"actors": [{"id": 1, "name": "Apex Lykan", "type": "Player", "subType": "Warrior"},
                                  {"id": 2, "name": "Azoic Walker", "type": "Player", "subType": "Priest"},
                                  {"id": 8, "name": "Gloomling", "type": "NPC", "subType": "NPC"},
                                  {"id": 9, "name": "Old Gloomlurker", "type": "NPC", "subType": "Boss"}],
                       "abilities": [{"gameID": 11581, "name": "Thunder Clap"}, {"gameID": 17531, "name": "Restore Mana"},
                                     {"gameID": 10938, "name": "Power Word: Fortitude"}, {"gameID": 5, "name": None},
                                     {"gameID": 1293740, "name": "Flask of Natural Accuracy"}]}}


class EventSession:
    """The API's answers to the raid check's questions, Thunder Clap's in two pages."""

    def __init__(self, refuse=None):
        self.refuse, self.asked = refuse, []

    def post(self, url, *, data=None, json=None, headers=None, timeout=None):
        if "oauth" in url:
            return FakeResponse(200, {"access_token": "t"})
        if self.refuse:
            return FakeResponse(*self.refuse)
        v = json["variables"]
        if "events(" not in json["query"]:
            return FakeResponse(200, {"data": {"reportData": {"report": HEAD}}})
        kind = json["query"].split("dataType: ")[1].split(",")[0]
        self.asked.append((kind, v["from"], v["filter"]))
        e, more = {"fight": 3}, None
        if kind == "Debuffs" and v["from"] == 1000:
            data, more = [{**e, "timestamp": 1000, "type": "applydebuff", "sourceID": 1, "targetID": 9, "abilityGameID": 11581}], 2000
        elif kind == "Debuffs":
            data = [{**e, "timestamp": 31000, "type": "removedebuff", "sourceID": 1, "targetID": 9, "abilityGameID": 11581}]
        else:
            if kind == "Buffs" and v["filter"] == "ability.id in (1293740)":  # flasks, in the trash between bosses too
                assert v["fights"] == [2, 3]
                return FakeResponse(200, {"data": {"reportData": {"report": {"events": {"data": [
                    {"fight": 2, "timestamp": 1500, "type": "removebuff", "sourceID": 2, "targetID": 2, "abilityGameID": 1293740}],
                    "nextPageTimestamp": None}}}}})
            data = {"Buffs": [{**e, "timestamp": 50010, "type": "removebuff", "sourceID": 2, "targetID": 1, "abilityGameID": 10938}],
                    "Casts": [{**e, "timestamp": 40000, "type": "cast", "sourceID": 2, "abilityGameID": 17531}],
                    "Deaths": [{**e, "timestamp": 50000, "type": "death", "targetID": 1}],
                    "CombatantInfo": [{**e, "timestamp": 1000, "type": "combatantinfo", "sourceID": 1,
                                       "auras": [{"name": "Flask of the Titans"}]},
                                      {**e, "timestamp": 1000, "type": "combatantinfo", "sourceID": 2, "auras": []}]}[kind]
        return FakeResponse(200, {"data": {"reportData": {"report": {"events": {"data": data, "nextPageTimestamp": more}}}}})


async def test_the_raid_checks_pulls():
    session = EventSession()
    raid = await warcraftlogs.Api("id", "secret").raid(session, FOREVER, CODE, dt.timezone.utc)
    assert (raid.title, raid.url) == ("Hyjal Summit", f"https://{FOREVER}/reports/{CODE}")
    assert raid.classes == {"Apex Lykan": "Warrior", "Azoic Walker": "Priest"}
    assert [a for a in session.asked if a[0] == "Debuffs"] == [("Debuffs", 1000, "ability.id in (11581)"),
                                                               ("Debuffs", 2000, "ability.id in (11581)")]
    assert raid.ended_at == 1792572880 and len(raid.pulls) == 1  # the pull still going on isn't counted
    c = raidcheck.check(raid)
    assert c.bosses[0].uptime("Thunder Clap") == 30 and c.bosses[0].result == "1 wipe, best 42%"
    assert c.buffs == {"Fortitude": (1, 1)}
    assert [(r.name, r.flask, r.potions, r.deaths) for r in c.raiders] == [("Azoic Walker", 1, 1, 0), ("Apex Lykan", 1, 0, 1)]


async def test_spells_named_with_their_rank_are_the_same_spells(monkeypatch):
    plain = await warcraftlogs.Api("id", "secret").raid(EventSession(), FOREVER, CODE, dt.timezone.utc)
    master = HEAD["masterData"]
    ranked = [{**a, "name": a["name"] and a["name"] + " (Rank 6)"} for a in master["abilities"]]
    monkeypatch.setitem(HEAD, "masterData", {**master, "abilities": ranked})
    assert await warcraftlogs.Api("id", "secret").raid(EventSession(), FOREVER, CODE, dt.timezone.utc) == plain
    monkeypatch.setitem(HEAD, "masterData", {**master, "abilities": [dict(a) for a in ranked]})
    head = await warcraftlogs.Api("id", "secret").pulls(EventSession(), FOREVER, CODE)
    assert [a["name"] for a in head["masterData"]["abilities"]] == [a["name"] or "" for a in master["abilities"]]


async def test_pulls_already_kept_arent_asked_for_again():
    e = {"fight": 3}
    kept = {"debuffs": [{**e, "timestamp": 1000, "type": "applydebuff", "sourceID": 1, "targetID": 9, "abilityGameID": 11581},
                        {**e, "timestamp": 2000, "type": "applydebuff", "sourceID": 1, "targetID": 9, "abilityGameID": 999},
                        {**e, "timestamp": 31000, "type": "removedebuff", "sourceID": 1, "targetID": 9, "abilityGameID": 11581}],
            "buffs": [{**e, "timestamp": 50010, "type": "removebuff", "sourceID": 2, "targetID": 1, "abilityGameID": 10938}],
            "casts": [{**e, "timestamp": 40000, "type": "cast", "sourceID": 2, "abilityGameID": 17531}],
            "deaths": [{**e, "timestamp": 50000, "type": "death", "targetID": 1}],
            "pulls": [{**e, "timestamp": 1000, "type": "combatantinfo", "sourceID": 1, "auras": [{"name": "Flask of the Titans"}]},
                      {**e, "timestamp": 1000, "type": "combatantinfo", "sourceID": 2, "auras": []}]}
    session = EventSession()
    raid = await warcraftlogs.Api("id", "secret").raid(session, FOREVER, CODE, dt.timezone.utc, {3: kept}.get)
    assert [a[2] for a in session.asked] == ["ability.id in (1293740)"]  # flasks: the fights between the bosses too
    assert raid == await warcraftlogs.Api("id", "secret").raid(EventSession(), FOREVER, CODE, dt.timezone.utc, {}.get)


async def test_a_pulls_events_are_asked_for_together():
    class Pages:
        def __init__(self):
            self.queries = []

        def post(self, url, *, data=None, json=None, headers=None, timeout=None):
            if "oauth" in url:
                return FakeResponse(200, {"access_token": "t"})
            self.queries.append(json["query"])
            assert json["variables"] == {"code": CODE, "fights": [3], "to": 61001}
            first = len(self.queries) == 1
            report = {kind: {"data": [f"{kind} {len(self.queries)}"], "nextPageTimestamp": 30000 if first and kind == "damage" else None}
                      for kind in warcraftlogs.PULL_EVENTS if f" {kind}: events(" in json["query"]}
            return FakeResponse(200, {"data": {"reportData": {"report": report}}})
    session = Pages()
    events = await warcraftlogs.Api("id", "secret").pull_events(session, FOREVER, CODE, {"id": 3, "startTime": 1000, "endTime": 61000})
    assert len(session.queries) == 2 and session.queries[1].count("events(") == 1 and "startTime: 30000" in session.queries[1]
    assert events["damage"] == ["damage 1", "damage 2"] and events["mydebuffs"] == ["mydebuffs 1"]
    assert set(events) == set(warcraftlogs.PULL_EVENTS)


async def test_how_far_a_report_has_got():
    assert await warcraftlogs.Api("id", "secret").progress(EventSession(), FOREVER, CODE) == (1792572880, 1)


async def test_three_who_ask_at_once_are_one_request(monkeypatch):
    api, asked, gate = warcraftlogs.Api("id", "secret"), [], asyncio.Event()

    async def ask(session, host, query, variables, *more):
        asked.append(variables["code"])
        await gate.wait()
        return {"endTime": 5000, "fights": []}
    monkeypatch.setattr(api, "_ask", ask)
    waiting = [asyncio.create_task(api.progress(None, FOREVER, code)) for code in (CODE, CODE, CODE, "B" * 16)]
    await asyncio.sleep(0.01)
    gate.set()
    assert [await w for w in waiting] == [(5, 0)] * 4 and sorted(asked) == sorted([CODE, "B" * 16])


async def test_many_reports_at_once_share_the_hours_points(monkeypatch):
    """Twenty raids being logged, looked at every minute for an hour; and then only one."""
    api, asked, now = warcraftlogs.Api("id", "secret"), [], [0.0]

    async def ask(session, host, query, variables, *more):
        asked.append(variables["code"])
        return {"endTime": 5000, "fights": []}
    monkeypatch.setattr(api, "_ask", ask)
    monkeypatch.setattr(warcraftlogs.time, "monotonic", lambda: now[0])

    async def minutes(n, codes):
        asked.clear()
        for _ in range(n):
            for code in codes:
                await api.progress(None, FOREVER, code)
            now[0] += 60
        return len(asked)
    codes = [f"{n:016d}" for n in range(20)]
    assert await minutes(60, codes) <= 320 and set(asked) == set(codes)
    await minutes(10, codes[:1])
    assert await minutes(10, codes[:1]) == 10  # one raid is looked at every minute


async def test_what_is_followed_waits_when_the_hours_points_are_mostly_gone(monkeypatch):
    api, now, spent, asked = warcraftlogs.Api("id", "secret"), [0.0], [100], []

    async def post(session, host, query, variables, *more):
        asked.append(query)
        return {"data": {"rateLimitData": {"limitPerHour": 1000, "pointsSpentThisHour": spent[0], "pointsResetIn": 900},
                         "reportData": {"report": {"title": "A raid", "startTime": 0, "endTime": 5000, "fights": []}}}}
    monkeypatch.setattr(api, "_post", post)
    monkeypatch.setattr(warcraftlogs.time, "monotonic", lambda: now[0])
    await api.progress(None, FOREVER, CODE)
    spent[0], now[0] = 700, 60
    await api.progress(None, FOREVER, CODE)
    for code in (CODE, "B" * 16):  # not even an answer it has: whoever gets one goes on to read the report
        with pytest.raises(WclError, match="wait for the next"):
            await api.progress(None, FOREVER, code)
    assert len(asked) == 2 and (await api.report(None, FOREVER, CODE)).title == "A raid"  # an officer's still goes
    spent[0], now[0] = 20, 1000
    assert await api.progress(None, FOREVER, CODE) == (5, 0)


async def test_a_fresh_answer_when_asked_for(monkeypatch):
    api, now, ended = warcraftlogs.Api("id", "secret"), [0.0], [5000]

    async def ask(*args):
        return {"endTime": ended[0], "fights": []}
    monkeypatch.setattr(api, "_ask", ask)
    monkeypatch.setattr(warcraftlogs.time, "monotonic", lambda: now[0])
    for n in range(20):
        await api.progress(None, FOREVER, f"{n:016d}")
    ended[0], now[0] = 9000, 100
    assert (await api.progress(None, FOREVER, "0" * 16))[0] == 5  # one of twenty: good for minutes
    assert (await api.progress(None, FOREVER, "0" * 16, fresh=True))[0] == 9


async def test_why_a_site_refuses_the_key():
    async def ask(*refuse):
        with pytest.raises(WclError) as e:
            await warcraftlogs.Api("id", "secret").raid(EventSession(refuse), FOREVER, CODE, dt.timezone.utc)
        return str(e.value)
    assert f"https://{FOREVER}/profile" in await ask(401, {"error": "the API key must be opted into the new API rate limits"})
    assert "HTTP 401" in await ask(401, None)
    assert "this hour" in await ask(429, {})


def test_find_links():
    text = f"logs: <https://{FOREVER}/reports/{CODE}#fight=2>, and again https://{FOREVER}/reports/{CODE}. Nice (https://example.com)"
    assert warcraftlogs.find_links(text) == [(FOREVER, CODE)]
    assert warcraftlogs.find_links("") == []
