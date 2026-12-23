"""Reading the companion app's upload body (sync-format.md, section 2) into typed records.

The structure is checked strictly (a wrong container type is a 400), but a single malformed
entry is skipped rather than rejecting the whole upload: the companion sends the whole saved
file every time, so one bad entry would otherwise block every later upload from that officer.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from typing import Any

from .rules import HANDLINGS, LAST_TIME, MAX_COPIES

LINK_NAME = re.compile(r"\|h\[(.*?)\]\|h")
SOURCE = re.compile(r"[eno][0-9]{1,10}")  # a boss, trash or a chest
LAST_ID = 2**31 - 1  # the game's IDs are 32-bit
MOST = 1_000_000  # more of anything counted (drops seen, a roll) is a broken file


class BadUpload(ValueError):
    """The body isn't the shape the contract describes."""


@dataclass
class UploadItem:
    id: int
    name: str | None = None
    link: str | None = None
    quality: int | None = None
    first: int | None = None
    last: int | None = None
    seen: int = 0
    sources: dict[str, int] = field(default_factory=dict)
    inst: int | None = None
    handling: str | None = None
    note: str | None = None
    slot: str | None = None  # the game's equip slot, INVTYPE_WAIST
    sub: str | None = None   # armour or weapon type, Cloth


@dataclass
class UploadDrop:
    id: int
    at: int
    src: str | None
    inst: int | None
    n: int
    guild: str | None = None  # whose raid it was (addon 1.1.0 on)


@dataclass
class UploadAward:
    id: int
    who: str
    at: int
    how: str
    link: str | None = None
    cls: str | None = None
    roll: int | None = None
    note: str | None = None
    inst: str | None = None
    boss: str | None = None
    nms: int | None = None
    nos: int | None = None
    tags: str | None = None
    guild: str | None = None


@dataclass
class UploadReceipt:
    """Who the game's loot chat said received a drop."""
    id: int
    who: str
    at: int
    cls: str | None = None
    inst: int | None = None
    guild: str | None = None


@dataclass
class UploadUndone:
    """An award taken back in game (/nlc undo): the identity of the award it was."""
    id: int
    who: str
    at: int


@dataclass
class Upload:
    uploader: str | None
    items: list[UploadItem]
    encounters: dict[int, tuple[str, int | None]]
    instances: dict[int, str]
    drops: list[UploadDrop]
    awards: list[UploadAward]
    decisions_at: int | None = None  # the newest decisions the uploader's game had applied
    undone: list[UploadUndone] = field(default_factory=list)  # awards taken back (missing from older companions)
    receipts: list[UploadReceipt] = field(default_factory=list)  # (missing from companions before 0.2.6)
    skipped: int = 0  # malformed entries left out


def name_from_link(link: str | None) -> str | None:
    if not link:
        return None
    m = LINK_NAME.search(link)
    return m.group(1) if m and m.group(1) else None


def _int(v: Any, least: int = 0, most: int = MOST) -> int | None:
    """A whole number in a range the game could have written; anything else is None (the database can't
    hold a number of any size, and an error there would undo the whole upload)."""
    # JSON has one number type; the client writes whole numbers, but accept 3.0 as 3.
    if isinstance(v, bool):
        return None
    if isinstance(v, float) and v.is_integer() or isinstance(v, str) and re.fullmatch(r"\s*-?[0-9]{1,18}\s*", v):
        v = int(v)
    return v if isinstance(v, int) and least <= v <= most else None


def _id(v: Any) -> int | None:
    """An item's ID."""
    return _int(v, 1, LAST_ID)


def _place(v: Any) -> int | None:
    """An instance's or encounter's ID."""
    return _int(v, 0, LAST_ID)


def _when(v: Any) -> int | None:
    """A time in seconds since the epoch; None for one no clock shows (milliseconds, a negative number)."""
    return _int(v, 0, LAST_TIME)


def _str(v: Any) -> str | None:
    # Half a surrogate pair is text to JSON, but not to the database.
    return v.encode("utf-8", "replace").decode("utf-8") if isinstance(v, str) and v != "" else None


def _guild(v: Any) -> str | None:
    v = (_str(v) or "").strip()
    return v if 0 < len(v) <= 80 else None


def _source(v: Any) -> str | None:
    return v if isinstance(v, str) and SOURCE.fullmatch(v) else None


def _container(body: dict, key: str, kind: type) -> Any:
    v = body.get(key)
    if v is None:
        return kind()
    # The client writes an empty Lua table for an empty list, which the companion may send as {}.
    if kind is list and v == {}:
        return []
    if not isinstance(v, kind):
        raise BadUpload(f"`{key}` must be a JSON {'object' if kind is dict else 'array'}")
    return v


