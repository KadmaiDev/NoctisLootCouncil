"""The loot history: a post per raid night with every drop and who got it. No Discord or database here.

Who got a drop, the surest first: what an officer said (/loot winner), an award made with the addon, else
who the game's loot chat said received it. Under master loot that's whoever it was handed to; an item traded
on afterwards stays with the first, until an officer corrects it."""
from __future__ import annotations

import datetime as dt
from dataclasses import dataclass, field, replace
from typing import Callable, Mapping, Sequence

from . import render, rules
from .model import AwardInfo

AWARD = 10**9  # drops known only from an award are numbered below minus this
CLOCKS = 120  # seconds two officers' games may differ by
DISENCHANTED = "Disenchanted"  # /loot winner's word for an item nobody kept
FOOTER = "Wrong or missing? Officers: /loot winner"


@dataclass(frozen=True)
class Winner:
    who: str
    cls: str | None = None
    how: str = ""  # "council, 3 of 4 votes", "main-spec roll, 87"; '' when only the game's loot chat said so
    at: int = 0
    boss: str | None = None  # whose drop it was, if the award says


@dataclass(frozen=True)
class Word:
    """What an officer said of one copy of a drop (/loot winner)."""
    id: int
    who: str
    at: int  # when it dropped, as far as was known then
    was: str = ""  # who had it until then; '' if that wasn't noted
    copy: int = 0  # and which of the copies it was


@dataclass(frozen=True)
class Copy:
    """One copy of a drop."""
    winner: Winner | None
    was: str = ""  # who got it by the games alone
    word: Word | None = None


@dataclass(frozen=True)
class Drop:
    """One drop (or copies of one, dropped together) of a night."""
    id: int
    item_id: int
    item: str
    at: int
    copies: int
    boss: str | None  # None: trash, or not known
    emoji: str = ""
    url: str | None = None


@dataclass(frozen=True)
class Night:
    raid: str
    night: str  # ISO date
    drops: list[Drop] = field(default_factory=list)
    awards: dict[int, list[Winner]] = field(default_factory=dict)  # by item, in order
    receipts: dict[int, list[Winner]] = field(default_factory=dict)
    words: dict[int, list[Word]] = field(default_factory=dict)  # what officers said, in order


def how(award: AwardInfo) -> str:
    """How it was won, on one line."""
    if award.how == rules.COUNCIL:
        return render.council_how(award.note).partition("\n")[0]
    if award.how == rules.DISENCHANT:
        return "disenchanted"
    said = rules.HOW_ROLL_TEXT.get(award.how, render.md(award.how))
    return f"{said}, {award.roll}" if award.roll is not None else said


def _deal(events: Sequence[Winner], drops: Sequence[Drop]) -> dict[int, list[Winner]]:
    """Which drop each award or receipt was of, by the drop's number. One that names its boss is dealt
    first, to that boss's drops, else to one of no known boss; the rest to what's left, by time."""
    out: dict[int, list[Winner]] = {d.id: [] for d in drops}
    waiting = sorted(events, key=lambda w: w.at)

    def deal(some: list[Winner], to: Callable[[Drop], bool]) -> None:
        slots = [d for d in sorted(drops, key=lambda d: d.at) if to(d) for _ in range(d.copies - len(out[d.id]))]
        for w, d in _in_order(some, slots):
            out[d.id].append(w)
            waiting.remove(w)
    for boss in {d.boss for d in drops if d.boss}:
        deal([w for w in waiting if w.boss == boss], lambda d: d.boss == boss)
    deal([w for w in waiting if w.boss], lambda d: d.boss is None)
    deal(list(waiting), lambda d: True)
    return out


def _in_order(events: Sequence[Winner], slots: Sequence[Drop]) -> list[tuple[Winner, Drop]]:
    """As many pairs as there can be, with the least time between drops and winners in all, and the first
    to drop going to the first to get one. (Both are in order of time.)"""
    n, m = len(events), len(slots)
    best = [[0.0] * (m + 1) for _ in range(n + 1)]
    for i in range(1, n + 1):
        for j in range(1, m + 1):
            pair = best[i - 1][j - 1] + _apart(slots[j - 1].at, events[i - 1].at)
            without = [best[i][j - 1]] if j > i else [best[i - 1][j]] if i > j else []
            best[i][j] = min([pair, *without])
    out, i, j = [], n, m
    while i and j:
        if j > i and best[i][j] == best[i][j - 1]:
            j -= 1
        elif i > j and best[i][j] == best[i - 1][j]:
            i -= 1
        else:
            out.append((events[i - 1], slots[j - 1]))
            i, j = i - 1, j - 1
    return out[::-1]


