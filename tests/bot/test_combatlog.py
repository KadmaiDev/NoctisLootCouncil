"""Reading the game's combat log file."""
import datetime as dt
import gzip
import io
import zipfile

import pytest

from bot import combatlog, raidcheck
from bot.combatlog import LogError

from .raidlog import raid_night

TODAY = dt.date(2026, 12, 16)


def read(data: bytes, name="WoWCombatLog-121426_200000.txt"):
    return combatlog.read(combatlog.lines_of(io.BytesIO(data), name), TODAY)


def zipped(**files) -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name, text in files.items():
            z.writestr(name.replace("_", "."), text)
    return out.getvalue()


def test_a_raid_night():
    raid = read(raid_night().text().encode())
    assert (raid.title, raid.night, raid.url) == ("Hyjal Summit", dt.date(2026, 12, 14), "")
    assert raid.classes == {"Apex Lykan": "Warrior", "Moogorn Bullring": "Druid", "Azoic Walker": "Priest"}
    assert [(p.boss, p.kill, p.length) for p in raid.pulls] == [("Old Gloomlurker", False, 100_000), ("Old Gloomlurker", True, 100_000)]
    wipe, kill = raid.pulls
    assert wipe.deaths == [(wipe.start + 50_000, "Apex Lykan")] and wipe.used == ["Azoic Walker"]
    assert wipe.at_pull["Moogorn Bullring"] == {"Well Fed"}  # its number, named from our own list
    # The flask went on before the first pull and the game didn't list it at the second: still known.
    assert "Flask of the Titans" in kill.at_pull["Apex Lykan"]
    assert "Power Word: Fortitude" not in kill.at_pull["Apex Lykan"]  # lost in death

    c = raidcheck.check(raid)
    assert c.bosses[0].uptime("Thunder Clap") == 5 and c.bosses[0].uptime("Sunder or Expose Armor") == 50
    assert c.buffs["Fortitude"] == (1, 1)
    apex = next(r for r in c.raiders if r.name == "Apex Lykan")
    assert (apex.pulls, apex.listed, apex.flask, apex.food, apex.deaths) == (2, 2, 2, 0, 1)


def test_the_same_from_a_zip_a_gz_and_lines_without_a_year():
    text = raid_night().text()
    want = raidcheck.check(read(text.encode()))
    assert raidcheck.check(read(zipped(readme_txt="hi", log_txt=text), "raid.zip")) == want
    assert raidcheck.check(read(gzip.compress(text.encode()), "raid.txt.gz")) == want
    assert raidcheck.check(read(raid_night(year=False).text().encode())) == want


def test_a_december_log_posted_in_january():
    raid = combatlog.read(raid_night(year=False).lines, dt.date(2027, 1, 2))
    assert raid.night == dt.date(2026, 12, 14)


def test_a_feigned_death_isnt_one_and_broken_lines_are_passed_over():
    log = raid_night()
    log.pull(500)
    log.die(510, "Moogorn Bullring", feign=True)
    log.add(520, 'SPELL_AURA_APPLIED,Player-6797-0000')
    log.lines.append("12/14/2026 20:09:")  # the log stops in the middle of a line and a pull
    raid = combatlog.read(log.lines, TODAY)
    assert raid.pulls[2].deaths == [] and raid.pulls[2].length == 20_000


def test_an_elixir_and_a_scroll_of_the_same_name_are_told_apart():
    log = raid_night()
    for number, who in ((11328, "Moogorn Bullring"), (8116, "Azoic Walker")):
        log.add(500, f'SPELL_AURA_APPLIED,{log.unit(who)},{log.unit(who)},{number},"Agility",0x1,BUFF')
    log.pull(510)
    had = combatlog.read(log.lines, TODAY).pulls[2].at_pull
    assert "Elixir of Agility" in had["Moogorn Bullring"]
    assert not any(map(raidcheck.is_elixir, had["Azoic Walker"]))


def test_what_isnt_a_combat_log_says_so(monkeypatch):
    with pytest.raises(LogError, match="doesn't look like"):
        read(b"dear diary\n" * 500)
    with pytest.raises(LogError, match="doesn't look like"):
        read(b"")
    with pytest.raises(LogError, match="no boss pulls"):
        read('12/14/2026 20:00:00.000  ZONE_CHANGE,2981,"Hyjal Summit",1\n'.encode())
    with pytest.raises(LogError, match="no .txt"):
        read(zipped(a_exe="x"), "raid.zip")
    for name in ("raid.zip", "raid.gz"):
        with pytest.raises(LogError, match="can't unpack"):
            read(b"not an archive", name)
    monkeypatch.setattr(combatlog, "MAX_TEXT", 1000)
    with pytest.raises(LogError, match="too long"):
        read(zipped(log_txt=raid_night().text()), "raid.zip")


def test_a_line_without_an_end_is_read_in_pieces(monkeypatch):
    monkeypatch.setattr(combatlog, "MAX_LINE", 100)
    assert max(map(len, combatlog.lines_of(io.BytesIO(b"x" * 1000), "a.txt"))) == 100


def test_which_files_are_looked_at():
    for name in ("WoWCombatLog-121426_200000.txt", "wowcombatlog.txt", "raid.zip", "WoWCombatLog.txt.gz"):
        assert combatlog.is_log_name(name), name
    for name in ("notes.txt", "loot.csv", "screenshot.png"):
        assert not combatlog.is_log_name(name), name
