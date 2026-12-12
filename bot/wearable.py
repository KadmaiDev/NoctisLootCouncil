"""What an item is and who can equip it, for the loot page's filters (no Discord, no database).

The bot knows an item's kind only as the text its posts show, "Hands · Mail" or "Two-Hand · Polearm":
the game's words from an upload ("Two-hand", "Staves") or Wowhead's ("Two-Hand", "Staff"). `kind`
turns both into one spelling. `classes` says who can equip it by Classic's rules, which is what
Forever is taken to follow until its own are known: the page says so next to the filter.
"""
from __future__ import annotations

CLASSES = ("Druid", "Hunter", "Mage", "Paladin", "Priest", "Rogue", "Shaman", "Warlock", "Warrior")

_SLOTS = {
    "head": "Head", "neck": "Neck", "shoulder": "Shoulder", "shoulders": "Shoulder", "back": "Back",
    "cloak": "Back", "chest": "Chest", "shirt": "Shirt", "tabard": "Tabard", "wrist": "Wrist",
    "wrists": "Wrist", "hands": "Hands", "waist": "Waist", "legs": "Legs", "feet": "Feet",
    "finger": "Finger", "trinket": "Trinket", "one-hand": "One-hand", "main hand": "Main hand",
    "off hand": "Off hand", "two-hand": "Two-hand", "ranged": "Ranged", "thrown": "Ranged",
    "held in off hand": "Held in off hand", "held in off-hand": "Held in off hand", "shield": "Off hand",
    "relic": "Relic", "bag": "Bag",
}

_TYPES = {
    "cloth": "Cloth", "leather": "Leather", "mail": "Mail", "plate": "Plate",
    "axe": "Axe", "axes": "Axe", "one-handed axes": "Axe", "two-handed axes": "Axe",
    "mace": "Mace", "maces": "Mace", "one-handed maces": "Mace", "two-handed maces": "Mace",
    "sword": "Sword", "swords": "Sword", "one-handed swords": "Sword", "two-handed swords": "Sword",
    "dagger": "Dagger", "daggers": "Dagger", "fist weapon": "Fist weapon", "fist weapons": "Fist weapon",
    "polearm": "Polearm", "polearms": "Polearm", "staff": "Staff", "staves": "Staff",
    "bow": "Bow", "bows": "Bow", "crossbow": "Crossbow", "crossbows": "Crossbow", "gun": "Gun", "guns": "Gun",
    "wand": "Wand", "wands": "Wand", "thrown": "Thrown", "shield": "Shield", "shields": "Shield",
    "libram": "Libram", "librams": "Libram", "idol": "Idol", "idols": "Idol", "totem": "Totem", "totems": "Totem",
}

ARMOUR = ("Cloth", "Leather", "Mail", "Plate")

# Slots anybody can fill, whatever the item is made of (a cloak is cloth for every class).
_ANYONE = {"Neck", "Back", "Finger", "Trinket", "Shirt", "Tabard", "Held in off hand", "Bag"}

_WEARS = {  # the heaviest armour comes with everything lighter
    "Druid": "Leather", "Hunter": "Mail", "Mage": "Cloth", "Paladin": "Plate", "Priest": "Cloth",
    "Rogue": "Leather", "Shaman": "Mail", "Warlock": "Cloth", "Warrior": "Plate",
}

# (type, two-handed) a class can use; None for the hand means either.
_WIELDS: dict[str, set[tuple[str, bool | None]]] = {
    "Druid": {("Mace", None), ("Dagger", None), ("Fist weapon", None), ("Staff", None), ("Idol", None)},
    "Hunter": {("Axe", None), ("Sword", None), ("Dagger", None), ("Fist weapon", None), ("Polearm", None),
               ("Staff", None), ("Bow", None), ("Crossbow", None), ("Gun", None), ("Thrown", None)},
    "Mage": {("Sword", False), ("Dagger", None), ("Staff", None), ("Wand", None)},
    "Paladin": {("Axe", None), ("Mace", None), ("Sword", None), ("Polearm", None), ("Shield", None),
                ("Libram", None)},
    "Priest": {("Mace", False), ("Dagger", None), ("Staff", None), ("Wand", None)},
    "Rogue": {("Sword", False), ("Mace", False), ("Dagger", None), ("Fist weapon", None), ("Bow", None),
              ("Crossbow", None), ("Gun", None), ("Thrown", None)},
    "Shaman": {("Axe", None), ("Mace", None), ("Dagger", None), ("Fist weapon", None), ("Staff", None),
               ("Shield", None), ("Totem", None)},
    "Warlock": {("Sword", False), ("Dagger", None), ("Staff", None), ("Wand", None)},
    "Warrior": {("Axe", None), ("Mace", None), ("Sword", None), ("Dagger", None), ("Fist weapon", None),
                ("Polearm", None), ("Staff", None), ("Bow", None), ("Crossbow", None), ("Gun", None),
                ("Thrown", None), ("Shield", None)},
}


def kind(slot_text: str | None) -> tuple[str | None, str | None]:
    """('Hands', 'Mail') from 'Hands · Mail'; either part None when the text doesn't say."""
    parts = [p.strip() for p in (slot_text or "").split("·") if p.strip()]
    slot = _SLOTS.get(parts[0].lower()) if parts else None
    what = None
    for p in parts[1:] if slot else parts:
        what = what or _TYPES.get(p.lower())
    if parts and parts[0].lower() in ("shield", "thrown"):
        what = what or _TYPES[parts[0].lower()]
    return slot, what


def classes(slot: str | None, what: str | None, lighter: bool = True) -> tuple[str, ...] | None:
    """The classes that can equip it, or None when that can't be told (a token, a slot unknown).
    With lighter=False armour counts only for the classes it is made for: mail for a hunter, not
    the leather and cloth a hunter could also put on."""
    if slot in _ANYONE:
        return CLASSES
    if what in ARMOUR:
        if slot is None:
            return None
        rank = ARMOUR.index(what)
        return tuple(c for c in CLASSES
                     if (ARMOUR.index(_WEARS[c]) >= rank if lighter else _WEARS[c] == what))
    if what is None:
        return None
    two_handed = slot == "Two-hand"
    return tuple(c for c in CLASSES
                 if any(t == what and hand in (None, two_handed) for t, hand in _WIELDS[c]))
