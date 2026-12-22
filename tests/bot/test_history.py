"""The loot history: who got what, from what several officers' games say (bot/history.py and the store)."""
from __future__ import annotations

from zoneinfo import ZoneInfo

import pytest

from bot import db, history, rules
from bot.store import Store
from bot.upload import parse_upload

AT = 1793070000  # a raid night in Molten Core
COUNCIL = "council vote, 3 of 4: biggest upgrade; bid: BIS"


def body(drops=(), got=(), awards=(), names=((1, "Sash"), (2, "Helm")), boss=None):
    return {"uploader": "Kadmai", "instances": {"409": "Molten Core"}, "encounters": {"663": {"name": "Lucifron", "inst": 409}, "664": {"name": "Magmadar", "inst": 409}},
            "items": {str(i): {"name": n, "q": 4, "seen": 1, "first": AT, "last": AT, "inst": 409} for i, n in names},
            "drops": [{"id": i, "at": AT + at, "src": src, "inst": 409, "n": n} for i, at, src, n in drops],
            "got": [{"id": i, "who": who, "at": AT + at, "inst": 409, "class": "MAGE"} for i, who, at in got],
            "awards": [{"id": i, "who": who, "at": AT + at, "how": how, "inst": "Molten Core", "note": note, "boss": boss} for i, who, at, how, note in awards]}


@pytest.fixture
def send(store: Store):
    def go(**kw):
        store.apply_upload(parse_upload(body(**kw)), "discord:1", "Kadmai")
        return "\n".join(c.text() for n in store.history_nights() for c in history.cards(n))
    return go


def say(store: Store, now: str | None, who: str | None) -> None:
    """/loot winner, on the copy that `now` has."""
    raid, d, i, got = next((n.raid, d, i, c) for n in store.history_nights() for d in n.drops for i, c in enumerate(history.copies(n)[d.id])
                     if (c.winner and c.winner.who) == now)
    store.set_drop_winner(raid, d, i, got, who, "Seren")


def test_loot_chat_says_who_received_it(send):
    text = send(drops=[(1, 0, "e663", 1), (2, 0, "n7", 1)], got=[(1, "Ilsa Marrow", 40)])
    assert "Molten Core · " in text and "2 items" in text
    assert "__Lucifron__\nSash → **Ilsa Marrow**\n" in text
    assert "__Trash and the rest__\nHelm → *not noted*" in text


def test_an_award_says_more_than_who_was_handed_it(send):
    """The loot master takes it and trades it on."""
    text = send(drops=[(1, 0, "e663", 1)], got=[(1, "Kadmai Moonwhisper", 5)], awards=[(1, "Ilsa Marrow", 60, "council", COUNCIL)])
    assert "Sash → **Ilsa Marrow** · council, 3 of 4 votes · biggest upgrade\n" in text and "Kadmai" not in text and "bid" not in text


def test_copies_each_have_their_own_winner(send):
    text = send(drops=[(1, 0, "e663", 2)], got=[(1, "Ilsa Marrow", 40), (1, "Doran Pike", 50)], awards=[(1, "Doran Pike", 45, "de", None)])
    assert "Sash → **Doran Pike** · disenchanted\nSash → **Ilsa Marrow**\n" in text


def test_two_officers_games_and_the_next_upload_are_one_receipt(send, store):
    for at in (40, 43, 40):
        send(drops=[(1, 0, "e663", 1)], got=[(1, "Ilsa Marrow", at)])
    assert store.conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 1


def test_loot_nobodys_game_saw_drop_is_there_all_the_same(send):
    text = send(got=[(1, "Ilsa Marrow", 40)], awards=[(2, "Doran Pike", 60, "ms", None)])
    assert "__Trash and the rest__\nSash → **Ilsa Marrow**\nHelm → **Doran Pike** · main-spec roll" in text


def test_an_officers_word_goes_over_the_games(send, store):
    send(drops=[(1, 0, "e663", 1)], got=[(1, "Ilsa Marrow", 40), (2, "Doran Pike", 50)])
    assert store.history_nights()[0].drops[1].id < 0
    say(store, "Ilsa Marrow", "Bran Holloway")
    say(store, "Doran Pike", history.DISENCHANTED)
    text = send()
    assert "Sash → **Bran Holloway**\n" in text and "Helm → *disenchanted*" in text
    say(store, "Bran Holloway", None)
    assert "Sash → **Ilsa Marrow**" in send()


