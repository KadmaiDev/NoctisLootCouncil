"""A guild that councils everything in game and wants only the raid check and the loot history in Discord:
the four loot channels blank."""
from __future__ import annotations

import pytest

from harness.realm import find_luajit

from .conftest import start_bot, stop_bot
from .helpers import HELM, SASH, companion_pass, token_for

LOOT_CHANNELS = ("loot-officers", "loot-items", "loot-priorities", "loot-log")
OFF = dict(ch_officers=0, ch_items=0, ch_priorities=0, ch_log=0)


def loot_commands(guild) -> set[str]:
    return {o["name"] for c in guild.commands if c["name"] == "loot" for o in c["options"]}


@pytest.fixture
async def history_only(guild, tmp_path):
    guild.add_channel("loot-history")
    guild.add_channel("raid-analysis")
    rb = await start_bot(guild.fake, tmp_path / "bot.db", ch_history=guild.channel("loot-history").id,
                         ch_raid_logs=guild.channel("raid-analysis").id, **OFF)
    yield rb
    await stop_bot(rb)
    assert guild.unknown_routes == [], guild.unknown_routes


async def test_the_voting_commands_are_gone_there_and_all_here_for_a_guild_with_the_list(guild, history_only, tmp_path):
    assert loot_commands(guild) == {"token", "remove", "otherguild", "winner"}
    assert "raidcheck" in {c["name"] for c in guild.commands}
    with_list = await start_bot(guild.fake, tmp_path / "other.db")  # another guild's, started by the same code after it
    try:
        assert loot_commands(guild) == {"add", "token", "priorities", "import", "wcl", "remove", "otherguild", "winner", "status"}
    finally:
        await stop_bot(with_list)


@pytest.mark.skipif(find_luajit() is None, reason="LuaJIT not found (set LUAJIT)")
async def test_a_raid_reaches_the_history_and_no_other_channel(guild, history_only, realm):
    r, officer = realm, guild.officers[2]
    token = await token_for(guild, officer)
    r.login()
    r.lm.type("/nlc councilall on")
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(HELM, 4), (SASH, 4)])
    r.lm.type("/nlc start " + HELM)  # nobody has decided it: the council's, with no vote in Discord
    assert "Council item: " + HELM in r.said()
    r.doran.click("Main spec")
    r.wait(31)
    assert f"Doran Pike wins {HELM}" in r.said()
    r.give(HELM, r.doran)
    r.give(SASH, r.ilsa)
    r.logout()
    await companion_pass(r.lm, history_only.api_url, token)

    history = guild.channel("loot-history")
    post = await guild.wait_until(lambda: history.find("Helm of Might"), what="the night in the loot history")
    assert "**Doran Pike** · council" in post.text and "Sash of the Unseen" in post.text
    await guild.wait_until(lambda: not history_only.bot.store.dirty_items() and not history_only.bot.store.dirty_log_groups(),
                           what="nothing left to retry")
    assert [n for n in LOOT_CHANNELS if guild.channel(n).posts] == []

    # The commands that stay don't speak of a list, or of commands this guild hasn't got.
    drop = next(c["value"] for c in await guild.autocomplete(officer, "loot winner", "drop", drop="sash") if "Sash" in c["name"])
    assert "Vespera Ashward" in (await guild.slash(officer, "loot winner", drop=drop, who="Vespera Ashward")).text
    await guild.wait_until(lambda: "Vespera Ashward" in history.find("Helm of Might").text, what="the correction")
    gone = await guild.slash(officer, "loot remove", item="18000", not_loot=True)
    assert "stays off" in gone.text and "/loot add" not in gone.text
    await guild.wait_until(lambda: "Sash" not in history.find("Helm of Might").text, what="the sash gone")
    night = next(c["value"] for c in await guild.autocomplete(officer, "loot otherguild", "raid", raid=""))
    theirs = await guild.slash(officer, "loot otherguild", raid=night)
    assert "another guild's raid" in theirs.text and "<#0>" not in theirs.text and "stay on the list" not in theirs.text
    await guild.wait_until(lambda: not history.posts, what="the night gone from the history")
