"""Personal raid summaries: reading a pull, and what's said about it."""
from __future__ import annotations

import dataclasses
import datetime as dt
import json
from collections import Counter

import pytest

from bot import bosses, performance, specs
from bot.performance import Cooldowns, Numbers, Pull
from bot.pulllog import PullLog, merged, spell_name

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


def test_a_spells_rank_in_its_name_changes_nothing():
    """Warcraft Logs names spells 'Holy Strike (Rank 8)' in some answers and 'Holy Strike' in others."""
    assert spell_name("Holy Strike (Rank 8)") == "Holy Strike" and spell_name(None) == ""
    assert spell_name("Feral Charge (Bear)") == "Feral Charge (Bear)"
    saved = PullMaker(1, 0, 120).usual().saved()
    ranked = {**saved, "abilities": [{**a, "name": a["name"] + " (Rank 8)"} for a in saved["abilities"]]}
    for who in (TANK, ROGUE, PRIEST, RET):
        assert performance.read(PullLog(ranked), who) == performance.read(PullLog(saved), who)
    assert len(performance.read(PullLog(ranked), TANK).used["Holy Strike"]) == 10


def test_a_spec_is_what_was_played():
    def spec(cls, shown="", **cast):
        return specs.spec_of(cls, Counter({k.replace("_", " "): v for k, v in cast.items()}), shown)
    assert spec("Druid", Lacerate=30, Rake=4) == "Feral Druid (bear)" and spec("Druid", Rake=30) == "Feral Druid (cat)"
    assert spec("Paladin", Holy_Shield=4, Flash_of_Light=9) == "Protection Paladin"
    assert spec("Paladin", Seal_of_Command=20, Holy_Strike=20) == "Retribution Paladin"
    assert spec("Rogue", "Rogue-Combat") == "Combat Rogue"  # the casts don't say, Warcraft Logs does
    assert spec("Mage", "Mage") == ""
    assert spec("Warlock", Searing_Pain=60, Immolate=14, Soul_Fire=8) == "Demonology Warlock"
    assert spec("Warlock", Incinerate=30, Conflagrate=12, Immolate=20) == "Destruction Warlock"
    assert spec("Hunter", Strider_Kick=30, Mongoose_Bite=20, Summon_Hawk=36) == "Survival Hunter"
    assert spec("Hunter", Summon_Hawk=25, Bestial_Wrath=3, Raptor_Strike=1) == "Beast Mastery Hunter"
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
    assert "Slice and Dice up 50% of the time (earlier tries: 100%)." in text


def test_a_first_try_is_held_against_the_last_raid():
    monday = [(dt.date(2026, 12, 7), pulls(2, ROGUE, boss="Another Boss"))]
    m = PullMaker(1, 9_000_000, 120, kill=True)
    m.usual()
    m.events["buffs"] = []
    m.aura("buffs", ROGUE, ROGUE, SND, 0, 24)
    assert "killed first try" in said(played(m, ROGUE), (), monday)
    assert "Slice and Dice up 20% of the time (usual: 100%)." in said(played(m, ROGUE), (), monday)
    same = [(dt.date(2026, 12, 9), pulls(1, ROGUE))]
    assert "(last time: 100%)" in said(played(m, ROGUE), (), same)  # the same boss beats a newer night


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


def test_a_spec_or_boss_it_hasnt_been_taught_is_said_openly(monkeypatch):
    monkeypatch.delitem(specs.SPECS, "Retribution Paladin")
    monkeypatch.setitem(specs.UNTAUGHT, "Retribution Paladin", specs.DAMAGE)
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


def on(boss: str, m: PullMaker, who: int, tank: bool = False) -> bosses.Said:
    return bosses.BOSSES[boss](PullLog(m.saved()), who, tank)


def lines_of(some: list) -> str:
    return "\n".join(text for _, text in some)


def ticks(m: PullMaker, who: int, spell: int, a: int, b: int, every: int = 1, amount: int = 500) -> PullMaker:
    for t in range(a, b, every):
        m.hit(who, spell, t, amount)
    return m


