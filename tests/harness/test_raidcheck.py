"""The raid check on Discord: a log posted in the raid logs channel, and /raidcheck."""
from __future__ import annotations

import asyncio
import datetime as dt
import io
import time
import zipfile
from types import SimpleNamespace

import discord
import pytest

from bot import combatlog
from bot.warcraftlogs import WclError
from harness.fake_discord import FileUpload
from tests.bot.raidlog import raid_night

from .conftest import start_bot, stop_bot

LINK = "https://forever.warcraftlogs.com/reports/AbCd1234EfGh5678"
MESSAGE_CONTENT = 1 << 15


class FakeWcl:
    """Warcraft Logs with one report, which may have no pulls yet."""

    def __init__(self):
        self.lines, self.asked, self.error = raid_night().lines, [], ""
        self.ended_at = 0  # long over, unless a test says it's being logged

    async def raid(self, session, host, code, tz, kept=None):
        self.asked.append((host, code))
        if self.error:
            raise WclError(self.error)
        raid = combatlog._Reader(dt.date(2026, 12, 16))
        for line in self.lines:
            raid.take(combatlog._STAMP.match(line), line)
        raid = raid.raid()
        raid.url = f"https://{host}/reports/{code}"
        raid.ended_at = self.ended_at
        return raid

    async def progress(self, session, host, code, fresh=False):
        raid = await self.raid(session, host, code, None)
        return raid.ended_at, len(raid.pulls)


@pytest.fixture
def logs(guild):
    return guild.fake.add_channel("raid-logs")


@pytest.fixture
async def checking(guild, logs, tmp_path):
    running = await start_bot(guild.fake, tmp_path / "bot.db", ch_raid_logs=logs.id)
    running.bot.wcl = FakeWcl()
    yield running
    await stop_bot(running)
    assert guild.unknown_routes == [], guild.unknown_routes


def zipped(text: str) -> FileUpload:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("WoWCombatLog-121426_200000.txt", text)
    return FileUpload("raid.zip", out.getvalue(), "application/zip")


def replies(guild, channel):
    return [m for m in channel.posts if int(m.payload["author"]["id"]) == guild.fake.bot_user.id]


async def test_a_posted_link_is_answered(guild, logs, checking):
    assert guild.fake.identified_intents & MESSAGE_CONTENT
    await guild.fake.say(guild.officers[0], logs, f"last night: <{LINK}#fight=3>, {LINK}")
    await guild.wait_until(lambda: replies(guild, logs), what="the raid check")
    (post,) = replies(guild, logs)
    assert checking.bot.wcl.asked == [("forever.warcraftlogs.com", "AbCd1234EfGh5678")]
    assert "Hyjal Summit" in post.text and "Mon 14 Dec" in post.text and "2 boss pulls" in post.text
    assert "**Thunder Clap**: up 5% on Old Gloomlurker" in post.text
    assert [a["filename"] for a in post.payload["attachments"]] == ["debuffs1.png", "raiders1.png"]
    assert post.button_labels == ["Check again"]


async def test_without_a_channel_to_read_the_bot_asks_for_no_message_text(guild, running):
    assert not guild.fake.identified_intents & MESSAGE_CONTENT  # Discord refuses to connect a bot without it switched on


async def test_a_posted_file_is_answered(guild, logs, checking):
    await guild.fake.say(guild.officers[0], logs, "", files=[zipped(raid_night().text()), FileUpload("cat.png", b"x", "image/png")])
    await guild.wait_until(lambda: replies(guild, logs), what="the raid check")
    (post,) = replies(guild, logs)
    assert "Hyjal Summit" in post.text and post.button_labels == []  # a file doesn't grow


async def test_who_and_what_is_left_alone(guild, logs, checking):
    fake = guild.fake
    await fake.say(guild.raiders[0], logs, LINK)
    await fake.say(guild.officers[0], guild.channel("general"), LINK)
    await fake.say(guild.officers[0], logs, "great raid everyone", files=[FileUpload("notes.txt", b"hi", "text/plain")])
    await asyncio.sleep(0.3)
    assert replies(guild, logs) == [] and checking.bot.wcl.asked == []


async def test_what_cant_be_read_says_why(guild, logs, checking):
    await guild.fake.say(guild.officers[0], logs, "", files=[FileUpload("WoWCombatLog.txt", b"dear diary\n" * 300, "text/plain")])
    await guild.wait_until(lambda: replies(guild, logs), what="the answer")
    assert "doesn't look like a combat log" in replies(guild, logs)[0].content


