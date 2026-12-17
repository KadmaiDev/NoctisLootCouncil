"""How the personal raid summaries look."""
from __future__ import annotations

from bot import raidcards
from bot.performance import Best, Note, Record


def parts(view) -> list[dict]:
    out, todo = [], view.to_components()
    while todo:
        c = todo.pop(0)
        out.append(c)
        todo[:0] = c.get("components") or []
    return out


def text(view) -> str:
    return "\n".join(c["content"] for c in parts(view) if "content" in c)


def test_a_pulls_card():
    note = Note("Ancient of Decay", "try 15", False, "3:48", 30.4, True, spec="Protection Paladin",
                good=["Holy Shield up for 100% of hits (earlier tries: 83%)."],
                bad=["You died at 2:43 to Rotting Breath and melee hits. Templar's Bulwark was ready: press it when you get low."])
    view = raidcards.pull_card(note, "Ilsa Marrow", "Hyjal Summit")
    assert text(view) == (
        "-# HYJAL SUMMIT\n### Ancient of Decay\n-# Try 15 · 3:48\n▰▰▰▱▱▱▱▱▱▱ boss at 30% · **the raid's best try so far**\n"
        "**Went well**\n- **Holy Shield** up for 100% of hits (earlier tries: 83%).\n"
        "**💡 For next time**\n- You died at 2:43 to **Rotting Breath** and melee hits. **Templar's Bulwark** was ready: press it "
        "when you get low.\n-# Ilsa Marrow · Protection Paladin · Compared only with your own pulls")
    assert parts(view)[0]["accent_color"] == raidcards.WIPE
    kill = raidcards.pull_card(Note("Chillhowl", "killed first try", True, "3:14", plain=["Nothing stood out to change."]), "A", "")
    assert "### Chillhowl\n-# Killed first try · 3:14" in text(kill) and "▰" not in text(kill)
    assert parts(kill)[0]["accent_color"] == raidcards.KILL


def test_the_bosss_health():
    assert [raidcards.bar(x).count("▰") for x in (0, 0.4, 5, 36, 100)] == [0, 1, 1, 4, 10]


def test_names_are_picked_out():
    said = {"No Spore Explosion hit you.": "No **Spore Explosion** hit you.",
            "Slice and Dice up 50% of the time.": "**Slice and Dice** up 50% of the time.",
            "Curse of the Elements was up.": "**Curse of the Elements** was up.",
            "You pressed Holy Strike less often on Monday.": "You pressed **Holy Strike** less often on Monday.",
            "You died to Putrid Strike and Rotting Breath.": "You died to **Putrid Strike** and **Rotting Breath**.",
            "In 7 of them Putrid Strike landed.": "In 7 of them **Putrid Strike** landed."}
    assert {s: raidcards._said(s) for s in said} == said


def test_a_night_is_one_card_until_it_doesnt_fit():
    def night(n, long=1):
        notes = [Note(f"Boss {i}", "killed first try", True, "3:00", good=["Fine. " * long], bad=["Less so. " * long]) for i in range(n)]
        return raidcards.night_cards("Your raid on Monday 14 December", ["Hyjal Summit"], notes, "Ilsa Marrow")
    (one,) = night(5)
    assert "## Your raid on Monday 14 December\n-# Hyjal Summit · 5 of 5 bosses killed" in text(one)
    assert night(0) == []
    for pages in (night(30), night(12, 60)):
        assert len(pages) > 1
        assert all(len(text(p)) <= 4000 and len(parts(p)) <= 40 for p in pages)
        joined = "\n".join(map(text, pages))
        assert joined.count("Your raid on") == 1 and joined.count("Compared only") == 1 and "### Boss 11" in joined


def test_figures_bests_and_what_to_try_next_on_the_nights_card():
    notes = [Note("Amethrax", "killed first try", True, "4:12", good=["You dispelled 25 times."], bad=["Less so.", "And this."],
                  records=[Record("Personal best: 541 DPS (before: 492, on Monday)", True)]),
             Note("Chillhowl", "killed first try", True, "3:14", records=[Record("198 DPS (best: 214)")], plain=["Nothing stood out to change."])]
    (card,) = raidcards.night_cards("Your raid", ["Barrow Deeps"], notes, "Ilsa Marrow")
    assert text(card) == (
        "## Your raid\n-# Barrow Deeps · 2 of 2 bosses killed · 🏆 personal best on 1 boss\n"
        "### Amethrax\n-# Killed first try · 4:12\n🏆 **Personal best: 541 DPS** (before: 492, on Monday)\n"
        "- You dispelled 25 times.\n💡 **For next time:** Less so.\n💡 And this.\n"
        "### Chillhowl\n-# Killed first try · 3:14 · **198 DPS** (best: 214)\n-# Nothing stood out to change.\n"
        "-# Ilsa Marrow · Compared only with your own pulls")


def test_the_list_of_bests():
    (card,) = raidcards.bests_cards("Ilsa Marrow", [Best("Amethrax", "Holy Priest", 2, [("12% overhealing", "17 Dec, 3:20 kill")])])
    assert "## 🏆 Personal bests\n-# Ilsa Marrow\n### Amethrax\n**12% overhealing** · 17 Dec, 3:20 kill\n-# 2 kills\n" in text(card)
    assert "No boss kills" in text(raidcards.bests_cards("Ilsa Marrow", [])[0])
