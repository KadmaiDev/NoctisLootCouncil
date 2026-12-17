"""The personal raid summaries on Discord: joining once, and what comes after that."""
from __future__ import annotations

import asyncio
import dataclasses
import datetime as dt
import sys
import time
from types import SimpleNamespace
from zoneinfo import ZoneInfo

import discord
import pytest

from bot import specs
from bot.performance import Pull
from bot.summaries import key_of
from bot.warcraftlogs import WclError
from tests.bot.pulls import BULWARK, MASTER, PRIEST, RET, ROGUE, TANK, PullMaker

from .conftest import start_bot, stop_bot

HOST, CODE = "forever.warcraftlogs.com", "AbCd1234EfGh5678"
LINK = f"https://{HOST}/reports/{CODE}"
LONDON = ZoneInfo("Europe/London")  # the bot's time zone in the tests


class FakeWcl:
    """Warcraft Logs with one report that grows."""

    def __init__(self):
        self.makers: list[PullMaker] = []
        self.begun = int(time.time() * 1000) - 3_600_000
        self.ended_at = time.time()  # still being logged
        self.fetched: list[tuple[str, int]] = []
        self.looks, self.heads, self.error, self.casts_made = 0, 0, "", []
        self.now = time.time()
        self.meanwhile = None  # what happens while a pull is being fetched

    def pull(self, seconds_ago: float, seconds: int = 120, **kw) -> PullMaker:
        start = int((self.now - seconds_ago - seconds) * 1000) - self.begun
        self.makers.append(PullMaker(len(self.makers) + 1, start, seconds, **kw).usual())
        return self.makers[-1]

    def finished(self) -> None:
        """The raid was yesterday, in the middle of a raid night whatever the time is now."""
        noon = dt.datetime.now(LONDON).replace(hour=12, minute=0, second=0, microsecond=0) - dt.timedelta(days=1)
        self.now = self.ended_at = noon.timestamp()
        self.begun = int(self.now * 1000) - 3 * 3_600_000

    async def progress(self, session, host, code, fresh=False):
        self.looks += 1
        if self.error:
            raise WclError(self.error)
        return int(self.ended_at), len(self.makers)

    async def raid(self, *args):
        raise WclError("not this one's test")  # the raid check's (test_raidcheck.py)

    async def pulls(self, session, host, code):
        self.heads += 1
        fights = [m.fight for m in self.makers]
        return {"title": "A raid", "startTime": self.begun, "endTime": self.ended_at * 1000, "zone": {"name": "Hyjal Summit"},
                "fights": fights, "all": fights, "masterData": MASTER}

    async def pull_events(self, session, host, code, fight):
        self.fetched.append((code, fight["id"]))
        if self.meanwhile:
            await self.meanwhile()
        return next(m for m in self.makers if m.fight is fight).events

    async def casts(self, session, host, code, fights, spells):
        assert spells == [BULWARK]
        return self.casts_made


@pytest.fixture
def channels(guild):
    return guild.fake.add_channel("raid-analysis"), guild.fake.add_channel("raid-logs")


async def begin(guild, channels, tmp_path, **settings):
    running = await start_bot(guild.fake, tmp_path / "bot.db", ch_raid_logs=channels[0].id, ch_raid_links=channels[1].id,
                              wcl_client_id="id", wcl_client_secret="secret", **settings)
    running.wcl = running.bot.wcl = running.bot.summaries.wcl = FakeWcl()
    running.cog = running.bot.get_cog("MyRaidCog")
    running.cog._task.cancel()  # the tests look themselves
    return running


@pytest.fixture
async def open_to_all(guild, channels, tmp_path):
    running = await begin(guild, channels, tmp_path, raid_summaries="on")
    yield running
    await stop_bot(running)
    assert guild.unknown_routes == [], guild.unknown_routes


async def look(running) -> None:
    for follow in list(running.cog.follows):
        await running.cog.look(follow)


async def linked(guild, running, channel, who) -> None:
    await guild.fake.say(who, channel, f"tonight: {LINK}")
    for _ in range(100):  # the bot notes it without asking Discord anything, so wait_until wouldn't look again
        if running.cog.follows:
            return
        await asyncio.sleep(0.02)
    raise AssertionError("the report isn't followed")


