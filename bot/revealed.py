"""Epics other players' games have seen, for the officers to put on the list before they drop for us.

Forever keeps raid loot out of the game files: an item's details only reach a player's game once
that player has seen the item. ForeverChanges (foreverchanges.pro) gathers what players' games have
seen and lists the latest items revealed on one page. With REVEALED_WATCH on, the bot reads that one
page a few times a day and shows the officers the epics it hasn't shown them before, in
#loot-officers with Import and Not these. Nothing goes on the list until an officer presses Import.

The site's terms ask visitors not to overload it with automated requests and not to republish its
compiled data wholesale: so one page, CHECK_SECONDS apart, and only the ID, name, quality, item
level and slot of the items on it. The page says nothing of where an item drops.

Everything read from the page is somebody else's text: IDs and levels are taken as numbers, names
are cut to NAME_MAX and escaped where they are shown (render.md).
"""
from __future__ import annotations

import html
import logging
import re
from dataclasses import dataclass

import aiohttp

log = logging.getLogger("noctis.revealed")

SITE = "ForeverChanges"
URL = "https://foreverchanges.pro/hidden-items"
CHECK_SECONDS = 6 * 3600
MIN_QUALITY = 4  # epic and legendary
MAX_PAGE = 4 * 1024 * 1024
MAX_ITEMS = 300
NAME_MAX = 60

_LIST = re.compile(r'<ul class="hid-recent">(.*?)</ul>', re.S)
_ROW = re.compile(r'<a class="[^"]*\bwq(\d)\b[^"]*" href="/item/(\d{1,8})(?:/[^"]*)?"[^>]*>(.*?)</a>'
                  r'(?:\s*<small>(.*?)</small>)?', re.S)
_TAG = re.compile(r"<[^>]*>")
_DETAILS = re.compile(r"Item level (\d{1,4})(?:, (.+))?")


@dataclass(frozen=True)
class Revealed:
    item_id: int
    name: str
    quality: int
    item_level: int | None = None
    slot: str | None = None


def _text(fragment: str | None) -> str:
    return " ".join(html.unescape(_TAG.sub(" ", fragment or "")).split())


def parse(page: str) -> list[Revealed] | None:
    """The page's "Latest items revealed" list, each item once; None if the list isn't on the
    page (the site has changed its layout, or answered with something else)."""
    lists = _LIST.findall(page)
    if not lists:
        return None
    items: dict[int, Revealed] = {}
    for quality, item_id, name, details in _ROW.findall("\n".join(lists)):
        iid, name = int(item_id), _text(name)[:NAME_MAX].strip()
        if iid <= 0 or not name or iid in items:
            continue
        m = _DETAILS.fullmatch(_text(details))
        items[iid] = Revealed(iid, name, int(quality), int(m[1]) if m else None,
                              (m[2][:40].strip() or None) if m and m[2] else None)
        if len(items) >= MAX_ITEMS:
            break
    return list(items.values())


async def fetch(session: aiohttp.ClientSession, url: str = URL) -> list[Revealed] | None:
    """Reads the page; None if the site can't be reached or the list isn't on it."""
    try:
        async with session.get(url, timeout=aiohttp.ClientTimeout(total=30)) as resp:
            if resp.status != 200:
                log.warning("%s answered %d", SITE, resp.status)
                return None
            raw = b""
            async for chunk in resp.content.iter_chunked(65536):
                raw += chunk
                if len(raw) > MAX_PAGE:
                    log.warning("%s's page is over %d bytes: not read", SITE, MAX_PAGE)
                    return None
    except (aiohttp.ClientError, TimeoutError) as exc:
        log.warning("Couldn't read %s: %s", SITE, exc)
        return None
    items = parse(raw.decode("utf-8", errors="replace"))
    if items is None:
        log.warning("%s's page has no list of revealed items any more: its layout may have changed", SITE)
    return items


def batches(items: list[Revealed], limit: int = 3000) -> list[list[Revealed]]:
    """The items in as few posts as fit a Discord message: highest item level first."""
    out: list[list[Revealed]] = []
    size = 0
    for item in sorted(items, key=lambda i: (-(i.item_level or 0), i.item_id)):
        cost = len(item.name) + len(item.slot or "") + 24  # escapes, brackets, a heading now and then
        if not out or size + cost > limit:
            out.append([])
            size = 0
        out[-1].append(item)
        size += cost
    return out
