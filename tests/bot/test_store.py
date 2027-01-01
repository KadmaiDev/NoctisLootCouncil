import copy
import itertools

import pytest

from bot.rules import COUNCIL, ROLL
from bot.upload import BadUpload, parse_upload

from .conftest import RAID, link, sample_body


def upload(store, body, owner=("discord:1", "Kadmai")):
    return store.apply_upload(parse_upload(body), *owner)


# ---- parsing ------------------------------------------------------------------

def test_parse_takes_name_from_link():
    up = parse_upload(sample_body())
    names = {it.id: it.name for it in up.items}
    assert names == {18000: "Sash of the Unseen", 16805: "Felheart Gloves", 17069: None}


def test_parse_rejects_wrong_containers():
    with pytest.raises(BadUpload):
        parse_upload([])
    with pytest.raises(BadUpload):
        parse_upload({"items": []})
    with pytest.raises(BadUpload):
        parse_upload({"awards": {"1": {}}})


def test_parse_accepts_empty_table_for_list():
    # An empty Lua table is the same for a list and a map; the companion may send it as {}.
    up = parse_upload({"drops": {}, "awards": {}})
    assert up.drops == [] and up.awards == []


def test_parse_skips_malformed_entries():
    body = sample_body()
    body["items"]["abc"] = {"seen": 1}
    body["awards"].append({"id": 1, "who": "Nobody"})  # no `at` or `how`
    body["drops"].append("not a drop")
    up = parse_upload(body)
    assert up.skipped == 3
    assert len(up.items) == 3 and len(up.awards) == 2 and len(up.drops) == 2


def test_parse_ignores_unknown_handling():
    body = sample_body()
    body["items"]["16805"]["handling"] = "disenchant"
    up = parse_upload(body)
    assert next(it for it in up.items if it.id == 16805).handling is None


# ---- merging and de-duplication ---------------------------------------------------

def test_first_upload_creates_items_and_awards(store):
    result = upload(store, sample_body())
    assert (result.new_items, result.new_awards) == (3, 2)
    sash = store.item_state(18000)
    assert sash.name == "Sash of the Unseen"
    assert sash.source_text == "Molten Core, Lucifron"
    assert sash.raid == "Molten Core"
    assert sash.new_in_raid
    assert sash.drops == 1
    # An item added in game before it dropped (seen 0) is listed but isn't new in our raids.
    unseen = store.item_state(17069)
    assert unseen.name == "Item 17069" and not unseen.new_in_raid and unseen.drops == 0


def test_same_upload_twice_changes_nothing(store):
    upload(store, sample_body())
    result = upload(store, sample_body())
    assert (result.new_items, result.new_awards) == (0, 0)
    assert store.item_state(16805).drops == 1
    assert len(store.log_group("Molten Core", "2026-10-26").awards) == 2


def test_award_dedupe_ignores_winner_case(store):
    upload(store, sample_body())
    body = sample_body("Seren Ashvale")
    for aw in body["awards"]:
        aw["who"] = aw["who"].upper()
    assert upload(store, body, ("discord:2", "Seren")).new_awards == 0


def test_two_officers_same_drop_counted_once_keeping_largest_n(store):
    upload(store, sample_body())
    other = sample_body("Seren Ashvale")
    # The other officer's client saw the same drop a few seconds later, and two copies of it.
    other["drops"] = [{"id": 16805, "at": RAID + 905, "src": "e663", "inst": 409, "n": 2}]
    upload(store, other, ("discord:2", "Seren"))
    assert store.item_state(16805).drops == 2
    # Either side of a half-hour boundary is still the same drop.
    across = sample_body("Doran Pike")
    across["drops"] = [{"id": 16805, "at": RAID + 900 - 600, "src": "e663", "inst": 409, "n": 1}]
    upload(store, across, ("discord:3", "Doran"))
    assert store.item_state(16805).drops == 2
    # Hours later it's a separate sighting.
    later = sample_body()
    later["drops"] = [{"id": 16805, "at": RAID + 3 * 3600, "src": "e663", "inst": 409, "n": 1}]
    upload(store, later)
    assert store.item_state(16805).drops == 3


