"""Checks a raid's boss pulls: were the debuffs kept on the boss, did people have their raid buffs, and
did they bring flasks, food and potions? Pure: the raid comes from a Warcraft Logs report
(warcraftlogs.py) or from the game's own combat log file (combatlog.py), and the answer is drawn by
raidpicture.py and worded here.

What a log can and can't say decides how each thing is measured:

* Debuffs on the boss: every application and removal is logged, so their uptime is exact (and the
  same as Warcraft Logs shows: the share of the whole fight).
* Flasks and elixirs: at each pull the game lists what every player has on (COMBATANT_INFO), but
  leaves some out: WoW: Forever's own (the Flasks of Natural Accuracy, Aggression and Precision, the
  Phalanx's and Cleric's elixirs ...). Those show only when they run out, and then we know they were
  on for as long as they last before that. Someone whose flask ran out between pulls, or hasn't yet,
  can't be told from someone without: so none seen is never held against anyone. (It was at first,
  and all three it named in the guild's first report were on one of those flasks.)
* Food: only ever on that list; Forever logs nothing when it's eaten or runs out. Whether the list has
  every food isn't known, so it's shown as seen or not, and not held against anyone either.
* Raid buffs (Fortitude, Mark, Kings ...) aren't on that list. But when someone dies, everything that
  falls off them is logged in the same instant, so each first death tells exactly which they had.
"""
from __future__ import annotations

import dataclasses
import datetime as dt
from collections import Counter
from dataclasses import dataclass, field
from typing import Iterable, NamedTuple

MIN_PULL_MS = 20_000  # shorter ones are resets, not pulls
DEATH_MS = 1500  # what falls off within this of a death fell off because of it
FLASK_MS, ELIXIR_MS = 2 * 3_600_000, 3_600_000  # how long they last
LOW, GOOD = 60, 85  # uptime percentages: under LOW is poor, GOOD and up is fine
BUFF_OK = 90  # raid buffs: the share of deaths they should be on
FEW = 5  # fewer deaths than this say too little about raid buffs
MOST_DEBUFFS = 4  # to work on at once
SHORT_BOSS_MS = 45_000  # a boss fought for less than this in all isn't worth advice
MANA = ("Druid", "Hunter", "Mage", "Paladin", "Priest", "Shaman", "Warlock")


@dataclass(frozen=True)
class Debuff:
    label: str
    spells: tuple[str, ...]  # any of them does the job; they don't stack
    classes: tuple[str, ...]  # who can bring it: without one in the raid it isn't asked for
    why: str
    optional: bool = False  # shown if it was really used, never asked for


# Most worth having first: the order advice comes in when two are as badly missed.
DEBUFFS = (
    Debuff("Thunder Clap", ("Thunder Clap",), ("Warrior",), "slows the boss's attacks"),
    Debuff("Demo Shout or Roar", ("Demoralizing Shout", "Demoralizing Roar"), ("Warrior", "Druid"),
           "makes the boss hit softer"),
    Debuff("Sunder or Expose Armor", ("Sunder Armor", "Expose Armor"), ("Warrior", "Rogue"), "takes armour off the boss"),
    Debuff("Curse of the Elements", ("Curse of the Elements",), ("Warlock",), "makes spells hit it harder"),
    Debuff("Faerie Fire", ("Faerie Fire", "Faerie Fire (Feral)"), ("Druid",), "takes armour off the boss"),
    Debuff("Judgement of Wisdom", ("Judgement of Wisdom",), ("Paladin",), "gives mana back to those hitting it"),
    Debuff("Hunter's Mark", ("Hunter's Mark",), ("Hunter",), "makes hunters hit it harder"),
    Debuff("Scorpid Sting or Insect Swarm", ("Scorpid Sting", "Insect Swarm"), ("Hunter", "Druid"),
           "makes the boss miss more", optional=True),
)


