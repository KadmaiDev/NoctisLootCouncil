"""Discord with the list on the loot page (DISCORD_NOTICES): short lines that link to the page, in
place of a post per item."""
from __future__ import annotations

import dataclasses
import datetime as dt

from bot import notices
from bot.model import ItemState
from bot.revealed import Revealed
from bot.rules import COUNCIL, ROLL
from bot.store import ON_PAGE
from bot.upload import parse_upload

from .conftest import RAID, TZ, Clock, sample_body
from .test_poster import ITEMS, OFFICERS, channels, make_bot  # noqa: F401 - a fixture

URL = "https://loot.test"
GAUNTLETS = Revealed(278496, "Starbreaker Gauntlets", 4, 75, "Hands")
PIERCER = Revealed(278202, "Dreampiercer", 4, 65, "Two-Hand")


def by_key(found: list[notices.Notice]) -> dict[str, notices.Notice]:
    return {n.key: n for n in found}


def test_what_stands_where():
    states = [
        ItemState(id=1, name="Sash of the Unseen", raid="Molten Core", drops=1, first_drop_at=RAID + 600,
                  decision=COUNCIL, decided_at=RAID + 86400, emoji="<:sash:5>"),
        ItemState(id=2, name="Felheart [Gloves]", raid="Molten Core", drops=1, first_drop_at=RAID + 900),
        ItemState(id=3, name="Not Seen Yet", decision=ROLL, decided_at=RAID + 86400 + 60),
        ItemState(id=4, name="From Before", drops=1, first_drop_at=RAID - 86400, decision=ROLL, decided_at=RAID - 50),
        ItemState(id=5, name="Set In Game", game_handling=ROLL),
    ]
    found = by_key(notices.build(states, [278496, 278202], RAID, TZ, URL))
    assert list(found) == ["page", "vote", "seen", "drops|2026-10-26|Molten Core", "decided|2026-10-27"]
    assert found["page"].channel == notices.ITEMS and "<https://loot.test/loot/>" in found["page"].text
    # What waits for the officers, in their channel: the count and a link, nothing more.
    assert found["vote"].channel == notices.OFFICERS and found["vote"].waiting == {2}
    assert found["vote"].text == "**1 item** has no decision yet. Vote on the loot page: <https://loot.test/loot/#vote>"
    assert found["seen"].waiting == {278496, 278202} and found["seen"].text == (
        "**2 epics seen by other players** are waiting to go on the list or be dismissed: "
        "<https://loot.test/loot/#seen>")
    # A night's first drops, for everyone: each links to its row on the page.
    drops = found["drops|2026-10-26|Molten Core"]
    assert drops.channel == notices.ITEMS and drops.waiting is None
    assert drops.text == ("**Dropped for the first time · Molten Core, Mon 26 Oct**\n"
                          "[Felheart \\[Gloves\\]](<https://loot.test/loot/#item=2>)\n"
                          "<:sash:5> [Sash of the Unseen](<https://loot.test/loot/#item=1>)\n"
                          "-# Think one should go to the council? Suggest it on the loot page.")
    # A day's decisions: one that hasn't dropped for us is counted, never named. Those from before
    # notices began, and those set in game, aren't news.
    assert found["decided|2026-10-27"].text == (
        "**Decided by the officers · Tue 27 Oct**\n"
        "<:sash:5> [Sash of the Unseen](<https://loot.test/loot/#item=1>) · council item\n"
        "and 1 item that hasn't dropped for us yet\n"
        "-# The whole list is on the loot page: <https://loot.test/loot/>")
    assert "Not Seen Yet" not in "".join(n.text for n in found.values())


