"""Personal raid summaries: what one raider did in one boss pull, against their own earlier pulls. Pure.

`read` turns a saved pull (pulllog.py) into Numbers for a player, small enough to keep for good, so this
raid can be held against the last one. `summary` words a pull from its Numbers and those before it;
`night` words a whole raid. Nobody is ever compared with anyone else, and other raiders aren't named.

What's fair to say was learned from the guild's first logs:

* A pull they were alive for less than JUDGED_MS of isn't judged, and what happens after a third of the
  raid is dead isn't theirs to answer for.
* Damage is compared over the same first stretch of the fight; not at all for someone on dispel duty or
  running from the boss.
* A cooldown is the shortest gap that character has shown. A defensive "was ready" only if we've seen
  them use it, it was certainly back, and it would have helped against what killed them.
* A personal best is of a kill, against their own kills of that boss in that spec. Damage a second for
  damage dealers; for tanks that and their block, since threat is their job too. How much a healer heals
  is up to the raid, so theirs is the least overhealing, on a kill where they healed about as much as usual.
  Damage and healing are Warcraft Logs' own figures (checked against its tables).
* Flasks, food and shared jobs (a curse, Sunder Armor) are left out: the log can't settle them."""
from __future__ import annotations

import dataclasses
import datetime as dt
import statistics
from collections import Counter
from dataclasses import dataclass, field
from typing import Callable, Iterable, Mapping, Sequence

from . import bosses
from .pulllog import MELEE, PullLog, clock
from .specs import CHANNELS, COOLDOWNS, HEALER, PHYSICAL_ONLY, SPECS, TANK, role_of, spec_of

TIMED = (*COOLDOWNS, *dict.fromkeys(s for spec in SPECS.values() for g in spec.core for s in g if s not in COOLDOWNS))

JUDGED_MS = 40_000
BIN_MS = 5_000  # damage is kept in steps of this
DISPELLER_MS = 15_000  # a damage dealer dispelling this often has that for a job
FEW_HITS = 12  # fewer blows than this say nothing about a tank's block
TANK_HITS = 12  # taken this many: they were tanking, whatever their spec
CLEAR = 8  # percentage points before a difference is worth a line
MOST = 2  # lines under each heading
HEALED_ENOUGH = 0.8  # of their usual healing a second, for little overhealing to be a best
MANY = 6  # tries on a boss from which its first and second half are compared
LOW_MANA = 0.1
BLOODTHIRST_COST, HEROIC_STRIKE_COST = 30, 12  # rage; the log has it as it was before paying
MANA_USES = ("Restore Mana", "Dark Rune", "Demonic Rune")


@dataclass
class Numbers:
    """One player in one pull. Times are milliseconds since the pull."""
    spec: str = ""
    cls: str = ""
    tank: bool = False
    life: list[list[int]] = field(default_factory=list)  # alive, until the pull was lost
    up: dict[str, float] = field(default_factory=dict)  # share of the time alive, per cent
    used: dict[str, list[int]] = field(default_factory=dict)  # spells of COOLDOWNS
    cover: float | None = None  # share of the boss's blows taken with the block up
    over: float | None = None  # share of the healing that was too much
    healed: int | None = None  # what wasn't
    dispels: int = 0
    chased: int = 0
    damage: list[int] = field(default_factory=list)  # in steps of BIN_MS
    low_mana: int | None = None  # when it was first nearly gone
    end_mana: float | None = None
    mana_back: int = 0  # potions and runes
    rage: list[int] = field(default_factory=lambda: [0, 0])  # Heroic Strikes that took Bloodthirst's rage, of how many
    deaths: list[dict] = field(default_factory=list)
    good: list[list] = field(default_factory=list)  # the boss's lines, [weight, text]
    bad: list[list] = field(default_factory=list)
    hit_by: dict[str, int] = field(default_factory=dict)
    killed: str = ""

    @property
    def alive(self) -> int:
        return sum(b - a for a, b in self.life)

    @property
    def judged(self) -> bool:
        return self.alive >= JUDGED_MS

    @property
    def role(self) -> str:
        return role_of(self.spec)

    @property
    def dispelling(self) -> bool:
        return self.role not in (HEALER, TANK) and self.dispels >= max(1, self.alive / DISPELLER_MS)

    @property
    def running(self) -> bool:
        return self.role != TANK and self.chased > 0.12 * self.alive

    def alive_until(self, t: int) -> int:
        return sum(max(0, min(b, t) - a) for a, b in self.life)

    @classmethod
    def load(cls, raw: dict) -> Numbers:
        known = {f.name for f in dataclasses.fields(cls)}
        return cls(**{k: v for k, v in raw.items() if k in known})


