"""What matters for each spec in a personal raid summary (performance.py): what to keep up, what to press
whenever it's ready, which big cooldowns to use in a fight and which defensives save a life. Pure.

A spec is told by what someone pressed in that pull, so a druid who tanks one pull and claws the next
is judged as each. SPECS holds the ones we've seen played in a log and written down: all the game's
healing and damage specs and its tanks as of December 2026. One that turns up later goes in UNTAUGHT by
name with its SIGNS, so the bot can say it needs to be taught; until then they hear about deaths and the
boss only.

To teach it one: add a Spec here, from a log of someone playing it (the saved pulls are in raid-logs/
beside the database). Shared jobs stay out (Sunder Armor, Faerie Fire, curses, Hunter's Mark): it can't
be said whose fault it is when they're missing. So does anything that depends on the fight, and taunts."""
from __future__ import annotations

from collections import Counter
from dataclasses import dataclass

TANK, HEALER, DAMAGE = "tank", "healer", "damage"


@dataclass(frozen=True)
class Spec:
    role: str
    core: tuple[tuple[str, ...], ...] = ()  # pressed whenever ready; spells in one group share a cooldown
    buffs: tuple[str, ...] = ()  # kept up on yourself
    debuffs: tuple[str, ...] = ()  # kept up on the boss
    cover: str = ""  # a tank's block: up when the boss's hits land
    big: tuple[str, ...] = ()  # long cooldowns worth using every time
    saves: tuple[str, ...] = ()  # defensives for when it goes wrong


SPECS = {
    "Protection Paladin": Spec(TANK, core=(("Holy Strike",),), cover="Holy Shield", saves=("Templar's Bulwark",)),
    "Protection Warrior": Spec(TANK, core=(("Shield Slam",), ("Revenge",)), cover="Shield Block",
                               debuffs=("Thunder Clap", "Demoralizing Shout"), saves=("Shield Wall", "Last Stand")),
    "Feral Druid (bear)": Spec(TANK, core=(("Primal Bite",),), debuffs=("Lacerate", "Demoralizing Roar"),
                               saves=("Barkskin",)),
    "Feral Druid (cat)": Spec(DAMAGE, debuffs=("Rake", "Rip"), saves=("Barkskin",)),
    "Fury Warrior": Spec(DAMAGE, core=(("Bloodthirst",), ("Whirlwind",), ("Reckless Swings",)), big=("Death Wish",)),
    "Combat Rogue": Spec(DAMAGE, core=(("Shank",),), buffs=("Slice and Dice",), big=("Adrenaline Rush",),
                         saves=("Evasion",)),
    "Subtlety Rogue": Spec(DAMAGE, core=(("Death Mark",),), buffs=("Slice and Dice",), debuffs=("Rupture",),
                           saves=("Evasion",)),
    "Enhancement Shaman": Spec(DAMAGE, core=(("Stormstrike",),), debuffs=("Flame Shock",),
                               big=("Rage of the Farseer",)),
    "Beast Mastery Hunter": Spec(DAMAGE, core=(("Aimed Shot", "Multi-Shot"), ("Summon Hawk",)),
                                 debuffs=("Serpent Sting",), big=("Bestial Wrath", "Rapid Fire")),
    "Marksmanship Hunter": Spec(DAMAGE, core=(("Aimed Shot", "Multi-Shot"), ("Sniper Shot",)),
                                debuffs=("Serpent Sting",), big=("Rapid Fire",)),
    "Arcane Mage": Spec(DAMAGE, big=("Arcane Power", "Presence of Mind")),
    "Affliction Warlock": Spec(DAMAGE, debuffs=("Corruption", "Bane of Agony", "Siphon Life")),
    "Holy Paladin": Spec(HEALER, core=(("Holy Shock",),), saves=("Divine Shield",)),
    "Restoration Druid": Spec(HEALER, saves=("Barkskin",)),
    "Holy Priest": Spec(HEALER, core=(("Prayer of Mending",),)),
    "Restoration Shaman": Spec(HEALER, core=(("Riptide",),)),
    # From other raids' logs of 10 to 16 December 2026. Left out on purpose: Immolate for Destruction
    # (Conflagrate uses it up), Mongoose Bite (only after a dodge), Serpent Sting for Survival (not from
    # melee), Shadow Word: Death and Reckless Swings (they cost their own health).
    "Retribution Paladin": Spec(DAMAGE, core=(("Judgement",), ("Holy Strike",)), saves=("Divine Shield",)),
    "Arms Warrior": Spec(DAMAGE, core=(("Mortal Strike",), ("Spearing Strike",)), debuffs=("Rend",)),
    "Balance Druid": Spec(DAMAGE, debuffs=("Moonfire", "Insect Swarm"), saves=("Barkskin",)),
    "Assassination Rogue": Spec(DAMAGE, core=(("Shank",),), buffs=("Slice and Dice",), big=("Cold Blood",),
                                saves=("Evasion",)),
    "Elemental Shaman": Spec(DAMAGE, debuffs=("Flame Shock",), big=("Lightning Mastery",)),
    "Survival Hunter": Spec(DAMAGE, core=(("Raptor Strike",), ("Strider Kick", "Aimed Shot", "Multi-Shot")),
                            big=("Rapid Fire",)),
    "Fire Mage": Spec(DAMAGE, core=(("Fire Blast",),), saves=("Ice Block",)),
    "Frost Mage": Spec(DAMAGE, buffs=("Frigid Power",), saves=("Ice Block",)),
    "Demonology Warlock": Spec(DAMAGE, debuffs=("Immolate", "Corruption")),
    "Destruction Warlock": Spec(DAMAGE, core=(("Conflagrate",), ("Shadowburn",))),
    "Shadow Priest": Spec(DAMAGE, core=(("Mind Blast",),), debuffs=("Shadow Word: Pain", "Devouring Plague")),
    "Discipline Priest": Spec(HEALER, core=(("Penance",),), big=("Power Infusion",)),
}