def told(guild, member) -> list[str]:
    return [m.text for m in guild.fake.direct(member).posts]


async def test_joining_once_covers_every_raid(guild, channels, open_to_all):
    rogue, stranger = guild.raiders[0], guild.raiders[1]
    it = await guild.slash(rogue, "myraid join", character="corvin  dusk")
    assert "Done" in it.text and "**Corvin Dusk**" in it.text and it.ephemeral
    assert len(told(guild, rogue)) == 1 and "for every guild raid that's logged" in told(guild, rogue)[0]
    wcl = open_to_all.wcl
    wcl.pull(60, left=50)
    await linked(guild, open_to_all, channels[1], stranger)  # anyone's link, in a channel it only reads
    await look(open_to_all)
    assert told(guild, rogue)[1].startswith("-# HYJAL SUMMIT\n### Ancient of Decay\n-# Try 1 · 2:00\n▰▰▰▰▰▱▱▱▱▱ boss at 50%\n")
    await look(open_to_all)  # nothing new: no request for the pull, no message
    assert wcl.fetched == [(CODE, 1)] and len(told(guild, rogue)) == 2
    wcl.pull(0, kill=True)
    await look(open_to_all)
    assert "### Ancient of Decay\n-# Killed on try 2 · 2:00" in told(guild, rogue)[2] and wcl.fetched == [(CODE, 1), (CODE, 2)]
    wcl.ended_at = time.time() - 3700  # the raid is over
    await look(open_to_all)
    assert "Your raid on " in told(guild, rogue)[3] and "Corvin Dusk · Compared only with your own pulls" in told(guild, rogue)[3]
    assert open_to_all.cog.follows == [] and told(guild, stranger) == []
    assert guild.fake.channel("raid-logs").posts[-1].content.startswith("tonight")  # it never writes there
    await linked(guild, open_to_all, channels[1], stranger)  # the same report again
    await look(open_to_all)
    assert len(told(guild, rogue)) == 4 and len(wcl.fetched) == 2
    assert " DPS**" in told(guild, rogue)[2] and " DPS**" in told(guild, rogue)[3]
    it = await guild.slash(rogue, "myraid bests")
    assert it.ephemeral and "## 🏆 Personal bests\n-# Corvin Dusk" in it.text and "### Ancient of Decay\n**" in it.text
    it = await guild.slash(rogue, "myraid last")
    assert "Killed on try 2" in it.text and it.ephemeral


async def test_a_finished_report_gives_one_message(guild, channels, open_to_all):
    await guild.slash(guild.raiders[0], "myraid join", character="Corvin Dusk")
    open_to_all.wcl.finished()
    for ago in (2000, 1000):
        open_to_all.wcl.pull(ago)
    await linked(guild, open_to_all, channels[0], guild.officers[0])
    await look(open_to_all)
    assert len(told(guild, guild.raiders[0])) == 2 and "Try 2 · 2:00\n▰▰▰▰▰▱▱▱▱▱ boss at 50%" in told(guild, guild.raiders[0])[1]


async def test_only_the_night_for_who_wants_that(guild, channels, open_to_all):
    raider = guild.raiders[0]
    assert "`/myraid join`" in (await guild.slash(raider, "myraid when", often="night")).text
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    assert "one message for the night" in (await guild.slash(raider, "myraid when", often="night")).text
    open_to_all.wcl.pull(60)
    await linked(guild, open_to_all, channels[0], guild.officers[0])
    await look(open_to_all)
    assert len(told(guild, raider)) == 1
    open_to_all.wcl.ended_at = time.time() - 3700
    await look(open_to_all)
    assert len(told(guild, raider)) == 2


async def test_nothing_is_fetched_for_a_raid_nobody_joined_from(guild, channels, open_to_all):
    open_to_all.wcl.pull(60)
    await linked(guild, open_to_all, channels[1], guild.raiders[0])
    await look(open_to_all)
    assert open_to_all.wcl.fetched == []
    await guild.slash(guild.raiders[0], "myraid join", character="Someone Else")
    open_to_all.wcl.pull(0)
    await look(open_to_all)
    assert open_to_all.wcl.fetched == [] and told(guild, guild.fake.owner) == []


