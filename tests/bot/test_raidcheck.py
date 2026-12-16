"""The raid check's sums and advice."""
import datetime as dt
import io

from PIL import Image

from bot import raidcheck, raidpicture
from bot.raidcheck import Aura, Boss, Pull, Raid, uptime

SHOUT = ("Demoralizing Shout", "Demoralizing Roar")


def on(at, spell="Demoralizing Shout", source="1"):
    return Aura(at, True, spell, "boss", source)


def off(at, spell="Demoralizing Shout", source="1"):
    return Aura(at, False, spell, "boss", source)


def test_uptime():
    assert uptime([on(10), on(15), off(30)], SHOUT, "boss", 0, 100) == 20
    assert uptime([on(90)], SHOUT, "boss", 0, 100) == 10  # still up at the end
    assert uptime([off(25)], SHOUT, "boss", 0, 100) == 25  # on since before the pull
    assert uptime([on(10), on(20, "Demoralizing Roar", "2"), off(30), off(50, "Demoralizing Roar", "2")],
                  SHOUT, "boss", 0, 100) == 40  # two at once count once
    assert uptime([on(10), off(30)], SHOUT, "an add", 0, 100) == 0
    assert uptime([], SHOUT, "boss", 0, 100) == 0


def raid(pulls, **classes):
    return Raid("Hyjal Summit", dt.date(2026, 12, 14), {k.replace("_", " "): v for k, v in classes.items()}, pulls)


def pull(start=0, length=100_000, **kw):
    return Pull("Ancient of Decay", start, start + length, enemies={"boss": "Ancient of Decay"}, **kw)


def test_a_debuff_is_asked_for_only_with_a_class_that_brings_it():
    c = raidcheck.check(raid([pull(players=["Apex"], debuffs=[on(0), off(40_000)])], Apex="Warrior"))
    assert [d.label for d in c.debuffs] == ["Thunder Clap", "Demo Shout or Roar", "Sunder or Expose Armor"]
    assert c.bosses[0].uptime("Demo Shout or Roar") == 40
    assert raidcheck.to_fix(c)[:2] == ["**Thunder Clap**: up 0% on Ancient of Decay. It slows the boss's attacks.",
                                       "**Demo Shout or Roar**: up 40% on Ancient of Decay. It makes the boss hit softer."]


def test_resets_are_left_out_and_pulls_of_a_boss_add_up():
    c = raidcheck.check(raid([pull(length=19_000), pull(50_000, left=30.4), pull(200_000, left=5.2), pull(400_000, kill=True)]))
    assert (c.bosses[0].pulls, c.bosses[0].length, c.bosses[0].result) == (3, 300_000, "killed after 2 wipes")
    assert Boss("x", pulls=22, best=5.2).result == "22 wipes, best 5%"
    assert raidcheck.check(raid([pull(length=5_000)])).bosses == []


def died(at, name, *lost):
    return dict(deaths=[(at, name)], buffs=[Aura(at + 20, False, s, name) for s in lost])


def test_raid_buffs_are_read_from_what_falls_off_at_a_death():
    pulls = [pull(i * 200_000, players=["Moo"], **died(i * 200_000 + 50_000, "Moo", "Prayer of Fortitude", *more))
             for i, more in enumerate([("Mark of the Wild",)] * 3 + [()] * 3)]
    pulls.append(pull(2_000_000, players=["Moo"], **died(2_050_000, "Moo")))  # out of the log's sight: says nothing
    c = raidcheck.check(raid(pulls, Moo="Hunter", Az="Priest", Dec="Druid"))
    assert c.deaths == 6
    assert c.buffs["Fortitude"] == (6, 6) and c.buffs["Mark of the Wild"] == (3, 6)
    assert "Arcane Intellect" not in c.buffs  # no mage to ask


HOUR = 3_600_000


