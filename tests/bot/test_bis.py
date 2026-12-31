"""The best in slot list: bot/assets/bis.json and the addon's copy of it, addon/Bis.lua."""

import json
import re
from pathlib import Path

from tools import bis

ROOT = Path(__file__).resolve().parents[2]
DATA = json.loads((ROOT / "bot" / "assets" / "bis.json").read_text(encoding="utf-8"))


def test_the_addons_copy_is_made_from_the_same_list():
    # After changing bis.json: python tools/bis.py
    assert (ROOT / "addon" / "Bis.lua").read_text(encoding="utf-8") == bis.as_lua(DATA)


def test_every_entry_names_a_spec_and_a_known_level():
    assert re.fullmatch(r"\d{4}-\d\d-\d\d", DATA["date"])
    assert len(DATA["specs"]) == 28
    assert len({s["key"] for s in DATA["specs"]}) == 28
    for s in DATA["specs"]:
        assert s["url"].startswith("https://www.wowhead.com/forever/guide/classes/")
    assert len(DATA["items"]) > 500
    for item, wants in DATA["items"].items():
        assert item.isdigit() and wants
        assert len({w[0] for w in wants}) == len(wants), item
        for spec, level, *note in wants:
            assert 0 <= spec < 28 and level in bis.ORDER, item
            assert level != "s" or note, item
    assert all(token in DATA["items"] and 1 <= slot <= 19 for token, slot in DATA["tokens"].items())
    # Each token's pieces are on the list themselves, for specs the token is on it for.
    assert DATA["pieces"].keys() == DATA["tokens"].keys()
    for token, pieces in DATA["pieces"].items():
        specs = {w[0] for p in pieces for w in DATA["items"][str(p)]}
        assert pieces and specs == {w[0] for w in DATA["items"][token]}, token


def test_every_spec_has_something_best():
    best = {w[0] for wants in DATA["items"].values() for w in wants if w[1] == "b"}
    assert best == set(range(28))
