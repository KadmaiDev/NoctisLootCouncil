"""The raid progress post and the loot history in (fake) Discord."""
from __future__ import annotations

import asyncio
import time

import pytest

from bot.warcraftlogs import WclError
from harness.realm import find_luajit

from .conftest import start_bot, stop_bot
from .helpers import HELM, SASH, companion_pass, token_for

HOST, CODE = "forever.warcraftlogs.com", "AbCd1234EfGh5678"
LINK = f"https://{HOST}/reports/{CODE}"
RAIDERS = [f"Raider Number{c}" for c in "abcdefghij"]


def afternoon() -> str:
    """A time zone where it's about 14:00 now: a raid an hour old mustn't straddle 06:00, where one raid night ends."""
    ahead = 14 - time.gmtime().tm_hour
    return f"Etc/GMT{-ahead:+d}"  # these are named the other way round: GMT-3 is three hours ahead


class FakeWcl:
    def __init__(self):
        self.begun, self.ended_at = int(time.time() * 1000) - 3_600_000, time.time()
        self.fights, self.guild, self.players, self.reads, self.error = [], None, RAIDERS, 0, ""

    def pull(self, boss, *, left=None, kill=False):
        n = len(self.fights) + 1
        self.fights.append({"id": n, "name": boss, "kill": kill, "bossPercentage": left, "startTime": n * 300_000, "endTime": n * 300_000 + 90_000})

    async def zones(self, session):
        return [{"id": 3002, "name": "Hyjal Summit", "encounters": [{"id": 1, "name": "Bandalar"}, {"id": 2, "name": "Ancient of Decay"}]}]

    async def progress(self, session, host, code, fresh=False):
        if self.error:
            raise WclError(self.error)
        return int(self.ended_at), len(self.fights)

    async def kills(self, session, host, code):
        self.reads += 1
        return {"title": "A raid", "startTime": self.begun, "endTime": self.ended_at * 1000, "guild": self.guild and {"name": self.guild},
                "fights": self.fights, "masterData": {"actors": [{"name": n} for n in self.players]}}

    async def raid(self, *args):
        raise WclError("not this one's test")


@pytest.fixture
async def board(guild, tmp_path):
    fake = guild.fake
    logs, post = fake.add_channel("raid-links"), fake.add_channel("guild-raid-progress")
    running = await start_bot(fake, tmp_path / "bot.db", ch_raid_links=logs.id, ch_progress=post.id, wcl_client_id="id", wcl_client_secret="secret",
                              timezone=afternoon())
    running.wcl = running.bot.wcl = FakeWcl()
    running.cog = running.bot.get_cog("ProgressCog")
    running.cog._task.cancel()  # the tests look themselves
    running.cog._zones_at = 0
    store = running.bot.store
    store.set_milestone_settings(guild="Noctis")
    with store.conn:
        store.conn.executemany("INSERT INTO ms_characters(key, name, level, seen_at, roster_seen) VALUES(?, ?, 60, 1, 1)",
                               [(n.lower(), n) for n in RAIDERS[:6]])
    await running.cog.read_zones()
    yield running
    await stop_bot(running)
    assert guild.unknown_routes == [], guild.unknown_routes


async def linked(guild, board) -> None:
    await guild.fake.say(guild.raiders[0], guild.fake.channel("raid-links"), LINK)
    for _ in range(100):
        if board.cog.follows:
            return
        await asyncio.sleep(0.02)
    raise AssertionError("the report isn't followed")


async def look(board) -> None:
    for follow in list(board.cog.follows):
        await board.cog.look(follow)


async def shows(guild, text: str):
    def check():
        posts = guild.fake.channel("guild-raid-progress").posts
        return len(posts) == 1 and text in posts[0].text and posts[0]
    return await guild.wait_until(check, what=f"a progress post with {text!r}")