# Two copies of the gloves from one kill, as two officers' addons record them (addon/Discovery.lua):
# the loot master's window sees both at once, one entry with n = 2; another officer sees two chat
# lines, two entries with n = 1 a little apart.
WINDOW = [{"id": 16805, "at": RAID + 900, "src": "e663", "inst": 409, "n": 2}]
CHAT = [{"id": 16805, "at": RAID + 960, "src": "e663", "inst": 409, "n": 1},
        {"id": 16805, "at": RAID + 1020, "src": "e663", "inst": 409, "n": 1}]


@pytest.mark.parametrize("first, second", [(WINDOW, CHAT), (CHAT, WINDOW)], ids=["window first", "chat first"])
def test_copies_seen_in_the_window_and_in_chat_count_once(store, first, second):
    for owner, drops in ((("discord:1", "Kadmai"), first), (("discord:2", "Seren"), second)):
        body = sample_body(owner[1])
        body["drops"] = copy.deepcopy(drops)
        upload(store, body, owner)
        assert store.item_state(16805).drops == 2
    upload(store, body, owner)  # uploaded again: still two
    assert store.item_state(16805).drops == 2


# Three copies seen in chat 800 seconds apart: one chain, longer than the window from end to end.
CHAIN = [{"id": 16805, "at": RAID + 900 + i * 800, "src": "e663", "inst": 409, "n": 1} for i in range(3)]
LATE = [dict(CHAIN[-1])]  # an officer who only saw the last copy
ENDS = [dict(CHAIN[0]), dict(CHAIN[-1])]  # one who missed the middle copy: two drops, 1600 seconds apart


@pytest.mark.parametrize("first, second", [(CHAIN, LATE), (LATE, CHAIN), (CHAIN, ENDS), (ENDS, CHAIN)],
                         ids=["chain first", "late copy first", "chain then its ends", "ends then the chain"])
def test_a_chain_longer_than_the_window_still_matches_its_late_copies(store, first, second):
    for owner, drops in ((("discord:1", "Kadmai"), first), (("discord:2", "Seren"), second)):
        body = sample_body(owner[1])
        body["drops"] = copy.deepcopy(drops)
        upload(store, body, owner)
    assert store.item_state(16805).drops == 3
    for owner, drops in ((("discord:1", "Kadmai"), first), (("discord:2", "Seren"), second)):
        body = sample_body(owner[1])
        body["drops"] = copy.deepcopy(drops)
        upload(store, body, owner)  # both uploaded again: still three
    assert store.item_state(16805).drops == 3
    early = sample_body("Doran")
    early["drops"] = [dict(CHAIN[0])]  # and one who only saw the first copy
    upload(store, early, ("discord:3", "Doran"))
    assert store.item_state(16805).drops == 3


def test_an_officer_who_saw_fewer_copies_doesnt_lower_the_count(store):
    body = sample_body()
    body["drops"] = copy.deepcopy(CHAT)
    upload(store, body)
    body["drops"] = [dict(CHAT[0], n=1)]  # only one chat line reached this officer
    upload(store, body, ("discord:2", "Seren"))
    body["drops"] = [dict(WINDOW[0], n=3)]  # a third copy, seen only in the window
    upload(store, body, ("discord:3", "Doran"))
    assert store.item_state(16805).drops == 3


def test_a_drop_kept_in_several_rows_before_counts_its_copies(store):
    # Databases from before copies were reconciled can hold one drop as two rows of one copy each.
    store.conn.executemany("INSERT INTO drops(item_id, src, at, inst, n) VALUES(16805, 'e663', ?, 409, 1)",
                           [(RAID + 960,), (RAID + 1020,)])
    body = sample_body()
    body["drops"] = copy.deepcopy(WINDOW)
    upload(store, body)
    assert store.item_state(16805).drops == 2


def test_item_merge_rules(store):
    upload(store, sample_body())
    body = sample_body()
    sash = body["items"]["18000"]
    sash["first"] = RAID - 86400 * 10
    sash["last"] = RAID + 7200
    sash["from"] = {"e664": 1}
    body["encounters"]["664"] = {"name": "Gehennas", "inst": 409}
    body["items"]["17069"]["link"] = link(17069, "Strikers Mark", "a335ee")
    upload(store, body)
    row = store.conn.execute("SELECT * FROM items WHERE id = 18000").fetchone()
    assert row["first_at"] == RAID - 86400 * 10 and row["last_at"] == RAID + 7200
    srcs = {r["src"] for r in store.conn.execute("SELECT src FROM item_sources WHERE item_id = 18000")}
    assert srcs == {"e663", "e664"}
    assert store.item_state(18000).source_text == "Molten Core, Lucifron, Gehennas"
    # The name arrives once the game has loaded the item.
    assert store.item_state(17069).name == "Strikers Mark"
    # A bare link never replaces a full one.
    body["items"]["17069"]["link"] = "item:17069"
    upload(store, body)
    assert "|Hitem:" in store.conn.execute("SELECT link FROM items WHERE id = 17069").fetchone()["link"]


