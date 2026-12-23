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
