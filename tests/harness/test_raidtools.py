"""The raid tools (raidtools/) in a raid of several real copies of the addon."""
from __future__ import annotations

import pytest

from harness.realm import find_luajit

pytestmark = pytest.mark.skipif(find_luajit() is None, reason="LuaJIT not found (set LUAJIT)")


def test_the_raid_check_shows_the_durability_everyones_addon_tells(realm):
    r = realm
    r.login()
    for player, left in ((r.lm, 90), (r.seren, 30), (r.ilsa, 0)):
        player.query(f"(function() wow.durability = {{ [1] = {{ {left}, 100 }} }} return true end)()")
    r.lm.type("/nlc raidcheck")
    r.wait(5)
    lines = r.lm.query("(function() local out = {} for _, l in ipairs(ns.RaidCheck().lines) do "
                       "if l.key == 'repair' then for i, m in ipairs(l.missing) do out[i] = m.name .. ' ' .. l.detail[m] end end end return out end)()")
    assert lines == ["Ilsa Marrow 0% (1 broken)"]  # Seren's is worn, not broken
    # One question, each way it's asked, and one answer from each of the others.
    texts = [m for m in r.addon_traffic if m[3] == "R" or "," in m[3] and m[3].replace(",", "").isdigit()]
    assert [m[0] for m in texts if m[3] == "R"] == [r.lm.name] * 2
    answers = [m[0] for m in texts if m[3] != "R"]
    assert len(answers) == len(set(answers)) and r.lm.name not in answers
    assert {r.seren.name, r.ilsa.name} <= set(answers)


def test_a_break_shows_for_those_with_no_other_timer_and_is_said_for_those_with_nothing(realm):
    r = realm
    r.login()
    r.seren.type("/nlc break off")
    # Vespera's DBM shows it already; what it doesn't hear of is asked for.
    r.vespera.type("/nlc break on")
    r.vespera.query("(function() DBM = { Options = {} } return true end)()")
    r.lm.type("/nlc break 10")
    r.wait(10)
    assert r.ilsa.sees("9:50") and r.ilsa.sees(r.lm.name), r.ilsa.screen()
    assert not r.vespera.sees("9:50") and not r.seren.sees("9:50")
    assert "Break: 10 minutes, back at 21:40 server time." in r.said()
    # A break another way: Fojji's, which Vespera's DBM doesn't know of.
    r.lm.type("/nlc break stop")
    assert not r.ilsa.sees("Back at")
    r.lm.query("C_ChatInfo.SendAddonMessageLogged('FojjiTimerAddon', 'BREAK:300:Kadmai', 'RAID')")
    r.wait(10)
    assert r.ilsa.sees("4:50") and r.vespera.sees("4:50")
    r.wait(300)
    assert "Break's over" not in r.said()  # not one of ours: the starter's own addon says so, or doesn't