@dataclass(frozen=True)
class Pull:
    """A boss pull as the database has it."""
    host: str
    code: str
    fight: int
    boss: str
    start: int  # ms since the epoch
    length: int
    kill: bool
    left: float | None  # the boss's health when it ended, per cent
    lost: int | None  # when the raid had lost it
    logged: int = 0  # how long into the log it began

    @property
    def end(self) -> int:
        return self.start + self.length

    @property
    def counted(self) -> int:
        """Until when what someone did mattered."""
        return self.length if self.lost is None else self.lost


Played = tuple[Pull, Numbers]


# ---- reading ---------------------------------------------------------------------

def read(log: PullLog, p: int) -> Numbers:
    actor = log.actors[p]
    cast = Counter(log.spell(e) for e in log.of("casts", p) if e["type"] == "cast")
    n = Numbers(cls=str(actor.get("subType") or ""), life=[list(s) for s in log.playing(p)])
    n.spec = spec_of(n.cls, cast, str(actor.get("icon") or ""))
    blows = [log.when(e) for e in log.of("taken", p)
             if e["abilityGameID"] == MELEE and not log.is_player(e.get("sourceID")) and log.when(e) <= log.counted]
    n.tank = n.role == TANK or len(blows) >= TANK_HITS
    said = bosses.BOSSES[log.boss](log, p, n.tank) if log.boss in bosses.BOSSES else bosses.Said()
    n.good, n.bad = [list(x) for x in said.good], [list(x) for x in said.bad]
    n.hit_by, n.killed, n.chased = said.hit_by, said.killed, said.chased
    n.deaths = [_death(log, p, d) for d in log.of("deaths", p)]
    n.dispels = sum(log.when(e) <= log.counted for e in log.of("dispels", p))
    n.used = {s: _pressed(at, CHANNELS.get(s, 0)) for s in TIMED if (at := log.used(p, s))}
    n.mana_back = sum(t <= log.counted for t in log.used(p, *MANA_USES))
    n.damage = _damage(log, p)
    if not n.judged:
        return n
    spec = SPECS.get(n.spec)
    if spec:
        n.up = {s: round(100 * log.up(p, kind, s) / n.alive, 1)
                for kind, names in (("buffs", spec.buffs), ("debuffs", spec.debuffs)) for s in names}
        if spec.cover and len(blows) >= FEW_HITS:
            spans = log.spans(p, "buffs", spec.cover)
            n.cover = round(100 * sum(any(a <= t <= b + 50 for a, b in spans) for t in blows) / len(blows), 1)
    if n.role == HEALER:
        heals = [e for e in log.of("healing", p) if log.when(e) <= log.counted]
        real, over = sum(e.get("amount", 0) for e in heals), sum(e.get("overheal", 0) for e in heals)
        n.over = round(100 * over / (real + over), 1) if real + over else None
        n.healed = real
    _resources(log, p, n)
    return n


def _pressed(at: list[int], channel: int) -> list[int]:
    """When it was pressed, for a channel the log has as a cast for every pulse."""
    out: list[int] = []
    for t in at:
        if not out or t - out[-1] >= 1000 * channel:
            out.append(t)
    return out