@dataclass(frozen=True)
class Buff:
    label: str
    spells: tuple[str, ...]
    givers: tuple[str, ...]
    wanted_by: tuple[str, ...] = ()  # empty: everyone


BUFFS = (
    Buff("Fortitude", ("Power Word: Fortitude", "Prayer of Fortitude"), ("Priest",)),
    Buff("Mark of the Wild", ("Mark of the Wild", "Gift of the Wild"), ("Druid",)),
    Buff("Blessing of Kings", ("Blessing of Kings", "Greater Blessing of Kings"), ("Paladin",)),
    Buff("Arcane Intellect", ("Arcane Intellect", "Arcane Brilliance"), ("Mage",), MANA),
    Buff("Divine Spirit", ("Divine Spirit", "Prayer of Spirit"), ("Priest",), MANA),
)

DEBUFF_SPELLS = frozenset(s for d in DEBUFFS for s in d.spells)
RAID_BUFF_SPELLS = frozenset(s for b in BUFFS for s in b.spells)
# Buffs by the name they have on the player, where it doesn't say Flask or Elixir.
FLASKS = frozenset(("Distilled Wisdom", "Supreme Power", "Chromatic Resistance", "Petrification"))
ELIXIRS = frozenset(("Shadow Power", "Fire Power", "Greater Fire Power", "Frost Power", "Winterfall Firewater",
                     "Greater Strength", "Greater Agility", "Greater Armor", "Greater Intellect", "Health II",
                     "Regeneration"))
# Elixirs whose buff has the same name as a scroll's, by their spell's number: both kinds of log use these names.
NAMED = {11328: "Elixir of Agility", 3160: "Elixir of Lesser Agility", 3164: "Elixir of Ogre's Strength",
         3220: "Elixir of Defense"}
# Forever's food is all "Well Fed"; the other Classic games name some of it after what it gives.
FOODS = frozenset(("Well Fed", "Increased Stamina", "Increased Intellect", "Increased Agility", "Increased Strength",
                   "Increased Spirit", "Mana Regeneration", "Blessed Sunfruit", "Blessed Sunfruit Juice"))
POTIONS = frozenset(("Restore Mana", "Greater Stoneshield", "Stoneshield", "Mighty Rage", "Great Rage", "Rage",
                     "Restore Energy", "Dark Rune", "Demonic Rune", "Invulnerability", "Living Free"))


def is_flask(name: str) -> bool:
    return name.startswith("Flask ") or name in FLASKS


def is_elixir(name: str) -> bool:
    return ("Elixir" in name and not name.startswith("Noggenfogger")) or name in ELIXIRS


def is_drunk(name: str) -> bool:
    return is_flask(name) or is_elixir(name)


def is_food(name: str) -> bool:
    return name in FOODS


def is_potion(name: str) -> bool:
    """Potions, runes and healthstones, by the name of what using one casts."""
    return "Potion" in name or "Healthstone" in name or name in POTIONS


def is_kept_buff(name: str) -> bool:
    """A buff on a player this looks at."""
    return name in RAID_BUFF_SPELLS or is_flask(name) or is_elixir(name) or is_food(name)


# ---- the raid, as both kinds of log give it ---------------------------------

class Aura(NamedTuple):
    at: int  # milliseconds, on the log's own clock
    on: bool  # put on (or refreshed), or fell off
    spell: str
    target: str
    source: str = ""


@dataclass
class Pull:
    boss: str
    start: int
    end: int
    kill: bool = False
    left: float | None = None  # the boss's health left at a wipe, where the log says
    players: list[str] = field(default_factory=list)
    at_pull: dict[str, set[str]] = field(default_factory=dict)  # only players the game listed
    debuffs: list[Aura] = field(default_factory=list)  # on enemies, by `enemies`' keys, in time order
    enemies: dict[str, str] = field(default_factory=dict)  # key -> name: the bosses, or any enemy
    buffs: list[Aura] = field(default_factory=list)  # on players, in time order
    deaths: list[tuple[int, str]] = field(default_factory=list)
    used: list[str] = field(default_factory=list)  # who used a potion, once for each

    @property
    def length(self) -> int:
        return max(0, self.end - self.start)


