"""The guild's raid progress, as one post that's kept up to date: every raid of WoW: Forever and its
bosses (Warcraft Logs' list), with what the guild's logs say about each. No Discord or database here;
cogs/progress.py reads the logs."""
from __future__ import annotations

import datetime as dt
from dataclasses import dataclass, field
from typing import Iterable, Sequence

from . import render, rules

GOLD, LIVE = 0xC8A45C, 0xD9534F
TITLE = "Raid progress"
FOOTER = "From the guild's Warcraft Logs · updates by itself while a raid is being logged"
OURS = 0.5  # a log with at least this share of guild members in it is the guild's raid
FEW = 8  # fewer players than this in a log isn't a raid (a dungeon run has 5)
SOME = 3  # of the guild in a log that carries its name: another guild can have the same one


@dataclass(frozen=True)
class Pull:
    code: str
    fight: int
    boss: str
    start: int  # ms since the epoch
    length: int  # ms
    kill: bool
    left: float | None  # the boss's health at the end, per cent
    night: str  # ISO date


@dataclass
class Boss:
    name: str
    tries: int = 0  # up to and with the first kill
    kills: int = 0
    first: str = ""  # the night it first died
    best: float = 100

    @property
    def down(self) -> bool:
        return self.kills > 0


@dataclass
class Raid:
    name: str
    bosses: list[Boss] = field(default_factory=list)

    @property
    def down(self) -> int:
        return sum(b.down for b in self.bosses)


def raids_of(zones: Iterable[dict]) -> list[dict]:
    """The raids among Warcraft Logs' zones, newest first: not the dungeons, nor the zones it has for whole
    clears ('Hyjal Summit Complete Raid'). A raid it has twice (another difficulty) is the first one's."""
    found: dict[str, dict] = {}
    for zone in sorted(zones, key=lambda z: z["id"]):
        name, bosses = zone.get("name") or "", [e["name"] for e in zone.get("encounters") or [] if e.get("name")]
        if bosses and "complete raid" not in name.lower() and not name.lower().startswith("dungeon") and name not in found:
            found[name] = {"id": zone["id"], "name": name, "bosses": bosses}
    return sorted(found.values(), key=lambda z: -z["id"])


def is_ours(players: set[str], members: set[str], named: bool = False) -> bool:
    """Whether a log's raid was the guild's, by who was in it (names lower-cased). `named`: the log was
    uploaded for a guild of that name, which needs only a few of them in it (any, while the roster isn't known)."""
    here = len(players & members)
    return named and (here >= SOME or not members) or len(players) >= FEW and here >= OURS * len(players)


def _by_pull(pulls: Iterable[Pull]) -> list[list[Pull]]:
    """The pulls in order, each with everyone's log of it: one a report at most."""
    out: list[list[Pull]] = []
    for p in sorted(pulls, key=lambda p: (p.start, p.code)):
        twins = [g for g in out[-8:] if rules.same_pull(g[0], p) and all(q.code != p.code for q in g)]
        if twins:
            min(twins, key=lambda g: p.start - g[0].start).append(p)
        else:
            out.append([p])
    return out


def once(pulls: Iterable[Pull]) -> list[Pull]:
    """The pulls in order, each once though two people logged the raid."""
    return [g[0] for g in _by_pull(pulls)]


def standings(zones: Sequence[dict], pulls: Iterable[Pull]) -> list[Raid]:
    raids = [Raid(z["name"], [Boss(b) for b in z["bosses"]]) for z in zones]
    by_name = {b.name: b for r in raids for b in r.bosses}
    for p in once(pulls):
        b = by_name.get(p.boss)
        if b is None:
            continue
        if not b.down:
            b.tries += 1
            b.best = min(b.best, p.left if p.left is not None else 100)
        if p.kill:
            b.kills += 1
            b.first = b.first or p.night
    return raids


def _day(night: str) -> str:
    return rules.short_day_label(dt.date.fromisoformat(night))


def _bar(done: int, of: int) -> str:
    return "▰" * done + "▱" * (of - done) if of <= 20 else ""


def _boss(b: Boss) -> str:
    if b.down:
        how = "first try" if b.tries == 1 else f"after {b.tries} tries"
        again = f" · killed {b.kills} times" if b.kills > 1 else ""
        return f"✅ **{render.md(b.name)}** · {_day(b.first)}, {how}{again}"
    return f"⚔️ **{render.md(b.name)}** · best {b.best:.0f}% · {render.plural(b.tries, 'try', 'tries')}"


def _raid(r: Raid, short: bool = False) -> str:
    cleared = r.down == len(r.bosses)
    out = [f"**{'🏆 ' if cleared else ''}{render.md(r.name)}** · {r.down} of {len(r.bosses)}", _bar(r.down, len(r.bosses))]
    if short:
        return "\n".join(out[:1 if cleared else 2])
    out += [_boss(b) for b in r.bosses if b.down] + [_boss(b) for b in r.bosses if b.tries and not b.down]
    if ahead := [b.name for b in r.bosses if not b.tries]:
        out.append("-# " + ("Still to come: " if r.down or len(ahead) < len(r.bosses) else "Not started: ")
                   + ", ".join(map(render.md, ahead)))
    return "\n".join(filter(None, out))


def _now(raids: Sequence[Raid], pulls: Sequence[Pull], live: str) -> str:
    """The raid that's going on, by its log's last pull."""
    last = max((p for p in pulls if p.code == live), key=lambda p: p.start)
    raid = next((r.name for r in raids if any(b.name == last.boss for b in r.bosses)), "")
    # Tonight's tries whoever logged them: the one logging now may have started late.
    tries = [p for p in once(pulls) if p.boss == last.boss and p.night == last.night]
    if last.kill:
        what = f"**{render.md(last.boss)}** just died" + (f" on try {len(tries)} tonight" if len(tries) > 1 else " on the first try")
    else:
        best = min(p.left if p.left is not None else 100 for p in tries)
        what = (f"**{render.md(last.boss)}** · {render.plural(len(tries), 'try', 'tries')} tonight · last {last.left or 0:.0f}% · "
                f"best tonight {best:.0f}%")
    return f"🔴 **Raiding now**{' · ' + render.md(raid) if raid else ''}\n{what}"


def card(guild: str, zones: Sequence[dict], pulls: Sequence[Pull], live: str = "") -> render.Card:
    """`live`: the code of the report being logged now, if any."""
    raids = standings(zones, pulls)
    bosses = {b.name for r in raids for b in r.bosses}
    pulls = [p for p in pulls if p.boss in bosses]
    live = live if any(p.code == live for p in pulls) else ""
    sub = f"{sum(r.down for r in raids)} of {sum(len(r.bosses) for r in raids)} bosses down"
    if pulls:
        sub += f" · last raid {rules.day_label(dt.date.fromisoformat(max(p.night for p in pulls)))}"
    now = [_now(raids, pulls, live)] if live else []
    said = {r.name: _raid(r) for r in raids}
    # Too much for a post: raids shorten to their heading, the cleared ones first and then the oldest.
    for r in sorted(reversed(raids), key=lambda r: r.down < len(r.bosses)):
        if sum(map(len, [*now, *said.values()])) <= render.MESSAGE_LIMIT:
            break
        said[r.name] = _raid(r, short=True)
    sections = [*now, *said.values()]
    return render.Card(title=f"{render.md(guild)} · {TITLE}" if guild else TITLE, colour=LIVE if live else GOLD, subtitle=sub,
                       sections=tuple(sections), footer=FOOTER)
