r"""The best in slot lists: which items the guides call best for which spec, for the loot page and the
addon alike, so the two can't disagree.

    python tools/bis.py                              writes addon/Bis.lua from bot/assets/bis.json
    python tools/bis.py <items.json> <specs.json> <icy.json>
                                                     first makes bot/assets/bis.json from gathered guides

bot/assets/bis.json is the list the loot page reads. addon/Bis.lua is the same, for the game (an
addon can only read Lua); a test checks they're in step. Both hold item IDs and which specs want
them, from Wowhead's class guides for WoW: Forever and, under "icy", from Icy Veins' (the addon shows
either or both; the page, Wowhead's). The guides' addresses are kept with each spec.

The gathered files: items.json, a list of { id, wants: { "<spec>": ["set"|"bis"|"some"|"great", note] },
slot, token: the item that's dropped and traded for it, horde: [id, name] of the Horde's version }; and
specs.json, a list of { key, cls, spec, role, url, date, sets: [{ name, pre, items: [[slot, id]] }] }.
icy.json, Icy Veins' full sets: { specs: [{ key, url, date }], sets: [{ key, build: what it's for when a
spec has several, pre: for before raids, items: [id] }] }. Nothing else on its pages is ranked.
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


# The same item for the other faction, where the guides name one and mean either.
TWINS = ((272851, 272604), (20069, 20220), (12543, 12545), (22748, 22673), (271956, 272106))
# A tier piece only Icy Veins names, and its token.
PIECES = {280908: 279026}


def gathered(items, specs, icy):
    """The list from what was gathered: {date, specs, tokens: {id: slot}, pieces: {token's id: [id]},
    items: {id: [[spec, level, note]]}}."""
    pieces = {}
    for item in items:
        if item.get("token"):
            pieces.setdefault(str(item["token"]), []).append(item["id"])
    for piece, token in PIECES.items():
        pieces[str(token)].append(piece)
    order = {s["key"].rstrip("-"): n for n, s in enumerate(specs)}
    raid_sets = {k: set() for k in order}
    pre_sets = {k: set() for k in order}
    for s in specs:
        for one in s["sets"]:
            if one["pre"] and CHEAPER.search(one["name"]):
                continue
            (pre_sets if one["pre"] else raid_sets)[s["key"].rstrip("-")].update(i for _, i in one["items"])
    out = {}

    def add(item, spec, level, note="", out=out):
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
    both_factions(out, add)
    return {
        "date": max(s["date"] for s in specs),
        "specs": [{"key": s["key"].rstrip("-"), "cls": s["cls"], "spec": re.sub(r"[()]", "", s["spec"]), "role": s["role"],
                   "url": s["url"], "date": s["date"]} for s in specs],
        "tokens": {str(i["token"]): SLOTS[i["slot"]] for i in sorted(items, key=lambda i: i.get("token") or 0) if i.get("token")},
        "pieces": {token: sorted(pieces[token]) for token in sorted(pieces, key=int)},
        "items": listed(out, order),
        "icy": from_icy(items, icy, order, add),
    }


def both_factions(out, add):
    for a, b in TWINS:
        for one, other in ((a, b), (b, a)):
            for spec, (level, note) in list(out.get(one, {}).items()):
                add(other, spec, level, note, out)


def from_icy(items, icy, order, add):
    """Icy Veins' list, as {date, specs, items}: its raid sets' items are best in slot (the note says
    for what, when they're only in some of a spec's), those of its sets for before raids are that."""
    also = {}  # a piece -> its token; an item -> the other faction's
    for item in items:
        if item.get("token"):
            also.setdefault(item["id"], []).append(item["token"])
        if item.get("horde"):
            also.setdefault(item["id"], []).append(item["horde"][0])
            also.setdefault(item["horde"][0], []).append(item["id"])
    for piece, token in PIECES.items():
        also.setdefault(piece, []).append(token)
    builds = {}  # spec -> what its raid sets are for
    wanted = {}  # (item, spec) -> those of them it's in; None: only for before raids
    for s in icy["sets"]:
        if not s["pre"]:
            builds.setdefault(s["key"], []).append(s["build"])
        for i in s["items"]:
            for one in [i] + also.get(i, []):
                inside = wanted.setdefault((one, s["key"]), [])
                if not s["pre"] and s["build"] not in inside:
                    inside.append(s["build"])
    out = {}
    for (item, key), inside in wanted.items():
        some = inside and len(inside) < len(builds[key])
        add(item, key, "b" if inside else "p", "for " + " and ".join(inside) if some else "", out)
    both_factions(out, add)
    return {
        "date": max(s["date"] for s in icy["specs"]),
        "specs": sorted(icy["specs"], key=lambda s: order[s["key"]]),
        "items": listed(out, order),
    }


def listed(out, order):
    return {str(i): [[order[k], level, note] if note else [order[k], level]
                     for k, (level, note) in sorted(have.items(), key=lambda kv: order[kv[0]])]
            for i, have in sorted(out.items()) if have}


def as_json(data):
    """One item a line, so a change to the lists reads as one."""
    def rows(specs):
        return ",\n".join("  " + json.dumps(s, ensure_ascii=False) for s in specs)

    def lines(items):
        return ",\n".join('  "%s": %s' % (i, json.dumps(v, ensure_ascii=False, separators=(",", ":"))) for i, v in items.items())
    icy = data["icy"]
    return ('{"date": %s,\n"specs": [\n%s\n],\n"tokens": %s,\n"pieces": %s,\n"items": {\n%s\n},\n'
            '"icy": {"date": %s,\n"specs": [\n%s\n],\n"items": {\n%s\n}}}\n') % (
        json.dumps(data["date"]), rows(data["specs"]), json.dumps(data["tokens"]), json.dumps(data["pieces"]), lines(data["items"]),
        json.dumps(icy["date"]), rows(icy["specs"]), lines(icy["items"]))


def quoted(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def as_lua(data):
    lines = [
        "-- Which items the guides call best in slot, and for which specs. Made by tools/bis.py from",
        "-- bot/assets/bis.json: don't change it by hand. From the class guides for WoW: Forever on Wowhead",
        "-- (wowhead.com/forever/guide/classes) and Icy Veins (icy-veins.com/wow-forever). BestInSlot.lua",
        "-- reads it.",
        "local ADDON, ns = ...",
        "if ns.disabled then return end",
        "",
        "ns.BIS_DATE = " + quoted(data["date"]) + " -- Wowhead's newest guide's",
        "ns.BIS_ICY_DATE = " + quoted(data["icy"]["date"]) + " -- Icy Veins'",
        "-- Spec number -> its class, its key and its name, each class's in the order of its talent tabs.",
        "ns.BIS_SPECS = {",
    ]
    for s in data["specs"]:
        cls = s["cls"].upper().replace(" ", "")
        lines.append("    { %s, %s, %s }," % (quoted(cls), quoted(s["key"].split("-", 1)[1]), quoted(s["spec"])))
    lines += [
        "}",
        "-- Item ID -> spec number and how good it is, with commas: b best in slot, s best in some fights,",
        "-- g just below the best, p best before raids; then a note, if any. Wowhead's:",
        "ns.BIS_ITEMS = {",
    ]

    def add(items):
        for item, wants in items.items():
            text = ",".join("%d%s%s" % (w[0] + 1, w[1], w[2].replace(",", ";") if len(w) > 2 else "") for w in wants)
            lines.append("    [%s] = %s," % (item, quoted(text)))
    add(data["items"])
    lines += ["}", "-- And Icy Veins', from its full sets: b in one for raids, p in one for before them.", "ns.BIS_ICY = {"]
    add(data["icy"]["items"])
    lines += ["}", "-- Tier token's ID -> the slot its piece goes in.", "ns.TOKEN_SLOTS = {"]
    lines += ["    [%s] = %d," % (token, slot) for token, slot in data["tokens"].items()]
    lines += ["}", "-- And the pieces it's traded for: whoever wears one has no more use for the token.", "ns.TOKEN_PIECES = {"]
    lines += ["    [%s] = { %s }," % (token, ", ".join(map(str, ids))) for token, ids in data["pieces"].items()]
    lines.append("}")
    return "\n".join(lines) + "\n"


def write(files):
    """Writes {path: text}, each beside its place first: if one can't be, all stay as they were."""
    try:
        for path, text in files.items():
            with open(path + ".new", "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
        for path in files:
            os.replace(path + ".new", path)
    finally:
        for path in files:
            if os.path.exists(path + ".new"):
                os.remove(path + ".new")


def main():
    if len(sys.argv) not in (1, 4):
        sys.exit(__doc__)
    files = {}
    if len(sys.argv) == 4:
        made = []
        for path in sys.argv[1:]:
            with open(path, encoding="utf-8") as f:
                made.append(json.load(f))
        files[DATA] = as_json(gathered(*made))
        data = json.loads(files[DATA])
    else:
        with open(DATA, encoding="utf-8") as f:
            data = json.load(f)
    files[LUA] = as_lua(data)
    write(files)
    print("best in slot: %d specs; Wowhead %d items, %s; Icy Veins %d, %s" % (
        len(data["specs"]), len(data["items"]), data["date"], len(data["icy"]["items"]), data["icy"]["date"]))


if __name__ == "__main__":
    main()