@dataclass
class Raid:
    title: str
    night: dt.date
    classes: dict[str, str]  # player -> class, where it's known
    pulls: list[Pull]
    url: str = ""
    worn: list[Aura] = field(default_factory=list)  # flasks and elixirs put on and gone, the whole night, in time order
    ended_at: int = 0  # seconds since the epoch: the last thing a report holds, so far


# ---- what came of it --------------------------------------------------------

@dataclass
class Boss:
    name: str
    pulls: int = 0
    kills: int = 0
    best: float | None = None  # the least health a wipe left it
    length: int = 0
    up: dict[str, int] = field(default_factory=dict)  # debuff label -> milliseconds

    @property
    def short(self) -> str:
        return self.name.split(",")[0]

    def uptime(self, label: str) -> int:
        return round(100 * self.up.get(label, 0) / self.length) if self.length else 0

    @property
    def result(self) -> str:
        if self.kills:
            wipes = self.pulls - self.kills
            return "killed" + (f" after {wipes} wipe{'s' if wipes > 1 else ''}" if wipes else "")
        text = f"{self.pulls} wipe{'s' if self.pulls > 1 else ''}"
        return text + (f", best {self.best:.0f}%" if self.best is not None else "")


@dataclass
class Raider:
    name: str
    cls: str = ""
    pulls: int = 0
    listed: int = 0  # pulls where the game listed what they had on
    flask: int = 0  # of those, with a flask or an elixir that we know of
    food: int = 0
    potions: int = 0
    deaths: int = 0


@dataclass
class Check:
    title: str
    night: dt.date
    url: str
    bosses: list[Boss]
    debuffs: list[Debuff]  # the ones this raid could bring (and the optional ones it used)
    raiders: list[Raider]
    deaths: int  # first deaths whose buffs the log shows
    buffs: dict[str, tuple[int, int]]  # buff label -> (had it, should have had it), at those deaths


def uptime(auras: Iterable[Aura], spells: tuple[str, ...], target: str, start: int, end: int) -> int:
    """Milliseconds at least one of the spells was on the target. Two raiders' count once."""
    on: set[tuple[str, str]] = set()
    total, since, seen = 0, start, False
    for a in auras:
        if a.target != target or a.spell not in spells:
            continue
        key = (a.source, a.spell)
        if a.on:
            if not on:
                since = a.at
            on.add(key)
        else:
            if not seen:  # fell off without having been put on: it was there since before the pull
                total += a.at - start
            elif key in on and len(on) == 1:
                total += a.at - since
            on.discard(key)
        seen = True
    return total + (end - since if on else 0)


def _boss_key(pull: Pull) -> str | None:
    """Which enemy is the boss: the one the encounter is named after, else the one most debuffed."""
    for key, name in pull.enemies.items():
        if name == pull.boss:
            return key
    counts = Counter(a.target for a in pull.debuffs if a.target in pull.enemies)
    return counts.most_common(1)[0][0] if counts else None


def _lost_at_first_deaths(pull: Pull) -> dict[str, set[str]]:
    """Player -> the buffs that fell off as they first died. Only those the log shows losing any:
    someone out of the logger's range dies without a list."""
    first: dict[str, int] = {}
    for at, name in pull.deaths:
        first.setdefault(name, at)
    lost: dict[str, set[str]] = {}
    for a in pull.buffs:
        if not a.on and a.target in first and abs(a.at - first[a.target]) <= DEATH_MS:
            lost.setdefault(a.target, set()).add(a.spell)
    return lost


