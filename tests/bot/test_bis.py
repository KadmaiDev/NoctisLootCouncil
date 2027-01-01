"""The best in slot list: bot/assets/bis.json and the addon's copy of it, addon/Bis.lua."""

import json
import re
from pathlib import Path

import pytest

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
        specs = {w[0] for p in pieces for w in DATA["items"].get(str(p), [])}  # one is only Icy Veins'
        assert pieces and specs == {w[0] for w in DATA["items"][token]}, token


def test_icy_veins_list_is_whole():
    icy = DATA["icy"]
    assert [s["key"] for s in icy["specs"]] == [s["key"] for s in DATA["specs"]]
    assert icy["date"] == max(s["date"] for s in icy["specs"])
    assert all(s["url"].startswith("https://www.icy-veins.com/wow-forever/") for s in icy["specs"])
    best, before = set(), set()
    for item, wants in icy["items"].items():
        assert item.isdigit() and wants
        assert [w[0] for w in wants] == sorted({w[0] for w in wants}), item
        for spec, level, *note in wants:
            # Only its full sets are ranked: for raids, or for before them.
            assert 0 <= spec < 28 and level in "bp" and (level == "b" or not note), item
            (best if level == "b" else before).add(spec)
    assert best == before == set(range(28))
    # A token is for the specs its pieces are best for.
    for token, pieces in DATA["pieces"].items():
        specs = {w[0] for p in pieces for w in icy["items"].get(str(p), []) if w[1] == "b"}
        assert specs == {w[0] for w in icy["items"].get(token, []) if w[1] == "b"}, token


def test_both_factions_versions_of_an_item_are_the_same():
    for items in (DATA["items"], DATA["icy"]["items"]):
        for a, b in bis.TWINS:
            assert items.get(str(a)) == items.get(str(b)), (a, b)


def test_a_raid_set_of_several_says_what_it_is_for():
    items = [{"id": 5, "token": 50, "slot": "Chest", "wants": {}}, {"id": 6, "horde": [7, "Theirs"], "wants": {}}]
    icy = {"specs": [{"key": "a-x", "url": "", "date": "2026-12-01"}],
           "sets": [{"key": "a-x", "build": "threat", "pre": False, "items": [1, 2, 5]},
                    {"key": "a-x", "build": "defence", "pre": False, "items": [1, 6]},
                    {"key": "a-x", "build": "threat", "pre": True, "items": [1, 2, 3]}]}
    made = bis.from_icy(items, icy, {"a-x": 0}, _add)["items"]
    assert made == {"1": [[0, "b"]], "2": [[0, "b", "for threat"]], "3": [[0, "p"]], "5": [[0, "b", "for threat"]],
                    "50": [[0, "b", "for threat"]], "6": [[0, "b", "for defence"]], "7": [[0, "b", "for defence"]]}


def _add(item, spec, level, note, out):
    have = out.setdefault(item, {})
    if spec not in have or bis.ORDER.index(level) < bis.ORDER.index(have[spec][0]):
        have[spec] = (level, note)


def test_every_spec_has_something_best():
    best = {w[0] for wants in DATA["items"].values() for w in wants if w[1] == "b"}
    assert best == set(range(28))


def _gathered(tmp_path, monkeypatch, icy_key):
    """A small list, made into files of its own: (the two written, what main() is called with)."""
    items = [{"id": 5, "wants": {"a-x": ["bis", ""]}, "raid": "Somewhere"}]
    specs = [{"key": "a-x", "cls": "Mage", "spec": "X", "role": "", "url": "", "date": "2026-12-01", "sets": []}]
    icy = {"specs": [{"key": icy_key, "url": "", "date": "2026-12-02"}],
           "sets": [{"key": icy_key, "build": "", "pre": False, "items": [6]}]}
    paths = []
    for name, made in (("items", items), ("specs", specs), ("icy", icy)):
        paths.append(str(tmp_path / f"{name}.json"))
        Path(paths[-1]).write_text(json.dumps(made), encoding="utf-8")
    written = tmp_path / "out" / "bis.json", tmp_path / "out" / "Bis.lua"
    written[0].parent.mkdir()
    for path in written:
        path.write_text("as it was", encoding="utf-8")
    monkeypatch.setattr(bis, "DATA", str(written[0]))
    monkeypatch.setattr(bis, "LUA", str(written[1]))
    monkeypatch.setattr(bis, "PIECES", {})
    monkeypatch.setattr("sys.argv", ["bis.py", *paths])
    return written


def test_a_list_that_cannot_be_made_leaves_both_files_as_they_were(tmp_path, monkeypatch):
    written = _gathered(tmp_path, monkeypatch, "a-unknown")
    with pytest.raises(KeyError):
        bis.main()
    assert [p.read_text(encoding="utf-8") for p in written] == ["as it was"] * 2
    assert sorted(p.name for p in written[0].parent.iterdir()) == ["Bis.lua", "bis.json"]


def test_both_files_are_made_together(tmp_path, monkeypatch):
    written = _gathered(tmp_path, monkeypatch, "a-x")
    bis.main()
    data = json.loads(written[0].read_text(encoding="utf-8"))
    assert data["items"] == {"5": [[0, "b"]]} and data["icy"]["items"] == {"6": [[0, "b"]]}
    assert written[1].read_text(encoding="utf-8") == bis.as_lua(data)
    assert sorted(p.name for p in written[0].parent.iterdir()) == ["Bis.lua", "bis.json"]
