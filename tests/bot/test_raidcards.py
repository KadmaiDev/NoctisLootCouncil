"""How the personal raid summaries look."""
from __future__ import annotations

from bot import raidcards
from bot.performance import Note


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
                good=["Holy Shield was up for 100% of the hits you took (your earlier tries: 83%)."],
                bad=["You died at 2:43 to Rotting Breath and melee hits. Templar's Bulwark was ready: press it when you get low."])
    view = raidcards.pull_card(note, "Ilsa Marrow", "Hyjal Summit")
    assert text(view) == (
        "-# HYJAL SUMMIT\n### Ancient of Decay\nTry 15 · 3:48 · **the raid's best try so far**\n▰▰▰▱▱▱▱▱▱▱ boss at 30%\n"
        "**🟢 Went well**\n- **Holy Shield** was up for 100% of the hits you took (your earlier tries: 83%).\n"
        "**🎯 For next time**\n- You died at 2:43 to **Rotting Breath** and melee hits. **Templar's Bulwark** was ready: press it "
        "when you get low.\n-# Ilsa Marrow · Protection Paladin · Compared only with your own pulls")
    assert parts(view)[0]["accent_color"] == raidcards.WIPE
    kill = raidcards.pull_card(Note("Chillhowl", "killed first try", True, "3:14", plain=["Nothing stood out to change."]), "A", "")
    assert "### ✅ Chillhowl\nKilled first try · 3:14" in text(kill) and "▰" not in text(kill)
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
    assert "### Your raid on Monday 14 December\n-# Hyjal Summit · 5 of 5 bosses killed" in text(one)
    assert night(0) == []
    for pages in (night(30), night(12, 60)):
        assert len(pages) > 1
        assert all(len(text(p)) <= 4000 and len(parts(p)) <= 40 for p in pages)
        joined = "\n".join(map(text, pages))
        assert joined.count("Your raid on") == 1 and joined.count("Compared only") == 1 and "**✅ Boss 11**" in joined
