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
    r.wait(20)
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
    r.wait(20)
    assert [d[:2] for d in drops(late)] == [(16866, 1)]
    assert window(late)


async def test_a_body_the_game_names_a_moment_late(realm):
    """Said once, with its body: another's sighting of it is the same drop on everyone's list."""
    r = realm
    r.clock = int(time.time())
    r.login()
    r.wait(30)
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.lm, [(HELM, 4)], npc=FIRST, named_after=1)
    r.wait(1)
    r.loot(r.ilsa, [(HELM, 4)], npc=FIRST)
    r.wait(15)
    for p in r.clients:
        assert [d[:2] for d in drops(p)] == [(16866, 1)], p.name
    assert {tuple(m[3].split("\t")[1:3]) for m in r.addon_messages("D")} == {(str(THORNS), f"n{FIRST}")}


async def test_a_guest_who_comes_in_between_two_copies(realm):
    """A raider from another guild gets nothing of the loot log, but their window has to say who has what."""
    r = realm
    r.clock = int(time.time())
    guest = r.add_player("Odo", "Fenwick", "DRUID", guild="Strangers")
    r.login()
    r.logout(guest)
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.lm, [(HELM, 4), (HELM, 4)], npc=FIRST)
    r.wait(3)

    def roll_out(who, number):
        r.set_rolls(who, number)
        r.lm.click("Roll", near="Helm of Might")
        who.click("Main spec")
        r.wait(33)

    roll_out(r.ilsa, 77)
    r.login()
    r.wait(20)
    assert [d[:2] for d in drops(guest)] == [(16866, 2)]
    assert guest.sees("1 of 2 handed out · Ilsa Marrow"), guest.screen()
    roll_out(r.vespera, 88)
    assert guest.sees("Ilsa Marrow; Vespera Ashward"), guest.screen()
    # The second goes to someone else, and then the first to nobody.
    r.lm.type("/nlc winner Doran Pike")
    r.wait(3)
    assert guest.sees("Ilsa Marrow; Doran Pike"), guest.screen()
    r.logout(guest)
    r.lm.type("/nlc undo")
    r.wait(60)
    r.login()
    r.wait(20)
    guest.type("/nlc drops show")
    assert guest.sees("1 of 2 handed out · Ilsa Marrow"), guest.screen()  # taken back while they were gone
    assert guest.query("#ns.db.log") == 0 and guest.query("#ns.db.undone") == 0


async def test_a_guest_who_comes_in_after_one_was_given_out(realm):
    """The same item off a second body: the winner of the first has nothing to do with it."""
    r = realm
    r.clock = int(time.time())
    guest = r.add_player("Odo", "Fenwick", "DRUID", guild="Strangers")
    r.login()
    r.logout(guest, r.seren)
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.lm, [(HELM, 4)], npc=FIRST)
    r.wait(3)
    r.loot(r.lm, [(HELM, 4)], npc=SECOND)
    r.wait(3)
    r.set_rolls(r.ilsa, 77)
    r.lm.click("Roll", near="Helm of Might")
    r.ilsa.click("Main spec")
    r.wait(33)
    won = r.lm.query("ns.db.log[1].drop")
    body = next(d["body"] for d in r.lm.query("ns.tonight") if d["at"] != won)
    r.login()
    r.wait(25)
    for p in (guest, r.seren):  # one of the guild's who was gone goes by the award itself
        assert p.sees("Waiting for the loot master"), (p.name, p.screen())
        assert not p.sees("handed out") and not p.sees("Ilsa Marrow"), (p.name, p.screen())
        assert [d["body"] for d in p.query("ns.tonight")] == [body], p.name


async def test_a_report_the_game_never_took_goes_after_a_reload(realm):
    r = realm
    r.clock = int(time.time())
    r.login()
    r.wait(30)
    r.kill(THORNS, "Council of Thorns")
    r.ilsa.call("refuse", 3)
    r.loot(r.ilsa, [(HELM, 4)], npc=FIRST)
    r.wait(4)
    assert drops(r.lm) == []
    r.logout(r.ilsa)
    r.login()
    r.wait(20)
    assert [d[:2] for d in drops(r.lm)] == [(16866, 1)]
    assert window(r.vespera)


async def test_the_loot_master_was_away_when_it_was_seen(realm):
    """Whoever saw it tells them when they're back, once, whether or not they've been told themselves."""
    r = realm
    r.clock = int(time.time())
    r.login()
    r.wait(30)
    r.logout(r.lm)
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.ilsa, [(HELM, 4), (HELM, 4)], npc=FIRST)
    r.wait(5)
    r.loot(r.doran, [(SASH, 4)], npc=SECOND)
    r.wait(60)
    assert len(r.addon_messages("D")) == 2
    r.logout(r.doran)  # gone, but the others have been told
    r.players.remove(r.doran)
    r.login()
    r.wait(20)
    assert [d[:2] for d in drops(r.lm)] == [(16866, 2), (18000, 1)]
    r.lm.type("/nlc show")
    assert r.lm.sees("Helm of Might") and r.lm.sees("Sash of the Unseen")
    # Not by everyone: at most two at once, when neither has heard the other yet.
    assert len(r.addon_messages("D")) <= 6
    for p in (r.seren, r.vespera, r.ilsa):
        assert [d[:2] for d in drops(p)] == [(16866, 2), (18000, 1)], p.name


async def test_drops_of_a_raid_we_left_stay_there(realm):
    """Out of the raid with a report still to be made, and into another that has killed the same boss."""
    r = realm
    r.clock = int(time.time())
    r.login()
    r.wait(30)
    r.kill(THORNS, "Council of Thorns")
    r.ilsa.call("refuse", 3)
    r.loot(r.ilsa, [(HELM, 4)], npc=FIRST)
    r.wait(4)
    r.ilsa.call("leave")
    r.wait(120)
    r.ilsa.call("refuse", 0)
    r.wait(1)
    r.login()  # forms the raid again: for Ilsa, another one
    r.wait(30)
    assert r.addon_messages("D") == []
    r.kill(THORNS, "Council of Thorns")
    r.loot(r.seren, [(HELM, 4)], npc=FIRST)
    r.wait(5)
    assert [d[:2] for d in drops(r.ilsa)] == [(16866, 1), (16866, 1)], "that raid's, and this one's"
    assert window(r.ilsa)
    assert [d[:2] for d in drops(r.lm)] == [(16866, 1)]
