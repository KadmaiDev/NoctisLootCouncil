from bot import wearable
from bot.wearable import classes, kind


def test_the_games_words_and_wowheads_come_out_the_same():
    assert kind("Hands · Mail") == ("Hands", "Mail")
    assert kind("Two-Hand · Polearm") == kind("Two-hand · Polearms") == ("Two-hand", "Polearm")
    assert kind("Two-hand · Staves") == ("Two-hand", "Staff")
    assert kind("One-Hand · Fist Weapon") == ("One-hand", "Fist weapon")
    assert kind("Main hand · One-Handed Swords") == ("Main hand", "Sword")
    assert kind("Off Hand · Shield") == kind("Shield · Shields") == ("Off hand", "Shield")
    assert kind("Thrown · Thrown") == ("Ranged", "Thrown")
    assert kind("Held In Off-hand") == kind("Held in off hand") == ("Held in off hand", None)
    assert kind("Back") == ("Back", None) and kind("Back · Cloth") == ("Back", "Cloth")
    assert kind("Non Equip Ignore · Enchanting") == (None, None)
    assert kind(None) == kind("") == (None, None)


def test_who_can_equip_it():
    assert classes("Hands", "Mail") == ("Hunter", "Paladin", "Shaman", "Warrior")
    assert classes("Head", "Cloth") == wearable.CLASSES
    assert classes("Chest", "Plate") == ("Paladin", "Warrior")
    # A cloak is cloth for everyone, and so are rings, trinkets and what's held in the off hand.
    for slot in ("Back", "Finger", "Trinket", "Neck", "Held in off hand"):
        assert classes(slot, None) == classes(slot, "Cloth") == wearable.CLASSES
    assert classes("Ranged", "Wand") == ("Mage", "Priest", "Warlock")
    assert classes("Two-hand", "Polearm") == ("Hunter", "Paladin", "Warrior")
    assert classes("Off hand", "Shield") == ("Paladin", "Shaman", "Warrior")
    # A mage's sword and a priest's mace are one-handed.
    assert "Mage" in classes("One-hand", "Sword") and "Mage" not in classes("Two-hand", "Sword")
    assert "Priest" in classes("Main hand", "Mace") and "Priest" not in classes("Two-hand", "Mace")
    assert "Rogue" not in classes("One-hand", "Axe")


def test_what_cant_be_told_is_nobodys_and_everybodys():
    assert classes(None, None) is None        # a tier token
    assert classes("Relic", None) is None
    assert classes(None, "Mail") is None


def test_armour_made_for_a_class():
    assert classes("Hands", "Mail", lighter=False) == ("Hunter", "Shaman")
    assert classes("Head", "Cloth", lighter=False) == ("Mage", "Priest", "Warlock")
    assert classes("Back", "Cloth", lighter=False) == wearable.CLASSES
    assert classes("Two-hand", "Staff", lighter=False) == classes("Two-hand", "Staff")
