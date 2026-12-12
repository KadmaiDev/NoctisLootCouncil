"""Item icons, slots, quality and Wowhead links, looked up on Wowhead: its Forever database first,
then Classic's.

Wowhead's Forever data has Forever's own version of an item, so its quality is used until the game
reports one. Not every item is in it yet: for those, Classic's database gives the icon and slot only,
since its pages show Season of Discovery's version of some items. An item not in Forever's data is
asked about again a day later (Wowhead keeps adding them); one in neither simply goes without.

Where an item drops comes from Wowhead's item feed for Forever (`item=<id>&xml`): the boss and the
zone its players' games have reported, which for a new raid's loot it learns over the first weeks.
The zone's name is asked for once (`tooltip/zone/<id>`). An item it has no source for yet is asked
about again a day later while that still matters (store.item_info_due).

The feed also says what kind of thing an item is. Enchanting materials (a Nexus Crystal, a shard)
are what disenchanting a drop gives, and the game announces them in loot chat like a drop: the bot
keeps them off the list (store.materials_listed).
"""
from __future__ import annotations

import dataclasses
import html
import json
import logging
import re
from dataclasses import dataclass

import aiohttp

log = logging.getLogger("noctis")

FOREVER, CLASSIC = "forever", "classic"
TOOLTIP_URL = "https://nether.wowhead.com/{env}/tooltip/item/{id}"
ICON_URL = "https://wow.zamimg.com/images/wow/icons/large/{icon}.jpg"
PAGE_URL = "https://www.wowhead.com/{env}/item={id}/{slug}"
SOURCE_URL = "https://www.wowhead.com/forever/item={id}&xml"
ZONE_URL = "https://nether.wowhead.com/forever/tooltip/zone/{id}"
MAX_FEED = 512 * 1024
TRADE_GOODS, ENCHANTING = 7, 12  # the feed's "classs" and "subclass" of an enchanting material
RETRY_SECONDS = 86400
TIMEOUT = aiohttp.ClientTimeout(total=15)

# '<table width="100%"><tr><td>Two-Hand</td><th>...Staff...</th>': the slot and the armour or weapon type.
# A cloak's row has the slot alone ('<td>Back</td></tr>').
_SLOT = re.compile(r'<table width="100%"><tr><td>(.*?)</td>(?:<th>(.*?)</th>)?', re.S)
_TAG = re.compile(r"<[^>]+>")
_ICON = re.compile(r"^[a-z0-9_]{1,64}$")
# A two-column row of the tooltip: the slot and type, a weapon's damage and speed.
_ROW = re.compile(r'<table width="100%">\s*<tr>\s*<td>(.*?)</td>\s*(?:<th>(.*?)</th>\s*)?</tr>\s*</table>', re.S)
_BREAK = re.compile(r"<br\s*/?>|</?(?:table|tr|td|th|div)\b[^>]*>", re.I)
_COMMENT = re.compile(r"<!--.*?-->", re.S)
_DROPPED = re.compile(r'<div class="whtt-(?:sellprice|extra)[^"]*">.*?</div>', re.S)
STATS_MAX = 900
_FEED_JSON = re.compile(r"<json><!\[CDATA\[(.*?)\]\]></json>", re.S)
_zones: dict[int, str | None] = {}  # zone names asked for so far, while the bot runs


@dataclass(frozen=True)
class ItemInfo:
    found: bool
    env: str | None = None   # forever or classic: which of Wowhead's databases has it
    name: str | None = None
    quality: int | None = None  # Forever's only
    icon: str | None = None
    slot: str | None = None  # 'Two-Hand · Staff', as /loot add writes it
    # Forever's only: the tooltip's lines ('Item Level 75 · Binds when picked up', '529 Armor', '+24 Strength',
    # 'Equip: ...'), one a line; '' when there are none. Other people's text: escaped where it's shown.
    stats: str = ""
    boss: str | None = None  # Forever's only: what drops it, 'Bandalar, Summit Guardian'
    zone: str | None = None  # and where: 'Hyjal Summit'
    material: bool | None = None  # Forever's only: an enchanting material; None when the feed didn't say


