r"""The best in slot lists: which items the guides call best for which spec, for the loot page and the
addon alike, so the two can't disagree.

    python tools/bis.py                              writes addon/Bis.lua from bot/assets/bis.json
    python tools/bis.py <items.json> <specs.json>    first makes bot/assets/bis.json from gathered guides

bot/assets/bis.json is the list the loot page reads. addon/Bis.lua is the same, for the game (an
addon can only read Lua); a test checks they're in step. Both hold item IDs and which specs want
them, from Wowhead's class guides for WoW: Forever, whose addresses are kept with each spec.

The gathered files: items.json, a list of { id, wants: { "<spec>": ["set"|"bis"|"some"|"great", note] },
slot, token: the item that's dropped and traded for it, horde: [id, name] of the Horde's version }; and
specs.json, a list of { key, cls, spec, role, url, date, sets: [{ name, pre, items: [[slot, id]] }] }.
"""
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(REPO, "bot", "assets", "bis.json")
LUA = os.path.join(REPO, "addon", "Bis.lua")

# How good an item is for a spec: b best in slot, s best in some fights (the note says which), g just
# below the best, p best before raids. The best one counts when several lists name an item.
ORDER = "bsgp"
# A guide's cheaper second set isn't what it calls best.
CHEAPER = re.compile(r"budget|low effort|realistic|approachable", re.I)
# Notes worth showing beside "best in slot"; the rest name a guide's own sets.
WORTH = re.compile(r"^(?:for |single-target)", re.I)
# How the guides word when an item is best, as it reads after "Best in slot".
WORDS = {"Dwarf": "for Dwarves", "AoE": "in AoE fights", "Offensive, Undead": "against Undead",
         "when Feign Death swap": "to swap in on Feign Death", "single-target only": "on a single target"}


# The equipment slot a token's piece goes in, as the game numbers them: the council sees what
# someone wears there.
SLOTS = {"Head": 1, "Neck": 2, "Shoulders": 3, "Chest": 5, "Waist": 6, "Legs": 7, "Feet": 8, "Wrists": 9, "Hands": 10,
         "Back": 15}


def gathered(items, specs):
    """The list from what was gathered: {date, specs, tokens: {id: slot}, pieces: {token's id: [id]},
    items: {id: [[spec, level, note]]}}."""
    pieces = {}
    for item in items:
        if item.get("token"):
            pieces.setdefault(str(item["token"]), []).append(item["id"])
    order = {s["key"].rstrip("-"): n for n, s in enumerate(specs)}
    raid_sets = {k: set() for k in order}
    pre_sets = {k: set() for k in order}
    for s in specs:
        for one in s["sets"]:
            if one["pre"] and CHEAPER.search(one["name"]):
                continue
            (pre_sets if one["pre"] else raid_sets)[s["key"].rstrip("-")].update(i for _, i in one["items"])
    out = {}

    def add(item, spec, level, note=""):
        have = out.setdefault(item, {})
        old = have.get(spec)
        if old is None or ORDER.index(level) < ORDER.index(old[0]):
            have[spec] = (level, note)

    for item in items:
        ids = [item["id"]] + ([item["token"]] if item.get("token") else []) + ([item["horde"][0]] if item.get("horde") else [])
        for key, (how, note) in item["wants"].items():
            key = key.rstrip("-")
            level = {"set": "b", "bis": "b", "some": "s", "great": "g"}[how]
            # Some guides' lists are for before raids without saying so (Discipline's): best there,
            # but in no raid set and no raid drop.
            if how == "bis" and not item.get("raid") and item["id"] in pre_sets[key] - raid_sets[key]:
                level = "p"
            if how == "bis" and key == "priest-discipline" and item["id"] not in raid_sets[key]:
                level = "p"
            note = note if level == "s" or (level == "b" and WORTH.match(note)) else ""
            note = re.sub(r"^vs ", "against ", WORDS.get(note, note))
            for i in ids:
                add(i, key, level, note)
        for key, wanted in pre_sets.items():
            if item["id"] in wanted:
                for i in ids:
                    add(i, key, "p")
    return {
        "date": max(s["date"] for s in specs),
        "specs": [{"key": s["key"].rstrip("-"), "cls": s["cls"], "spec": re.sub(r"[()]", "", s["spec"]), "role": s["role"],
                   "url": s["url"], "date": s["date"]} for s in specs],
        "tokens": {str(i["token"]): SLOTS[i["slot"]] for i in sorted(items, key=lambda i: i.get("token") or 0) if i.get("token")},
        "pieces": {token: sorted(pieces[token]) for token in sorted(pieces, key=int)},
        "items": {str(i): [[order[k], level, note] if note else [order[k], level]
                           for k, (level, note) in sorted(have.items(), key=lambda kv: order[kv[0]])]
                  for i, have in sorted(out.items()) if have},
    }


