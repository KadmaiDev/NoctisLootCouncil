"""The raid progress post's wording (bot/progress.py)."""
from __future__ import annotations

from bot import progress, render
from bot.progress import Pull

ZONES = [{"id": 3003, "name": "Barrow Deeps", "bosses": ["Chillhowl", "Elder Tangleclaw", "Amethrax"]},
         {"id": 3001, "name": "Onyxia", "bosses": ["Onyxia"]}]


def pull(boss, start, *, kill=False, left=None, code="A", night="2026-12-13", length=200_000):
    return Pull(code, start, boss, start * 1_000_000, length, kill, 0 if kill else left, night)


def test_the_raids_are_warcraft_logs_own_once_each_without_dungeons():
    def zone(i, name, *bosses):
        return {"id": i, "name": name, "encounters": [{"id": n, "name": b} for n, b in enumerate(bosses)]}
    got = progress.raids_of([zone(3004, "Onyxia", "Onyxia"), zone(3003, "Barrow Deeps", "Chillhowl"), zone(3001, "Onyxia", "Onyxia"),
                             zone(3000, "Dungeons", "Theka"), zone(3500, "Barrow Deeps Complete Raid", "Chillhowl"), zone(9, "Empty")])
    assert [(z["id"], z["name"]) for z in got] == [(3003, "Barrow Deeps"), (3001, "Onyxia")]


def test_a_boss_is_down_after_its_tries_and_counts_later_kills():
    pulls = [pull("Chillhowl", 1, left=40), pull("Chillhowl", 2, kill=True), pull("Elder Tangleclaw", 3, left=61),
             pull("Elder Tangleclaw", 4, left=22.4), pull("Chillhowl", 5, kill=True, night="2026-12-16")]
    text = progress.card("Noctis", ZONES, pulls).text()
    assert "### Noctis · Raid progress\n-# 1 of 4 bosses down · last raid Wednesday 16 Dec" in text
    assert "**Barrow Deeps** · 1 of 3\n▰▱▱\n✅ **Chillhowl** · Sun 13 Dec, after 2 tries · killed 2 times\n" in text
    assert "⚔️ **Elder Tangleclaw** · best 22% · 2 tries\n-# Still to come: Amethrax" in text
    assert "**Onyxia** · 0 of 1\n▱\n-# Not started: Onyxia" in text and "Raiding now" not in text


def test_two_peoples_logs_of_one_pull_count_once():
    mine, theirs = pull("Chillhowl", 1, left=40), pull("Chillhowl", 1, left=40, code="B")
    late = Pull("B", 9, "Chillhowl", mine.start + 5000, 201_000, False, 40, mine.night)
    assert len(progress.once([mine, theirs])) == 1 and len(progress.once([mine, late])) == 1
    assert len(progress.once([mine, pull("Chillhowl", 2, left=30, code="B")])) == 2


def test_the_raid_going_on_is_on_top():
    pulls = [pull("Chillhowl", 1, left=40, night="2026-12-10", code="Z"), pull("Chillhowl", 2, left=35), pull("Chillhowl", 3, left=12)]
    card = progress.card("Noctis", ZONES, pulls, live="A")
    assert card.sections[0] == "🔴 **Raiding now** · Barrow Deeps\n**Chillhowl** · 2 tries tonight · last 12% · best tonight 12%"
    card = progress.card("Noctis", ZONES, [*pulls, pull("Chillhowl", 4, kill=True)], live="A")
    assert card.sections[0].endswith("**Chillhowl** just died on try 3 tonight") and card.colour == progress.LIVE
    assert progress.card("Noctis", ZONES, [pull("Theka", 1, left=5)], live="A").sections[0].startswith("**Barrow Deeps**")


def test_whose_raid_it_was():
    members = {f"m{i}" for i in range(20)}
    assert progress.is_ours({f"m{i}" for i in range(6)} | {"x", "y", "z", "w"}, members)
    assert not progress.is_ours({"m1", "m2", "m3"} | {f"x{i}" for i in range(7)}, members)
    assert not progress.is_ours({f"m{i}" for i in range(5)}, members)  # a dungeon