def source_text(zone: str | None, boss: str | None) -> str | None:
    """'Hyjal Summit, Bandalar, Summit Guardian': where Wowhead says an item drops."""
    return ", ".join(p for p in (zone, boss) if p) or None


def icon_url(icon: str) -> str:
    return ICON_URL.format(icon=icon)


def slug(name: str) -> str:
    """'Staff of Jordan' -> 'staff-of-jordan', as Wowhead's page addresses end."""
    return re.sub(r"[^a-z0-9]+", "-", name.lower().replace("'", "")).strip("-")


def page_url(item_id: int, name: str, env: str = FOREVER) -> str:
    return PAGE_URL.format(env=env, id=item_id, slug=slug(name)).rstrip("/")


def _text(fragment: str) -> str:
    return html.unescape(_TAG.sub("", fragment)).strip()


def _lines(fragment: str) -> list[str]:
    """A piece of the tooltip as its lines of text. A two-column row ('147 - 222 Damage' | 'Speed 3.00')
    is one line."""
    fragment = _ROW.sub(lambda m: "\n" + " · ".join(p for p in (_text(m[1]), _text(m[2] or "")) if p) + "\n", fragment)
    fragment = _BREAK.sub("\n", fragment)
    return [line for line in (" ".join(_text(raw).split()) for raw in fragment.split("\n")) if line]


def parse_stats(tooltip: str) -> str:
    """The tooltip as lines: what kind of item it is ('Item Level 75 · Binds when picked up'), then
    each number ('529 Armor', '+24 Strength'; a weapon's damage and speed share one, as in the game)
    and each effect on a line of its own.
    Left out: the name, the slot and type (the post has them), the level it needs, durability and
    the sell price."""
    tooltip = _COMMENT.sub("", tooltip)
    tooltip = _DROPPED.sub("", tooltip)
    tooltip = re.sub(r"<b\b[^>]*>.*?</b>", "", tooltip, count=1, flags=re.S)  # the name
    upper, _, lower = tooltip.partition("</td></tr></table><table><tr><td>")
    slot = _ROW.search(upper)
    kind = _lines(upper[:slot.start()] if slot else upper)
    numbers = [n for n in _lines(upper[slot.end():]) if not n.startswith("Durability ")] if slot else []
    effects = [e for e in _lines(lower) if not e.startswith("Requires Level ")]
    lines = [" · ".join(kind), *numbers, *effects]
    return "\n".join(line[:300] for line in lines if line)[:STATS_MAX]


def parse(data: dict, env: str) -> ItemInfo:
    icon = str(data.get("icon") or "").lower()
    tooltip = str(data.get("tooltip") or "")
    m = _SLOT.search(tooltip)
    slot = " · ".join(p for p in (_text(m[1]), _text(m[2] or "")) if p) if m else ""
    quality = data.get("quality") if env == FOREVER and isinstance(data.get("quality"), int) else None
    return ItemInfo(found=True, env=env, name=str(data.get("name") or "") or None, quality=quality,
                    icon=icon if _ICON.match(icon) else None, slot=slot or None,
                    stats=parse_stats(tooltip) if env == FOREVER else "")


async def _fetch_env(session: aiohttp.ClientSession, item_id: int, env: str) -> ItemInfo | None:
    async with session.get(TOOLTIP_URL.format(env=env, id=item_id), timeout=TIMEOUT) as r:
        if r.status == 404:
            return ItemInfo(found=False)
        if r.status != 200:
            log.warning("Wowhead lookup for item %s (%s): HTTP %s", item_id, env, r.status)
            return None
        data = await r.json(content_type=None)
    return parse(data, env) if isinstance(data, dict) and data.get("name") else ItemInfo(found=False)