def test_award_for_unlisted_item_creates_it(store):
    body = sample_body()
    body["awards"].append({"id": 19019, "link": link(19019, "Thunderfury", "ff8000"), "who": "Doran Pike",
                           "at": RAID + 2000, "how": "ms", "roll": 99, "inst": "Molten Core"})
    upload(store, body)
    state = store.item_state(19019)
    assert state.name == "Thunderfury" and state.new_in_raid


def test_known_item_dropping_is_not_new(store):
    store.add_item(16805, "Felheart Gloves", slot="Hands · Cloth", by="Kadmai")
    result = upload(store, sample_body())
    assert result.new_items == 2
    gloves = store.item_state(16805)
    assert not gloves.new_in_raid and gloves.drops == 1 and gloves.slot == "Hands · Cloth"


# ---- decisions --------------------------------------------------------------

def test_votes_decide_and_can_be_undone(store, clock):
    store.add_item(18000, "Sash of the Unseen")
    store.cast_vote(18000, 1, "Seren", COUNCIL)
    store.cast_vote(18000, 2, "Doran", COUNCIL)
    assert store.decisions()["items"] == {}
    t = store.cast_vote(18000, 3, "Kadmai", COUNCIL)
    assert t.decided == COUNCIL
    at1 = store.decisions()["at"]
    assert store.decisions()["items"] == {"18000": {"handling": "council", "name": "Sash of the Unseen"}}
    # Same second, another change: `at` still moves on so the companion notices.
    store.cast_vote(18000, 3, "Kadmai", ROLL)
    assert store.item_state(18000).decision is None
    # Listed as "none" so the game forgets it too.
    assert store.decisions()["items"] == {"18000": {"handling": "none", "name": "Sash of the Unseen"}}
    assert store.decisions()["at"] > at1
    store.cast_vote(18000, 2, "Doran", ROLL)
    store.cast_vote(18000, 1, "Seren", ROLL)
    assert store.decisions()["items"] == {"18000": {"handling": "roll", "name": "Sash of the Unseen"}}


def test_priority_is_the_note_and_moves_at(store, clock):
    store.add_item(18000, "Sash of the Unseen")
    for uid in (1, 2, 3):
        store.cast_vote(18000, uid, f"O{uid}", COUNCIL)
    at1 = store.decisions()["at"]
    clock.t += 60
    store.set_priority(18000, " Warlock priority ", "Seren")
    d = store.decisions()
    assert d["items"]["18000"]["note"] == "Warlock priority"
    assert d["at"] == int(clock.t) > at1
    store.set_priority(18000, "", "Seren")
    assert "note" not in store.decisions()["items"]["18000"]


def test_unchanged_list_keeps_at(store, clock):
    store.add_item(18000, "Sash")
    for uid in (1, 2, 3):
        store.cast_vote(18000, uid, f"O{uid}", ROLL)
    at1 = store.decisions()["at"]
    clock.t += 100
    store.cast_vote(18000, 1, "O1", ROLL)  # pressing the same button again
    store.toggle_suggestion(18000, 99)
    assert store.decisions()["at"] == at1


def test_in_game_decision_used_without_a_discord_one(store):
    upload(store, sample_body())
    d = store.decisions()["items"]
    assert d["18000"] == {"handling": "council", "note": "Warlock priority", "name": "Sash of the Unseen"}
    state = store.item_state(18000)
    assert state.decided_in_game and state.game_by == "Kadmai Moonwhisper"


def test_discord_decision_wins_over_game(store):
    store.add_item(18000, "Sash of the Unseen")
    for uid in (1, 2, 3):
        store.cast_vote(18000, uid, f"O{uid}", ROLL)
    upload(store, sample_body())  # the saved file still says council
    assert store.decisions()["items"]["18000"] == {"handling": "roll", "name": "Sash of the Unseen"}
    state = store.item_state(18000)
    assert state.handling == ROLL and state.game_handling is None