def test_it_fits_a_post_however_much_is_cleared():
    zones = [{"id": i, "name": f"The Long Named Raid {i}", "bosses": [f"A Boss With Quite A Long Name {i}-{n}" for n in range(13)]} for i in range(6)]
    pulls = [pull(b, n + 100 * z["id"], kill=True) for z in zones for n, b in enumerate(z["bosses"]) if z["id"] or n < 5]
    text = progress.card("Noctis", zones, pulls).text()
    assert len(text) < 4000 and "🏆 The Long Named Raid 3** · 13 of 13" in text
    assert len(progress.card("Noctis", zones, pulls).sections) == 6 and render.MESSAGE_LIMIT == 3500


def test_the_next_try_in_someone_elses_log_is_a_try_of_its_own():
    """One stops logging after a wipe, another starts before the next pull."""
    wipe = Pull("A", 1, "Chillhowl", 1_000_000, 30_000, False, 60, "2026-12-13")
    kill = Pull("B", 1, "Chillhowl", 1_070_000, 32_000, True, 0, "2026-12-13")
    assert progress.once([wipe, kill]) == [wipe, kill]
    again = Pull("B", 1, "Chillhowl", 1_070_000, 32_000, False, 50, "2026-12-13")
    assert progress.once([wipe, again]) == [wipe, again]
    other = Pull("B", 1, "Chillhowl", 1_005_000, 32_000, True, 0, "2026-12-13")
    assert len(progress.once([wipe, other])) == 2  # it can't have been both
    # Two short tries in each log: each is paired with its own.
    a = [Pull("A", n, "Chillhowl", 1_000_000 + n * 40_000, 35_000, False, 60, "2026-12-13") for n in range(2)]
    b = [Pull("B", n, "Chillhowl", 1_020_000 + n * 40_000, 35_000, False, 60, "2026-12-13") for n in range(2)]
    assert progress.once([*a, *b]) == a


def test_two_people_logging_live():
    """Either can be the one the post follows, and the other's earlier tries count."""
    first = pull("Chillhowl", 1, left=50)
    mine = pull("Chillhowl", 2, left=40)
    theirs = Pull("B", 1, "Chillhowl", mine.start + 3000, 200_000, False, 40, mine.night)
    for live in ("A", "B"):
        card = progress.card("Noctis", ZONES, [first, mine, theirs], live=live)
        assert card.sections[0].endswith("**Chillhowl** · 2 tries tonight · last 40% · best tonight 40%")


def test_a_guild_of_the_same_name_isnt_the_guild():
    members, strangers = {f"m{i}" for i in range(20)}, {f"x{i}" for i in range(10)}
    assert not progress.is_ours(strangers, members, named=True)
    assert progress.is_ours(strangers | {"m1", "m2", "m3"}, members, named=True)
    assert not progress.is_ours(strangers, set(), named=True)  # nor while the roster isn't known: an officer adds it


def test_it_fits_a_post_with_every_raid_half_done():
    zones = [{"id": i, "name": f"The Long Named Raid {i}", "bosses": [f"A Boss With Quite A Long Name {i}-{n}" for n in range(13)]} for i in range(6)]
    pulls = [pull(b, n + 100 * z["id"], kill=True) for z in zones for n, b in enumerate(z["bosses"][:-1])]
    card = progress.card("Noctis", zones, pulls)
    assert len(card.text()) < 4000 and len(card.sections) == 6
    assert "Still to come" in card.sections[0] and card.sections[-1] == "**The Long Named Raid 5** · 12 of 13\n" + "▰" * 12 + "▱"


def test_two_logs_either_side_of_the_nights_end():
    """A pull that began at 05:59:59 in one log and 06:00:02 in the other."""
    before = pull("Chillhowl", 1, left=50)
    a = pull("Chillhowl", 2, left=40)
    b = Pull("B", 1, "Chillhowl", a.start + 3000, a.length, False, 40, "2026-12-14")
    assert "**Chillhowl** · 1 try tonight · last 40% · best tonight 40%" in progress.card("Noctis", ZONES, [before, a, b], live="B").text()
    assert "**Chillhowl** · 2 tries tonight" in progress.card("Noctis", ZONES, [before, a, b], live="A").text()
