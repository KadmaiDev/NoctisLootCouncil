"""The game's own combat log (WoWCombatLog-*.txt, made by /combatlog) as a raid for the raid check.

One line an event: the time, two spaces, the event's name and its fields, texts in quotes:

  12/14/2026 20:15:01.123  SPELL_AURA_APPLIED,Player-1-A,"Niko Tin",0x512,0x0,Creature-0-..,"Ancient of Decay",0xa48,0x0,6343,"Thunder Clap",0x1,DEBUFF

A raid night is millions of lines, so it's read as a stream and only the few kinds that matter are
taken apart. Unlike Warcraft Logs, the file also holds what happened between the pulls: flasks drunk
and blessings cast before one are known from the moment they were seen.

Written to the format the modern client documents and uses; WoW: Forever's has not been tried yet.
"""
from __future__ import annotations

import csv
import datetime as dt
import gzip
import io
import re
import zipfile
from typing import BinaryIO, Iterable, Iterator

from . import raidcheck, rules
from .raidcheck import Aura, Pull, Raid

MAX_TEXT = 4 << 30  # bytes of text read from one file: several raid nights, and an end to a zip bomb
MAX_LINE = 1 << 17  # a longer one comes in pieces, which no longer look like events
LOOK_AT = 200  # a file whose first lines hold no event isn't a combat log

_STAMP = re.compile(r"(\d{1,2})/(\d{1,2})(?:/(\d{4}))? (\d\d):(\d\d):(\d\d)\.(\d{1,6})(?:[+-]\d[\d.:]*)?  (\w+)")
_AURAS = {"SPELL_AURA_APPLIED": True, "SPELL_AURA_REFRESH": True, "SPELL_AURA_APPLIED_DOSE": True,
          "SPELL_AURA_REMOVED": False}
_WANTED = {*_AURAS, "SPELL_CAST_SUCCESS", "UNIT_DIED", "COMBATANT_INFO", "ENCOUNTER_START", "ENCOUNTER_END", "ZONE_CHANGE"}
_LISTED_AURA = re.compile(r"[A-Z]\w+-[0-9A-Fa-f-]+,(\d+)")  # COMBATANT_INFO's: who cast it, the spell
_SPEC = re.compile(r",(\d+),\[")  # its last number before the talents

# WoW: Forever's one "specialization" a class, which is all COMBATANT_INFO says about the class.
CLASSES = {1482: "Mage", 1484: "Druid", 1485: "Hunter", 1486: "Paladin", 1487: "Priest", 1488: "Rogue", 1489: "Shaman",
           1490: "Warlock", 1491: "Warrior"}


class LogError(Exception):
    """Why a file couldn't be read, worded for the officer who posted it."""


def is_log_name(filename: str) -> bool:
    """Whether an attachment could be a combat log: by its name if it's plain text, any archive."""
    name = filename.lower()
    return name.endswith((".zip", ".gz")) or (name.endswith(".txt") and "combatlog" in name.replace("_", "").replace("-", ""))


def lines_of(file: BinaryIO, filename: str) -> Iterator[str]:
    """The text lines of a log, unpacked if it's a .zip (its largest .txt) or a .gz."""
    name = filename.lower()
    try:
        if name.endswith(".zip"):
            archive = zipfile.ZipFile(file)
            texts = [i for i in archive.infolist() if i.filename.lower().endswith(".txt")]
            if not texts:
                raise LogError(f"There's no .txt in {filename}.")
            raw: BinaryIO = archive.open(max(texts, key=lambda i: i.file_size))  # type: ignore[assignment]
        else:
            raw = gzip.open(file) if name.endswith(".gz") else file  # type: ignore[assignment]
        size = 0
        text = io.TextIOWrapper(raw, encoding="utf-8", errors="replace")
        while line := text.readline(MAX_LINE):
            size += len(line)
            if size > MAX_TEXT:
                raise LogError(f"{filename} is too long to read: give me one raid night at a time.")
            yield line
    except (zipfile.BadZipFile, gzip.BadGzipFile, EOFError, NotImplementedError, RuntimeError, OSError) as exc:
        raise LogError(f"I can't unpack {filename}: it's damaged, or it has a password.") from exc


def _fields(line: str) -> list[str]:
    return next(csv.reader([line]))