def test_echo_of_discord_decision_is_not_recorded_as_in_game(store):
    store.add_item(18000, "Sash of the Unseen")
    for uid in (1, 2, 3):
        store.cast_vote(18000, uid, f"O{uid}", COUNCIL)
    upload(store, sample_body())  # the addon applied our decision and uploads it back
    store.cast_vote(18000, 3, "O3", ROLL)  # the officers undo it
    assert store.item_state(18000).handling is None


def test_taken_back_decision_isnt_relearnt_from_the_game_until_it_has_heard(store, clock):
    store.add_item(18000, "Sash of the Unseen")
    for uid in (1, 2, 3):
        store.cast_vote(18000, uid, f"O{uid}", COUNCIL)
    clock.t += 3600
    store.cast_vote(18000, 3, "O3", ROLL)  # taken back
    cleared = store.decisions()["at"]
    body = sample_body()  # the game still has "council" from before
    body["decisions_at"] = cleared - 3600
    upload(store, body)
    assert store.decisions()["items"]["18000"]["handling"] == "none"
    # Once its decisions include the "none", what it reports is a real in-game decision.
    clock.t += 600
    body["decisions_at"] = cleared
    upload(store, body)
    assert store.decisions()["items"]["18000"]["handling"] == "council"
    assert store.item_state(18000).decided_in_game


def test_taken_back_in_the_same_second_it_was_decided(store, clock):
    # Found by the harness: with times, a game holding the decision from this very second looked
    # as if it had already heard it was taken back.
    store.add_item(18000, "Sash of the Unseen")
    for uid in (1, 2, 3):
        store.cast_vote(18000, uid, f"O{uid}", COUNCIL)
    decided = store.decisions()["at"]
    store.cast_vote(18000, 3, "O3", ROLL)  # same second
    body = sample_body()  # the game applied the council decision and reports it back
    body["decisions_at"] = decided
    upload(store, body)
    assert store.decisions()["items"]["18000"]["handling"] == "none"


def test_slot_and_type_from_the_game_and_award_tags(store):
    body = sample_body()
    body["items"]["18000"].update(slot="INVTYPE_WAIST", sub="Cloth")
    body["awards"][0]["tags"] = "Long-term upgrade, Big upgrade"
    upload(store, body)
    assert store.item_state(18000).slot == "Waist · Cloth"
    award = store.item_state(body["awards"][0]["id"]).first_award
    assert award.tags == "Long-term upgrade, Big upgrade"


def test_suggestions_toggle(store):
    store.add_item(18000, "Sash")
    assert store.toggle_suggestion(18000, 7) == (True, 1)
    assert store.toggle_suggestion(18000, 8) == (True, 2)
    assert store.toggle_suggestion(18000, 7) == (False, 1)
    assert store.item_state(18000).suggestions == 1
    store.toggle_suggestion(18000, 9, "Ilsa")
    store.toggle_suggestion(18000, 10, "Vespera")
    s = store.item_state(18000)
    assert (s.suggestions, s.suggested_by) == (3, ("Ilsa", "Vespera"))  # 8 suggested without a name


def test_old_database_gets_the_new_columns(tmp_path):
    import sqlite3

    from bot.db import connect
    path = tmp_path / "old.db"
    old = sqlite3.connect(path)
    old.execute("CREATE TABLE suggestions (item_id INTEGER NOT NULL, user_id INTEGER NOT NULL, "
                "at INTEGER NOT NULL, PRIMARY KEY (item_id, user_id))")
    old.execute("INSERT INTO suggestions VALUES (18000, 7, 1)")
    old.commit()
    old.close()
    conn = connect(path)
    assert [tuple(r) for r in conn.execute("SELECT user_id, user_name FROM suggestions")] == [(7, None)]
    connect(path)  # and again: nothing to add