async def test_the_owner_hears_once_about_what_it_doesnt_know(guild, channels, open_to_all, monkeypatch):
    monkeypatch.delitem(specs.SPECS, "Retribution Paladin")
    monkeypatch.setitem(specs.UNTAUGHT, "Retribution Paladin", specs.DAMAGE)
    owner = guild.fake.owner
    await guild.slash(guild.raiders[0], "myraid join", character="Corvin Dusk")
    open_to_all.wcl.pull(60, boss="Elder Something", kill=True)
    await linked(guild, open_to_all, channels[1], guild.raiders[0])
    guild.fake.closed_dms.add(owner.id)
    await look(open_to_all)
    assert told(guild, owner) == []
    guild.fake.closed_dms.clear()
    await look(open_to_all)  # tried again
    (text,) = told(guild, owner)
    assert "**Elder Something**: a boss I don't know." in text
    assert "**Retribution Paladin** (played by Tobin Ash): a spec I don't know." in text
    assert f"Teach the raid summaries Elder Something and Retribution Paladin. The log: {LINK}#fight=1" in text
    open_to_all.wcl.pull(0, boss="Elder Something", kill=True)
    await look(open_to_all)
    assert len(told(guild, owner)) == 1
    assert "I haven't been taught this boss yet" in told(guild, guild.raiders[0])[1]


async def test_a_character_has_one_owner(guild, open_to_all):
    first, second = guild.raiders[:2]
    await guild.slash(first, "myraid join", character="Corvin Dusk")
    assert "Someone already gets the summaries" in (await guild.slash(second, "myraid join", character="CORVIN DUSK")).text
    assert "already get" in (await guild.slash(first, "myraid join", character="Corvin Dusk")).text
    await guild.slash(first, "myraid join", character="Ilsa Marrow")
    assert "That's for officers." in (await guild.slash(second, "myraid unlink", character="Corvin Dusk")).text
    assert f"Corvin Dusk: <@{first.id}>" in (await guild.slash(guild.officers[0], "myraid list")).text
    await guild.slash(guild.officers[0], "myraid unlink", character="corvin dusk")
    assert "Done" in (await guild.slash(second, "myraid join", character="Corvin Dusk")).text
    assert open_to_all.bot.store.raider_characters(first.id) == [("ilsa marrow", "Ilsa Marrow", first.id)]


async def test_closed_direct_messages_are_said_at_once(guild, open_to_all):
    raider = guild.raiders[0]
    guild.fake.closed_dms.add(raider.id)
    assert "I can't send you direct messages" in (await guild.slash(raider, "myraid join", character="Corvin Dusk")).text
    assert open_to_all.bot.store.raider(raider.id) is None


async def test_stopping_deletes_what_was_kept(guild, channels, open_to_all):
    raider, store = guild.raiders[0], open_to_all.bot.store
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    open_to_all.wcl.pull(60)
    await linked(guild, open_to_all, channels[1], raider)
    await look(open_to_all)
    assert store.conn.execute("SELECT COUNT(*) FROM raid_numbers").fetchone()[0] == 1
    assert "deleted" in (await guild.slash(raider, "myraid stop")).text
    for table in ("raid_numbers", "raid_casts", "raid_sent", "raiders", "raider_characters"):
        assert store.conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0] == 0, table
    it = await guild.slash(raider, "myraid join", character="Corvin Dusk")  # the saved pull is still here
    assert "`/myraid last`" in it.text
    assert "Try 1" in (await guild.slash(raider, "myraid last")).text


async def test_the_join_button(guild, open_to_all):
    raider = guild.raiders[0]
    assert "That's for officers." in (await guild.slash(raider, "myraid panel")).text
    panel = (await guild.slash(guild.officers[0], "myraid panel")).messages[0]
    assert not panel.ephemeral and all(
        what in panel.text for what in ("nobody else is sent yours", "an experiment", "`/myraid stop`", "`/myraid unlink`"))
    opened = await guild.fake.click(raider, panel, "Send me mine")
    assert "Done" in (await guild.fake.submit(raider, opened, "Corvin Dusk")).text


async def test_the_same_raid_logged_twice_is_read_once(guild, channels, open_to_all):
    raider, wcl = guild.raiders[0], open_to_all.wcl
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    wcl.pull(60)
    await linked(guild, open_to_all, channels[1], raider)
    open_to_all.cog.follow(HOST, "ZbCd1234EfGh5678")
    await look(open_to_all)
    assert wcl.fetched == [(CODE, 1)] and len(told(guild, raider)) == 2


