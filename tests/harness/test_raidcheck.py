"""The raid check on Discord: a log posted in the raid logs channel, and /raidcheck."""
from __future__ import annotations

import asyncio
import datetime as dt
import io
import zipfile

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

    async def raid(self, session, host, code, tz):
        self.asked.append((host, code))
        if self.error:
            raise WclError(self.error)
        raid = combatlog.read(self.lines, dt.date(2026, 12, 16))
        raid.url = f"https://{host}/reports/{code}"
        return raid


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