async def test_check_again_once_more_has_been_logged(guild, logs, checking):
    full = checking.bot.wcl.lines
    cut = next(i for i, line in enumerate(full) if "ENCOUNTER_END" in line) + 1
    checking.bot.wcl.lines = full[:cut]
    await guild.fake.say(guild.officers[0], logs, LINK)
    await guild.wait_until(lambda: replies(guild, logs), what="the raid check")
    (post,) = replies(guild, logs)
    assert "1 boss pull" in post.text
    checking.bot.wcl.lines = full
    it = await guild.fake.click(guild.raiders[0], post, "Check again")
    assert "That's for officers." in it.messages[0].text and "1 boss pull" in post.text
    it = await guild.fake.click(guild.officers[1], post, "Check again")
    assert "Checked again." in it.messages[0].text and "2 boss pulls" in post.text
    assert len(post.payload["attachments"]) == 2
    checking.bot.wcl.error = "Warcraft Logs is down"
    it = await guild.fake.click(guild.officers[1], post, "Check again")
    assert "Warcraft Logs is down" in it.messages[0].text and "2 boss pulls" in post.text


async def test_the_command_answers_only_the_officer(guild, running):
    running.bot.wcl = FakeWcl()
    it = await guild.slash(guild.officers[0], "raidcheck", link=LINK)
    assert "Hyjal Summit" in it.messages[0].text and it.messages[0].ephemeral
    it = await guild.slash(guild.officers[0], "raidcheck", file=zipped(raid_night().text()))
    assert "Hyjal Summit" in it.messages[0].text
    for values, said in (({}, "Give me a Warcraft Logs link"), ({"link": "https://example.com"}, "isn't a Warcraft Logs")):
        it = await guild.slash(guild.officers[0], "raidcheck", **values)
        assert said in it.messages[0].text
    it = await guild.slash(guild.raiders[0], "raidcheck", link=LINK)
    assert "That's for officers." in it.messages[0].text
    running.bot.wcl = None
    it = await guild.slash(guild.officers[0], "raidcheck", link=LINK)
    assert "isn't set up" in it.messages[0].text


# ---- a report that's still being logged --------------------------------------

async def until(check):
    """The bot notes what it follows after its last request, so wait_until may not look again."""
    for _ in range(100):
        if check():
            return
        await asyncio.sleep(0.05)
    raise AssertionError("timed out")


def cut_after(lines, n):
    """The log as far as the end of its nth pull."""
    ends = [i for i, line in enumerate(lines) if "ENCOUNTER_END" in line]
    return lines[:ends[n - 1] + 1] if n else lines[:2]


async def test_one_post_follows_the_raid(guild, logs, checking):
    wcl, cog = checking.bot.wcl, checking.bot.get_cog("RaidCheckCog")
    full = wcl.lines
    wcl.lines, wcl.ended_at = cut_after(full, 0), int(time.time()) - 60
    await guild.fake.say(guild.officers[0], logs, LINK)
    await until(lambda: cog.watches)
    (post,) = replies(guild, logs)
    assert "Waiting for the first boss pull" in post.text and post.payload["attachments"] == []

    wcl.lines = cut_after(full, 1)
    await cog.look(cog.watches[0])
    assert "**Pull 1**, Old Gloomlurker, wipe after 1:40: Thunder Clap 10%" in post.text and "1 boss pull" in post.text
    assert len(post.payload["attachments"]) == 2
    edited = post.payload["edited_timestamp"]
    await cog.look(cog.watches[0])
    assert post.payload["edited_timestamp"] == edited  # nothing new: left alone

    wcl.lines = full
    await cog.look(cog.watches[0])
    assert "**Pull 2**, Old Gloomlurker, killed after 1:40" in post.text and "Live:" in post.text

    wcl.ended_at = int(time.time()) - 2 * 60 * 60
    await cog.look(cog.watches[0])
    assert "Pull 2" not in post.text and "Live:" not in post.text and "2 boss pulls" in post.text
    assert cog.watches == [] and len(replies(guild, logs)) == 1


async def test_following_survives_a_restart(guild, logs, tmp_path):
    running = await start_bot(guild.fake, tmp_path / "bot.db", ch_raid_logs=logs.id)
    wcl = running.bot.wcl = FakeWcl()
    full = wcl.lines
    wcl.lines, wcl.ended_at = cut_after(full, 1), int(time.time())
    await guild.fake.say(guild.officers[0], logs, LINK)
    await until(lambda: running.bot.get_cog("RaidCheckCog").watches)
    await stop_bot(running)
    running = await start_bot(guild.fake, tmp_path / "bot.db", ch_raid_logs=logs.id)
    cog, running.bot.wcl, wcl.lines = running.bot.get_cog("RaidCheckCog"), wcl, full
    (watch,) = cog.watches
    await cog.look(watch)
    assert "**Pull 2**" in replies(guild, logs)[0].text
    await stop_bot(running)


