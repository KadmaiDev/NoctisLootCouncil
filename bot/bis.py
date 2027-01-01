"""Which items the class guides on Wowhead recommend, and for which specs.

The list is assets/bis.json, made by tools/bis.py, which also makes the addon's copy of it (Bis.lua).
It's the guides' opinion on the day they were gathered: the page shows it, and nothing is decided by it.
"""
from __future__ import annotations

import datetime
import json
import pathlib

_DATA = json.loads((pathlib.Path(__file__).resolve().parent / "assets" / "bis.json").read_text(encoding="utf-8"))

_newest = datetime.date.fromisoformat(_DATA["date"])
DATE = f"{_newest.day} {_newest:%B %Y}"  # the newest guide's: "29 December 2026"
# The specs, in the list's order: an item's entries name them by their place in it.
SPECS: list[dict] = [{"key": s["key"], "cls": s["cls"], "name": s["spec"]} for s in _DATA["specs"]]
_ITEMS: dict[str, list] = _DATA["items"]


def of(item_id: int) -> list[list]:
    """Who an item is for: [spec's number, how, note if any], with how one of b (best in slot),
    s (best in some fights: the note says which), g (just below the best) or p (best before raids). The
    page says the first three as one thing: recommended."""
    return _ITEMS.get(str(item_id), [])
