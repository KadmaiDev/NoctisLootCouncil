"""Whose PC the companion app runs on doesn't matter: the addons share the loot master's awards, and
Discord's decisions, over the raid (addon/Share.lua)."""
from __future__ import annotations

import asyncio
import time

import pytest

from harness.realm import Realm, find_luajit

from .helpers import COUNCIL, HELM, SASH, companion_pass, decide, token_for

pytestmark = pytest.mark.skipif(find_luajit() is None, reason="LuaJIT not found (set LUAJIT)")


async def test_two_of_an_item_in_one_roll(guild, running, realm):
    """Both winners reach the others' addons, and Discord from whoever's PC has the companion."""
    r = realm
    r.clock = int(time.time())
    r.login()
    r.lm.type("/nlc copies on")
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(HELM, 4), (HELM, 4)])
    r.set_rolls(r.ilsa, 40, 7)
    r.set_rolls(r.vespera, 90)
    r.set_rolls(r.doran, 40, 60)
    r.lm.click("Roll ×2", near="Helm of Might")
    assert "top 2 win" in "\n".join(r.ilsa.screen())
    for p in (r.ilsa, r.vespera, r.doran):
        p.click("Main spec")
    r.wait(31)
    r.ilsa.roll()
    r.doran.roll()
    r.wait(20)
    for p in (r.lm, r.seren, r.ilsa):
        log = p.query("ns.db.log")
        assert [(a["who"], a["roll"]) for a in log] == [("Vespera Ashward", 90), ("Doran Pike", 60)], p.name
    r.logout()
    await companion_pass(r.seren, running.api_url, await token_for(guild, guild.officers[0]))
    post = await guild.wait_until(lambda: guild.channel("loot-log").find("Doran Pike"), what="the loot log")
    assert "Vespera Ashward" in post.text


async def test_only_another_officer_runs_the_companion(guild, running, realm):
    r = realm
    r.clock = int(time.time())  # as the bot's: decisions from the future aren't taken
    seren_d = guild.officers[0]
    token = await token_for(guild, seren_d)
    await guild.slash(seren_d, "loot add", item="18000", name="Sash of the Unseen")
    await decide(guild, 18000, "Council", "Warlock priority")
    await companion_pass(r.seren, running.api_url, token)
    assert not r.lm.decisions_file.exists()

    # The raid forms: Seren's game has the decisions, and the loot master's gets them from hers.
    r.login()
    assert r.lm.query("ns.db.items[18000]") is None
    r.wait(30)
    sash = r.lm.query("ns.db.items[18000]")
    assert (sash["handling"], sash["note"]) == ("council", "Warlock priority")
    assert any("sent by Seren Vale: 1 council, 0 roll." in line for line in r.lm.printed), r.lm.printed
    assert r.ilsa.query("ns.db.items[18000]") is None  # a raider's list stays as it was

    r.lm.type("/nlc councillors " + COUNCIL)
    r.lm.type("/nlc disenchanter Bran Holloway")
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(SASH, 4), (HELM, 4), (HELM, 4)])
    r.give(HELM, r.bran)
    r.give(HELM, r.bran)
    r.lm.type("/nlc start " + SASH)
    r.ilsa.check("Long-term upgrade")
    r.ilsa.set_text("NoctisLootCouncilPopupNote", "first upgrade in weeks")
    r.ilsa.click("Main spec")
    r.vespera.click("Main spec")
    r.wait(31)
    for officer in (r.seren, r.doran, r.lm):
        officer.check("Biggest upgrade")
        officer.click("Vote", near="Ilsa Marrow")
    r.give(SASH, r.ilsa)
    # Two disenchanted, one of them a slip that was taken back.
    r.lm.click("Disenchant", near="Helm of Might")
    r.lm.click("Disenchant", near="Helm of Might")
    r.lm.type("/nlc undo")
    r.wait(20)

    own = r.lm.query("ns.db.log")
    assert len(own) == 2 and all("by" not in a for a in own)
    for p in (r.seren, r.doran, r.ilsa):
        # Which drop of the loot master's window it was for, and whose raid, stay with the loot master, and when
        # it was heard of with whoever heard it. What each knows of its drop is by their own clock.
        shared = [{**{k: v for k, v in a.items() if k not in ("drop", "guild", "raid")}, "by": "Kadmai Moonwhisper"} for a in own]
        assert [{k: v for k, v in a.items() if k not in ("heard", "raid", "src")} for a in p.query("ns.db.log")] == shared, p.name
    r.logout()

    # Only Seren's companion uploads, and the whole night is in Discord, with how each was won.
    await companion_pass(r.seren, running.api_url, token)
    post = await guild.wait_until(lambda: guild.channel("loot-log").find("Ilsa Marrow"), what="the loot log")
    assert "council, 3 of 3 votes · biggest upgrade" in post.text and "first upgrade in weeks" in post.text
    assert post.text.count("**Bran Holloway** · disenchanted") == 1, post.text

    # The loot master's own upload later changes nothing.
    before = post.text
    await companion_pass(r.lm, running.api_url, await token_for(guild, guild.officers[2]))
    assert len(guild.channel("loot-log").posts) == 1 and guild.channel("loot-log").posts[0].text == before