def test_standing_in_something_counts_from_a_few_seconds():
    miasma = PullMaker(1, 0, 120, boss="Gharalis the Abyssal").hit(ROGUE, 1263738, 20, 800)
    assert not on("Gharalis the Abyssal", miasma, ROGUE).bad  # one hit on the way out
    ticks(miasma, ROGUE, 1263738, 50, 54)
    ticks(miasma, ROGUE, 1263738, 80, 83)
    said = on("Gharalis the Abyssal", miasma, ROGUE)
    assert "You stood in the acid of Rotting Spit for 7 seconds in all, at 0:50 and 1:20 (3,500 damage)." in lines_of(said.bad)
    ticks(miasma, PRIEST, 1263738, 30, 33).die(PRIEST, 32, 1263738)
    said = on("Gharalis the Abyssal", miasma, PRIEST)
    assert "from 0:30, and it killed you (1,500 damage)" in lines_of(said.bad) and said.killed


def test_a_tanks_own_job_isnt_held_against_them():
    for boss, spell, every, seconds in (("Time-Lost Battalion", 1313148, 1, 5), ("Council of Thorns", 1289130, 3, 15),
                                        ("Tracker Stillwind", 1289053, 1, 4)):
        m = ticks(ticks(PullMaker(1, 0, 120, boss=boss), TANK, spell, 20, 20 + seconds, every), ROGUE, spell, 20, 20 + seconds, every)
        assert on(boss, m, ROGUE).bad and not on(boss, m, TANK, tank=True).bad, boss


def test_a_bolt_that_jumped_needs_two():
    m = PullMaker(1, 0, 120, boss="Elder Tangleclaw").hit(ROGUE, 1302131, 20, 900)
    assert not on("Elder Tangleclaw", m, ROGUE).bad
    m.hit(ROGUE, 1302131, 40, 900).hit(PRIEST, 1302131, 40.1, 700)
    assert "Chain Lightning hit you at 0:40 for 900." in lines_of(on("Elder Tangleclaw", m, ROGUE).bad)


def test_a_wild_spirit_is_told_apart_from_someone_elses():
    boss, fixate, detonate = "The Wild King", 1327369, 1269508
    m = PullMaker(1, 0, 120, boss=boss)
    for who, at, spirit in ((ROGUE, 20, 1), (PRIEST, 30, 2)):
        m.add("mydebuffs", at, "applydebuff", BOSS, who, fixate, sourceInstance=spirit)
    for who in (ROGUE, RET):
        m.add("taken", 28, "damage", BOSS, who, detonate, amount=3000, sourceInstance=1)
    assert "The Wild Spirit after you reached you at 0:28 and detonated, with someone else in it." in lines_of(on(boss, m, ROGUE).bad)
    assert "Detonate hit you at 0:28 for 3,000. That was a Wild Spirit reaching someone beside you" in lines_of(on(boss, m, RET).bad)
    assert lines_of(on(boss, m, PRIEST).good) == "A Wild Spirit came after you once and never reached you"
    assert not on(boss, m.die(PRIEST, 35), PRIEST).good


def test_out_with_a_bang_is_whose_it_was():
    boss, mark, bang = "Ravus and Darlissa", 1292397, 1292406
    m = PullMaker(1, 0, 120, boss=boss).aura("mydebuffs", BOSS, ROGUE, mark, 20, 26).hit(ROGUE, bang, 26, 1800)
    assert lines_of(on(boss, m, ROGUE).good) == "You carried Out With a Bang once and nobody else got hit"
    m.aura("mydebuffs", BOSS, ROGUE, mark, 50, 56).hit(ROGUE, bang, 56, 1800).hit(PRIEST, bang, 56, 1700)
    said = on(boss, m, ROGUE)
    assert "Out With a Bang went off on you at 0:56 with someone else in it." in lines_of(said.bad) and not said.good
    assert "It was on someone else" in lines_of(on(boss, m, PRIEST).bad)


def test_mark_of_doom_dispelled_at_once_is_nobodys_to_carry_away():
    boss, doom, burst = "Umbrinoth", 1295704, 1296053
    for held, who, tank, blamed in ((5, RET, False, True), (2, RET, False, False), (5, TANK, True, False)):
        m = PullMaker(1, 0, 120, boss=boss).aura("mydebuffs", BOSS, who, doom, 20, 20 + held)
        m.hit(who, burst, 20 + held, 1500).hit(ROGUE, burst, 20 + held, 1600)
        said = on(boss, m, who, tank)
        assert bool(said.bad) is blamed and not said.good
        assert "keep 5 yards away from whoever has it" in lines_of(on(boss, m, ROGUE).bad)