def _feed_json(feed: str) -> dict | None:
    m = _FEED_JSON.search(feed)
    try:
        data = json.loads("{" + m[1] + "}") if m else None
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def parse_material(feed: str) -> bool | None:
    """Whether Wowhead's item feed calls the item an enchanting material (trade goods, enchanting:
    what disenchanting gives, not a formula); None when it doesn't say what kind of thing it is."""
    data = _feed_json(feed)
    kind = data.get("classs") if data else None
    if not isinstance(kind, int) or isinstance(kind, bool):
        return None
    return kind == TRADE_GOODS and data.get("subclass") == ENCHANTING


def parse_source(feed: str) -> tuple[str | None, int | None]:
    """(what drops it, the zone's ID) from Wowhead's item feed; (None, None) when it names no source.
    Only a creature's name is taken: 'sourcemore' also lists quests, vendors and objects."""
    data = _feed_json(feed)
    if data is None:
        return None, None
    more = data.get("sourcemore")
    for s in more if isinstance(more, list) else []:
        if not isinstance(s, dict):
            continue
        boss = _text(str(s["n"]))[:80] if s.get("t") == 1 and isinstance(s.get("n"), str) else ""
        zone = s.get("z") if isinstance(s.get("z"), int) and not isinstance(s.get("z"), bool) and s["z"] > 0 else None
        if boss or zone:
            return boss or None, zone
    return None, None


async def _zone_name(session: aiohttp.ClientSession, zone_id: int) -> str | None:
    if zone_id not in _zones:
        async with session.get(ZONE_URL.format(id=zone_id), timeout=TIMEOUT) as r:
            if r.status not in (200, 404):
                return None  # not kept: asked again with the next item
            data = await r.json(content_type=None) if r.status == 200 else {}
        name = _text(str(data.get("name") or ""))[:60] if isinstance(data, dict) else ""
        _zones[zone_id] = name or None
    return _zones[zone_id]


async def _fetch_source(session: aiohttp.ClientSession,
                        item_id: int) -> tuple[str | None, str | None, bool | None]:
    """(boss, zone name, enchanting material) for a Forever item; each None when Wowhead doesn't say
    or can't be asked: the item's icon and link don't wait on it."""
    try:
        async with session.get(SOURCE_URL.format(id=item_id), timeout=TIMEOUT) as r:
            if r.status != 200:
                log.warning("Wowhead's item feed for %s: HTTP %s", item_id, r.status)
                return None, None, None
            raw = b""
            async for chunk in r.content.iter_chunked(65536):
                raw += chunk
                if len(raw) > MAX_FEED:
                    return None, None, None
            feed = raw.decode("utf-8", errors="replace")
        boss, zone_id = parse_source(feed)
        return boss, await _zone_name(session, zone_id) if zone_id else None, parse_material(feed)
    except (aiohttp.ClientError, TimeoutError, ValueError) as exc:
        log.warning("Wowhead's item feed for %s failed: %s", item_id, exc)
        return None, None, None


async def fetch(session: aiohttp.ClientSession, item_id: int) -> ItemInfo | None:
    """What Wowhead knows about an item; ItemInfo(found=False) if nothing, None if it couldn't be asked."""
    try:
        info = await _fetch_env(session, item_id, FOREVER)
        if info is not None and not info.found:
            info = await _fetch_env(session, item_id, CLASSIC)
    except (aiohttp.ClientError, TimeoutError, ValueError) as exc:
        log.warning("Wowhead lookup for item %s failed: %s", item_id, exc)
        return None
    if info is not None and info.found and info.env == FOREVER:
        boss, zone, material = await _fetch_source(session, item_id)
        info = dataclasses.replace(info, boss=boss, zone=zone, material=material)
    return info


async def fetch_icon(session: aiohttp.ClientSession, icon: str) -> bytes | None:
    try:
        async with session.get(icon_url(icon), timeout=TIMEOUT) as r:
            return await r.read() if r.status == 200 else None
    except (aiohttp.ClientError, TimeoutError) as exc:
        log.warning("Icon %s failed: %s", icon, exc)
        return None