async def test_an_officer_who_was_away_catches_up_and_so_does_the_loot_master(guild, running, realm):
    r = realm
    r.login()
    r.wait(20)
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(SASH, 4), (HELM, 4)])
    r.logout(r.seren)  # disconnected for both awards
    r.set_rolls(r.ilsa, 90)
    r.lm.type("/nlc start " + SASH)
    r.ilsa.click("Main spec")
    r.wait(31)
    r.set_rolls(r.vespera, 80)
    r.lm.type("/nlc start " + HELM)
    r.vespera.click("Main spec")
    r.wait(31)
    r.login()
    assert r.seren.query("#ns.db.log") == 0
    r.wait(40)
    assert [a["who"] for a in r.seren.query("ns.db.log")] == ["Ilsa Marrow", "Vespera Ashward"]

    # The loot master's game crashes: nothing was saved, and nobody else may run the loot, so the
    # leader passes to Seren, whose game knows who has won tonight and gives it all back.
    r._stop(r.lm)
    r.lm.leader, r.seren.leader = False, True
    r.login()
    assert r.lm.query("#ns.db.log") == 0
    r.wait(90)
    log = r.lm.query("ns.db.log")
    assert [a["who"] for a in log] == ["Ilsa Marrow", "Vespera Ashward"] and all("by" not in a for a in log)
    assert r.seren.query("ns.WonTonight('ilsa marrow')") is True


async def test_a_noctis_officer_raiding_with_another_guild_leaves_noctis_loot_alone(guild, running, tmp_path):
    """She rolls and votes in their raid; her companion sends the night to Noctis's bot, which leaves it out."""
    running.bot.store.set_milestone_settings(guild="Noctis")
    r = Realm(tmp_path / "theirs")
    try:
        lm = r.add_player("Tarn", "Oakley", "WARRIOR", rank="Officer", guild="Discouraged", leader=True)
        r.add_player("Mira", "Dell", "MAGE", guild="Discouraged")
        her = r.add_player("Seren", "Vale", "HUNTER", rank="Officer")
        r.login()
        r.wait(20)
        lm.type("/nlc councillors Tarn Oakley, Seren Vale")
        r.kill(663, "Lucifron")
        r.loot(lm, [(SASH, 4), (HELM, 4)])
        lm.type(f"/nlc start {SASH} council")
        lm.click("Main spec")
        r.player("Mira Dell").click("Main spec")
        r.wait(31)
        her.check("Biggest upgrade")
        her.click("Vote", near="Mira Dell")  # her vote counts, though she's in another guild
        assert lm.query("ns.CouncilSession().votes['seren vale']") == "mira dell"
        r.wait(301)
        assert [a["who"] for a in lm.query("ns.db.log")] == ["Mira Dell"]
        r.give(SASH, r.player("Mira Dell"))
        r.set_rolls(her, 90)
        lm.type(f"/nlc start {HELM} roll")
        her.click("Main spec")
        r.wait(31)
        assert lm.query("ns.db.log")[1]["who"] == "Seren Vale"
        r.give(HELM, her)
        assert {g["guild"] for g in her.query("ns.db.got")} == {"Discouraged"}
        r.logout()
        await companion_pass(her, running.api_url, await token_for(guild, guild.officers[0]))
    finally:
        r.close()
    store = running.bot.store
    assert store.item_state(18000).origin == "other_raid" and not store.has_dropped(18000) and store.history_nights() == []
    await asyncio.sleep(0.5)
    assert guild.channel("loot-log").posts == []