def test_what_caught_most_of_the_raid_is_nobodys_fault():
    m = PullMaker(1, 0, 120, boss="Umbrinoth")
    for who in (TANK, ROGUE, PRIEST):
        m.hit(who, 1296425, 30, 2000)
    assert not on("Umbrinoth", m, ROGUE).bad
    m.hit(ROGUE, 1296425, 60, 2000)
    assert "Phase Explosion hit you at 1:00 for 2,000." in lines_of(on("Umbrinoth", m, ROGUE).bad)


def test_a_second_arcane_orb_while_vulnerable():
    boss, soak, vulnerable = "Del'lynar Songwood", 1295764, 1298674
    m = PullMaker(1, 0, 120, boss=boss).hit(ROGUE, soak, 20, 900).aura("mydebuffs", BOSS, ROGUE, vulnerable, 20, 50)
    m.hit(ROGUE, soak, 60, 900)
    assert lines_of(on(boss, m, ROGUE).good) == "You took a charge off the Arcane Orb twice"
    m.hit(ROGUE, soak, 45, 4600)
    said = on(boss, m, ROGUE)
    assert "You stepped into an Arcane Orb at 0:45 while still Vulnerable" in lines_of(said.bad) and not said.good
    assert not on(boss, m, ROGUE, tank=True).bad


def test_how_far_power_overwhelming_may_go_depends_on_where_they_stand():
    """The officers' word: 18 to 20, slightly more for healers and ranged."""
    def rode(who: int, stacks: int):
        m = PullMaker(1, 0, 120, boss="Well of Sorrow").usual().add("mydebuffs", 10, "applydebuff", BOSS, who, 1293537)
        for n in range(2, stacks + 1):
            m.add("mydebuffs", 10 + n, "applydebuffstack", BOSS, who, 1293537, stack=n)
        return on("Well of Sorrow", m.add("mydebuffs", 60, "removedebuff", BOSS, who, 1293537), who)
    assert lines_of(rode(ROGUE, 20).good) and lines_of(rode(PRIEST, 23).good)
    assert not rode(ROGUE, 22).good and not rode(ROGUE, 22).bad  # neither worth praise nor a warning
    assert "Clear it at 18 to 20." in lines_of(rode(ROGUE, 23).bad)
    assert "Clear it at 18 to 20, or slightly more at range." in lines_of(rode(PRIEST, 26).bad)


def test_every_boss_of_a_fight_is_one_to_keep_debuffs_on():
    """The Council of Thorns: the one a shaman looked after took 2% of the raid's damage."""
    m = PullMaker(1, 0, 100).add("damage", 5, "damage", ROGUE, BOSS, SINISTER, amount=98_000)
    saved = m.add("damage", 6, "damage", ROGUE, 61, SINISTER, amount=2000).add("damage", 7, "damage", ROGUE, 62, SINISTER, amount=2000).saved()
    npc = {"type": "NPC", "petOwner": None, "gameID": 8, "icon": ""}
    saved["actors"] = [*saved["actors"], {"id": 61, "name": "Elder Two", "subType": "Boss", **npc}, {"id": 62, "name": "Add", "subType": "NPC", **npc}]
    assert PullLog(saved).targets == {BOSS, 61}


def test_a_channel_is_one_press():
    """Penance is logged as a cast for every pulse."""
    assert performance._pressed([0, 1000, 2000, 12_000, 13_000, 14_000], specs.CHANNELS["Penance"]) == [0, 12_000]
    assert performance._pressed([0, 1000], 0) == [0, 1000]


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


# ---- personal bests ----------------------------------------------------------------

def a_kill(dps: int = 500, *, seconds: int = 200, spec: str = "Combat Rogue", boss: str = "Amethrax", n: int = 1, **numbers):
    pull = Pull("h", "c", n, boss, 1_000_000 * n, 1000 * seconds, True, None, None)
    return pull, Numbers(spec=spec, life=[[0, 1000 * seconds]], damage=[dps * seconds], **numbers)


MONDAY, THURSDAY = dt.date(2026, 12, 14), dt.date(2026, 12, 17)


def held(now, *kills) -> list[tuple[str, bool]]:
    return [(r.text, r.best) for r in performance.records(now, [(MONDAY, k) for k in kills], THURSDAY)]