async def test_open_to_the_owner_alone(guild, channels, tmp_path):
    running = await begin(guild, channels, tmp_path, raid_summaries="owner")
    try:
        assert "aren't open yet" in (await guild.slash(guild.officers[0], "myraid join", character="Corvin Dusk")).text
        assert "Done" in (await guild.slash(guild.fake.owner, "myraid join", character="Ilsa Marrow")).text
        assert "only open to the bot's owner" in (await guild.slash(guild.officers[0], "myraid panel")).text
        running.wcl.error = "down"
        running.cog.follow(HOST, CODE)
        await look(running)
        assert running.cog.follows  # tried again next time
        assert running.bot.store.raid_follows()[0]["code"] == CODE  # and after a restart
    finally:
        await stop_bot(running)


async def test_names_are_offered_from_the_guild(guild, open_to_all):
    store = open_to_all.bot.store
    with store.conn:
        store.conn.execute("INSERT INTO ms_characters(key, name, level, seen_at, roster_seen) VALUES('corvin dusk', 'Corvin Dusk', 60, 1, 1)")
    choices = await guild.fake.autocomplete(guild.raiders[0], "myraid join", "character", character="cor")
    assert [c["value"] for c in choices] == ["Corvin Dusk"]
    assert "I haven't seen that name" in (await guild.slash(guild.raiders[0], "myraid join", character="corvn dusk")).text
    assert key_of(" Corvin   DUSK ") == "corvin dusk" and {TANK, ROGUE, PRIEST, RET} == {1, 2, 3, 4}


async def test_a_report_that_always_fails_is_given_up_on(open_to_all):
    cog, tried = open_to_all.cog, []

    async def fails(follow):
        tried.append(follow.code)
        raise KeyError("a bug")

    cog.look = fails
    cog.follow(HOST, "OldOldOldOldOld1")
    cog.follows[0].since -= 13 * 3600
    cog.follow(HOST, CODE)
    cog._task = asyncio.create_task(cog._keep_looking())
    for _ in range(100):
        if len(tried) == 2:
            break
        await asyncio.sleep(0.02)
    await asyncio.sleep(0.05)
    cog._task.cancel()
    assert [f.code for f in cog.follows] == [CODE]  # the newer one gets more tries


def broken(status: int = 503) -> discord.HTTPException:
    kind = discord.Forbidden if status == 403 else discord.HTTPException
    return kind(SimpleNamespace(status=status, reason="made up"), "made up")


async def test_stopping_while_a_pull_is_read(guild, channels, open_to_all):
    raider, other, wcl, store = guild.raiders[0], guild.raiders[1], open_to_all.wcl, open_to_all.bot.store
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    wcl.casts_made = [{"type": "cast", "sourceID": ROGUE, "abilityGameID": BULWARK, "timestamp": 5}]
    wcl.pull(60)

    async def they_stop():
        wcl.meanwhile = None
        await guild.slash(raider, "myraid stop")
        await guild.slash(other, "myraid join", character="Wren Hollow")  # and someone else in it joins
    wcl.meanwhile = they_stop
    await linked(guild, open_to_all, channels[1], raider)
    await look(open_to_all)
    assert [r["key"] for r in store.conn.execute("SELECT key FROM raid_numbers")] == ["wren hollow"]
    store.add_raid_casts(CODE, [("corvin dusk", "Evasion", 5)], 9)  # read before they stopped, kept after
    assert store.raid_casts("corvin dusk") == {} and len(told(guild, raider)) == 1


async def test_a_character_changes_hands_while_messages_go_out(guild, channels, open_to_all, monkeypatch):
    first, second, store, cog = guild.raiders[0], guild.raiders[1], open_to_all.bot.store, open_to_all.cog
    await guild.slash(first, "myraid join", character="Corvin Dusk")
    await guild.slash(second, "myraid join", character="Wren Hollow")
    open_to_all.wcl.pull(60)
    direct, sent = cog.direct, []

    async def send(user, messages, *still):
        if user not in (first.id, second.id):  # the owner hears about a spec it doesn't know
            return True
        sent.append(user)
        if len(sent) == 1:  # an officer undoes the second while the first one's is being sent
            store.forget_raider_character("wren hollow")
        return await direct(user, messages, *still)
    monkeypatch.setattr(cog, "direct", send)
    await linked(guild, open_to_all, channels[1], first)
    await look(open_to_all)
    assert sent == [first.id]