class _Reader:
    def __init__(self, today: dt.date):
        self.today = today
        self.names: dict[str, str] = {}  # a player's GUID -> name
        self.classes: dict[str, str] = {}
        self.spells: dict[int, str] = {}  # names of the buffs that matter, as the log gives them
        self.on: dict[str, set[str]] = {}  # GUID -> those buffs, as seen since the log began
        self.listed: list[tuple[Pull, str, set[int]]] = []  # named at the end, when all names are in
        self.pulls: list[Pull] = []
        self.worn: list[Aura] = []  # flasks and elixirs coming and going, all night
        self.pull: Pull | None = None
        self.zone = ""
        self.last_at = 0

    def at(self, m: re.Match[str]) -> int:
        """Milliseconds since the epoch, taking the log's local time as UTC: only differences count."""
        month, day, year, hour, minute, second, fraction = m.groups()[:7]
        when = dt.datetime(int(year or self.today.year), int(month), int(day), int(hour), int(minute), int(second),
                           tzinfo=dt.timezone.utc)
        if not year and when.date() > self.today + dt.timedelta(days=1):
            when = when.replace(year=when.year - 1)  # December's log, posted in January
        return int(when.timestamp()) * 1000 + int(fraction.ljust(3, "0")[:3])

    def player(self, guid: str, name: str) -> bool:
        if not guid.startswith("Player-"):
            return False
        if name and guid not in self.names:
            self.names[guid] = name.split("-")[0]
        return True

    def take(self, m: re.Match[str], line: str) -> None:
        event, at = m[8], self.at(m)
        self.last_at = at
        f = _fields(line[m.start(8):].rstrip("\r\n"))
        if event in _AURAS:
            self.aura(at, _AURAS[event], f)
        elif event == "ENCOUNTER_START":
            self.end(at)
            self.pull = Pull(boss=f[2], start=at, end=at)
            self.pulls.append(self.pull)
        elif event == "ENCOUNTER_END":
            if self.pull is not None:
                self.pull.kill = f[5] == "1"
            self.end(at)
        elif event == "ZONE_CHANGE":
            if not self.pulls:
                self.zone = f[2]
        elif self.pull is None:
            return
        elif event == "COMBATANT_INFO":
            self.combatant(f[1], line)
        elif event == "UNIT_DIED":
            if self.player(f[5], f[6]) and f[-1] != "1":  # 1: only looks dead (Feign Death)
                self.pull.deaths.append((at, f[5]))
        elif event == "SPELL_CAST_SUCCESS" and self.player(f[1], f[2]) and raidcheck.is_potion(f[10]):
            self.pull.used.append(f[1])

    def aura(self, at: int, on: bool, f: list[str]) -> None:
        source, target, number = f[1], f[5], int(f[9])
        spell = raidcheck.NAMED.get(number, f[10])
        self.player(source, f[2])
        if self.player(target, f[6]):
            if not raidcheck.is_kept_buff(spell):
                return
            self.spells[number] = spell
            has = self.on.setdefault(target, set())
            has.add(spell) if on else has.discard(spell)
            if raidcheck.is_drunk(spell):
                self.worn.append(Aura(at, on, spell, target, source))
            if self.pull is not None:
                self.pull.buffs.append(Aura(at, on, spell, target, source))
        elif self.pull is not None and spell in raidcheck.DEBUFF_SPELLS:
            self.pull.enemies[target] = f[6]
            self.pull.debuffs.append(Aura(at, on, spell, target, source))

    def combatant(self, guid: str, line: str) -> None:
        self.pull.players.append(guid)
        spec = _SPEC.search(line)
        if spec and int(spec[1]) in CLASSES:
            self.classes[guid] = CLASSES[int(spec[1])]
        self.pull.at_pull[guid] = set(self.on.get(guid, ()))
        own = line.find(guid) + len(guid)
        self.listed.append((self.pull, guid, {int(i) for i in _LISTED_AURA.findall(line, own)}))

    def end(self, at: int) -> None:
        if self.pull is not None:
            self.pull.end = at
            self.pull = None

    def raid(self) -> Raid:
        self.end(self.last_at)  # the log stops in the middle of a pull
        for pull, guid, ids in self.listed:
            pull.at_pull[guid] |= {name for i in ids if (name := self.spells.get(i) or LISTED.get(i))}

        def name(guid: str) -> str:
            return self.names.get(guid, guid)

        for p in self.pulls:
            p.players = [name(g) for g in p.players]
            p.at_pull = {name(g): spells for g, spells in p.at_pull.items()}
            p.buffs = [a._replace(target=name(a.target)) for a in p.buffs]
            p.deaths = [(at, name(g)) for at, g in p.deaths]
            p.used = [name(g) for g in p.used]
        return Raid(title=self.zone or (self.pulls[0].boss if self.pulls else "Raid"),
                    night=rules.night_of((self.pulls[0].start if self.pulls else self.last_at) // 1000, dt.timezone.utc),
                    pulls=self.pulls, worn=[a._replace(target=name(a.target)) for a in self.worn],
                    classes={name(g): c for g, c in self.classes.items()})


def read(lines: Iterable[str], today: dt.date) -> Raid:
    """The raid in a combat log. `today` dates the lines of clients that leave out the year."""
    reader = _Reader(today)
    found = False
    for n, line in enumerate(lines):
        m = _STAMP.match(line)
        if m is None:
            if not found and n >= LOOK_AT:
                break
            continue
        found = True
        if m[8] in _WANTED:
            try:
                reader.take(m, line)
            except (IndexError, ValueError, StopIteration, csv.Error):
                continue  # a line cut short: the game crashed, or the file was still being written
    if not found:
        raise LogError("That doesn't look like a combat log: it should be the game's WoWCombatLog file, or a .zip of it.")
    raid = reader.raid()
    if not raid.pulls:
        raise LogError("There are no boss pulls in that combat log.")
    return raid


# COMBATANT_INFO gives numbers only. A buff nobody put on while the log ran has its name from here:
# WoW: Forever's, as Warcraft Logs names them.
LISTED = {
    **raidcheck.NAMED,
    7844: "Fire Power", 11334: "Greater Agility", 11348: "Greater Armor", 11390: "Arcane Elixir",
    11405: "Greater Strength", 11474: "Shadow Power", 17038: "Winterfall Firewater", 17538: "Elixir of the Mongoose",
    17539: "Greater Arcane Elixir", 17626: "Flask of the Titans", 17627: "Distilled Wisdom", 17628: "Supreme Power",
    1250920: "Elixir of the Phalanx", 1250926: "Greater Cleric's Elixir", 1250931: "Elixir of Greater Fortitude",
    1250940: "Elixir of the Owl", 1250944: "Lesser Mageblood Elixir", 1250948: "Greater Mageblood Elixir",
    1293740: "Flask of Natural Accuracy", 1293741: "Flask of Natural Aggression", 1293742: "Flask of Natural Precision",
    **dict.fromkeys((1248406, 1248420, 1248421, 1248422, 1249519, 1249520, 1249926, 1249927), "Well Fed"),
}
