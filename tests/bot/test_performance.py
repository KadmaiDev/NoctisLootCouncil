"""Personal raid summaries: reading a pull, and what's said about it."""
from __future__ import annotations

import dataclasses
import datetime as dt
import json
from collections import Counter

import pytest

from bot import bosses, performance, specs
from bot.performance import Cooldowns, Numbers, Pull
from bot.pulllog import PullLog, merged

from .pulls import BOSS, BREATH, MELEE, MYCOSIS, MYCOSIS_CAST, PRIEST, RET, ROGUE, SINISTER, SND, SPORE, TANK, PullMaker

BEGUN = 1_797_000_000_000
TODAY = dt.date(2026, 12, 14)


def played(maker: PullMaker, who: int):
    log = PullLog(maker.saved(BEGUN))
    f = maker.fight
    pull = Pull("h", "c", f["id"], f["name"], BEGUN + f["startTime"], log.length, log.kill, f["bossPercentage"], log.lost, f["startTime"])
    # As from the database: what's read has to survive being kept as JSON.
    return pull, Numbers.load(json.loads(json.dumps(dataclasses.asdict(performance.read(log, who)))))


def said(now, tonight=(), nights=(), casts=None) -> str:
    tries = [x for x in tonight if x[0].boss == now[0].boss and x[0].start < now[0].start]
    cd = Cooldowns([*tonight, *(x for _, n in nights for x in n), now], casts)
    return performance.summary(now, performance.baseline(now, tonight, nights, TODAY), cd, tries, [x[0] for x in tries]).text()


def pulls(n: int, who: int, **kw):
    return [played(PullMaker(i + 1, i * 300_000, 120, **kw).usual(), who) for i in range(n)]


# ---- reading -----------------------------------------------------------------

def test_when_someone_was_alive_and_when_the_pull_was_lost():
    m = PullMaker(1, 0, 100).usual()
    m.die(ROGUE, 50).die(PRIEST, 60).die(RET, 61)
    m.events["casts"] = [e for e in m.events["casts"] if not (
        e["sourceID"] in (PRIEST, RET) and e["timestamp"] > 60_000 or e["sourceID"] == ROGUE and 50_000 < e["timestamp"] < 80_000)]
    log = PullLog(m.saved())
    assert log.life[ROGUE] == [(0, 50_000), (82_000, 100_000)]  # back with the first thing they cast
    assert log.life[PRIEST] == [(0, 60_000)] and log.lost == 61_000  # three of four down at once
    assert log.alive(ROGUE) == 68_000


def test_how_long_an_aura_was_up():
    assert merged([(5, 9), (0, 3), (2, 6)]) == [(0, 9)]
    m = PullMaker(1, 0, 100)
    m.add("buffs", 10, "removebuff", ROGUE, ROGUE, SND)  # on since before the pull
    m.aura("buffs", ROGUE, ROGUE, SND, 20, 30).add("buffs", 90, "applybuff", ROGUE, ROGUE, SND)
    assert PullLog(m.saved()).spans(ROGUE, "buffs", "Slice and Dice") == [(0, 10_000), (20_000, 30_000), (90_000, 100_000)]


def test_a_spec_is_what_was_played():
    def spec(cls, shown="", **cast):
        return specs.spec_of(cls, Counter({k.replace("_", " "): v for k, v in cast.items()}), shown)
    assert spec("Druid", Lacerate=30, Rake=4) == "Feral Druid (bear)" and spec("Druid", Rake=30) == "Feral Druid (cat)"
    assert spec("Paladin", Holy_Shield=4, Flash_of_Light=9) == "Protection Paladin"
    assert spec("Paladin", Seal_of_Command=20, Holy_Strike=20) == "Retribution Paladin"
    assert spec("Rogue", "Rogue-Combat") == "Combat Rogue"  # the casts don't say, Warcraft Logs does
    assert spec("Mage", "Mage") == ""
    for name in specs.SPECS:
        assert name in {s for of in specs.SIGNS.values() for s in of}, name
    for spec_ in specs.SPECS.values():
        assert {s for g in spec_.core for s in g[:1]} | set(spec_.big) | set(spec_.saves) <= set(specs.COOLDOWNS)


# ---- what's said ----------------------------------------------------------------

def test_compared_with_their_own_earlier_tries():
    before = pulls(3, ROGUE)
    m = PullMaker(9, 3_000_000, 120, left=20).usual()
    m.events["buffs"] = [e for e in m.events["buffs"] if e["abilityGameID"] != SND]
    m.aura("buffs", ROGUE, ROGUE, SND, 0, 60)
    for e in m.events["damage"]:
        e["amount"] = 1500
    text = said(played(m, ROGUE), before)
    assert text.startswith("**Ancient of Decay** · try 4, boss at 20% · 2:00 · the raid's best try so far")
    assert "50% more damage than your earlier tries, over the same part of the fight." in text
    assert "Slice and Dice up 50% of the time (your earlier tries: 100%)." in text


