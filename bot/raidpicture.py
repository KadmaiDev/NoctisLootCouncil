"""The raid check's tables, drawn as pictures: Discord has no tables, and text ones break on a phone.

One table for what was on the bosses (a row a debuff, a column a boss) and one for the raiders (what
they brought). Every figure is written out; the bar under it and the warning mark only make the poor
ones quick to find. Twice the size they show at, like titleimage.py's, in Pillow's own font (Aileron,
CC0) with titleimage's for the headings, and for names with letters Pillow's hasn't got: any accent.
"""
from __future__ import annotations

import io

from PIL import Image, ImageDraw, ImageFont

from . import raidcheck
from .raidcheck import Boss, Check, Raider
from .titleimage import FONT as HEADING_FONT

WIDTH, PAD = 1100, 36
BOSSES_ACROSS = 4  # more go on a further picture
RAIDERS_DOWN = 25
BG, LINE, TRACK = "#16181d", "#2a2d35", "#30343d"
TEXT, DIM, GOLD = "#f2f3f5", "#a3a8b3", "#ffd100"
GOOD, WARN, BAD = "#0aac23", "#fbb315", "#dc3c3d"
CLASS_COLOURS = {"Druid": "#ff7c0a", "Hunter": "#aad372", "Mage": "#3fc7eb", "Paladin": "#f48cba",
                 "Priest": "#ffffff", "Rogue": "#fff468", "Shaman": "#0070dd", "Warlock": "#8788ee",
                 "Warrior": "#c69b6d"}