def as_json(data):
    """One item a line, so a change to the lists reads as one."""
    head = json.dumps({"date": data["date"]})[1:-1]
    specs = ",\n".join("  " + json.dumps(s, ensure_ascii=False) for s in data["specs"])
    items = ",\n".join('  "%s": %s' % (i, json.dumps(v, ensure_ascii=False, separators=(",", ":")))
                       for i, v in data["items"].items())
    return "{%s,\n\"specs\": [\n%s\n],\n\"tokens\": %s,\n\"pieces\": %s,\n\"items\": {\n%s\n}}\n" % (
        head, specs, json.dumps(data["tokens"]), json.dumps(data["pieces"]), items)


def quoted(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def as_lua(data):
    lines = [
        "-- Which items the guides call best in slot, and for which specs. Made by tools/bis.py from",
        "-- bot/assets/bis.json: don't change it by hand. From Wowhead's class guides for WoW: Forever",
        "-- (wowhead.com/forever/guide/classes). BestInSlot.lua reads it.",
        "local ADDON, ns = ...",
        "if ns.disabled then return end",
        "",
        "ns.BIS_DATE = " + quoted(data["date"]) + " -- the newest guide's",
        "-- Spec number -> its class, its key and its name, each class's in the order of its talent tabs.",
        "ns.BIS_SPECS = {",
    ]
    for s in data["specs"]:
        cls = s["cls"].upper().replace(" ", "")
        lines.append("    { %s, %s, %s }," % (quoted(cls), quoted(s["key"].split("-", 1)[1]), quoted(s["spec"])))
    lines += [
        "}",
        "-- Item ID -> spec number and how good it is, with commas: b best in slot, s best in some fights,",
        "-- g just below the best, p best before raids; then a note, if any.",
        "ns.BIS_ITEMS = {",
    ]
    for item, wants in data["items"].items():
        text = ",".join("%d%s%s" % (w[0] + 1, w[1], w[2].replace(",", ";") if len(w) > 2 else "") for w in wants)
        lines.append("    [%s] = %s," % (item, quoted(text)))
    lines += ["}", "-- Tier token's ID -> the slot its piece goes in.", "ns.TOKEN_SLOTS = {"]
    lines += ["    [%s] = %d," % (token, slot) for token, slot in data["tokens"].items()]
    lines += ["}", "-- And the pieces it's traded for: whoever wears one has no more use for the token.", "ns.TOKEN_PIECES = {"]
    lines += ["    [%s] = { %s }," % (token, ", ".join(map(str, ids))) for token, ids in data["pieces"].items()]
    lines.append("}")
    return "\n".join(lines) + "\n"


def main():
    if len(sys.argv) not in (1, 3):
        sys.exit(__doc__)
    if len(sys.argv) == 3:
        with open(sys.argv[1], encoding="utf-8") as f:
            items = json.load(f)
        with open(sys.argv[2], encoding="utf-8") as f:
            specs = json.load(f)
        with open(DATA, "w", encoding="utf-8", newline="\n") as f:
            f.write(as_json(gathered(items, specs)))
    with open(DATA, encoding="utf-8") as f:
        data = json.load(f)
    with open(LUA, "w", encoding="utf-8", newline="\n") as f:
        f.write(as_lua(data))
    print("best in slot: %d items, %d specs, %s" % (len(data["items"]), len(data["specs"]), data["date"]))


if __name__ == "__main__":
    main()