def test_old_database_gets_the_undone_awards_table(tmp_path):
    import sqlite3

    from bot.db import connect
    path = tmp_path / "old.db"
    old = sqlite3.connect(path)
    old.execute("CREATE TABLE awards (who_key TEXT NOT NULL, item_id INTEGER NOT NULL, at INTEGER NOT NULL, "
                "who TEXT NOT NULL, class TEXT, how TEXT NOT NULL, roll INTEGER, note TEXT, inst TEXT, boss TEXT, "
                "nms INTEGER, nos INTEGER, tags TEXT, link TEXT, night TEXT NOT NULL, uploader TEXT, "
                "received_at INTEGER NOT NULL, PRIMARY KEY (who_key, item_id, at))")
    old.execute("INSERT INTO awards(who_key, item_id, at, who, how, night, received_at) "
                "VALUES('ilsa marrow', 18000, 5, 'Ilsa Marrow', 'ms', '2026-10-26', 6)")
    old.commit()
    old.close()
    conn = connect(path)
    assert conn.execute("SELECT COUNT(*) FROM undone_awards").fetchone()[0] == 0
    assert conn.execute("SELECT who FROM awards").fetchone()[0] == "Ilsa Marrow"


# ---- awards taken back in game -------------------------------------------------------

def test_parse_reads_awards_taken_back_and_skips_malformed_ones():
    body = sample_body()
    body["undone"] = [{"id": 16805, "who": "Corvin Dusk", "at": RAID + 1000}, {"id": 16805, "who": "X"}, "x"]
    up = parse_upload(body)
    assert [(u.id, u.who, u.at) for u in up.undone] == [(16805, "Corvin Dusk", RAID + 1000)]
    assert up.skipped == 2
    assert parse_upload(sample_body()).undone == []  # an older companion doesn't send them


def test_an_award_taken_back_in_game_leaves_the_log(store):
    upload(store, sample_body())  # award, then /reload: the bot has it
    for inst, night, gen in store.dirty_log_groups():
        store.clear_log_dirty(inst, night, gen)
    for item_id, gen in store.dirty_items():
        store.clear_item_dirty(item_id, gen)
    body = sample_body()  # /nlc undo: the award leaves the log and is listed as taken back
    gloves = body["awards"].pop()
    body["undone"] = [{"id": gloves["id"], "who": gloves["who"], "at": gloves["at"]}]
    result = upload(store, body)
    assert result.undone == 1 and result.new_awards == 0
    assert [a.who for a in store.log_group("Molten Core", "2026-10-26").awards] == ["Ilsa Marrow"]
    assert [(g[0], g[1]) for g in store.dirty_log_groups()] == [("Molten Core", "2026-10-26")]
    assert 16805 in [i for i, _ in store.dirty_items()]
    assert store.item_state(16805).first_award is None
    assert upload(store, body).undone == 0  # uploaded again: nothing more to do


def test_an_award_taken_back_stays_gone(store):
    body = sample_body()
    gloves = body["awards"][-1]
    body["undone"] = [{"id": gloves["id"], "who": gloves["who"].upper(), "at": gloves["at"]}]
    del body["awards"][-1]
    upload(store, body)
    # An older copy of the log (another officer's file, an old upload) still has the award.
    assert upload(store, sample_body("Seren Ashvale"), ("discord:2", "Seren")).new_awards == 0
    assert [a.who for a in store.log_group("Molten Core", "2026-10-26").awards] == ["Ilsa Marrow"]
    # The corrected award (a new time) is an award like any other.
    body["awards"].append(dict(gloves, who="Doran Pike", at=gloves["at"] + 120))
    assert upload(store, body).new_awards == 1
    assert [a.who for a in store.log_group("Molten Core", "2026-10-26").awards] == ["Ilsa Marrow", "Doran Pike"]


# ---- posting queues -----------------------------------------------------------

def test_dirty_generation_survives_change_during_post(store):
    store.add_item(18000, "Sash")
    [(item_id, gen)] = store.dirty_items()
    store.toggle_suggestion(18000, 1)  # changes while the poster is busy
    store.clear_item_dirty(item_id, gen)
    assert [i for i, _ in store.dirty_items()] == [18000]
    [(_, gen2)] = store.dirty_items()
    store.clear_item_dirty(18000, gen2)
    assert store.dirty_items() == []


def test_new_awards_mark_their_night(store):
    upload(store, sample_body())
    groups = store.dirty_log_groups()
    assert [(g[0], g[1]) for g in groups] == [("Molten Core", "2026-10-26")]
    store.clear_log_dirty("Molten Core", "2026-10-26", groups[0][2])
    upload(store, sample_body())
    assert store.dirty_log_groups() == []