def _apart(dropped: int, got: int) -> int:
    """Seconds from a drop to who got it. Before it dropped only if two games' clocks differ, so that
    counts for more; and not at all past that."""
    late = got - dropped
    return late if late >= 0 else (CLOCKS if late >= -CLOCKS else 10**8) - late


def copies(night: Night) -> dict[int, list[Copy]]:
    """Who got each copy of each drop, by the drop's number."""
    out: dict[int, list[Copy]] = {}
    by_item: dict[int, list[Drop]] = {}
    for d in sorted(night.drops, key=lambda d: d.at):
        by_item.setdefault(d.item_id, []).append(d)
    for item_id, drops in by_item.items():
        handed: dict[int, set[str]] = {}  # everyone the games have with each drop
        awards, receipts = (_deal(kind.get(item_id, []), drops) for kind in (night.awards, night.receipts))
        for d in drops:
            # Whoever received it and then handed it on isn't who got it: awards come first, and the
            # receipts after them only fill the copies that are left.
            got, rest = sorted(awards[d.id], key=lambda w: w.at), sorted(receipts[d.id], key=lambda w: w.at)
            handed[d.id] = {w.who.lower() for w in [*got, *rest]}
            for w in got:
                if same := next((r for r in rest if r.who.lower() == w.who.lower()), None):
                    rest.remove(same)
            found: list[Winner | None] = [*got, *rest][:d.copies]
            out[d.id] = [Copy(w, w.who if w else "") for w in found + [None] * (d.copies - len(found))]
        for word in night.words.get(item_id, []):
            # The drop that went to whom they corrected, else the one it was said of.
            drop = min(drops, key=lambda d: (bool(word.was) and word.was.lower() not in handed[d.id],
                                             _apart(d.at, word.at), abs(d.at - word.at)))
            _correct(out[drop.id], word)
    return out


def _correct(got: list[Copy], word: Word) -> None:
    """Puts an officer's word in the place of the copy it was said of: the one that still stands as it did
    then, else one the games now agree on, else by its place. The others stay as they are."""
    free = sorted((i for i, c in enumerate(got) if c.word is None), key=lambda i: i != word.copy)
    if free:
        at = next((i for who in (word.was, word.who, "") for i in free if got[i].was.lower() == who.lower()), free[0])
        known = got[at].winner
        got[at] = Copy(known if known and known.who.lower() == word.who.lower() else Winner(word.who), got[at].was, word)


def winners(night: Night) -> dict[int, list[Winner | None]]:
    """Who got each drop, by its number: one a copy, None where nobody knows."""
    return {number: [c.winner for c in got] for number, got in copies(night).items()}


def _line(d: Drop, w: Winner | None, classes: Mapping[str, str]) -> str:
    item = render.with_emoji(d.emoji, render.linked(render.md(d.item), d.url))
    if w is None:
        return f"{item} → *not noted*"
    if w.who.lower() == DISENCHANTED.lower():
        return f"{item} → *disenchanted*"
    who = render.with_emoji(classes.get((w.cls or "").upper(), ""), f"**{render.md(w.who)}**")
    return f"{item} → {who}" + (f" · {w.how}" if w.how else "")


def cards(night: Night, classes: Mapping[str, str] = {}) -> list[render.Card]:
    """`classes`: the class emojis, by the class's file name."""
    got = winners(night)
    by_boss: dict[str | None, list[str]] = {}
    for d in sorted(night.drops, key=lambda d: d.at):
        by_boss.setdefault(d.boss, []).extend(_line(d, w, classes) for w in got[d.id])
    lines: list[str] = []
    for boss in sorted(by_boss, key=lambda b: b is None):  # in the order they died, the rest last
        first, *rest = by_boss[boss]
        lines += [f"{chr(10) if lines else ''}__{render.md(boss) if boss else 'Trash and the rest'}__\n{first}", *rest]
    count = sum(d.copies for d in night.drops)
    return [replace(c, colour=0xA335EE) for c in render.split_cards(
        f"{render.md(night.raid)} · {rules.day_label(dt.date.fromisoformat(night.night))}", render.plural(count, "item"), lines, FOOTER)]


def drop_label(d: Drop, raid: str, got: Sequence[Copy], copy: int) -> str:
    """One copy of a drop in /loot winner's list: 'Crystalline Rampart (1 of 2) · Amethrax · Corvin Dusk'."""
    which = f" ({copy + 1} of {d.copies})" if d.copies > 1 else ""
    w = got[copy].winner
    return f"{d.item}{which} · {d.boss or raid} · {w.who if w else 'not noted'}"