def test_another_guilds_raid_and_what_isnt_loot_leave_the_history(send, store):
    drops, got = [(1, 0, "e663", 1), (2, 0, "e663", 1)], [(1, "Ilsa Marrow", 40), (2, "Doran Pike", 50)]
    send(drops=drops, got=got)
    store.remove_item(2, "Seren", not_loot=True)
    assert "Helm" not in send(drops=drops, got=got) and "Sash" in send(drops=drops, got=got)
    night = store.history_nights()[0].night
    store.set_other_raid(409, night, "Seren")
    assert send(drops=drops, got=got) == ""


def test_a_long_night_is_several_posts():
    night = history.Night("Molten Core", "2026-12-16", [history.Drop(i, i, f"Item With A Long Name {i}", AT + i, 1, f"Boss {i // 4}") for i in range(120)],
                          {}, {i: [history.Winner("Somebody Longname", "MAGE")] for i in range(120)})
    cards = history.cards(night, {"MAGE": "<:class_mage:1234567890123456789>"})
    assert len(cards) > 2 and all(len(c.text()) < 4000 for c in cards) and cards[1].title.endswith("(continued)")


def test_an_award_goes_to_its_own_bosss_drop(send):
    """The same item from two bosses: what loot chat said of the first stays with the first."""
    far = 3000
    text = send(drops=[(1, 0, "e663", 1), (1, far, "e664", 1)], got=[(1, "Ilsa Marrow", 30), (1, "Doran Pike", far + 30)],
                awards=[(1, "Doran Pike", far + 60, "ms", None)], boss="Magmadar")
    assert "__Lucifron__\nSash → **Ilsa Marrow**\n" in text and "__Magmadar__\nSash → **Doran Pike** · main-spec roll" in text
    # Handed out only after both bosses: the award says whose it was.
    text = send(awards=[(1, "Bran Holloway", far + 90, "ms", None)], boss="Lucifron")
    assert "__Lucifron__\nSash → **Bran Holloway** · main-spec roll" in text and "__Magmadar__\nSash → **Doran Pike**" in text


def test_correcting_one_copy_leaves_the_other(send, store):
    send(drops=[(1, 0, "e663", 2)], got=[(1, "Ilsa Marrow", 40), (1, "Doran Pike", 50)])
    say(store, "Ilsa Marrow", "Bran Holloway")
    assert "Sash → **Bran Holloway**\nSash → **Doran Pike**" in send()
    say(store, "Doran Pike", "Vespera Ashward")
    say(store, "Bran Holloway", "Corvin Dusk")  # corrected again
    assert "Sash → **Corvin Dusk**\nSash → **Vespera Ashward**" in send()
    say(store, "Corvin Dusk", None)
    assert "Sash → **Ilsa Marrow**\nSash → **Vespera Ashward**" in send()
    say(store, "Vespera Ashward", None)
    assert "Sash → **Ilsa Marrow**\nSash → **Doran Pike**" in send()


def test_a_correction_holds_when_the_games_say_more(send, store):
    """An officer whose game saw the drop uploads after the correction, or before it."""
    chat, drop = {"got": [(1, "Ilsa Marrow", 40), (1, "Doran Pike", 1200)]}, {"drops": [(1, 0, "e663", 2)]}
    send(**chat)
    say(store, "Doran Pike", "Bran Holloway")
    assert "__Lucifron__\nSash → **Ilsa Marrow**\nSash → **Bran Holloway**" in send(**drop)
    say(store, "Bran Holloway", None)
    assert "Sash → **Ilsa Marrow**\nSash → **Doran Pike**" in send()


def test_a_correction_never_moves_to_other_loot(send, store):
    got = [(1, "Ilsa Marrow", 40)]
    send(got=got)
    say(store, "Ilsa Marrow", "Bran Holloway")
    night = store.history_nights()[0].night
    store.set_other_raid(409, night, "Seren")
    assert send(got=got) == ""
    later = 7 * 86400  # takes the deleted receipt's number in the database
    text = send(got=[(1, "Doran Pike", later)])
    assert "Sash → **Doran Pike**" in text and "Bran" not in text
    store.clear_other_raid(409, night)
    assert "Sash → **Bran Holloway**" in send(got=got)  # it was ours after all: and so was the correction