async def test_the_post_follows_a_raid(guild, board):
    first = await shows(guild, "0 of 2 bosses down")
    await linked(guild, board)
    await look(board)  # linked before the first pull
    board.wcl.pull("Bandalar", left=48.2)
    await look(board)
    post = await shows(guild, "**Bandalar** · 1 try tonight · last 48% · best tonight 48%")
    assert post.id == first.id and "🔴 **Raiding now** · Hyjal Summit" in post.text
    await look(board)
    assert board.wcl.reads == 1  # nothing new, nothing asked
    board.wcl.error = "Couldn't reach Warcraft Logs"
    await look(board)
    board.wcl.error = ""
    board.wcl.pull("Bandalar", kill=True)
    await look(board)
    await shows(guild, "just died on try 2 tonight")
    board.wcl.ended_at = time.time() - 40 * 60  # a long quiet: the raid isn't going on
    await look(board)
    post = await shows(guild, "✅ **Bandalar**")
    await guild.wait_until(lambda: "Raiding now" not in post.text, what="the raid's end")
    assert len(board.cog.follows) == 1
    board.wcl.ended_at = time.time() - 3700
    await look(board)
    assert board.cog.follows == [] and "after 2 tries" in post.text and post.id == first.id


async def test_another_guilds_raid_counts_only_when_an_officer_says_so(guild, board):
    board.wcl.players = RAIDERS[:3] + [f"Stranger Danger{c}" for c in "abcdefg"]
    board.wcl.pull("Bandalar", kill=True)
    board.wcl.ended_at = time.time() - 7200
    await linked(guild, board)
    await look(board)
    assert board.cog.follows == [] and board.bot.store.progress_pulls() == []
    officer, raider = guild.officers[0], guild.raiders[0]
    assert "officers" in (await guild.slash(raider, "progress add", link=LINK)).text
    assert "isn't a Warcraft Logs report" in (await guild.slash(officer, "progress add", link="https://example.com/x")).text
    assert "Counted: 1 boss pull" in (await guild.slash(officer, "progress add", link=LINK)).text
    await shows(guild, "1 of 2 bosses down")
    assert "Taken out: 1 boss pull" in (await guild.slash(officer, "progress remove", link=LINK)).text
    await shows(guild, "0 of 2 bosses down")
    await guild.fake.say(raider, guild.fake.channel("raid-links"), LINK)
    await asyncio.sleep(0.2)
    assert board.cog.follows == []


async def test_a_raid_logged_for_the_guild_is_the_guilds(guild, board):
    board.wcl.players, board.wcl.guild = RAIDERS[:3] + [f"Stranger Danger{c}" for c in "abcdefg"], "Noctis"
    board.wcl.pull("Ancient of Decay", left=30)
    assert await board.cog.read(HOST, CODE)
    await shows(guild, "### Noctis · Raid progress")
    await shows(guild, "⚔️ **Ancient of Decay** · best 30% · 1 try")


async def test_taken_out_while_it_is_being_read(guild, board):
    board.wcl.pull("Bandalar", kill=True)
    await linked(guild, board)
    kills, gate, asked = board.wcl.kills, asyncio.Event(), asyncio.Event()

    async def slow(*args):
        asked.set()
        await gate.wait()
        return await kills(*args)
    board.wcl.kills = slow
    reading = asyncio.create_task(look(board))
    await asked.wait()
    assert "Taken out" in (await guild.slash(guild.officers[0], "progress remove", link=LINK)).text
    gate.set()
    await reading
    assert board.bot.store.progress_pulls() == [] and board.cog.follows == []


async def test_added_before_the_first_pull(guild, board):
    """Nobody in it is on the roster: the officer's word holds when the pulls come."""
    board.wcl.players = [f"Stranger Danger{c}" for c in "abcdefghij"]
    await linked(guild, board)
    await look(board)
    assert "no boss pulls yet" in (await guild.slash(guild.officers[0], "progress add", link=LINK)).text
    assert len(board.cog.follows) == 1
    board.wcl.pull("Bandalar", kill=True)
    await look(board)
    await shows(guild, "1 of 2 bosses down")
    assert len(board.cog.follows) == 1