def _had_at_pull(pull: Pull) -> dict[str, set[str]]:
    """What the game listed at the pull, and what fell off later without having been put on in between."""
    had = {name: set(spells) for name, spells in pull.at_pull.items()}
    put_on: set[tuple[str, str]] = set()
    for a in pull.buffs:
        if a.on:
            put_on.add((a.target, a.spell))
        elif a.target in had and (a.target, a.spell) not in put_on:
            had[a.target].add(a.spell)
    return had


def _drunk(raid: Raid) -> dict[str, list[tuple[int, int]]]:
    """Player -> when they had a flask or an elixir on, as far as it coming and going tells."""
    deaths: dict[str, list[int]] = {}
    for p in raid.pulls:
        for at, name in p.deaths:
            deaths.setdefault(name, []).append(at)
    out: dict[str, list[tuple[int, int]]] = {}
    on: dict[tuple[str, str], tuple[int, int]] = {}  # when it was put on, and last renewed
    gone: dict[tuple[str, str], int] = {}
    for a in raid.worn:
        key = (a.target, a.spell)
        if a.on:
            on[key] = (on[key][0] if key in on else a.at, a.at)
            continue
        if key in on:
            start = on.pop(key)[0]
        else:  # put on where the log didn't see it: no longer ago than it lasts, nor than it was last gone
            start = max(a.at - _lasts(a.spell), gone.get(key, 0))
            if not is_flask(a.spell):  # an elixir doesn't outlast a death, unlike a flask
                start = max([start, *(d for d in deaths.get(a.target, ()) if d < a.at - DEATH_MS)])
        gone[key] = a.at
        out.setdefault(a.target, []).append((start, a.at))
    for (name, spell), (start, renewed) in on.items():  # never seen to go
        out.setdefault(name, []).append((start, renewed + _lasts(spell)))
    return out


def _lasts(spell: str) -> int:
    return FLASK_MS if is_flask(spell) else ELIXIR_MS


def check(raid: Raid) -> Check:
    pulls = [p for p in raid.pulls if p.length >= MIN_PULL_MS]
    bosses: dict[str, Boss] = {}
    raiders: dict[str, Raider] = {}
    buffs = {b.label: [0, 0] for b in BUFFS}
    deaths = 0
    drunk = _drunk(raid)
    for p in pulls:
        boss = bosses.setdefault(p.boss, Boss(p.boss))
        boss.pulls += 1
        boss.kills += p.kill
        boss.length += p.length
        if not p.kill and p.left is not None:
            boss.best = p.left if boss.best is None else min(boss.best, p.left)
        key = _boss_key(p)
        if key is not None:
            for d in DEBUFFS:
                boss.up[d.label] = boss.up.get(d.label, 0) + uptime(p.debuffs, d.spells, key, p.start, p.end)
        for name in p.players:
            raiders.setdefault(name, Raider(name, raid.classes.get(name, ""))).pulls += 1
        lost_by = _lost_at_first_deaths(p)
        for name, spells in _had_at_pull(p).items():
            r = raiders.setdefault(name, Raider(name, raid.classes.get(name, ""), pulls=1))
            r.listed += 1
            r.flask += (any(is_flask(s) or is_elixir(s) for s in spells)
                        or any(start <= p.start < end for start, end in drunk.get(name, ())))
            r.food += any(is_food(s) for s in spells)
        for name in p.used:
            if name in raiders:
                raiders[name].potions += 1
        for _, name in p.deaths:
            if name in raiders:
                raiders[name].deaths += 1
        for name, lost in lost_by.items():
            if not lost & RAID_BUFF_SPELLS:
                continue  # not one raid buff: more likely out of the logger's sight than that bare
            deaths += 1
            for b in BUFFS:
                if not b.wanted_by or raid.classes.get(name, "") in b.wanted_by:
                    buffs[b.label][1] += 1
                    buffs[b.label][0] += any(s in lost for s in b.spells)
    here = {raid.classes.get(name, "") for name in raiders}
    used = {d.label for b in bosses.values() for d in DEBUFFS if b.uptime(d.label) >= 5}
    return Check(
        title=raid.title, night=raid.night, url=raid.url, bosses=list(bosses.values()),
        debuffs=[d for d in DEBUFFS if d.label in used or (not d.optional and here.intersection(d.classes))],
        raiders=sorted(raiders.values(), key=lambda r: (r.cls or "~", r.name)), deaths=deaths,
        buffs={b.label: (buffs[b.label][0], buffs[b.label][1]) for b in BUFFS
               if buffs[b.label][1] and (buffs[b.label][0] or here.intersection(b.givers))})