def test_a_night_known_from_loot_chat_alone_can_be_another_guilds(send, store):
    got = [(1, "Ilsa Marrow", 40)]
    send(got=got)
    ((inst, name, night, theirs),) = store.raid_nights()
    assert (inst, name, theirs) == (409, "Molten Core", False)
    store.set_other_raid(inst, night, "Seren")
    assert send(got=got) == "" and store.raid_nights()[0][3] is True


def test_what_no_game_writes_is_left_out(send, store):
    """Milliseconds for seconds, and a count no boss drops."""
    up = parse_upload(body(got=[(1, "Ilsa Marrow", 40), (2, "Doran Pike", AT * 1000)],
                           drops=[(1, 0, "e663", 1), (2, 0, "e663", 10**9), (2, AT * 1000, "e663", 1)]))
    assert up.skipped == 3 and len(up.receipts) == len(up.drops) == 1
    store.apply_upload(up, "discord:1", "Kadmai")
    assert "Sash → **Ilsa Marrow**" in send()
    for at in range(0, 30 * 60, 60):  # many reports of one drop
        send(drops=[(2, at + i, "e663", 40) for i in range(3)])
    assert store.conn.execute("SELECT MAX(n) FROM drops").fetchone()[0] == rules.MAX_COPIES


def test_what_was_kept_before_is_put_right_at_the_start(tmp_path):
    path = tmp_path / "bot.db"
    conn = db.connect(path)
    conn.execute("INSERT INTO drops(id, item_id, src, at, inst, n) VALUES(3, 1, 'e663', ?, 409, 1000000)", (AT,))
    conn.execute("INSERT INTO instances(id, name) VALUES(409, 'Molten Core')")
    conn.executemany("INSERT INTO receipts(id, item_id, who_key, who, at, inst) VALUES(?, ?, ?, ?, ?, 409)",
                     [(1, 1, "ilsa marrow", "Ilsa Marrow", AT * 1000), (2, 2, "doran pike", "Doran Pike", AT)])
    conn.executescript("""CREATE TABLE drop_winners (drop_id INTEGER PRIMARY KEY, who TEXT, set_by TEXT, at INTEGER);
        CREATE TRIGGER drops_gone AFTER DELETE ON drops BEGIN DELETE FROM drop_winners WHERE drop_id = OLD.id; END;
        INSERT INTO drop_winners VALUES(3, 'Bran Holloway', 'Seren', 5), (-2, 'Corvin Dusk', 'Seren', 6), (-1, 'Wren Hollow', 'Seren', 8), (99, 'Nobody Now', 'Seren', 7);""")
    conn.close()
    conn = db.connect(path)
    assert [tuple(r) for r in conn.execute("SELECT item_id, raid, at, was, who FROM loot_said ORDER BY item_id")] == [
        (1, "Molten Core", AT, "", "Bran Holloway"), (2, "Molten Core", AT, "Doran Pike", "Corvin Dusk")]
    assert conn.execute("SELECT COUNT(*) FROM receipts").fetchone()[0] == 1 and conn.execute("SELECT n FROM drops").fetchone()[0] == 40
    conn.execute("INSERT INTO loot_said(item_id, raid, at, copy, was, who, set_by, set_at) VALUES(1, 'Molten Core', ?, 0, '', 'X Y', 'Seren', 1)",
                 (AT * 1000,))
    conn.commit()
    conn.close()
    assert len(Store(db.connect(path), ZoneInfo("Europe/London")).history_nights()) == 1  # nothing in it stops the posts
    assert db.connect(path).execute("SELECT COUNT(*) FROM loot_said").fetchone()[0] == 2