def test_log_group_marks_new_items(store):
    body = sample_body()
    upload(store, body)
    group = store.log_group("Molten Core", "2026-10-26")
    flags = {a.item_name: a.new_item for a in group.awards}
    assert flags == {"Sash of the Unseen": False, "Felheart Gloves": True}
    # Next week the gloves drop again: not new any more.
    nxt = copy.deepcopy(body)
    week = 7 * 86400
    nxt["drops"] = [{"id": 16805, "at": RAID + week, "src": "e663", "inst": 409, "n": 1}]
    nxt["awards"] = [{"id": 16805, "who": "Bran Holloway", "at": RAID + week + 60, "how": "os", "roll": 40,
                      "inst": "Molten Core"}]
    upload(store, nxt)
    later = store.log_group("Molten Core", "2026-11-02")
    assert [a.new_item for a in later.awards] == [False]


# ---- tokens --------------------------------------------------------------------

def test_tokens_rotate_and_store_only_a_hash(store):
    t1 = store.issue_token("discord:1", "Kadmai")
    assert store.token_owner(t1) == ("discord:1", "Kadmai")
    t2 = store.issue_token("discord:1", "Kadmai")
    assert store.token_owner(t1) is None
    assert store.token_owner(t2) == ("discord:1", "Kadmai")
    stored = store.conn.execute("SELECT token_hash FROM tokens").fetchone()["token_hash"]
    assert t2 not in stored
    assert store.token_owner("") is None


# ---- 2026-12-22, from a review --------------------------------------------------------------

def reports(*seen: tuple[int, int]) -> list[dict]:
    return [{"id": 16805, "at": RAID + 900 + at, "src": "e663", "inst": 409, "n": n} for at, n in seen]


def test_a_merged_drop_isnt_counted_up_again_by_a_later_upload(store):
    """Two rows joined by a third officer's chain: one drop from then on, whoever uploads next."""
    ends, chain, window = reports((0, 1), (1600, 1)), reports((0, 1), (800, 1), (1600, 1)), reports((0, 3))
    for n, drops in enumerate((ends, chain, window, ends, chain, window)):
        body = sample_body()
        body["drops"] = drops
        upload(store, body, (f"discord:{n % 3}", "Officer"))
        assert store.item_state(16805).drops == (2 if n == 0 else 3)
    assert store.conn.execute("SELECT COUNT(*) FROM drops WHERE item_id = 16805").fetchone()[0] == 1


def test_rows_split_before_they_were_joined_count_as_one_drop(store):
    # As a database from before rows were joined holds it: overlapping rows of one drop.
    store.conn.executemany("INSERT INTO drops(item_id, src, at, last_at, inst, n) VALUES(16805, 'e663', ?, ?, 409, ?)",
                           [(RAID + 900, RAID + 2500, 2), (RAID + 2500, RAID + 2500, 1)])
    body = sample_body()
    body["drops"] = reports((0, 3))
    upload(store, body)
    assert store.item_state(16805).drops == 3


@pytest.mark.parametrize("bad", [2**63, -2**70, 10**400, 1e300, "9" * 5000, "\u00b2"])
def test_a_number_no_game_writes_is_skipped_not_an_error(store, bad):
    body = sample_body()
    body["decisions_at"] = bad
    body["items"][str(2**70)] = {"seen": 1}
    body["items"]["17069"].update(q=bad, first=bad, last=bad, seen=bad, inst=bad)
    body["items"]["17069"]["from"] = {"e663": bad, "e" + "9" * 30: 1, "e\u00b2": 1, "e664": 1}
    body["encounters"].update({str(2**70): {"name": "Nobody"}, "664": {"name": "Gehennas", "inst": bad}})
    body["instances"][str(2**70)] = "Nowhere"
    body["drops"] += [{"id": bad, "at": RAID}, {"id": 16805, "at": bad}, {"id": 16805, "at": RAID, "n": bad}]
    body["awards"] += [{"id": bad, "who": "X", "at": RAID, "how": "ms"}, {"id": 1, "who": "X", "at": bad, "how": "ms"}]
    body["awards"][1].update(roll=bad, nms=bad, nos=bad)
    body["undone"] = [{"id": bad, "who": "X", "at": RAID}, {"id": 1, "who": "X", "at": bad}]
    body["got"] = [{"id": bad, "who": "X", "at": RAID}, {"id": 18000, "who": "Ilsa Marrow", "at": RAID + 700, "inst": bad}]
    result = upload(store, body)
    assert (result.new_items, result.new_awards) == (3, 2) and result.skipped == 11
    assert store.item_state(17069).source_text == "Gehennas"
    assert store.history_nights()  # and what was kept can be read


