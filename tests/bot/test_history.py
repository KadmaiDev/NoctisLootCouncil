"""The loot history: who got what, from what several officers' games say (bot/history.py and the store)."""
from __future__ import annotations

import pytest

from bot import history
from bot.store import Store
from bot.upload import parse_upload

AT = 1793070000  # a raid night in Molten Core
COUNCIL = "council vote, 3 of 4: biggest upgrade; bid: BIS"


def body(drops=(), got=(), awards=(), names=((1, "Sash"), (2, "Helm"))):
    return {"uploader": "Kadmai", "instances": {"409": "Molten Core"}, "encounters": {"663": {"name": "Lucifron", "inst": 409}},
            "items": {str(i): {"name": n, "q": 4, "seen": 1, "first": AT, "last": AT, "inst": 409} for i, n in names},
            "drops": [{"id": i, "at": AT + at, "src": src, "inst": 409, "n": n} for i, at, src, n in drops],
            "got": [{"id": i, "who": who, "at": AT + at, "inst": 409, "class": "MAGE"} for i, who, at in got],
            "awards": [{"id": i, "who": who, "at": AT + at, "how": how, "inst": "Molten Core", "note": note} for i, who, at, how, note in awards]}


@pytest.fixture
def send(store: Store):
    def go(**kw):
        store.apply_upload(parse_upload(body(**kw)), "discord:1", "Kadmai")
        return "\n".join(c.text() for n in store.history_nights() for c in history.cards(n))
    return go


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
    (night,) = store.history_nights()
    sash, helm = night.drops
    assert helm.id < 0
    store.set_drop_winner(sash.id, "Bran Holloway", "Seren")
    store.set_drop_winner(helm.id, history.DISENCHANTED, "Seren")
    text = send()
    assert "Sash → **Bran Holloway**\n" in text and "Helm → *disenchanted*" in text
    store.set_drop_winner(sash.id, None, "Seren")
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