def _font(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.load_default(size)


def _heading(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(HEADING_FONT), size)


def _fit(text: str, font: ImageFont.FreeTypeFont, room: float) -> str:
    if font.getlength(text) <= room:
        return text
    while text and font.getlength(text + "…") > room:
        text = text[:-1]
    return text.rstrip() + "…"


def _wrap(text: str, font: ImageFont.FreeTypeFont, room: float) -> list[str]:
    """In one or two lines, broken between words."""
    words = text.split()
    for cut in range(len(words), 0, -1):
        first = " ".join(words[:cut])
        if cut == 1 or font.getlength(first) <= room:
            rest = " ".join(words[cut:])
            return [_fit(first, font, room)] + ([_fit(rest, font, room)] if rest else [])
    return [""]


def _canvas(height: int, title: str) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    img = Image.new("RGB", (WIDTH, height), BG)
    draw = ImageDraw.Draw(img)
    draw.text((PAD, 50), title, font=_heading(38), fill=GOLD, anchor="lm")
    return img, draw


def _png(img: Image.Image) -> bytes:
    out = io.BytesIO()
    img.save(out, "PNG", optimize=True)
    return out.getvalue()


def _warning(draw: ImageDraw.ImageDraw, x: float, y: float) -> None:
    """A small filled triangle with an exclamation mark: the poor ones, for those who can't tell red."""
    draw.polygon([(x, y + 12), (x + 14, y - 13), (x + 28, y + 12)], fill=BAD)
    draw.line([(x + 14, y - 4), (x + 14, y + 3)], fill="#ffffff", width=3)
    draw.rectangle((x + 13, y + 7, x + 15, y + 9), fill="#ffffff")


def _meter(draw: ImageDraw.ImageDraw, x: float, y: float, width: float, share: float, colour: str, text: str,
           bad: bool) -> None:
    """The figure with its bar under it, left-aligned at x; y is the row's middle."""
    font = _font(30)
    draw.text((x, y - 7), text, font=font, fill=TEXT, anchor="lm")
    if bad:
        _warning(draw, x + font.getlength(text) + 10, y - 7)
    top = y + 16
    draw.rounded_rectangle((x, top, x + width, top + 7), radius=3, fill=TRACK)
    if share > 0:
        draw.rounded_rectangle((x, top, x + max(7, width * min(1, share)), top + 7), radius=3, fill=colour)


def bosses(c: Check) -> list[bytes]:
    """What was on each boss. A picture for every BOSSES_ACROSS of them."""
    if not c.debuffs:
        return []
    groups = [c.bosses[i:i + BOSSES_ACROSS] for i in range(0, len(c.bosses), BOSSES_ACROSS)]
    return [_bosses(c, group) for group in groups]


def _bosses(c: Check, group: list[Boss]) -> bytes:
    row, head = 72, 212
    img, draw = _canvas(head + row * len(c.debuffs) + 16, "Debuffs kept on the boss")
    label_w = 330
    col = min(370.0, (WIDTH - 2 * PAD - label_w) / len(group))
    name_font, small = _font(27 if len(group) < 4 else 23), _font(21)
    for i, b in enumerate(group):
        x = PAD + label_w + i * col
        lines = _wrap(b.short, name_font, col - 20)
        for n, line in enumerate(lines):
            draw.text((x, 168 - 32 * (len(lines) - n)), line, font=name_font, fill=TEXT, anchor="lm")
        for n, line in enumerate(_wrap(b.result, small, col - 14)):
            draw.text((x, 168 + 25 * n), line, font=small, fill=DIM, anchor="lm")
    for n, d in enumerate(c.debuffs):
        top = head + n * row
        y = top + row / 2
        draw.line((PAD, top, WIDTH - PAD, top), fill=LINE, width=2)
        draw.text((PAD, y), _fit(d.label, _font(28), label_w - 16), font=_font(28), fill=TEXT, anchor="lm")
        for i, b in enumerate(group):
            up = b.uptime(d.label)
            bad = up < raidcheck.LOW and not d.optional
            colour = DIM if d.optional else GOOD if up >= raidcheck.GOOD else BAD if bad else WARN
            _meter(draw, PAD + label_w + i * col, y, col - 34, up / 100, colour, f"{up}%", bad)
    return _png(img)


def raiders(c: Check) -> list[bytes]:
    """What each raider brought. A picture for every RAIDERS_DOWN of them."""
    return [_raiders(c.raiders[i:i + RAIDERS_DOWN]) for i in range(0, len(c.raiders), RAIDERS_DOWN)]


def _raiders(group: list[Raider]) -> bytes:
    row, head = 62, 140
    img, draw = _canvas(head + row * len(group) + 16, "What each raider brought")
    cols = {"Flask or elixir": 490, "Food": 690, "Potions": 872, "Deaths": 980}
    for label, x in cols.items():
        draw.text((x, 112), label, font=_font(23), fill=DIM, anchor="lm")
    for n, r in enumerate(group):
        top = head + n * row
        y = top + row / 2
        draw.line((PAD, top, WIDTH - PAD, top), fill=LINE, width=2)
        draw.rounded_rectangle((PAD, y - 17, PAD + 8, y + 17), radius=4, fill=CLASS_COLOURS.get(r.cls, DIM))
        font = _font(29) if r.name.isascii() else _heading(30)
        name = _fit(r.name, font, 300)
        draw.text((PAD + 22, y), name, font=font, fill=TEXT, anchor="lm")
        draw.text((PAD + 22 + font.getlength(name) + 12, y + 2), r.cls, font=_font(21), fill=DIM, anchor="lm")
        for label, count, bad in (("Flask or elixir", r.flask, raidcheck.no_flask(r)), ("Food", r.food, raidcheck.no_food(r))):
            if not r.listed:
                draw.text((cols[label], y), "not listed", font=_font(22), fill=DIM, anchor="lm")
                continue
            share = count / r.listed
            # Some elixirs aren't listed at the pull, so few seen isn't poor unless a death showed it.
            colour = BAD if bad else GOOD if share >= 0.85 else DIM if label != "Food" else WARN
            _meter(draw, cols[label], y, 150, share, colour, f"{count} of {r.listed}", bad)
        dry = raidcheck.no_potion(r)
        draw.text((cols["Potions"], y), str(r.potions), font=_font(29), fill=TEXT, anchor="lm")
        if dry:
            _warning(draw, cols["Potions"] + 28, y)
        draw.text((cols["Deaths"], y), str(r.deaths), font=_font(29), fill=TEXT if r.deaths else DIM, anchor="lm")
    return _png(img)