def test_half_a_surrogate_pair_is_kept_out_of_the_database(store):
    body = sample_body("Kad\ud800mai")
    body["awards"][0]["note"] = "x\udfff"
    assert upload(store, body).new_awards == 2


def test_a_source_kept_before_they_were_checked_can_be_read(store):
    upload(store, sample_body())
    store.conn.execute("INSERT INTO item_sources(item_id, src, count) VALUES(18000, ?, 1)", ("e" + "9" * 30,))
    store.conn.execute("INSERT INTO drops(item_id, src, at, n) VALUES(18000, ?, ?, 1)", ("e" + "9" * 30, RAID))
    assert store.item_state(18000).source_text == "Molten Core, Lucifron" and store.history_nights()


ENDS_16, CHAIN_16, WINDOW_3 = ((0, 1), (1600, 1)), ((0, 1), (800, 1), (1600, 1)), ((0, 3),)


@pytest.mark.parametrize("order", list(itertools.permutations((ENDS_16, CHAIN_16, WINDOW_3))))
def test_a_joined_drop_has_the_most_copies_one_upload_saw_whatever_the_order(store, order):
    for round in range(3):  # and the same uploads again, in turn and backwards
        for n, seen in enumerate(order if round < 2 else reversed(order)):
            body = sample_body()
            body["drops"] = reports(*seen)
            upload(store, body, (f"discord:{n}", "Officer"))
        assert store.item_state(16805).drops == 3
        assert store.conn.execute("SELECT COUNT(*) FROM drops WHERE item_id = 16805").fetchone()[0] == 1
    # Only the chain and the window are worth keeping: the ends say no more than the chain.
    assert store.conn.execute("SELECT COUNT(DISTINCT file) FROM drop_reports WHERE item_id = 16805").fetchone()[0] == 2


def test_a_growing_saved_file_is_kept_once(store):
    for n in range(1, 6):
        body = sample_body()
        body["drops"] = reports(*((i * 7 * 86400, 1) for i in range(n)))
        upload(store, body)
        assert store.item_state(16805).drops == n
    assert store.conn.execute("SELECT COUNT(*) FROM drop_reports WHERE item_id = 16805").fetchone()[0] == 5


def _guild_raid(guild, *, at=1_793_070_000, item=18000, who="Ilsa Marrow", some=False):
    """An upload of one drop, who got it and its award, in a raid of `guild`; some: only the drop says so."""
    said = {"guild": guild} if guild else {}
    rest = {} if some else said
    return {"uploader": "Kadmai Aetherveil", "instances": {"409": "Molten Core"}, "encounters": {"663": {"name": "Lucifron", "inst": 409}},
            "items": {str(item): {"name": f"Item {item}", "q": 4, "seen": 1, "first": at, "last": at, "inst": 409, "from": {"e663": 1}}},
            "drops": [{"id": item, "at": at, "src": "e663", "inst": 409, "n": 1, **said}],
            "got": [{"id": item, "who": who, "at": at + 60, "inst": 409, **rest}],
            "awards": [{"id": item, "who": who, "at": at + 50, "how": "ms", "inst": "Molten Core", **rest}]}


def _both(a, b):
    return {**a, "items": {**a["items"], **b["items"]}, **{k: a[k] + b[k] for k in ("drops", "got", "awards")}}


def _counted(store):
    return tuple(store.conn.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0] for t in ("drops", "receipts", "awards"))


@pytest.mark.parametrize("some", [False, True])
def test_a_raid_the_addon_says_was_another_guilds_isnt_ours(store, some):
    store.set_milestone_settings(guild="Noctis")
    for _ in range(2):  # the game sends its whole file each time
        store.apply_upload(parse_upload(_guild_raid("Discouraged", some=some)), "discord:1", "Kadmai")
        assert _counted(store) == (0, 0, 0)
        state = store.item_state(18000)
        assert state.origin == "other_raid" and not state.dropped
    [(inst, _, night, theirs)] = store.raid_nights()
    assert theirs
    # An officer says it was ours: the next upload counts, and goes on counting.
    assert store.clear_other_raid(inst, night) and not store.clear_other_raid(inst, night)
    for _ in range(2):
        store.apply_upload(parse_upload(_guild_raid("Discouraged", some=some)), "discord:1", "Kadmai")
        assert _counted(store) == (1, 1, 1)
    # And takes that back.
    store.set_other_raid(inst, night)
    store.apply_upload(parse_upload(_guild_raid("Discouraged", some=some)), "discord:1", "Kadmai")
    assert _counted(store) == (0, 0, 0)