def latest(raid: Raid, md=lambda s: s) -> str:
    """The last pull on its own: '**Pull 14**, Ancient of Decay, wipe at 12%: Thunder Clap 8%.'"""
    pulls = [p for p in raid.pulls if p.length >= MIN_PULL_MS]
    if not pulls:
        return ""
    last = pulls[-1]
    c = check(dataclasses.replace(raid, pulls=[last]))
    boss = c.bosses[0]
    end = "killed" if last.kill else "wipe" + (f" at {last.left:.0f}%" if last.left is not None else "")
    low = [f"{d.label} {boss.uptime(d.label)}%" for d in c.debuffs if not d.optional and boss.uptime(d.label) < GOOD]
    minutes, seconds = divmod(last.length // 1000, 60)
    return (f"**Pull {len(pulls)}**, {md(boss.short)}, {end} after {minutes}:{seconds:02d}: "
            + (", ".join(low) if low else "every debuff kept up") + ".")


# ---- in words ---------------------------------------------------------------

def _names(names: list[str], most: int = 8) -> str:
    if len(names) > most:
        return ", ".join(names[:most]) + f" and {len(names) - most} more"
    return ", ".join(names)


def to_fix(c: Check, md=lambda s: s) -> list[str]:
    """What to work on, the most worth it first, a line each. `md` makes a name safe in a post."""
    lines, missed = [], []
    bosses = [b for b in c.bosses if b.length >= SHORT_BOSS_MS]
    for rank, d in enumerate(c.debuffs):
        low = sorted((b for b in bosses if b.uptime(d.label) < GOOD), key=lambda b: b.uptime(d.label))
        if d.optional or not low:
            continue
        overall = round(100 * sum(b.up.get(d.label, 0) for b in bosses) / sum(b.length for b in bosses))
        missed.append((0 if overall < LOW else 1, rank, d, low, overall))
    for _, _, d, low, overall in sorted(missed, key=lambda m: m[:2])[:MOST_DEBUFFS]:
        if len(low) <= 2:
            up = ", ".join(f"{b.uptime(d.label)}% on {md(b.short)}" for b in low)
        else:
            up = f"{overall}% overall, least on " + " and ".join(
                f"{md(b.short)} ({b.uptime(d.label)}%)" for b in low[:2])
        lines.append(f"**{d.label}**: up {up}. It {d.why}.")
    for label, (had, of) in c.buffs.items():
        if of >= FEW and 100 * had / of < BUFF_OK:
            lines.append(f"**{label}**: missing at {of - had} of {of} deaths.")
    dry = [md(r.name) for r in c.raiders if no_potion(r)]
    if dry:
        lines.append(f"**No potion, rune or healthstone** all raid: {_names(dry)}.")
    return lines


def no_potion(r: Raider) -> bool:
    return r.pulls >= 3 and not r.potions


def went_well(c: Check) -> str:
    """The debuffs and raid buffs nobody needs to think about, in one line."""
    bosses = [b for b in c.bosses if b.length >= SHORT_BOSS_MS]
    good = [d.label for d in c.debuffs if not d.optional and bosses
            and all(b.uptime(d.label) >= GOOD for b in bosses)]
    good += [label for label, (had, of) in c.buffs.items() if of >= FEW and 100 * had / of >= BUFF_OK]
    return ", ".join(good)