async def test_a_night_discord_wouldnt_take_is_sent_later(guild, channels, open_to_all, monkeypatch):
    raider, wcl, cog, store = guild.raiders[0], open_to_all.wcl, open_to_all.cog, open_to_all.bot.store
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    wcl.finished()
    wcl.pull(1000)
    night, direct, tried = cog._night, cog.direct, []
    monkeypatch.setattr(cog, "_night", lambda *a: [*night(*a), *night(*a)])  # two pages

    async def send(user, messages, *still):
        if user != raider.id:  # the owner hears about a spec it doesn't know
            return True
        tried.append(user)
        if len(tried) == 2:
            raise broken()
        return await direct(user, messages, *still)
    monkeypatch.setattr(cog, "direct", send)
    await linked(guild, open_to_all, channels[1], raider)
    await look(open_to_all)
    assert len(told(guild, raider)) == 2 and cog.waits.waiting(CODE)  # the test message, and the first page
    (kept,) = store.raid_follows()
    looks = wcl.looks
    assert kept["sending"] is True
    await look(open_to_all)
    assert len(told(guild, raider)) == 3 and cog.follows == [] and wcl.looks == looks and len(tried) == 3


async def test_another_groups_kill_the_same_night_isnt_yours(guild, channels, open_to_all):
    raider, wcl, store = guild.raiders[0], open_to_all.wcl, open_to_all.bot.store
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    wcl.finished()
    for n in range(6):
        wcl.pull(9600 - n * 300, left=60 - n)
    await linked(guild, open_to_all, channels[1], raider)
    mine = store.raid_pulls_of  # (the other group's report is in the database first)
    theirs = wcl.makers[-1]
    start = wcl.begun + theirs.fight["startTime"] + 2000
    night = open_to_all.bot.summaries.store._night(start // 1000)
    store.add_raid_pull(Pull(HOST, "ZbCd1234EfGh5678", 1, "Ancient of Decay", start, 120_000, True, 0, None, 0), "Hyjal Summit", night,
                        [f"stranger {n}" for n in range(10)])
    await look(open_to_all)
    text = told(guild, raider)[1]
    assert "6 tries" in text and "illed" not in text and len(mine(night)) == 7
    # A short wipe and then the kill in someone else's log: two tries, not one.
    key = "corvin dusk"
    wipe, kill = (Pull(HOST, c, 9, "Chillhowl", start + t, 30_000, k, 50, None, 0) for c, t, k in (("A" * 16, 0, False), ("B" * 16, 70_000, True)))
    assert not store.raid_twin(wipe, [key])
    store.add_raid_pull(wipe, "Barrow Deeps", night, [key])
    assert not store.raid_twin(kill, [key]) and store.raid_twin(dataclasses.replace(wipe, code="B" * 16, start=start + 900), [key])
    assert not store.raid_twin(dataclasses.replace(wipe, code="B" * 16), ["stranger 1"])


async def test_links_by_the_dozen_dont_end_the_raid_going_on(guild, channels, open_to_all):
    await guild.slash(guild.raiders[0], "myraid join", character="Corvin Dusk")
    open_to_all.wcl.pull(60)
    await linked(guild, open_to_all, channels[1], guild.raiders[0])
    await look(open_to_all)
    for n in range(30):
        open_to_all.cog.follow(HOST, f"Old{n:013d}")
    assert open_to_all.cog.follows[0].code == CODE and len(open_to_all.cog.follows) == 20


async def test_old_logs_that_cant_be_cleared_out_stop_nothing(open_to_all, monkeypatch):
    cog, looked = open_to_all.cog, asyncio.Event()

    def fails():
        raise OSError("held open")

    async def look_at(follow):
        looked.set()
    monkeypatch.setattr(cog.summaries.raw, "prune", fails)
    monkeypatch.setattr(sys.modules[type(cog).__module__], "LOOK_EVERY", 0.01)
    cog.look = look_at
    cog._task = asyncio.create_task(cog._keep_looking())
    for _ in range(100):
        if cog._pruned:
            break
        await asyncio.sleep(0.02)
    await asyncio.sleep(0.05)
    assert cog._pruned and not cog._task.done()
    cog.follow(HOST, CODE)
    await asyncio.wait_for(looked.wait(), 5)
    cog._task.cancel()


async def test_undone_while_the_bot_looks_up_whom_to_write_to(guild, channels, open_to_all, monkeypatch):
    raider, bot, store = guild.raiders[0], open_to_all.bot, open_to_all.bot.store
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    fetch = bot.fetch_user

    async def slow(user_id):
        user = await fetch(user_id)
        store.forget_raider_character("corvin dusk")
        return user
    monkeypatch.setattr(bot, "get_user", lambda user_id: None)
    monkeypatch.setattr(bot, "fetch_user", slow)
    open_to_all.wcl.pull(60)
    await linked(guild, open_to_all, channels[1], raider)
    await look(open_to_all)
    assert len(told(guild, raider)) == 1  # the test message
    assert store.conn.execute("SELECT COUNT(*) FROM raid_sent WHERE what NOT LIKE 'night%'").fetchone()[0] == 0


async def test_undone_between_the_pages_of_myraid_last(guild, channels, open_to_all, monkeypatch):
    raider, cog, store = guild.raiders[0], open_to_all.cog, open_to_all.bot.store
    await guild.slash(raider, "myraid join", character="Corvin Dusk")
    open_to_all.wcl.finished()
    open_to_all.wcl.pull(1000)
    await linked(guild, open_to_all, channels[1], raider)
    await look(open_to_all)
    night = cog._night

    def pages(*args):
        yield night(*args)[0]
        store.forget_raider_character("corvin dusk")
        yield night(*args)[0] if night(*args) else discord.ui.LayoutView()
    monkeypatch.setattr(cog, "_night", pages)
    it = await guild.slash(raider, "myraid last")
    for _ in range(100):
        if len(it.messages) == 2:
            break
        await asyncio.sleep(0.02)
    assert len(it.messages) == 2 and "You no longer get the summaries for Corvin Dusk" in it.messages[-1].text


async def test_two_short_tries_in_two_logs_are_two(open_to_all):
    """Each log's second try overlaps the other's first."""
    store, raid = open_to_all.bot.store, [f"raider {n}" for n in range(10)]

    def tries(code, first):
        return [Pull(HOST, code, n + 1, "Chillhowl", (first + n * 40) * 1000, 35_000, False, 60, None, 0) for n in range(2)]
    found = []
    for pull in (*tries("A" * 16, 1_800_000_000), *tries("B" * 16, 1_800_000_020)):
        twin = store.raid_twin(pull, raid)
        store.add_raid_pull(pull, "Barrow Deeps", "2027-01-15", raid, twin=twin)
        found.append(twin)
    assert found == [False, False, True, True]


async def test_reports_of_strangers_are_looked_at_now_and_then(guild, open_to_all, monkeypatch):
    """Somebody has joined, and nobody in these reports has: not fetched every minute."""
    cog, wcl = open_to_all.cog, open_to_all.wcl
    await guild.slash(guild.raiders[0], "myraid join", character="Someone Else")
    for n in range(3):
        cog.follow(HOST, f"Live{n:012d}")
    monkeypatch.setattr(sys.modules[type(cog).__module__], "LOOK_EVERY", 0.01)
    wcl.pull(60)
    cog._task = asyncio.create_task(cog._keep_looking())
    for n in range(200):
        if wcl.looks >= 3 and n > 20:
            break
        wcl.pull(0)
        await asyncio.sleep(0.02)
    assert wcl.heads == wcl.looks == 3 and all(f.strangers for f in cog.follows)
    await guild.slash(guild.raiders[1], "myraid join", character="Corvin Dusk")  # who is in them
    for _ in range(500):
        if all(not f.strangers and f.pulls >= 0 for f in cog.follows):
            break
        await asyncio.sleep(0.02)
    cog._task.cancel()
    assert wcl.fetched and all(not f.strangers and f.pulls >= 0 for f in cog.follows)
    for n in range(25):
        cog.follow(HOST, f"Old{n:013d}")
    assert [f.code[:4] for f in cog.follows][:3] == ["Live"] * 3 and len(cog.follows) == 20