def test_both_guilds_in_one_raid_on_one_night_are_told_apart(store):
    store.set_milestone_settings(guild="Noctis")
    ours = _guild_raid("noctis", item=16805, who="Doran Pike")
    for body in (_both(_guild_raid("Discouraged"), ours), _guild_raid("Discouraged"), ours):
        store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
        assert not store.has_dropped(18000)
    assert store.has_dropped(16805) and _counted(store) == (1, 1, 1)
    # What doesn't say whose it is counts as ours on such a night, as it always has.
    store.apply_upload(parse_upload(_both(_both(_guild_raid("Discouraged"), ours), _guild_raid(None, item=17109))), "discord:1", "Kadmai")
    assert store.has_dropped(17109)


def test_without_a_guild_of_our_own_or_from_an_older_addon_everything_counts(store):
    store.apply_upload(parse_upload(_guild_raid("Discouraged")), "discord:1", "Kadmai")
    assert _counted(store) == (1, 1, 1)
    store.set_milestone_settings(guild="Noctis")
    store.apply_upload(parse_upload(_guild_raid(None, item=16805)), "discord:1", "Kadmai")
    assert _counted(store) == (2, 2, 2)


def test_a_guild_that_isnt_a_name_is_no_guild():
    for junk in (7, "", "  ", "x" * 81, ["Noctis"]):
        up = parse_upload(_guild_raid(junk))
        assert up.drops[0].guild is up.receipts[0].guild is up.awards[0].guild is None and up.skipped == 0


def _with_only(body, *kinds):
    """The upload with just these of its drops, got and awards."""
    return {**body, **{k: body[k] if k in kinds else [] for k in ("drops", "got", "awards")}}


def test_our_award_makes_it_a_mixed_night_for_drops_too(store):
    """Awards name their raid, drops have its ID: an untagged drop there is ours as soon as either says so."""
    store.set_milestone_settings(guild="Noctis")
    body = _both(_with_only(_guild_raid("Discouraged"), "drops"), _with_only(_guild_raid("Noctis", item=16805), "awards"))
    store.apply_upload(parse_upload(_both(body, _with_only(_guild_raid(None, item=17109), "drops", "got"))), "discord:1", "Kadmai")
    assert store.has_dropped(17109) and not store.has_dropped(18000)
    assert _counted(store) == (1, 1, 1)


def test_an_award_alone_says_whose_the_drops_were(store):
    store.set_milestone_settings(guild="Noctis")
    body = _both(_with_only(_guild_raid(None), "drops", "got"), _with_only(_guild_raid("Discouraged"), "awards"))
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert _counted(store) == (0, 0, 0)
    [(inst, _, night, theirs)] = store.raid_nights()  # so an officer can say otherwise
    assert (inst, theirs) == (409, True)
    assert store.clear_other_raid(inst, night)
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert _counted(store) == (1, 1, 1)


def test_an_officers_word_outlasts_the_first_upload_that_says_whose_raid_it_was(store):
    """Marked and unmarked while the addon didn't say yet, then it says another guild's."""
    store.set_milestone_settings(guild="Noctis")
    store.apply_upload(parse_upload(_guild_raid(None)), "discord:1", "Kadmai")
    [(inst, _, night, _)] = store.raid_nights()
    store.set_other_raid(inst, night)
    assert store.clear_other_raid(inst, night) and not store.clear_other_raid(inst, night)
    store.apply_upload(parse_upload(_guild_raid("Discouraged")), "discord:1", "Kadmai")
    assert _counted(store) == (1, 1, 1)
    store.set_other_raid(inst, night)
    store.apply_upload(parse_upload(_guild_raid("Discouraged")), "discord:1", "Kadmai")
    assert _counted(store) == (0, 0, 0)