async def test_a_deleted_post_a_new_one_and_trouble(guild, logs, checking):
    wcl, cog = checking.bot.wcl, checking.bot.get_cog("RaidCheckCog")
    wcl.ended_at = int(time.time())
    for n in (1, 2):  # the same report posted twice: the newest post is the one that's kept up
        await guild.fake.say(guild.officers[0], logs, LINK)
        await until(lambda: len(replies(guild, logs)) == n and cog.watches
                    and cog.watches[0].message_id == replies(guild, logs)[-1].id)
    (watch,) = cog.watches
    wcl.error = "Warcraft Logs isn't answering"
    await cog.look(watch)
    assert cog.watches == [watch]  # tried again next time
    wcl.error = ""
    replies(guild, logs)[-1].deleted = True
    watch.pulls = 0
    await cog.look(watch)
    assert cog.watches == []


async def test_a_post_it_cant_edit(guild, logs, checking, monkeypatch):
    """The check is made once and sent again when Discord takes it; without permission it's let go."""
    wcl, cog, full = checking.bot.wcl, checking.bot.get_cog("RaidCheckCog"), checking.bot.wcl.lines
    read, raid = [], wcl.raid

    async def counted(*args):
        read.append(args)
        return await raid(*args)

    async def progress(*args, fresh=False):
        done = await raid(None, "h", "c", None)
        return done.ended_at, len(done.pulls)
    wcl.raid, wcl.progress = counted, progress
    wcl.lines, wcl.ended_at = cut_after(full, 1), int(time.time())
    await guild.fake.say(guild.officers[0], logs, LINK)
    await until(lambda: cog.watches)
    (watch,), edit, status = cog.watches, discord.PartialMessage.edit, 503

    async def refused(self, **kwargs):
        raise (discord.Forbidden if status == 403 else discord.HTTPException)(SimpleNamespace(status=status, reason="made up"), "made up")
    monkeypatch.setattr(discord.PartialMessage, "edit", refused)
    read.clear()
    wcl.lines = full
    for _ in range(3):
        await cog.look(watch)
        assert cog.waits.waiting(watch.message_id)  # the loop leaves it alone for longer each time
    assert len(read) == 1 and cog.watches == [watch]
    monkeypatch.setattr(discord.PartialMessage, "edit", edit)
    await cog.look(watch)
    post = replies(guild, logs)[0]
    assert len(read) == 1 and "**Pull 2**" in post.text and len(post.payload["attachments"]) == 2
    assert not cog.waits.waiting(watch.message_id) and cog._unsent == {}
    monkeypatch.setattr(discord.PartialMessage, "edit", refused)
    status, watch.pulls = 403, 1
    await cog.look(watch)
    assert cog.watches == [] and cog._unsent == {}


async def test_a_report_that_never_gets_a_pull(guild, logs, checking):
    wcl, cog = checking.bot.wcl, checking.bot.get_cog("RaidCheckCog")
    wcl.lines, wcl.ended_at = cut_after(wcl.lines, 0), int(time.time())
    await guild.fake.say(guild.officers[0], logs, LINK)
    await until(lambda: cog.watches)
    wcl.ended_at -= 2 * 60 * 60
    await cog.look(cog.watches[0])
    assert "No boss pulls were logged." in replies(guild, logs)[0].text and cog.watches == []


async def test_an_old_report_isnt_followed(guild, logs, checking):
    await guild.fake.say(guild.officers[0], logs, LINK)
    await guild.wait_until(lambda: replies(guild, logs), what="the raid check")
    assert "Live:" not in replies(guild, logs)[0].text
    assert checking.bot.get_cog("RaidCheckCog").watches == []


async def test_broken_summaries_dont_stop_the_raid_check(guild, logs, checking):
    class Broken:
        async def update(self, session, host, code):
            raise KeyError("a bug")

        def kept(self, code):
            return None

    wcl, cog = checking.bot.wcl, checking.bot.get_cog("RaidCheckCog")
    full = wcl.lines
    wcl.lines, wcl.ended_at = cut_after(full, 1), int(time.time())
    await guild.fake.say(guild.officers[0], logs, LINK)
    await until(lambda: cog.watches)
    checking.bot.summaries, wcl.lines = Broken(), full
    await cog.look(cog.watches[0])
    assert "**Pull 2**" in replies(guild, logs)[0].text
