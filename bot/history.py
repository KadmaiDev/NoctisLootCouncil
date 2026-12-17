"""The loot history: a post per raid night with every drop and who got it. No Discord or database here.

Who got a drop, the surest first: what an officer said (/loot winner), an award made with the addon, else
who the game's loot chat said received it. Under master loot that's whoever it was handed to; an item traded
on afterwards stays with the first, until an officer corrects it."""
from __future__ import annotations

import datetime as dt
from dataclasses import dataclass, field, replace
from typing import Mapping, Sequence

from . import render, rules
from .model import AwardInfo

AWARD = 10**9  # drops known only from an award are numbered below minus this
DISENCHANTED = "Disenchanted"  # /loot winner's word for an item nobody kept
FOOTER = "Wrong or missing? Officers: /loot winner"


@dataclass(frozen=True)
class Winner:
    who: str
    cls: str | None = None
    how: str = ""  # "council, 3 of 4 votes", "main-spec roll, 87"; '' when only the game's loot chat said so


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
    set_to: str | None = None  # what an officer said


@dataclass(frozen=True)
class Night:
    raid: str
    night: str  # ISO date
    drops: list[Drop] = field(default_factory=list)
    awards: dict[int, list[Winner]] = field(default_factory=dict)  # by item, in order
    receipts: dict[int, list[Winner]] = field(default_factory=dict)


def how(award: AwardInfo) -> str:
    """How it was won, on one line."""
    if award.how == rules.COUNCIL:
        return render.council_how(award.note).partition("\n")[0]
    if award.how == rules.DISENCHANT:
        return "disenchanted"
    said = rules.HOW_ROLL_TEXT.get(award.how, render.md(award.how))
    return f"{said}, {award.roll}" if award.roll is not None else said


def winners(night: Night) -> dict[int, list[Winner | None]]:
    """Who got each drop, by its number: one a copy, None where nobody knows."""
    out: dict[int, list[Winner | None]] = {}
    pools: dict[int, list[Winner]] = {}
    for d in night.drops:
        if d.item_id not in pools:
            awards = list(night.awards.get(d.item_id, []))
            named = {w.who.lower() for w in awards}
            # Whoever received it and then handed it on isn't who got it: awards come first, and the
            # receipts after them only fill the copies that are left.
            pools[d.item_id] = awards + [w for w in night.receipts.get(d.item_id, []) if w.who.lower() not in named]
    for d in sorted(night.drops, key=lambda d: d.at):
        if d.set_to:
            pool = pools[d.item_id]
            known = next((w for w in pool if w.who.lower() == d.set_to.lower()), None)
            if known:
                pool.remove(known)
            out[d.id] = [known or Winner(d.set_to)] + [None] * (d.copies - 1)
    for d in sorted(night.drops, key=lambda d: d.at):
        pool = pools[d.item_id]
        got = out.setdefault(d.id, [None] * d.copies)
        for i, w in enumerate(got):
            if w is None and pool:
                got[i] = pool.pop(0)
    return out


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


def drop_label(d: Drop, raid: str, who: Sequence[Winner | None]) -> str:
    """A drop in /loot winner's list: 'Crystalline Rampart · Wed 16 Dec · Amethrax · Corvin Dusk'."""
    names = ", ".join(w.who for w in who if w) or "not noted"
    return " · ".join(p for p in (d.item, d.boss or raid, names) if p)