def flasks(worn, at_pull=(), deaths=(), starts=(0, HOUR, 2 * HOUR, 3 * HOUR)):
    """In how many pulls (one an hour) a raider whose flasks and elixirs came and went like this is seen with one."""
    pulls = [pull(t, players=["Slim"], at_pull={"Slim": set(at_pull)},
                  deaths=[(d, "Slim") for d in deaths if t <= d <= t + 100_000]) for t in starts]
    r = raid(pulls, Slim="Warrior")
    r.worn = [Aura(at, on, spell, "Slim") for at, on, spell in worn]
    return raidcheck.check(r).raiders[0].flask


def test_a_flask_the_game_doesnt_list_counts_from_when_it_runs_out():
    accuracy = "Flask of Natural Accuracy"
    assert flasks([(2 * HOUR - 60_000, False, accuracy)]) == 2  # drunk before the log began, as Slim Wadey's was
    assert flasks([(2 * HOUR - 60_000, False, accuracy)], deaths=[50_000, HOUR + 50_000]) == 2  # it outlasts deaths
    assert flasks([(HOUR - 5, True, accuracy)]) == 2  # put on in the log's sight, for its two hours
    assert flasks([(HOUR - 5, True, accuracy), (2 * HOUR - 5, False, accuracy)]) == 1
    assert flasks([(50_000, False, accuracy), (2 * HOUR + 50_000, False, accuracy)]) == 3  # two, one after the other
    assert flasks([(2 * HOUR - 60_000, False, accuracy)], at_pull=["Supreme Power"]) == 4


def test_an_elixir_lasts_an_hour_and_not_past_a_death():
    phalanx, half = "Elixir of the Phalanx", HOUR // 2
    starts = (0, half // 2, half)
    assert flasks([(half + 50_000, False, phalanx)], starts=starts) == 3
    assert flasks([(half + 50_000, False, phalanx)], starts=starts, deaths=[50_000]) == 2  # so drunk after that death
    assert flasks([(half + 50_000, False, phalanx)], starts=starts, deaths=[half + 50_020]) == 3  # it fell off because of this one


def test_nobody_is_called_out_over_flasks_or_food():
    pulls = [pull(i * 200_000, players=["Moo"], at_pull={"Moo": set()},
                  **died(i * 200_000 + 50_000, "Moo", "Prayer of Fortitude")) for i in range(9)]
    said = " ".join(raidcheck.to_fix(raidcheck.check(raid(pulls, Moo="Druid"))))
    assert "potion" in said and "flask" not in said.lower() and "food" not in said.lower()


def test_what_counts_as_what():
    assert raidcheck.is_flask("Supreme Power") and raidcheck.is_elixir("Elixir of the Mongoose")
    assert not raidcheck.is_elixir("Noggenfogger Elixir") and not raidcheck.is_elixir("Agility")
    assert raidcheck.is_potion("Major Healthstone") and raidcheck.is_potion("Frenzy Potion")
    assert not raidcheck.is_potion("Replenish Mana")  # a mage's mana gem


def test_names_with_accents_are_drawn():
    def picture(name):
        return raidpicture.raiders(raidcheck.check(raid([pull(players=[name])])))[0]
    assert picture("Hook\u00e0h") != picture("Hook\u00e5h")  # two empty boxes would look the same


def test_pictures():
    classes = {f"Raider {i}": "Mage" for i in range(40)}
    pulls = [Pull(f"Grand Widow Faerlina the Boss Number {i}", i * 200_000, i * 200_000 + 100_000, players=list(classes),
                  at_pull={n: {"Well Fed"} for n in classes}) for i in range(6)]
    pulls[0].debuffs = [on(0, "Curse of the Elements")]
    pulls[0].enemies = {"boss": "x"}
    c = raidcheck.check(Raid("Naxxramas", dt.date(2026, 12, 14), classes, pulls))
    bosses, raiders = raidpicture.bosses(c), raidpicture.raiders(c)
    assert (len(bosses), len(raiders)) == (2, 2)  # four bosses, 25 raiders to a picture
    for png in bosses + raiders:
        assert Image.open(io.BytesIO(png)).width == raidpicture.WIDTH