def test_nothing_waiting_is_no_line_and_a_long_night_fits_a_message():
    quiet = by_key(notices.build([ItemState(id=1, name="Decided", decision=ROLL)], [], RAID, TZ, URL))
    assert list(quiet) == ["page"]
    many = [ItemState(id=i, name=f"A Long Name For An Item Number {i}", drops=1, first_drop_at=RAID) for i in range(60)]
    text = notices.first_drops("Molten Core", dt.date(2026, 10, 26), many, URL)
    assert len(text) <= 2000 and "\nand " in text and text.endswith("Suggest it on the loot page.")
    only_hidden = notices.decided(dt.date(2026, 10, 27), [ItemState(id=1, name="X", decision=ROLL),
                                                          ItemState(id=2, name="Y", decision=ROLL)], URL)
    assert only_hidden.splitlines()[1] == "2 items that haven't dropped for us yet"


def with_notices(bot, clock: Clock | None = None):
    bot.config = dataclasses.replace(bot.config, web_url=URL, client_secret="secret", notices=True)
    if clock is not None:
        bot.store._clock = clock
    return bot


def lines(channel) -> list[str]:
    return [m["content"] for m in channel.messages.values()]


async def test_turning_notices_on_clears_the_posts_and_says_where_the_list_is(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    assert not bot.config.notices_on
    bot.store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    bot.store.note_revealed([GAUNTLETS, PIERCER])
    await bot.sync_pending()
    assert len(channels[OFFICERS].messages) == 5 and len(channels[ITEMS].messages) == 3  # a post per item
    log = dict(channels[13].messages)

    bot2 = with_notices(make_bot(tmp_path, channels))
    bot2.store.mark_all_dirty()
    await bot2.sync_pending()
    assert lines(channels[ITEMS]) == [notices.page(URL)]
    # Felheart Gloves and the unseen item have no decision (the sash has the game's); two epics wait.
    assert lines(channels[OFFICERS]) == [
        "**2 items** have no decision yet. Vote on the loot page: <https://loot.test/loot/#vote>",
        "**2 epics seen by other players** are waiting to go on the list or be dismissed: "
        "<https://loot.test/loot/#seen>"]
    assert channels[13].messages == log  # #loot-log is as it was
    store = bot2.store
    assert store.item_posts(18000) == [] and store.revealed_open() == []
    assert [(f.item_id, c, m) for f, c, m in store.revealed_pending()] == [(PIERCER.item_id, None, ON_PAGE),
                                                                         (GAUNTLETS.item_id, None, ON_PAGE)]
    # The drops and the game's decision are from before: not news. Nothing changes on another pass.
    sends = channels[ITEMS].sends + channels[OFFICERS].sends
    store.mark_all_dirty()
    await bot2.sync_pending()
    assert channels[ITEMS].sends + channels[OFFICERS].sends == sends
    assert channels[ITEMS].edits == channels[OFFICERS].edits == 0

    # Turned off again: the notices go and every item has its posts again.
    bot3 = make_bot(tmp_path, channels)
    bot3.store.mark_all_dirty()
    await bot3.sync_pending()
    assert len(channels[OFFICERS].messages) == 5 and len(channels[ITEMS].messages) == 3
    assert all(m["content"] is None for c in (OFFICERS, ITEMS) for m in channels[c].messages.values())
    assert bot3.store.posts_of("notice") == [] and bot3.store.notices_since(start=False) is None
    assert len(bot3.store.revealed_open()) == 2


async def test_a_to_do_line_follows_what_waits_and_is_said_afresh_when_more_arrives(tmp_path, channels):
    clock = Clock(RAID)
    bot = with_notices(make_bot(tmp_path, channels), clock)
    officers = channels[OFFICERS]
    bot.store.note_revealed([GAUNTLETS])
    await bot.sync_pending()
    assert lines(officers) == ["**1 epic seen by other players** is waiting to go on the list or be dismissed: "
                               "<https://loot.test/loot/#seen>"]
    first = next(iter(officers.messages))
    # More within the hour is the same batch: the line is edited where it stands.
    clock.t += 600
    bot.store.note_revealed([PIERCER])
    await bot.sync_pending()
    assert list(officers.messages) == [first] and lines(officers)[0].startswith("**2 epics seen")
    # One answered: edited, however long it has been.
    clock.t += 86400
    assert bot.store.answer_revealed(PIERCER.item_id, "skipped", "Seren")
    assert not bot.store.answer_revealed(PIERCER.item_id, "imported", "Doran")
    await bot.sync_pending()
    assert list(officers.messages) == [first] and lines(officers)[0].startswith("**1 epic seen")
    # More after a quiet while: said afresh at the bottom of the channel, the old line gone.
    bot.store.note_revealed([Revealed(278504, "Gharalis' Nightmare", 4, 75, "Neck")])
    await bot.sync_pending()
    assert first not in officers.messages and len(officers.messages) == 1
    assert lines(officers)[0].startswith("**2 epics seen")
    # A line deleted by hand comes back; one with nothing left to count goes.
    officers.messages.clear()
    bot.store.note_revealed([Revealed(278505, "Another", 4, 75, "Neck")])
    await bot.sync_pending()
    assert lines(officers)[0].startswith("**3 epics seen")
    for found, _, _ in bot.store.revealed_pending():
        bot.store.answer_revealed(found.item_id, "skipped", "Seren")
    await bot.sync_pending()
    assert officers.messages == {} and bot.store.posts_of("notice")[0].key == "page"


async def test_an_epic_that_got_on_the_list_another_way_no_longer_waits(tmp_path, channels):
    bot = with_notices(make_bot(tmp_path, channels))
    bot.store.note_revealed([GAUNTLETS, PIERCER])
    await bot.sync_pending()
    bot.store.add_item(GAUNTLETS.item_id, GAUNTLETS.name)
    assert [f.item_id for f, _, _ in bot.store.revealed_pending()] == [PIERCER.item_id]
    await bot.sync_pending()
    assert sorted(lines(channels[OFFICERS])) == [
        "**1 epic seen by other players** is waiting to go on the list or be dismissed: <https://loot.test/loot/#seen>",
        "**1 item** has no decision yet. Vote on the loot page: <https://loot.test/loot/#vote>"]
    assert not bot.store.answer_revealed(GAUNTLETS.item_id, "skipped", "Seren")


async def test_a_nights_first_drops_and_a_days_decisions_are_news(tmp_path, channels):
    clock = Clock(RAID - 3600)  # notices are on before the raid
    bot = with_notices(make_bot(tmp_path, channels), clock)
    await bot.sync_pending()
    items = channels[ITEMS]
    assert lines(items) == [notices.page(URL)]
    clock.t = RAID + 4 * 3600
    bot.store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert lines(items)[1] == ("**Dropped for the first time · Molten Core, Mon 26 Oct**\n"
                               "[Felheart Gloves](<https://loot.test/loot/#item=16805>)\n"
                               "[Sash of the Unseen](<https://loot.test/loot/#item=18000>)\n"
                               "-# Think one should go to the council? Suggest it on the loot page.")
    assert len(items.messages) == 2 and channels[OFFICERS].sends == 1  # no post per item; one line for the vote
    # The officers decide the gloves, and the item nobody has seen drop.
    for item_id in (16805, 17069):
        for user in (1, 2, 3):
            bot.store.cast_vote(item_id, user, f"Officer {user}", ROLL)
    await bot.sync_pending()
    assert lines(items)[2] == ("**Decided by the officers · Tue 27 Oct**\n"
                               "[Felheart Gloves](<https://loot.test/loot/#item=16805>) · roll item\n"
                               "and 1 item that hasn't dropped for us yet\n"
                               "-# The whole list is on the loot page: <https://loot.test/loot/>")
    assert channels[OFFICERS].messages == {}  # nothing waits for a vote
    # Votes taken back: the day has no decisions left and its line goes; the vote line is back.
    for item_id in (16805, 17069):
        bot.store.cast_vote(item_id, 1, "Officer 1", COUNCIL)
    await bot.sync_pending()
    assert len(items.messages) == 2 and lines(channels[OFFICERS])[0].startswith("**2 items** have no decision yet")
