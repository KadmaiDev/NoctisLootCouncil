"""What's on a boss's bodies reaches everyone's addon from whoever opened them (addon/Seen.lua), and the
raiders' loot window shows it (addon/RaidLoot.lua). Several real copies of the addon, as in a raid."""
from __future__ import annotations

import time

import pytest

from harness.realm import find_luajit

from .helpers import HELM, SASH, companion_pass, token_for

pytestmark = pytest.mark.skipif(find_luajit() is None, reason="LuaJIT not found (set LUAJIT)")

# The Council of Thorns, and two of its bodies that had loot in the guild's raids. No two players see
# the same GUID for a body: realm.loot makes a new one each time.
THORNS, FIRST, SECOND = 3347, 250085, 250083


def drops(player):
    """Tonight's drops as this player's addon has them: { (item, copies, who saw it if they didn't) }."""
    rows = player.query("ns.tonight") or []
    return sorted((d["id"], d["n"], d.get("by") or "") for d in rows)


def window(player) -> bool:
    return bool(player.query("NoctisLootCouncilRaidLoot ~= nil and NoctisLootCouncilRaidLoot:IsShown()"))


async def test_two_raiders_open_different_bodies(guild, running, realm):
    r = realm
    r.clock = int(time.time())
    r.login()
    r.wait(30)  # everyone has said hello
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.lm, [(HELM, 4), (HELM, 4)], npc=FIRST)
    r.wait(1)
    r.loot(r.ilsa, [(SASH, 4)], npc=SECOND)
    r.loot(r.doran, [(SASH, 4)], npc=SECOND)  # a third looks at the same body, a moment later
    r.wait(4)
    helm, sash = 16866, 18000
    assert drops(r.lm)[0] == (helm, 2, "")
    assert drops(r.lm)[1][:2] == (sash, 1) and drops(r.lm)[1][2] in ("Ilsa Marrow", "Doran Pike")
    for p in (r.seren, r.vespera):
        assert [d[:2] for d in drops(p)] == [(helm, 2), (sash, 1)], p.name
    assert [d[:2] for d in drops(r.ilsa)] == [(helm, 2), (sash, 1)]
    # Said once each: the loot master's two, and one of the two who saw the sash.
    assert len(r.addon_messages("D")) == 2
    # Every raider's window is open, and not the loot master's own one of it.
    assert all(window(p) for p in (r.seren, r.doran, r.ilsa, r.vespera))
    assert not window(r.lm)

    # The loot master rolls out the one they've never looked at themselves.
    assert r.lm.sees("only")
    r.set_rolls(r.ilsa, 91)
    r.lm.click("Roll", near="Sash of the Unseen")
    assert r.vespera.sees("Rolling now")
    r.ilsa.click("Main spec")
    r.wait(31)
    assert r.lm.query("ns.db.log")[0]["who"] == "Ilsa Marrow"
    assert r.vespera.sees("Ilsa Marrow · main spec 91")
    assert r.ilsa.sees("You won it · main spec 91")
    r.wait(400)
    assert window(r.vespera), "the helms are still to be handed out"

    # Only what someone saw themselves goes to Discord as a drop; the award goes as ever.
    r.logout()
    await companion_pass(r.lm, running.api_url, await token_for(guild, guild.officers[0]))
    post = await guild.wait_until(lambda: guild.channel("loot-log").find("Ilsa Marrow"), what="the loot log")
    assert "Sash of the Unseen" in post.text and "Council of Thorns" in post.text


async def test_a_reload_in_the_middle(realm):
    r = realm
    r.clock = int(time.time())
    r.login()
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.lm, [(HELM, 4), (HELM, 4)], npc=FIRST)
    r.loot(r.ilsa, [(SASH, 4)], npc=SECOND)
    r.wait(4)
    r.set_rolls(r.vespera, 77)
    r.lm.click("Roll", near="Helm of Might")
    r.vespera.click("Main spec")
    r.wait(31)
    # A raider and the loot master both reload: the drops, who saw them and who won are all still there.
    r.logout(r.vespera, r.lm)
    r.login()
    r.wait(12)
    assert [d[:2] for d in drops(r.lm)] == [(16866, 2), (18000, 1)]
    assert r.lm.query("ns.CopiesLeft(ns.tonight[1])") == 1
    assert [d[:2] for d in drops(r.vespera)] == [(16866, 2), (18000, 1)]
    assert window(r.vespera), "the loot master's addon said what's left when hers came back"
    assert r.vespera.sees("1 of 2 handed out")


async def test_someone_who_comes_in_late(realm):
    r = realm
    r.clock = int(time.time())
    late = r.vespera
    r.login()
    r.logout(late)
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.lm, [(HELM, 4)], npc=FIRST)
    r.wait(60)
    r.login()
    r.wait(12)
    assert [d[:2] for d in drops(late)] == [(16866, 1)]
    assert window(late)