def test_a_first_try_is_held_against_the_last_raid():
    monday = [(dt.date(2026, 12, 7), pulls(2, ROGUE, boss="Another Boss"))]
    m = PullMaker(1, 9_000_000, 120, kill=True)
    m.usual()
    m.events["buffs"] = []
    m.aura("buffs", ROGUE, ROGUE, SND, 0, 24)
    assert "killed first try" in said(played(m, ROGUE), (), monday)
    assert "Slice and Dice up 20% of the time (your usual on 7 December: 100%)." in said(played(m, ROGUE), (), monday)
    same = [(dt.date(2026, 12, 9), pulls(1, ROGUE))]
    assert "(last time, on Wednesday: 100%)" in said(played(m, ROGUE), (), same)  # the same boss beats a newer night


def test_a_defensive_is_ready_only_if_that_is_certain():
    m = PullMaker(3, 1_000_000, 120).usual().hit(TANK, BREATH, 70, 6000).hit(TANK, MELEE, 71, 2000).die(TANK, 71)
    m.events["casts"] = [e for e in m.events["casts"] if e["sourceID"] != TANK or e["timestamp"] < 1_070_000]
    now = played(m, TANK)
    died = "You died at 1:11 to Rotting Breath and melee hits"
    assert died + "." in said(now)  # never seen them use it: perhaps they don't have it
    used = BEGUN + 1_071_000
    assert f"{died}. Templar's Bulwark was ready: press it when you get low." in said(now, casts={"Templar's Bulwark": [used - 400_000]})
    assert died + "." in said(now, casts={"Templar's Bulwark": [used - 200_000]})  # five minutes at most: not certainly back
    m.events["taken"] = [e for e in m.events["taken"] if e["timestamp"] == 1_071_000]
    assert "was ready" not in said(played(m, TANK), casts={"Templar's Bulwark": [used - 400_000]})  # one blow


def test_what_happens_once_a_pull_is_lost_is_nobodys_fault():
    m = PullMaker(1, 0, 120).usual().die(ROGUE, 60).die(RET, 61).die(PRIEST, 62).hit(TANK, SPORE, 90, 4000).die(TANK, 90, SPORE)
    m.events["casts"] = [e for e in m.events["casts"] if e["timestamp"] < 60_000 or e["sourceID"] == TANK and e["timestamp"] < 90_000]
    text = said(played(m, TANK))
    assert "You lived until the pull was already lost." in text and "Spore" not in text and "died" not in text


def test_too_short_to_judge():
    m = PullMaker(1, 0, 120).usual().die(ROGUE, 20)
    m.events["casts"] = [e for e in m.events["casts"] if e["timestamp"] < 20_000 or e["sourceID"] != ROGUE]
    text = said(played(m, ROGUE), pulls(3, ROGUE))
    assert "You were only up for 20 seconds, too short to judge how you played." in text and "Slice and Dice" not in text


def test_on_dispel_duty_damage_isnt_judged():
    m = PullMaker(9, 3_000_000, 120).usual()
    for t in range(10, 110, 10):
        m.add("dispels", t, "dispel", ROGUE, PRIEST, 1, extraAbilityGameID=MYCOSIS)
    m.events["damage"] = []
    text = said(played(m, ROGUE), pulls(3, ROGUE))
    assert "You dispelled 10 times: that was your job this pull, so your damage isn't judged." in text and "less damage" not in text


def test_healers_running_dry():
    m = PullMaker(1, 0, 120)
    m.usual()
    for e in m.events["casts"]:
        if e["sourceID"] == PRIEST and e["timestamp"] > 60_000:
            e["classResources"] = [{"type": 0, "amount": 500, "max": 6000}]
    assert "You were under 10% mana by 1:01. You used no mana potion or rune." in said(played(m, PRIEST))


def test_a_spec_or_boss_it_hasnt_been_taught_is_said_openly():
    text = said(played(PullMaker(1, 0, 120, boss="Elder Something", kill=True).usual(), RET))
    assert "I haven't been taught Retribution Paladin yet" in text and "I haven't been taught this boss yet" in text
    assert "Nothing stood out" not in text
    assert "haven't been taught" not in said(played(PullMaker(1, 0, 120).usual(), ROGUE))


# ---- bosses -----------------------------------------------------------------------

def test_ancient_of_decay():
    m = PullMaker(1, 0, 120).usual()
    m.add("enemycasts", 30, "cast", BOSS, -1, MYCOSIS_CAST)
    m.aura("mydebuffs", BOSS, ROGUE, MYCOSIS, 30.2, 35)  # the boss's, dispelled
    m.aura("mydebuffs", BOSS, ROGUE, MYCOSIS, 37, 44)  # walked into what the dispel left
    m.hit(ROGUE, SPORE, 60, 2500).hit(ROGUE, BREATH, 70, 900)
    text = "\n".join(t for _, t in performance.read(PullLog(m.saved()), ROGUE).bad)
    assert "You caught Mycosis from a patch on the floor at 0:37, just after your dispel." in text
    assert "Spore Explosion hit you at 1:00 for 2,500." in text
    assert "Rotting Breath caught you at 1:10." in text
    m.hit(TANK, BREATH, 70, 900)
    assert "Breath" not in "".join(t for _, t in performance.read(PullLog(m.saved()), TANK).bad)  # it's the tank's to take
    later = played(PullMaker(5, 2_000_000, 120).usual(), ROGUE)
    assert "No Spore Explosion hit you (it had 2 times on earlier tries)." in said(
        later, [played(m, ROGUE), played(PullMaker(2, 500_000, 120).usual().hit(ROGUE, SPORE, 50, 2000), ROGUE)])