def _damage(log: PullLog, p: int) -> list[int]:
    out = [0] * (log.length // BIN_MS + 1)
    for e in log.of("damage", p):
        if not log.is_player(e.get("targetID")):
            out[min(max(0, log.when(e)) // BIN_MS, len(out) - 1)] += e.get("amount", 0) + e.get("absorbed", 0)
    return out


def _death(log: PullLog, p: int, death: dict) -> dict:
    """When, to what (the biggest of the last five seconds), and how much of it was blows rather than spells."""
    t = log.when(death)
    last = [e for e in log.of("taken", p) if t - 5000 <= log.when(e) <= t + 50 and e.get("amount", 0) > 0]
    by: Counter = Counter()
    for e in last:
        by["melee hits" if e["abilityGameID"] == MELEE else log.spell(e)] += e["amount"]
    whole = sum(by.values())
    top = [name for name, amount in by.most_common(2) if amount >= 0.2 * whole]
    blows = sum(e["amount"] for e in last if e["abilityGameID"] in log.physical)
    killer = log.spells.get(death.get("killingAbilityGameID"), "") or "something the log doesn't name"
    return {"at": t, "to": top or [killer], "physical": round(blows / whole, 2) if whole else 0, "hits": len(last),
            "with": sorted({"melee hits" if e["abilityGameID"] == MELEE else log.spell(e) for e in last
                            if log.when(e) >= t - 4000})}


def _resources(log: PullLog, p: int, n: Numbers) -> None:
    """Mana and rage, which the log has as they were when each spell was cast."""
    thirst = log.used(p, "Bloodthirst")
    for e in log.of("casts", p):
        if e["type"] != "cast" or e.get("resourceActor", 1) != 1:
            continue
        t = log.when(e)
        if t > log.counted:
            break
        for r in e.get("classResources") or []:
            if r["type"] == 0 and r.get("max"):
                n.end_mana = r["amount"] / r["max"]
                if n.low_mana is None and n.end_mana < LOW_MANA:
                    n.low_mana = t
            elif r["type"] == 1 and thirst and log.spell(e) in ("Heroic Strike", "Cleave"):
                waiting = t - max((b for b in thirst if b <= t), default=-9000) > 1000 * COOLDOWNS["Bloodthirst"]
                n.rage[0] += waiting and r["amount"] / 10 < BLOODTHIRST_COST + HEROIC_STRIKE_COST
                n.rage[1] += 1


# ---- cooldowns -------------------------------------------------------------------

class Cooldowns:
    """When a character pressed each spell of COOLDOWNS, in and between the pulls, and how often it could be."""

    def __init__(self, played: Iterable[Played], casts: Mapping[str, Iterable[int]] | None = None):
        at: dict[str, set[int]] = {spell: set(ms) for spell, ms in (casts or {}).items()}
        for pull, n in played:
            for spell, used in n.used.items():
                at.setdefault(spell, set()).update(pull.start + t for t in used)
        self.at = {spell: sorted(ms) for spell, ms in at.items()}

    def seconds(self, spell: str) -> float:
        most = COOLDOWNS[spell]
        at = self.at.get(spell, [])
        gaps = [(b - a) / 1000 for a, b in zip(at, at[1:])]
        return min([most] + [g for g in gaps if g >= most / 2])  # two uses closer than that: something reset it

    def back(self, spell: str, when: int) -> int | None:
        """When it was ready again after its last use before `when` (since the epoch); None: no use seen."""
        before = [t for t in self.at.get(spell, []) if t <= when]
        return before[-1] + int(1000 * self.seconds(spell)) if before else None


# ---- one pull ----------------------------------------------------------------------

@dataclass(frozen=True)
class Baseline:
    """What a pull is held against: their own, always."""
    played: Sequence[Played]
    said: str = "your earlier tries"
    pace: str = "your usual pace"
    same_boss: bool = True


def _same_job(a: Numbers, b: Numbers) -> bool:
    return b.judged and a.spec == b.spec and a.dispelling == b.dispelling


def baseline(now: Played, tonight: Sequence[Played], nights: Sequence[tuple[dt.date, Sequence[Played]]],
             today: dt.date) -> Baseline | None:
    """Earlier tries tonight, else the same boss on the newest night that had it, else everything on the
    newest night that fits. `nights`: the raids before this one, newest first."""
    pull, n = now
    tries = [x for x in tonight if x[0].boss == pull.boss and x[0].start < pull.start and _same_job(n, x[1])]
    if len(tries) >= 2:
        return Baseline(tries)
    for day, played in nights:
        same = [x for x in played if x[0].boss == pull.boss and _same_job(n, x[1])]
        if same:
            return Baseline(same, f"last time, {_day(day, today)}", f"the pace you had {_day(day, today)}")
    for day, played in nights:
        fit = [x for x in played if _same_job(n, x[1]) and not x[1].running]
        if len(fit) >= 2:
            return Baseline(fit, f"your usual {_day(day, today)}", f"the pace you had {_day(day, today)}", same_boss=False)
    return None


def _day(day: dt.date, today: dt.date) -> str:
    return f"on {day:%A}" if (today - day).days < 7 else f"on {day.day} {day:%B}"


def _ratio(now: Played, then: Played) -> float | None:
    """Damage for the time alive, over the stretch both pulls have."""
    stretch = min(now[0].counted, then[0].counted) // BIN_MS * BIN_MS
    rates = []
    for _, n in (now, then):
        alive = n.alive_until(stretch)
        if alive < JUDGED_MS:
            return None
        rates.append(sum(n.damage[:stretch // BIN_MS]) / alive)
    return rates[0] / rates[1] if rates[1] else None


def _pace(n: Numbers, group: tuple[str, ...], cd: Cooldowns) -> tuple[int, float]:
    """How often they pressed it, and how often they could have in the time they were alive."""
    until = n.life[-1][1] if n.life else 0
    return sum(t <= until for s in group for t in n.used.get(s, ())), n.alive / 1000 / cd.seconds(group[0]) + 1


def _share(n: Numbers, group: tuple[str, ...], cd: Cooldowns) -> float:
    uses, room = _pace(n, group, cd)
    return 100 * min(1.0, uses / room)


def lines(now: Played, base: Baseline | None, cd: Cooldowns, tries: Sequence[Played] = ()) -> tuple[list, list]:
    """Everything there is to say about a pull, heaviest first: what went well, and what to do next time.
    `tries`: their earlier ones on this boss tonight, judged or not."""
    pull, n = now
    good, bad = [tuple(x) for x in n.good], [tuple(x) for x in n.bad]
    spec = SPECS.get(n.spec)
    _staying_alive(now, spec.saves if spec else (), cd, good, bad)
    for what, hits in n.hit_by.items():
        before = sum(t[1].hit_by.get(what, 0) for t in tries)
        if not hits and before >= 2 and pull.counted > 90_000:
            good.append((3.5, f"No {what} hit you (it had {before} times on earlier tries)"))
    if n.judged:
        if n.dispels >= 5:
            good.append((6.5, f"You dispelled {n.dispels} times" + (
                ": that was your job this pull, so your damage isn't judged" if n.dispelling else "")))
        if n.running:
            good.append((5.9, "You spent so long running from the boss that your damage isn't judged"))
        if not n.dispelling and not n.running:
            if base:
                _against(now, base, cd, good, bad)
            if n.role == HEALER:
                _mana(now, cd, bad)
            if n.rage[0] >= 6 and n.rage[0] >= 0.25 * n.rage[1]:
                bad.append((5.8, f"{n.rage[0]} of your {n.rage[1]} Heroic Strikes and Cleaves used rage that Bloodthirst "
                                 "was waiting for. Save them for when you're above about 50 rage"))
            if spec:
                _big(now, spec.big, cd, bad)
    return sorted(good, key=lambda x: -x[0]), sorted(bad, key=lambda x: -x[0])


def counted_deaths(pull: Pull, n: Numbers) -> list[dict]:
    """Deaths while the pull could still be won: not in its last moments, nor once it was lost."""
    return [d for d in n.deaths if d["at"] <= pull.counted and pull.length - d["at"] > 3000]


def ready(pull: Pull, death: dict, saves: Iterable[str], cd: Cooldowns) -> str:
    """A defensive that was certainly there to press, or ''."""
    if death["hits"] < 2:
        return ""  # one blow from full health: nothing to see coming
    for spell in saves:
        if spell in PHYSICAL_ONLY and death["physical"] < 0.6:
            continue
        back = cd.back(spell, pull.start + death["at"])
        if back is not None and back + 5000 < pull.start + death["at"]:
            return spell
    return ""


def _staying_alive(now: Played, saves: tuple[str, ...], cd: Cooldowns, good: list, bad: list) -> None:
    pull, n = now
    deaths = counted_deaths(pull, n)
    if not n.deaths:
        if not pull.kill:
            good.append((4, "You were still alive at the end"))
    elif not deaths and pull.lost is not None:
        good.append((2, "You lived until the pull was already lost"))
    if not deaths or n.killed:
        return  # the boss's own line says it
    death = deaths[0]
    to = " and ".join(death["to"])
    if to.startswith("melee hits"):
        to = "the boss's " + to
    saved = ready(pull, death, saves, cd)
    bad.append((9.5 if saved else 4.5, f"You died at {clock(death['at'])} to {to}" + (
        f". {saved} was ready: press it when you get low" if saved else "")))


def _usual(values: Iterable[float | None]) -> float | None:
    known = [v for v in values if v is not None]
    return statistics.median(known) if known else None


def _against(now: Played, base: Baseline, cd: Cooldowns, good: list, bad: list) -> None:
    n = now[1]
    spec = SPECS.get(n.spec)
    then = [x[1] for x in base.played]

    def weigh(better: float, line: str) -> None:
        if abs(better) >= CLEAR:
            (good if better > 0 else bad).append((5 + abs(better) / 20, line))

    for spell, v in n.up.items():
        u = _usual(t.up.get(spell) for t in then)
        if u is not None and (base.same_boss or u >= 15):  # hardly ever up that night: it wasn't their job then
            weigh(v - u, f"{spell} up {v:.0f}% of the time ({base.said}: {u:.0f}%)")
    u = _usual(t.cover for t in then)
    if spec and n.cover is not None and u is not None and min(u, n.cover) >= 25:  # else one wasn't their turn to tank
        weigh(n.cover - u, f"{spec.cover} was up for {n.cover:.0f}% of the hits you took ({base.said}: {u:.0f}%)")
    for group in spec.core if spec else ():
        uses, room = _pace(n, group, cd)
        u = _usual(_share(t, group, cd) for t in then)
        if u is not None and (base.same_boss or u >= 15) and abs(uses - (usual := round(u / 100 * room))) >= 2:  # one press is chance
            weigh(_share(n, group, cd) - u, f"{' or '.join(group)} {uses} times; at {base.pace} it would have been about {usual}")
    if n.role == HEALER:
        u = _usual(t.over for t in then)
        if n.over is not None and u is not None and abs(n.over - u) >= CLEAR - 2:
            if n.over < u:
                good.append((5, f"Less overhealing: {n.over:.0f}% ({base.said}: {u:.0f}%)"))
            else:
                bad.append((4, f"More overhealing than usual: {n.over:.0f}% ({base.said}: {u:.0f}%)"))
    elif base.same_boss:
        more = _usual(_ratio(now, x) for x in base.played)
        if more is not None and 100 * abs(more - 1) >= CLEAR:
            line = (f"{100 * abs(more - 1):.0f}% {'more' if more > 1 else 'less'} damage than {base.said}, over the same "
                    "part of the fight")
            if more > 1:
                good.append((1 if n.role == TANK else 7, line))
            elif n.role != TANK:
                bad.append((3, line))


def _mana(now: Played, cd: Cooldowns, bad: list) -> None:
    pull, n = now
    if n.low_mana is None or n.low_mana >= pull.counted or pull.counted - n.low_mana < 30_000:
        return
    tip = ""
    if n.cls == "Druid":
        low = pull.start + n.low_mana
        back = cd.back("Innervate", low)
        later = [t for t in n.used.get("Innervate", ()) if n.low_mana < t <= pull.counted]
        if back is not None and back < low:
            if not later:
                tip = ". Innervate was ready and went unused"
            elif later[0] - n.low_mana > 20_000:
                tip = f". Innervate was ready then, and you pressed it at {clock(later[0])}: press it sooner"
    if not tip and not n.mana_back:
        tip = ". You used no mana potion or rune"
    bad.append((7, f"You were under 10% mana by {clock(n.low_mana)}{tip}"))


def _big(now: Played, spells: tuple[str, ...], cd: Cooldowns, bad: list) -> None:
    pull, n = now
    for spell in spells:
        if not cd.at.get(spell):
            continue  # never seen them use it: they may not have it
        seconds, uses = cd.seconds(spell), sum(t <= pull.counted for t in n.used.get(spell, ()))
        back = cd.back(spell, pull.start - 1)
        if back is None and pull.logged < 1000 * seconds:
            continue  # perhaps used before the log began
        free = max(0, (back or 0) - pull.start)
        if not uses:
            if pull.counted - free > 60_000 and n.alive > 60_000:
                since = "the start" if free < 2000 else clock(free)
                bad.append((6.5, f"{spell} was ready from {since} and you didn't use it"))
            continue
        room = 1 + int(max(0, pull.counted - 15_000 - free) // (1000 * seconds))
        if room > uses:
            bad.append((5.5, f"{spell}: {uses} use{'s' if uses > 1 else ''}, and there was time for {room}"))


def _left(pull: Pull) -> float:
    return pull.left if pull.left is not None else 100


@dataclass(frozen=True)
class Record:
    text: str
    best: bool = False  # a new one


Kill = tuple[dt.date, Played]  # and its raid night


def _a_second(x: Played, amount: int) -> int:
    return round(1000 * amount / max(1, x[0].length))


def _dps(x: Played) -> int:
    return _a_second(x, sum(x[1].damage))


def _comparable(x: Played) -> bool:
    return x[1].judged and not x[1].dispelling and not x[1].running


def _healed_enough(x: Played, among: Sequence[Played]) -> bool:
    known = [_a_second(y, y[1].healed) for y in among if y[1].healed is not None]
    return x[1].healed is None or not known or _a_second(x, x[1].healed) >= HEALED_ENOUGH * statistics.median(known)


def _held(value: int, what: str, before: Sequence[tuple[int, dt.date]], today: dt.date, less: bool = False) -> Record:
    """This kill's value beside the best of those before it. `what`: how it's said, with {} for the number."""
    said = what.format(value)
    if not before:
        return Record(f"First one on record: {said}")
    best, day = (min if less else max)(before, key=lambda x: x[0])
    when = "earlier that night" if day == today else _day(day, today)
    sign = "%" if "{}%" in what else ""
    if value == best:
        return Record(f"{said}, level with your best, {when}")
    if (value < best) == less:
        return Record(f"New personal best: {said} (before: {best}{sign}, {when})", True)
    return Record(f"{said} (your best: {best}{sign}, {when})")


def records(now: Played, kills: Sequence[Kill], today: dt.date) -> list[Record]:
    """A kill against their own earlier ones of that boss. `kills`: those, any spec."""
    pull, n = now
    if not pull.kill or not n.judged:
        return []
    then = [(day, x) for day, x in kills if x[1].spec == n.spec and _comparable(x)]
    if n.role == HEALER:
        out = [Record(f"{_a_second(now, n.healed)} healing per second")] if n.healed is not None else []
        if n.over is not None:
            among = [now, *(x for _, x in then)]
            if _healed_enough(now, among):
                out.append(_held(round(n.over), "{}% overhealing", [(round(x[1].over), day) for day, x in then
                                 if x[1].over is not None and _healed_enough(x, among)], today, less=True))
            else:
                out.append(Record(f"{round(n.over)}% overhealing. You healed less than usual, so it isn't held against your best"))
        return out
    out = []
    cover = SPECS[n.spec].cover if n.spec in SPECS else ""
    if cover and n.cover is not None and (blocked := [(round(x[1].cover), day) for day, x in then if x[1].cover is not None]):
        out.append(_held(round(n.cover), cover + " up for {}% of the hits you took", blocked, today))
    if _comparable(now):
        out.append(_held(_dps(now), "{} DPS", [(_dps(x), day) for day, x in then], today))
    else:
        why = "running from the boss" if n.running else "on dispels"
        out.append(Record(f"{_dps(now)} DPS. You were {why} for much of it, so it isn't held against your best"))
    return out


@dataclass(frozen=True)
class Best:
    """Their best on one boss in one spec."""
    boss: str
    spec: str
    kills: int
    said: list[str]


def bests(kills: Sequence[Kill]) -> list[Best]:
    """All of someone's bests, the bosses in the order they first killed them."""
    out = []
    for boss, spec in dict.fromkeys((x[0].boss, x[1].spec) for _, x in kills):
        mine = [(day, x) for day, x in kills if x[0].boss == boss and x[1].spec == spec and _comparable(x)]
        of: dict[str, list[str]] = {}  # by the kill it was: one may hold both of a tank's

        def best(value: Callable[[Played], int | None], what: str, less: bool = False, among=mine) -> None:
            known = [(v, day, x) for day, x in among if (v := value(x)) is not None]
            if known:
                v, day, x = (min if less else max)(known, key=lambda k: k[0])
                of.setdefault(f"{day.day} {day:%b}, {clock(x[0].length)} kill", []).append(what.format(v))

        if role_of(spec) == HEALER:
            every = [x for _, x in mine]
            best(lambda x: None if x[1].over is None else round(x[1].over), "{}% overhealing", True,
                 [(day, x) for day, x in mine if _healed_enough(x, every)])
        else:
            if cover := SPECS[spec].cover if spec in SPECS else "":
                best(lambda x: None if x[1].cover is None else round(x[1].cover), cover + " up for {}% of hits")
            best(_dps, "{} DPS")
        said = [f"{', '.join(what)} · {kill}" for kill, what in of.items()]
        if said:
            out.append(Best(boss, spec, sum(x[0].boss == boss and x[1].spec == spec for _, x in kills), said))
    return out


@dataclass
class Note:
    """What there is to say about one pull, or about a night on one boss. raidcards.py draws it."""
    boss: str
    result: str  # "killed on try 5", "try 4", "22 tries"
    kill: bool
    length: str = ""
    left: float | None = None  # the boss's health at the end (a night: at the best try), unless it died
    best: bool = False  # the raid's best try so far
    night: bool = False
    spec: str = ""
    good: list[str] = field(default_factory=list)
    bad: list[str] = field(default_factory=list)
    plain: list[str] = field(default_factory=list)
    small: list[str] = field(default_factory=list)  # what's left out, and why
    records: list[Record] = field(default_factory=list)  # a kill against their best one

    def text(self) -> str:
        """All of it as plain text."""
        head = " · ".join(p for p in (f"**{self.boss}**", self.result + (
            f", {'best' if self.night else 'boss at'} {self.left:.0f}%" if self.left is not None else ""), self.length,
            "the raid's best try so far" if self.best else "") if p)
        return "\n".join([head, *(r.text for r in self.records), *(["**Went well**", *(f"- {s}" for s in self.good)] if self.good else []),
                          *(["**For next time**", *(f"- {s}" for s in self.bad)] if self.bad else []), *self.plain, *self.small])


def _about(pull: Pull, tries: Sequence[Pull]) -> Note:
    """`tries`: the raid's earlier ones on this boss tonight."""
    nth = len(tries) + 1
    if pull.kill:
        return Note(pull.boss, f"killed on try {nth}" if nth > 1 else "killed first try", True, clock(pull.length))
    best = bool(tries) and all(_left(pull) < _left(t) for t in tries)
    return Note(pull.boss, f"try {nth}", False, clock(pull.length), _left(pull), best)


def _most(said: Iterable[tuple[float, str]]) -> list[str]:
    return [f"{text.rstrip('.')}." for _, text in list(said)[:MOST]]


def summary(now: Played, base: Baseline | None, cd: Cooldowns, tries: Sequence[Played], raid_tries: Sequence[Pull],
            held: Sequence[Record] = ()) -> Note:
    """What to say about one pull. `held`: its records()."""
    pull, n = now
    good, bad = lines(now, base, cd, tries)
    for what, line in ((" DPS", " more damage than "), (" of the hits you took", " of the hits you took"), ("% overhealing", "Less overhealing")):
        if any(r.best and what in r.text for r in held):
            good = [x for x in good if line not in x[1]]  # said already, and better
    out = _about(pull, raid_tries)
    out.records = list(held)
    out.spec, out.good, out.bad, out.small = n.spec, _most(good), _most(bad), untaught(pull, n)
    if not n.judged:
        out.plain.append(f"You were only up for {n.alive // 1000} seconds, too short to judge how you played.")
    elif not bad and not out.small:
        out.plain.append("Nothing stood out to change.")
    return out


def untaught(pull: Pull, n: Numbers) -> list[str]:
    """What's missing from a message because the bot doesn't know the spec or the boss yet, said openly."""
    out = []
    if n.judged and n.spec not in SPECS:
        out.append(f"I haven't been taught {n.spec or 'your spec'} yet, so this leaves out how you played it.")
    if pull.boss not in bosses.BOSSES:
        out.append("I haven't been taught this boss yet, so this leaves out what to watch for on it.")
    return out


# ---- a night ----------------------------------------------------------------------

def night(played: Sequence[Played], cd: Cooldowns, raid: Sequence[Pull],
          base_of: Callable[[Played], Baseline | None],
          held_of: Callable[[Played], list[Record]] = lambda _: []) -> list[Note]:
    """One per boss: a boss with many tries by how it went over the night, another by its last pull.
    `raid`: every pull of the night, theirs or not."""
    out = []
    for boss in dict.fromkeys(pull.boss for pull, _ in played):
        mine = [x for x in played if x[0].boss == boss]
        pulls = [x for x in raid if x.boss == boss]
        if len(mine) >= MANY:
            out.append(_over_the_night(boss, mine, pulls, cd))
            if kill := next((x for x in reversed(mine) if x[0].kill), None):
                out[-1].records = held_of(kill)
        else:
            last = mine[-1]
            out.append(summary(last, base_of(last), cd, mine[:-1], [x for x in pulls if x.start < last[0].start],
                               held_of(last)))
    return out


def _over_the_night(boss: str, mine: Sequence[Played], pulls: Sequence[Pull], cd: Cooldowns) -> Note:
    judged = [x for x in mine if x[1].judged]
    played = Counter(n.spec for _, n in judged)
    spec = played.most_common(1)[0][0] if played else ""
    same = [n for _, n in judged if n.spec == spec and not n.dispelling and not n.running]
    known = SPECS.get(spec)
    good: list[tuple[float, str]] = []
    bad: list[tuple[float, str]] = []

    def halves(value: Callable[[Numbers], float | None]) -> tuple[float, float] | None:
        a, b = ([v for n in half if (v := value(n)) is not None] for half in (same[:len(same) // 2], same[len(same) // 2:]))
        if len(a) < 3 or len(b) < 3:
            return None
        then, now = statistics.median(a), statistics.median(b)
        return (then, now) if abs(now - then) >= CLEAR - 2 else None

    for spell in (*known.buffs, *known.debuffs) if known else ():
        if h := halves(lambda n: n.up.get(spell)):
            (good if h[1] > h[0] else bad).append((abs(h[1] - h[0]), (
                f"{spell} was up {h[0]:.0f}% of the time in the first half of the night, and {h[1]:.0f}% in the second")))
    for group in known.core if known else ():
        if (h := halves(lambda n: _share(n, group, cd))) and h[0]:
            change = 100 * (h[1] / h[0] - 1)
            (good if change > 0 else bad).append((abs(h[1] - h[0]), (
                f"You pressed {' or '.join(group)} {abs(change):.0f}% {'more' if change > 0 else 'less'} often in the second "
                "half of the night")))
    for what in dict.fromkeys(k for _, n in mine for k in n.hit_by):
        hits = [n.hit_by.get(what, 0) for _, n in mine]
        a, b = sum(hits[:len(hits) // 2]), sum(hits[len(hits) // 2:])
        if abs(a - b) > 1:
            (good if b < a else bad).append((6, f"{what} hit you {_times(a)} in the first half of the night, and "
                                                f"{_times(b)} in the second"))
    if line := _deaths_of_the_night(mine, known.saves if known else (), bool(known and known.role == TANK), cd):
        bad.append((20, line))
    if spec == "Protection Paladin":
        mana = [n.end_mana for n in same if n.end_mana is not None]
        full = sum(m > 0.75 for m in mana)
        if len(mana) >= MANY and full > 0.8 * len(mana):
            bad.append((10, f"You ended {full} of {len(mana)} tries with over 75% of your mana. Consecration is a good way to "
                            "spend it while the boss is on you"))
    kill = any(p.kill for p in pulls)
    out = Note(boss, f"killed after {len(pulls)} tries" if kill else f"{len(pulls)} tries", kill,
               left=None if kill else min(map(_left, pulls)), night=True, spec=spec,
               good=_most(sorted(good, key=lambda x: -x[0])), bad=_most(sorted(bad, key=lambda x: -x[0])),
               small=untaught(mine[-1][0], dataclasses.replace(judged[-1][1], spec=spec) if judged else Numbers()))
    if not (out.good or out.bad or out.small):
        out.plain.append("You played it much the same all night, and nothing stood out to change.")
    return out


def _times(n: int) -> str:
    return bosses.often(n) if n else "never"


def _deaths_of_the_night(mine: Sequence[Played], saves: tuple[str, ...], tank: bool, cd: Cooldowns) -> str:
    deaths = [(pull, d) for pull, n in mine for d in counted_deaths(pull, n)]
    if not deaths:
        return ""
    line = f"You died {bosses.often(len(deaths))} while the pull could still be won"
    together = Counter(w for _, d in deaths if len(d["with"]) > 1 for w in d["with"] if w != "melee hits")
    if tank and together and together.most_common(1)[0][1] >= 3:
        what, n = together.most_common(1)[0]
        line += f". In {n} of them {what} and another hit landed within 4 seconds"
    for spell, n in Counter(s for pull, d in deaths if (s := ready(pull, d, saves, cd))).items():
        line += f". {spell} was ready for {n} of the {len(deaths)}"
    return line