# Known by name only, with their role: what the owner is asked to come and teach.
UNTAUGHT: dict[str, str] = {}

# Seconds. A cooldown is the shortest gap that character has shown (talents shorten some), and this is
# the longest it can be: what it's taken for until they've shown less.
COOLDOWNS = {
    "Holy Strike": 10, "Shield Slam": 6, "Revenge": 5, "Primal Bite": 6, "Bloodthirst": 6, "Whirlwind": 10,
    "Reckless Swings": 15, "Shank": 10, "Death Mark": 10, "Stormstrike": 8, "Aimed Shot": 6.9, "Summon Hawk": 6,
    "Sniper Shot": 16.8, "Holy Shock": 10, "Prayer of Mending": 10, "Riptide": 12,
    "Death Wish": 180, "Adrenaline Rush": 300, "Rage of the Farseer": 180, "Bestial Wrath": 120, "Rapid Fire": 300,
    "Arcane Power": 180, "Presence of Mind": 180, "Innervate": 360, "Templar's Bulwark": 300, "Shield Wall": 900,
    "Last Stand": 600, "Barkskin": 60, "Evasion": 300, "Divine Shield": 300, "Ice Block": 300,
    "Judgement": 10, "Mortal Strike": 6, "Spearing Strike": 15, "Raptor Strike": 6, "Strider Kick": 8, "Fire Blast": 8,
    "Conflagrate": 10, "Shadowburn": 15, "Mind Blast": 8, "Penance": 12, "Cold Blood": 180, "Lightning Mastery": 120,
    "Power Infusion": 180,
}
# Channels the log has as a cast for every pulse: one press lasts this many seconds.
CHANNELS = {"Penance": 3}
# The ones that carry over from one pull to the next: asked for in the fights between the bosses too.
LONG = frozenset(n for n, s in COOLDOWNS.items() if s >= 60)
# These stop blows, not spells: never said to have been ready when it was a spell that killed.
PHYSICAL_ONLY = frozenset({"Evasion", "Barkskin", "Shield Wall"})