async def test_a_raid_that_went_on_after_a_break_isnt_over(guild, board, monkeypatch):
    """The answer kept from before the break says nothing was logged for an hour; a fresh one knows better."""
    board.wcl.pull("Bandalar", left=40)
    await linked(guild, board)
    await look(board)
    progress = board.wcl.progress

    async def kept(session, host, code, fresh=False):
        ended_at, pulls = await progress(session, host, code)
        return (ended_at, pulls) if fresh else (ended_at - 3700, pulls - 1)
    monkeypatch.setattr(board.wcl, "progress", kept)
    board.wcl.pull("Bandalar", kill=True)
    await look(board)
    assert board.cog.follows and board.cog.follows[0].pulls == 2 and len(board.bot.store.progress_pulls()) == 2


async def test_one_an_officer_added_is_never_let_go(guild, board):
    """Added before the bot's first look at it, and then links by the dozen."""
    board.wcl.players = [f"Stranger Danger{c}" for c in "abcdefghij"]
    await linked(guild, board)
    await guild.slash(guild.officers[0], "progress add", link=LINK)
    assert board.cog.follows[0].pulls == -1 and board.cog.follows[0].ours
    for n in range(25):
        board.cog._follow(type(board.cog.follows[0])(HOST, f"Old{n:013d}", 0))
    assert board.cog.follows[0].code == CODE and len(board.cog.follows) == 20
    board.wcl.pull("Bandalar", kill=True)
    await board.cog.look(board.cog.follows[0])
    await shows(guild, "1 of 2 bosses down")


async def test_another_games_report_is_left_alone_unless_an_officer_adds_it(guild, board):
    board.wcl.guild = "Noctis"
    board.wcl.pull("Bandalar", kill=True)
    link = f"https://classic.warcraftlogs.com/reports/{CODE}"
    await guild.fake.say(guild.raiders[0], guild.fake.channel("raid-links"), link)
    await asyncio.sleep(0.2)
    assert board.cog.follows == []
    assert "Counted: 1 boss pull" in (await guild.slash(guild.officers[0], "progress add", link=link)).text


async def test_a_batch_of_old_links_doesnt_end_the_raid_going_on(guild, board):
    board.wcl.pull("Bandalar", left=40)
    await linked(guild, board)
    await look(board)
    for n in range(30):
        links = f"https://{HOST}/reports/Old{n:013d}"
        await guild.fake.say(guild.raiders[0], guild.fake.channel("raid-links"), links)
    for _ in range(100):
        if board.cog.follows[-1].code.endswith("29"):
            break
        await asyncio.sleep(0.02)
    assert board.cog.follows[0].code == CODE and len(board.cog.follows) == 20
    assert board.bot.store.progress_live() == CODE


@pytest.mark.skipif(find_luajit() is None, reason="LuaJIT not found (set LUAJIT)")
async def test_the_loot_history_from_the_game_to_discord(guild, realm, tmp_path):
    """Nothing is run with the addon: loot chat alone says who got what. Then an officer corrects one."""
    history = guild.fake.add_channel("loot-history")
    running = await start_bot(guild.fake, tmp_path / "bot.db", ch_history=history.id)
    try:
        seren = guild.officers[0]
        token = await token_for(guild, seren)
        realm.login()
        realm.kill(663, "Lucifron")
        realm.loot(realm.lm, [(SASH, 4), (HELM, 4)])
        realm.give(SASH, realm.ilsa)
        realm.lm.click("Disenchant", near="Helm of Might")
        realm.lm.click("Doran Pike")
        assert "goes to Doran Pike to disenchant" in realm.said()
        realm.logout()
        await companion_pass(realm.lm, running.api_url, token)
        post = await guild.wait_until(lambda: history.posts and history.posts[0], what="the night's post")
        assert "Sash of the Unseen → **Ilsa Marrow**" in post.text and "Helm of Might → **Doran Pike** · disenchanted" in post.text
        (choice, *_) = await guild.fake.autocomplete(seren, "loot winner", "drop", drop="sash")
        assert "Ilsa Marrow" in choice["name"]
        it = await guild.slash(seren, "loot winner", drop=choice["value"], who="Vespera Ashward")
        assert "→ **Vespera Ashward**" in it.text
        await guild.wait_until(lambda: "Sash of the Unseen → **Vespera Ashward**" in history.posts[0].text, what="the correction")
        assert len(history.posts) == 1 and history.posts[0].id == post.id
    finally:
        await stop_bot(running)
    assert guild.unknown_routes == [], guild.unknown_routes