@pytest.mark.parametrize("boss", sorted(bosses.BOSSES))
def test_every_boss_takes_a_quiet_pull(boss):
    for who in (TANK, ROGUE, PRIEST, RET):
        assert not bosses.BOSSES[boss](PullLog(PullMaker(1, 0, 120, boss=boss, kill=True).usual().saved()), who, who == TANK).bad


# ---- a night ------------------------------------------------------------------------

def test_a_night_of_many_tries():
    mine = []
    for i in range(8):
        m = PullMaker(i + 1, i * 300_000, 120, left=60 - i).usual(strikes=4 if i < 4 else 12)
        if i in (1, 2, 5):
            m.hit(TANK, BREATH, 70, 3000).hit(TANK, MELEE, 71, 2000).die(TANK, 71)
            m.events["casts"] = [e for e in m.events["casts"] if e["sourceID"] != TANK or e["timestamp"] - m.start < 70_000]
        mine.append(played(m, TANK))
    (note,) = performance.night(mine, Cooldowns(mine, {"Templar's Bulwark": [BEGUN - 900_000]}), [p for p, _ in mine], lambda now: None)
    text = note.text()
    assert text.startswith("**Ancient of Decay** · 8 tries, best 53%")
    assert "more often in the second half of the night." in text
    assert ("You died 3 times while the pull could still be won. In 3 of them Rotting Breath and another hit landed within "
            "4 seconds. Templar's Bulwark was ready for 3 of the 3.") in text


def test_a_cooldown_is_the_shortest_gap_shown():
    cd = Cooldowns([], {"Templar's Bulwark": [0, 246_000, 600_000, 601_000]})
    assert cd.seconds("Templar's Bulwark") == 246  # the two a second apart: something reset it
    assert cd.seconds("Shield Wall") == 900
    assert cd.back("Templar's Bulwark", 300_000) == 492_000 and cd.back("Templar's Bulwark", -1) is None


def test_nothing_after_the_pull_was_lost_is_judged():
    """Three of four dead at 1:00: the rogue, who lives on to 2:00, is judged on the first minute."""
    maker = PullMaker(1, 0, 120)
    maker.cast(ROGUE, SINISTER, *range(1, 120, 3)).aura("buffs", ROGUE, ROGUE, SND, 0, 60)
    for t in range(1, 120, 3):
        maker.add("damage", t, "damage", ROGUE, 50, SINISTER, amount=1000)
    for who in (TANK, PRIEST, RET):
        maker.die(who, 60)
    for t in (30, 90, 100):
        maker.hit(ROGUE, BREATH, t, 500).add("dispels", t, "dispel", ROGUE, TANK, MYCOSIS)
    pull, n = played(maker, ROGUE)
    assert pull.lost == 60_000 and n.alive == 60_000 and n.up["Slice and Dice"] == 100 and n.dispels == 1
    assert "Rotting Breath caught you at 0:30." in n.bad[0][1]
    longer = played(PullMaker(2, 200_000, 120).usual(), ROGUE)
    assert performance._ratio((pull, n), longer) == 1  # the same over the minute that counted


def test_spells_that_share_a_cooldown_count_together():
    """Only Multi-Shot pressed, and the group is Aimed Shot or Multi-Shot."""
    n = Numbers(spec="Marksmanship Hunter", life=[[0, 69_000]], used={"Multi-Shot": list(range(0, 69_000, 6900))})
    uses, room = performance._pace(n, ("Aimed Shot", "Multi-Shot"), Cooldowns([]))
    assert uses == 10 and round(room) == 11
    assert all(s in performance.TIMED for spec in specs.SPECS.values() for group in spec.core for s in group)


def test_what_was_pressed_after_the_wipe_is_no_advice():
    pull = Pull("h", "c", 1, "Nobody Known", 1_000_000_000, 120_000, False, 50, 60_000)
    n = Numbers(cls="Druid", spec="Restoration Druid", life=[[0, 60_000]], low_mana=20_000, used={"Innervate": [90_000]})
    cd, bad = Cooldowns([], {"Innervate": [pull.start - 3_600_000]}), []
    performance._mana((pull, n), cd, bad)
    assert "Innervate was ready and went unused" in bad[0][1] and "1:30" not in bad[0][1]
    bad.clear()
    performance._big((pull, n), ("Innervate",), cd, bad)  # ready all through, and pressed only once it was over
    assert not any("1 use" in line for _, line in bad)
    maker = PullMaker(1, 0, 120, boss="Khalith the Dreadspinner").usual()
    for who in (TANK, PRIEST, RET):
        maker.die(who, 60)
    maker.add("mydebuffs", 90, "applydebuff", BOSS, ROGUE, 1308207)
    assert bosses.khalith(PullLog(maker.saved()), ROGUE, False).chased == 0
