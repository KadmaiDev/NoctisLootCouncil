"""The personal raid summaries on Discord: joining once, and what comes after that."""
from __future__ import annotations

import asyncio
import time

import pytest

from bot.summaries import key_of
from bot.warcraftlogs import WclError
from tests.bot.pulls import BULWARK, MASTER, PRIEST, RET, ROGUE, TANK, PullMaker

from .conftest import start_bot, stop_bot

HOST, CODE = "forever.warcraftlogs.com", "AbCd1234EfGh5678"
LINK = f"https://{HOST}/reports/{CODE}"


class FakeWcl:
    """Warcraft Logs with one report that grows."""

    def __init__(self):
        self.makers: list[PullMaker] = []
        self.begun = int(time.time() * 1000) - 3_600_000
        self.ended_at = time.time()  # still being logged
        self.fetched: list[tuple[str, int]] = []
        self.looks, self.error, self.casts_made = 0, "", []

    def pull(self, seconds_ago: float, seconds: int = 120, **kw) -> PullMaker:
        start = int((time.time() - seconds_ago - seconds) * 1000) - self.begun
        self.makers.append(PullMaker(len(self.makers) + 1, start, seconds, **kw).usual())
        return self.makers[-1]

    async def progress(self, session, host, code):
        self.looks += 1
        if self.error:
            raise WclError(self.error)
        return int(self.ended_at), len(self.makers)

    async def raid(self, *args):
        raise WclError("not this one's test")  # the raid check's (test_raidcheck.py)

    async def pulls(self, session, host, code):
        fights = [m.fight for m in self.makers]
        return {"title": "A raid", "startTime": self.begun, "endTime": self.ended_at * 1000, "zone": {"name": "Hyjal Summit"},
                "fights": fights, "all": fights, "masterData": MASTER}

    async def pull_events(self, session, host, code, fight):
        self.fetched.append((code, fight["id"]))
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
    assert told(guild, rogue)[1].startswith("-# HYJAL SUMMIT\n### Ancient of Decay\nTry 1 · 2:00\n▰▰▰▰▰▱▱▱▱▱ boss at 50%\n")
    await look(open_to_all)  # nothing new: no request for the pull, no message
    assert wcl.fetched == [(CODE, 1)] and len(told(guild, rogue)) == 2
    wcl.pull(0, kill=True)
    await look(open_to_all)
    assert "### ✅ Ancient of Decay\nKilled on try 2 · 2:00" in told(guild, rogue)[2] and wcl.fetched == [(CODE, 1), (CODE, 2)]
    wcl.ended_at = time.time() - 3700  # the raid is over
    await look(open_to_all)
    assert "Your raid on " in told(guild, rogue)[3] and "Corvin Dusk · Compared only with your own pulls" in told(guild, rogue)[3]
    assert open_to_all.cog.follows == [] and told(guild, stranger) == []
    assert guild.fake.channel("raid-logs").posts[-1].content.startswith("tonight")  # it never writes there
    await linked(guild, open_to_all, channels[1], stranger)  # the same report again
    await look(open_to_all)
    assert len(told(guild, rogue)) == 4 and len(wcl.fetched) == 2
    it = await guild.slash(rogue, "myraid last")
    assert "Killed on try 2" in it.text and it.ephemeral


async def test_a_finished_report_gives_one_message(guild, channels, open_to_all):
    await guild.slash(guild.raiders[0], "myraid join", character="Corvin Dusk")
    open_to_all.wcl.ended_at = time.time() - 7200
    for ago in (9000, 8000):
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


async def test_the_owner_hears_once_about_what_it_doesnt_know(guild, channels, open_to_all):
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
    assert not panel.ephemeral and "nobody else sees it" in panel.text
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