def test_an_award_naming_its_boss_goes_past_a_drop_of_no_known_boss(send):
    text = send(drops=[(1, 0, "e663", 1), (1, 1000, "n7", 1)], awards=[(1, "Doran Pike", 1030, "ms", None)], boss="Lucifron")
    assert "__Lucifron__\nSash → **Doran Pike** · main-spec roll" in text and "rest__\nSash → *not noted*" in text
    text = send(drops=[(2, 0, "e663", 1), (2, 1000, "n7", 1)], awards=[(2, "Bran Holloway", 1030, "ms", None)], boss="Magmadar")
    assert "Helm → *not noted*" in text.partition("rest__")[0]  # none of Magmadar's: rather the unknown one than Lucifron's


def test_the_copy_nobody_noted_can_go_to_who_has_the_other(send, store):
    send(drops=[(1, 0, "e663", 2)], got=[(1, "Ilsa Marrow", 40)])
    say(store, None, "Ilsa Marrow")
    assert "Sash → **Ilsa Marrow**\nSash → **Ilsa Marrow**" in send()
    night = store.history_nights()[0]
    second = history.copies(night)[night.drops[0].id][1]
    assert second.word and not second.was
    store.set_drop_winner(night.raid, night.drops[0], 1, second, None, "Seren")
    assert "Sash → **Ilsa Marrow**\nSash → *not noted*" in send()


def test_a_correction_stays_in_its_raid(store):
    """The same item dropped in two raids that night, and one of them turns out to be another guild's."""
    def raid(inst, name, at, who):
        up = body(got=[(1, who, at)])
        up["instances"] = {str(inst): name}
        up["got"][0]["inst"] = up["items"]["1"]["inst"] = inst
        return parse_upload(up)
    theirs, ours = raid(409, "Molten Core", 40, "Ilsa Marrow"), raid(469, "Blackwing Lair", 900, "Doran Pike")

    def winners():
        return {n.raid: [w and w.who for got in history.winners(n).values() for w in got] for n in store.history_nights()}
    for up in (theirs, ours):
        store.apply_upload(up, "discord:1", "Kadmai")
    say(store, "Ilsa Marrow", "Bran Holloway")
    assert winners() == {"Molten Core": ["Bran Holloway"], "Blackwing Lair": ["Doran Pike"]}
    night = store.history_nights()[0].night
    store.set_other_raid(409, night, "Seren")
    assert winners() == {"Blackwing Lair": ["Doran Pike"]}
    store.clear_other_raid(409, night)
    store.apply_upload(theirs, "discord:1", "Kadmai")
    assert winners() == {"Molten Core": ["Bran Holloway"], "Blackwing Lair": ["Doran Pike"]}


@pytest.mark.parametrize("drops_first", (True, False))
def test_a_correction_follows_the_receipt_it_was_of(send, store, drops_first):
    """Two drops of an item, and the receipt is of the first though it's nearer in time to the second."""
    drops, got = {"drops": [(1, 0, "e663", 1), (1, 2000, "e664", 1)]}, {"got": [(1, "Ilsa Marrow", 1200)]}
    send(**(drops if drops_first else got))
    if drops_first:
        send(**got)
    say(store, "Ilsa Marrow", "Corvin Dusk")
    text = send(**got, **drops)
    assert "__Lucifron__\nSash → **Corvin Dusk**" in text and "__Magmadar__\nSash → *not noted*" in text
    # Even once an award says somebody else got that one in the end.
    text = send(awards=[(1, "Bran Holloway", 1210, "ms", None)], boss="Lucifron")
    assert "__Lucifron__\nSash → **Corvin Dusk**" in text and "__Magmadar__\nSash → *not noted*" in text


def test_a_correction_made_before_the_raids_name_was_known(send, store):
    up = body(awards=[(1, "Ilsa Marrow", 60, "ms", None)])
    del up["awards"][0]["inst"]
    store.apply_upload(parse_upload(up), "discord:1", "Kadmai")
    say(store, "Ilsa Marrow", "Bran Holloway")
    assert "Molten Core" in send(drops=[(1, 0, "e663", 1)]) and "Sash → **Bran Holloway**" in send()