def parse_upload(body: Any) -> Upload:
    if not isinstance(body, dict):
        raise BadUpload("the body must be a JSON object")
    skipped = 0

    items: list[UploadItem] = []
    for key, raw in _container(body, "items", dict).items():
        iid = _id(key)
        if iid is None or not isinstance(raw, dict):
            skipped += 1
            continue
        link = _str(raw.get("link"))
        sources: dict[str, int] = {}
        if isinstance(raw.get("from"), dict):
            for src, n in raw["from"].items():
                n = _int(n)
                if _source(src) and n is not None:
                    sources[src] = n
        handling = raw.get("handling")
        items.append(UploadItem(
            id=iid,
            name=_str(raw.get("name")) or name_from_link(link),
            link=link,
            quality=_int(raw.get("q")),
            first=_when(raw.get("first")),
            last=_when(raw.get("last")),
            seen=_int(raw.get("seen")) or 0,
            sources=sources,
            inst=_place(raw.get("inst")),
            handling=handling if handling in HANDLINGS else None,
            note=_str(raw.get("note")),
            slot=_str(raw.get("slot")),
            sub=_str(raw.get("sub")),
        ))

    encounters: dict[int, tuple[str, int | None]] = {}
    for key, raw in _container(body, "encounters", dict).items():
        eid = _place(key)
        name = _str(raw.get("name")) if isinstance(raw, dict) else None
        if eid is None or name is None:
            skipped += 1
            continue
        encounters[eid] = (name, _place(raw.get("inst")))

    instances: dict[int, str] = {}
    for key, raw in _container(body, "instances", dict).items():
        iid, name = _place(key), _str(raw)
        if iid is None or name is None:
            skipped += 1
            continue
        instances[iid] = name

    drops: list[UploadDrop] = []
    for raw in _container(body, "drops", list):
        if not isinstance(raw, dict):
            skipped += 1
            continue
        iid, at = _id(raw.get("id")), _when(raw.get("at"))
        n = 1 if raw.get("n") is None else _int(raw["n"], most=MAX_COPIES)
        if iid is None or at is None or n is None:
            skipped += 1
            continue
        drops.append(UploadDrop(id=iid, at=at, src=_source(raw.get("src")), inst=_place(raw.get("inst")), n=max(n, 1),
                                guild=_guild(raw.get("guild"))))

    receipts: list[UploadReceipt] = []
    for raw in _container(body, "got", list):
        iid, at, who = (_id(raw.get("id")), _when(raw.get("at")), _str(raw.get("who"))) if isinstance(raw, dict) else (None,) * 3
        if iid is None or at is None or who is None or not who.strip() or len(who) > 80:
            skipped += 1
            continue
        receipts.append(UploadReceipt(id=iid, who=who, at=at, cls=_str(raw.get("class")), inst=_place(raw.get("inst")),
                                      guild=_guild(raw.get("guild"))))

    awards: list[UploadAward] = []
    for raw in _container(body, "awards", list):
        if not isinstance(raw, dict):
            skipped += 1
            continue
        iid, at, who, how = _id(raw.get("id")), _when(raw.get("at")), _str(raw.get("who")), _str(raw.get("how"))
        if iid is None or at is None or who is None or how is None:
            skipped += 1
            continue
        awards.append(UploadAward(
            id=iid, who=who, at=at, how=how, link=_str(raw.get("link")), cls=_str(raw.get("class")),
            roll=_int(raw.get("roll")), note=_str(raw.get("note")), inst=_str(raw.get("inst")),
            boss=_str(raw.get("boss")), nms=_int(raw.get("nms")), nos=_int(raw.get("nos")),
            tags=_str(raw.get("tags")), guild=_guild(raw.get("guild")),
        ))

    undone: list[UploadUndone] = []
    for raw in _container(body, "undone", list):
        if not isinstance(raw, dict):
            skipped += 1
            continue
        iid, at, who = _id(raw.get("id")), _when(raw.get("at")), _str(raw.get("who"))
        if iid is None or at is None or who is None:
            skipped += 1
            continue
        undone.append(UploadUndone(id=iid, who=who, at=at))

    return Upload(uploader=_str(body.get("uploader")), items=items, encounters=encounters,
                  instances=instances, drops=drops, awards=awards, decisions_at=_when(body.get("decisions_at")),
                  undone=undone, receipts=receipts, skipped=skipped)