def test_a_kill_is_held_against_their_best_one():
    assert held(a_kill(612)) == [("612 DPS", False)]
    assert held(a_kill(612), a_kill(574), a_kill(540)) == [("Personal best: 612 DPS (before: 574, on Monday)", True)]
    assert held(a_kill(560), a_kill(574), a_kill(540)) == [("560 DPS (best: 574)", False)]
    assert held(a_kill(574), a_kill(574)) == [("574 DPS (level with your best)", False)]
    assert performance.records(a_kill(612), [(THURSDAY, a_kill(500))], THURSDAY)[0].text.endswith("(before: 500, earlier that night)")


def test_only_kills_that_compare_count_for_a_best():
    assert held(a_kill(400), a_kill(900, spec="Fury Warrior"), a_kill(900, dispels=50)) == [("400 DPS", False)]
    assert held(a_kill(400, dispels=50), a_kill(300)) == [
        ("400 DPS (you were busy dispelling, so not compared)", False)]
    pull, n = a_kill(400)
    assert performance.records((dataclasses.replace(pull, kill=False), n), [], THURSDAY) == []
    n.life = [[0, 20_000]]  # dead after 20 seconds
    assert performance.records((pull, n), [], THURSDAY) == []


def test_a_tanks_bests_are_the_block_and_the_damage():
    def tank(dps, cover):
        return a_kill(dps, spec="Protection Paladin", cover=cover)
    assert held(tank(200, 91.2), tank(260, 84.0)) == [
        ("Personal best: Holy Shield up for 91% of hits (before: 84%, on Monday)", True),
        ("200 DPS (best: 260)", False)]
    assert held(tank(200, None)) == [("200 DPS", False)]  # someone else had the boss
    assert held(tank(200, 91.0)) == [("200 DPS", False)]  # the block is among what went well


def test_a_healers_best_is_the_least_overhealing_unless_they_healed_less():
    def healer(over, hps):
        return a_kill(0, spec="Holy Priest", over=over, healed=None if hps is None else hps * 200)
    assert held(healer(15.0, 700), healer(18.2, 720)) == [
        ("700 healing per second", False), ("Personal best: 15% overhealing (before: 18%, on Monday)", True)]
    assert held(healer(5.0, 300), healer(18.0, 700), healer(19.0, 720))[1] == (
        "5% overhealing (you healed less than usual, so not compared)", False)
    assert held(healer(16.0, 700), healer(4.0, 100), healer(18.0, 720))[1][0].startswith("Personal best: 16%")
    assert held(healer(16.0, 700), healer(18.0, None))[1][1]  # from before healing was kept


def test_a_new_best_isnt_said_twice():
    earlier, now = a_kill(400, n=1), a_kill(600, n=2)
    cd = performance.Cooldowns([earlier, now])
    for kills, twice in (([(MONDAY, earlier)], False), ([], True)):
        note = performance.summary(now, performance.Baseline([earlier]), cd, [], [], performance.records(now, kills, THURSDAY))
        assert any("more damage than" in s for s in note.good) is twice


def test_both_of_a_tanks_bests_may_be_one_kill():
    kills = [(MONDAY, a_kill(200, spec="Protection Paladin", cover=80.0)), (THURSDAY, a_kill(210, spec="Protection Paladin", cover=90.0))]
    assert performance.bests(kills)[0].said == [("Holy Shield up for 90% of hits, 210 DPS", "17 Dec, 3:20 kill")]
    kills[0][1][1].cover = 95.0
    assert performance.bests(kills)[0].said == [("Holy Shield up for 95% of hits", "14 Dec, 3:20 kill"), ("210 DPS", "17 Dec, 3:20 kill")]


def test_all_of_someones_bests():
    kills = [(MONDAY, a_kill(400, n=1)), (THURSDAY, a_kill(600, seconds=190, n=2)), (THURSDAY, a_kill(300, boss="Chillhowl", n=3)),
             (THURSDAY, a_kill(0, spec="Holy Priest", over=12.0, healed=100_000, n=4))]
    assert [(b.boss, b.spec, b.kills, b.said) for b in performance.bests(kills)] == [
        ("Amethrax", "Combat Rogue", 2, [("600 DPS", "17 Dec, 3:10 kill")]),
        ("Chillhowl", "Combat Rogue", 1, [("300 DPS", "17 Dec, 3:20 kill")]),
        ("Amethrax", "Holy Priest", 1, [("12% overhealing", "17 Dec, 3:20 kill")])]