def test_the_first_to_drop_goes_to_the_first_to_get_one(send):
    """The same item twice within two minutes: each receipt is its own drop's, in either order of things."""
    two = {"drops": [(1, 0, "e663", 1), (1, 60, "e664", 1)]}
    right = "__Lucifron__\nSash → **Ilsa Marrow**", "__Magmadar__\nSash → **Doran Pike**"
    for first, second in ((5, 70), (50, 65), (100, 110)):
        night = history.Night("Molten Core", "2026-12-16", [history.Drop(n, 1, "Sash", at, 1, b) for n, at, b in ((1, 0, "Lucifron"), (2, 60, "Magmadar"))],
                              receipts={1: [history.Winner("Doran Pike", at=second), history.Winner("Ilsa Marrow", at=first)]})
        assert [w[0].who for w in history.winners(night).values()] == ["Ilsa Marrow", "Doran Pike"], (first, second)
    text = send(**two, got=[(1, "Ilsa Marrow", 5), (1, "Doran Pike", 70)])
    assert all(r in text for r in right)


def test_one_receipt_of_two_close_drops():
    def who(at, *dropped):
        night = history.Night("R", "2026-12-16", [history.Drop(n, 1, "Sash", t, 1, None) for n, t in enumerate(dropped)],
                              receipts={1: [history.Winner("Ilsa Marrow", at=at)]})
        return [bool(w[0]) for w in history.winners(night).values()]
    assert who(1005, 1000, 1060) == [True, False] and who(1070, 1000, 1060) == [False, True]
    assert who(1005, 400, 1010) == [False, True]  # the second's game is a little ahead


def test_an_award_without_a_raid_doesnt_hide_a_correction(send, store):
    def award(item, who, at):
        up = body(awards=[(item, who, at, "ms", None)])
        del up["awards"][0]["inst"]
        store.apply_upload(parse_upload(up), "discord:1", "Kadmai")
    award(1, "Ilsa Marrow", 60)
    say(store, "Ilsa Marrow", "Bran Holloway")
    award(2, "Doran Pike", 90)  # another item's, whose raid stays unknown
    assert "Sash → **Bran Holloway**" in send(drops=[(1, 0, "e663", 1)])


def test_corrections_from_before_they_had_a_raid(tmp_path):
    path = tmp_path / "bot.db"
    conn = db.connect(path)
    conn.executescript(f"""DROP TABLE loot_said;
        CREATE TABLE loot_said (id INTEGER PRIMARY KEY, item_id INTEGER NOT NULL, at INTEGER NOT NULL, copy INTEGER NOT NULL,
                                was TEXT NOT NULL, who TEXT NOT NULL, set_by TEXT NOT NULL, set_at INTEGER NOT NULL);
        INSERT INTO instances(id, name) VALUES(409, 'Molten Core'), (469, 'Blackwing Lair');
        INSERT INTO drops(id, item_id, src, at, inst, n) VALUES(1, 1, 'e663', {AT}, 409, 1);
        INSERT INTO receipts(id, item_id, who_key, who, at, inst) VALUES(1, 2, 'doran pike', 'Doran Pike', {AT}, 469);
        INSERT INTO loot_said VALUES(1, 1, {AT}, 0, '', 'Bran Holloway', 'Seren', 1), (2, 2, {AT}, 0, 'Doran Pike', 'Corvin Dusk', 'Seren', 1),
                                    (3, 7, {AT}, 0, '', 'Wren Hollow', 'Seren', 1);""")
    conn.close()
    conn = db.connect(path)
    assert [r["raid"] for r in conn.execute("SELECT raid FROM loot_said ORDER BY id")] == ["Molten Core", "Blackwing Lair", "Raid"]
    nights = Store(conn, ZoneInfo("Europe/London")).history_nights()
    assert sorted(w[0].who for n in nights for w in history.winners(n).values()) == ["Bran Holloway", "Corvin Dusk"]


@pytest.mark.parametrize("old_first", [True, False])
def test_a_receipt_without_its_raid_joins_the_raid(store, old_first):
    """An older addon's receipt doesn't name the raid; another officer's newer one does."""
    new = body(drops=[(1, 0, "e663", 1)], got=[(1, "Ilsa Marrow", 40)])
    old = {"uploader": "Seren", "items": {"1": {"name": "Sash", "q": 4, "seen": 1}},
           "got": [{"id": 1, "who": "Ilsa Marrow", "at": AT + 43}]}
    for up in (old, new) if old_first else (new, old):
        store.apply_upload(parse_upload(up), "discord:1", "X")
    night, = store.history_nights()
    assert night.raid == "Molten Core" and len(night.drops) == 1
    got, = history.winners(night)[night.drops[0].id]
    assert (got.who, got.cls) == ("Ilsa Marrow", "MAGE")
    assert store.conn.execute("SELECT inst FROM receipts").fetchone()[0] == 409