# What only (or mostly) that spec presses. The spec with the most of its own is the one played.
SIGNS: dict[str, dict[str, tuple[str, ...]]] = {
    "Paladin": {"Protection Paladin": ("Holy Shield",),
                "Holy Paladin": ("Flash of Light", "Holy Light", "Holy Shock"),
                "Retribution Paladin": ("Seal of Command", "Crusader Strike", "Divine Storm", "Repentance")},
    "Warrior": {"Protection Warrior": ("Shield Slam", "Shield Block", "Devastate"), "Fury Warrior": ("Bloodthirst",),
                "Arms Warrior": ("Mortal Strike", "Sweeping Strikes")},
    "Druid": {"Restoration Druid": ("Rejuvenation", "Regrowth", "Healing Touch", "Wild Growth", "Swiftmend"),
              "Feral Druid (bear)": ("Lacerate", "Primal Bite", "Maul", "Mangle (Bear)"),
              "Feral Druid (cat)": ("Shred", "Claw", "Rake", "Rip", "Mangle (Cat)"),
              "Balance Druid": ("Wrath", "Starfire", "Moonfire", "Starsurge")},
    "Rogue": {"Subtlety Rogue": ("Hemorrhage", "Death Mark"), "Combat Rogue": ("Sinister Strike",),
              "Assassination Rogue": ("Mutilate", "Envenom")},
    "Shaman": {"Enhancement Shaman": ("Stormstrike", "Lava Lash", "Maelstrom Ready!"),
               "Restoration Shaman": ("Chain Heal", "Riptide", "Healing Wave", "Lesser Healing Wave"),
               "Elemental Shaman": ("Lightning Bolt", "Chain Lightning", "Lava Burst")},
    "Hunter": {"Beast Mastery Hunter": ("Summon Hawk", "Bestial Wrath"), "Marksmanship Hunter": ("Sniper Shot",),
               "Survival Hunter": ("Strider Kick", "Mongoose Bite", "Wyvern Sting")},
    "Mage": {"Arcane Mage": ("Arcane Blast", "Arcane Missiles", "Arcane Power"),
             "Fire Mage": ("Fireball", "Scorch", "Combustion", "Living Bomb"),
             "Frost Mage": ("Frostbolt", "Ice Lance", "Icy Veins", "Ice Barrier")},
    "Warlock": {"Affliction Warlock": ("Bane of Agony", "Siphon Life", "Wrack", "Unstable Affliction", "Haunt"),
                "Destruction Warlock": ("Conflagrate", "Incinerate", "Chaos Bolt", "Shadowburn"),
                "Demonology Warlock": ("Searing Pain", "Metamorphosis", "Demonic Empowerment")},
    "Priest": {"Holy Priest": ("Renew", "Prayer of Mending", "Heal", "Flash Heal", "Greater Heal", "Prayer of Healing",
                               "Circle of Healing"),
               "Discipline Priest": ("Penance",), "Shadow Priest": ("Mind Flay", "Vampiric Touch", "Shadow Word: Pain",
                                                                    "Mind Blast", "Vampiric Embrace")},
}
# Pressed at all, it's that spec: their other buttons are every paladin's, warrior's ...
CERTAIN = {"Holy Shield": "Protection Paladin", "Shield Slam": "Protection Warrior", "Penance": "Discipline Priest",
           "Mortal Strike": "Arms Warrior"}
FEW = 2  # fewer of a spec's own than this in a pull say nothing


def spec_of(cls: str, cast: Counter, shown: str = "") -> str:
    """The spec someone played in a pull, from what they cast. `shown`: the spec Warcraft Logs puts by the
    name for the whole report ('Rogue-Combat'), for when the casts don't say. '' if nothing tells."""
    sure = [(cast[spell], spec) for spell, spec in CERTAIN.items() if cls in spec and cast[spell] >= 3]
    if sure:
        return max(sure)[1]
    counts = {spec: sum(cast[s] for s in spells) for spec, spells in SIGNS.get(cls, {}).items()}
    if counts and max(counts.values()) >= FEW:
        return max(counts, key=counts.__getitem__)
    name = " ".join(reversed(shown.split("-", 1))) if "-" in shown else ""
    return name if name in SPECS or name in UNTAUGHT else ""


def played(log, p: int) -> str:
    """The spec of one player in a pull (a PullLog)."""
    cast = Counter(log.spell(e) for e in log.of("casts", p) if e["type"] == "cast")
    actor = log.actors[p]
    return spec_of(str(actor.get("subType") or ""), cast, str(actor.get("icon") or ""))


def at_range(spec: str) -> bool:
    """A healer, or a damage dealer who doesn't stand at the boss."""
    return role_of(spec) == HEALER or any(spec.endswith(cls) for cls in ("Hunter", "Mage", "Warlock", "Priest")) \
        or spec in ("Balance Druid", "Elemental Shaman")


def role_of(spec: str) -> str:
    return SPECS[spec].role if spec in SPECS else UNTAUGHT.get(spec, DAMAGE)
