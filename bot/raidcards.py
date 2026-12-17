"""How the personal raid summaries look in Discord: what performance.py has to say, as cards."""
from __future__ import annotations

import re

import discord

from . import render
from .performance import Best, Note, Record

# Quiet on purpose: two signs only, a trophy for a personal best and a light bulb for next time, and no red.
KILL, WIPE, NIGHT = 0x4CAF6D, 0xD9A441, 0xC8A45C
CARD = 3400  # characters of text on one card; a Discord layout message takes 4000
BOSSES = 12  # on one card: a layout message takes 40 parts
ONLY_YOU = "Compared only with your own pulls"

# Spells and the like, to be picked out in bold: capitalised words in a row, without the sentence's own first word.
_NAME = re.compile(r"\bSlice and Dice\b|\b(?!(?:No|The|Its|Your|You|In|At|A|All|Only|Once|Stay|Press|Walk|Keep|Use)\b)[A-Z][\w']+"
                   r"(?:(?: (?:of|the)){0,2} [A-Z][\w']+)+")


def bar(left: float) -> str:
    """The boss's health as it was left, like the game's bar: full is full."""
    full = min(10, max(1 if left > 0 else 0, round(left / 10)))
    return "▰" * full + "▱" * (10 - full)


def _said(text: str) -> str:
    return _NAME.sub(lambda m: f"**{m[0]}**", text)


def _figure(record: Record) -> str:
    """In bold, with what it's held against after it."""
    what, sep, rest = record.text.partition(" (")
    return f"**{what}**{sep}{rest}"


def _result(note: Note) -> str:
    """Under a boss's name, small: how it went, and their figures. A wipe has the boss's health below it."""
    facts = [f"{note.result[:1].upper()}{note.result[1:]}", note.length, *(_figure(r) for r in note.records if not r.best)]
    out = "-# " + " · ".join(f for f in facts if f)
    if note.left is not None:
        out += f"\n{bar(note.left)} {'best try: ' if note.night else ''}boss at {note.left:.0f}%"
    if note.best:
        out += " · **the raid's best try so far**"
    return out


def _bests(note: Note) -> list[str]:
    return [f"🏆 {_figure(r)}" for r in note.records if r.best]


def _footer(*parts: str) -> discord.ui.TextDisplay:
    return discord.ui.TextDisplay("-# " + " · ".join(p for p in parts if p))


def _card(colour: int, *items: discord.ui.Item) -> discord.ui.LayoutView:
    view, box = discord.ui.LayoutView(timeout=None), discord.ui.Container(accent_colour=colour)
    for item in items:
        box.add_item(item)
    view.add_item(box)
    return view


def pull_card(note: Note, name: str, zone: str) -> discord.ui.LayoutView:
    """The message about one pull."""
    parts = [discord.ui.TextDisplay(f"-# {render.md(zone.upper())}\n### {note.boss}\n{_result(note)}"),
             discord.ui.Separator()]
    if best := _bests(note):
        parts.append(discord.ui.TextDisplay("\n".join(best)))
    for title, said in (("Went well", note.good), ("💡 For next time", note.bad)):
        if said:
            parts.append(discord.ui.TextDisplay("\n".join([f"**{title}**", *(f"- {_said(s)}" for s in said)])))
    if rest := [*note.plain, *(f"-# {s}" for s in note.small)]:
        parts.append(discord.ui.TextDisplay("\n".join(rest)))
    return _card(KILL if note.kill else WIPE, *parts, discord.ui.Separator(visible=False),
                 _footer(render.md(name), note.spec, ONLY_YOU))


def _boss(note: Note) -> str:
    """A boss on the night's card: shorter, without headings."""
    out = [f"### {note.boss}", _result(note), *_bests(note), *(f"- {_said(s)}" for s in note.good)]
    out += [f"💡 {'' if i else '**For next time:** '}{_said(s)}" for i, s in enumerate(note.bad)]
    if not (note.good or note.bad):
        out += [f"-# {s}" for s in note.plain]
    return "\n".join(out + [f"-# {s}" for s in note.small])


def night_cards(title: str, zones: list[str], notes: list[Note], name: str) -> list[discord.ui.LayoutView]:
    """The messages about a night: one card, or more when it doesn't fit."""
    if not notes:
        return []
    kills = sum(n.kill for n in notes)
    count = f"{kills} of {len(notes)} bosses killed" if len(notes) > 1 else ""
    new = sum(any(r.best for r in n.records) for n in notes)
    beaten = f"🏆 personal best on {new} boss{'es' if new > 1 else ''}" if new else ""
    head = f"## {title}\n-# " + " · ".join(p for p in (render.md(" and ".join(zones)), count, beaten) if p)
    pages: list[list[str]] = [[]]
    for text in map(_boss, notes):
        if pages[-1] and (len(pages[-1]) >= BOSSES or sum(map(len, pages[-1])) + len(text) > CARD):
            pages.append([])
        pages[-1].append(text[:CARD])
    out = []
    for i, page in enumerate(pages):
        parts = [discord.ui.TextDisplay(head)] if i == 0 else []
        for text in page:
            if parts:
                parts.append(discord.ui.Separator())
            parts.append(discord.ui.TextDisplay(text))
        if i == len(pages) - 1:
            parts += [discord.ui.Separator(), _footer(render.md(name), ONLY_YOU)]
        out.append(_card(NIGHT, *parts))
    return out


def bests_cards(name: str, bests: list[Best]) -> list[discord.ui.LayoutView]:
    """/myraid bests: every boss they've killed."""
    if not bests:
        return [_card(NIGHT, discord.ui.TextDisplay(f"### Personal bests\nNo boss kills with **{render.md(name)}** yet."))]
    specs = len({b.spec for b in bests}) > 1
    pages: list[list[str]] = [[]]
    for b in bests:
        small = " · ".join(p for p in (b.spec if specs else "", f"{b.kills} kill{'s' if b.kills > 1 else ''}") if p)
        text = "\n".join([f"### {b.boss}", *(f"**{what}** · {when}" for what, when in b.said), f"-# {small}"])
        if sum(map(len, pages[-1])) + len(text) > CARD:
            pages.append([])
        pages[-1].append(text)
    return [_card(NIGHT, discord.ui.TextDisplay(f"## 🏆 Personal bests\n-# {render.md(name)}"), discord.ui.Separator(),
                  discord.ui.TextDisplay("\n\n".join(page)), discord.ui.Separator(), _footer(ONLY_YOU)) for page in pages]


def joined_card(name: str) -> discord.ui.LayoutView:
    """The test message when someone joins."""
    return _card(NIGHT, discord.ui.TextDisplay(
        f"### You're in\nYou'll get your own raid summaries for **{render.md(name)}** here, for every guild raid that's logged "
        "from now on: after each pull, and at the end of the night."), discord.ui.Separator(), discord.ui.TextDisplay(
        "-# `/myraid when` for the night only · `/myraid last` for your newest raid · `/myraid bests` for your personal bests · `/myraid stop` ends them and deletes what "
        "was kept. Run those in the server, not here."))