def test_a_receipt_nobody_names_the_raid_of_goes_with_the_nights_drop(store):
    store.apply_upload(parse_upload({"items": {"1": {"name": "Sash", "q": 4, "seen": 1}},
                                     "got": [{"id": 1, "who": "Doran Pike", "at": AT + 40}]}), "discord:1", "X")
    assert store.history_nights()[0].raid != "Molten Core"
    store.apply_upload(parse_upload(body(drops=[(1, 0, "e663", 1)])), "discord:2", "Y")
    night, = store.history_nights()
    assert night.raid == "Molten Core" and [w.who for w in history.winners(night)[night.drops[0].id]] == ["Doran Pike"]


def test_receipts_without_their_raid_go_with_another_guilds_raid(store):
    up = body(drops=[(1, 0, "e663", 1)], got=[(1, "Ilsa Marrow", 40)])
    store.apply_upload(parse_upload(up), "discord:1", "X")
    store.conn.execute("UPDATE receipts SET inst = NULL")
    store.set_other_raid(409, store.history_nights()[0].night, "Seren")
    assert store.history_nights() == []
    del up["got"][0]["inst"]  # and an older addon uploading it again
    store.apply_upload(parse_upload(up), "discord:1", "X")
    assert store.history_nights() == []


@pytest.mark.parametrize("known", ["before it was marked", "after"])
def test_an_old_receipt_alone_stays_with_another_guilds_raid(store, known):
    """The upload with the drop is what says where an older addon's receipt was: marking the raid mustn't
    forget it, and neither must it matter whether the drop came before the mark or after."""
    new = body(drops=[(1, 0, "e663", 1)], got=[(1, "Ilsa Marrow", 40)])
    old = {"uploader": "Seren", "items": {"1": {"name": "Sash", "q": 4, "seen": 1}},
           "got": [{"id": 1, "who": "Ilsa Marrow", "at": AT + 43}, {"id": 1, "who": "Doran Pike", "at": AT + 90}]}
    night = rules.night_of(AT, store.tz).isoformat()

    def send(up):
        store.apply_upload(parse_upload(up), "discord:1", "X")

    if known == "after":
        store.set_other_raid(409, night, "Seren")
        send(old)
    send(new)
    send(old)
    if known != "after":
        store.set_other_raid(409, night, "Seren")
    assert store.history_nights() == []
    send(old)
    assert store.history_nights() == []
    # It was ours after all: the receipt alone is of that raid, and the drop comes with the next upload.
    store.clear_other_raid(409, night)
    send(old)
    assert [n.raid for n in store.history_nights()] == ["Molten Core"]
    send(new)
    one, = store.history_nights()
    assert one.raid == "Molten Core" and len(one.drops) == 1
    assert store.item_state(1).drops == 1


def test_an_old_receipt_of_another_guilds_raid_isnt_taken_for_our_drop_that_night(store):
    theirs = body(drops=[(1, 0, "e663", 1)], got=[(1, "Ilsa Marrow", 40)])
    store.apply_upload(parse_upload(theirs), "discord:1", "X")
    store.set_other_raid(409, rules.night_of(AT, store.tz).isoformat(), "Seren")
    ours = {"instances": {"249": "Onyxia's Lair"}, "items": {"1": {"name": "Sash", "q": 4, "seen": 1}},
            "drops": [{"id": 1, "at": AT + 5400, "src": "e1084", "inst": 249, "n": 1}],
            "got": [{"id": 1, "who": "Ilsa Marrow", "at": AT + 43}, {"id": 1, "who": "Doran Pike", "at": AT + 5430}]}
    store.apply_upload(parse_upload(ours), "discord:2", "Y")
    night, = store.history_nights()
    assert night.raid == "Onyxia's Lair"
    assert [w.who for w in history.winners(night)[night.drops[0].id]] == ["Doran Pike"]
