"""Epics other players' games have seen: reading the fan site's list, and the officers' post."""
from __future__ import annotations

import asyncio
from types import SimpleNamespace

from bot import importer, render, revealed
from bot.revealed import Revealed
from bot.views import RevealedButton

from .test_poster import ITEMS, OFFICERS, buttons, channels, make_bot, text  # noqa: F401 - channels is a fixture

# The part of foreverchanges.pro/hidden-items the bot reads (shortened), as it was on 10 Dec 2026.
PAGE = """<html><body><h3>Latest items revealed</h3><p class="hid-window">December 8 to 10</p>
<ul class="hid-recent"><li><img src="/icon/inv_gauntlets_30.jpg" alt="" width="32" height="32"/><span>
<a class="hid-item wq4" href="/item/278496/starbreaker-gauntlets" data-tip="i:278496">Starbreaker Gauntlets</a>
<small>Item level 75, Hands</small></span></li><li><img src="/icon/spell_shadow_evileye.jpg" alt=""/><span>
<a class="hid-item wq4" href="/item/278504/gharalis-nightmare" data-tip="i:278504">Gharalis&#x27; Nightmare</a>
<small>Item level 75, Neck</small></span></li><li><span>
<a class="hid-item wq3" href="/item/277172/corrupted-chillhowl-shard" data-tip="i:277172">Corrupted Chillhowl Shard</a>
<small>Item level 1</small></span></li><li><span>
<a class="hid-item wq4" href="/item/278202/dreampiercer" data-tip="i:278202">Dreampiercer</a>
<small>Item level 65, Two-Hand</small></span></li><li><span>
<a class="hid-item wq4" href="/item/278496/starbreaker-gauntlets">Starbreaker Gauntlets again</a></span></li>
<li><span><a class="hid-item wq5" href="/item/251769">Thunderfury <b>Reborn</b></a><small>soon</small></span></li>
<li><span><a class="hid-item wq4" href="/item/0/nothing">Nothing</a></span></li>
<li><span><a class="hid-item wq4" href="/item/999999999/too-long">Too long an ID</a></span></li>
<li><span><a class="hid-item wq4" href="/item/5/empty"> <i></i> </a></span></li></ul>
<a class="hid-item wq4" href="/item/12345/elsewhere">Outside the list</a></body></html>"""

GAUNTLETS = Revealed(278496, "Starbreaker Gauntlets", 4, 75, "Hands")
NIGHTMARE = Revealed(278504, "Gharalis' Nightmare", 4, 75, "Neck")
SHARD = Revealed(277172, "Corrupted Chillhowl Shard", 3, 1, None)
PIERCER = Revealed(278202, "Dreampiercer", 4, 65, "Two-Hand")


def test_the_list_is_read_each_item_once():
    assert revealed.parse(PAGE) == [GAUNTLETS, NIGHTMARE, SHARD, PIERCER,
                                    Revealed(251769, "Thunderfury Reborn", 5, None, None)]


def test_a_page_without_the_list_is_not_an_empty_list():
    assert revealed.parse("<html><body>Just a moment...</body></html>") is None
    assert revealed.parse('<ul class="hid-recent"></ul>') == []


def test_names_are_cut_and_the_list_is_capped():
    rows = "".join(f'<li><a class="hid-item wq4" href="/item/{i}/x">{"N" * 500}</a><small>Item level 65, '
                   f'{"S" * 500}</small></li>' for i in range(1, 400))
    items = revealed.parse(f'<ul class="hid-recent">{rows}</ul>')
    assert len(items) == revealed.MAX_ITEMS
    assert len(items[0].name) == revealed.NAME_MAX and len(items[0].slot) == 40


def test_batches_fit_a_message_highest_level_first():
    items = [Revealed(i, f"Item number {i}", 4, 65 if i % 2 else 75, "Hands") for i in range(1, 201)]
    parts = revealed.batches(items)
    assert len(parts) > 1 and sum(len(p) for p in parts) == 200
    assert parts[0][0].item_level == 75 and parts[-1][-1].item_level == 65
    assert all(len(render.revealed_card(p).body) < render.MESSAGE_LIMIT for p in parts)
    assert revealed.batches([]) == []


def test_the_card_lists_names_by_item_level():
    card = render.revealed_card([PIERCER, NIGHTMARE, GAUNTLETS, Revealed(9, "Odd*Name", 5)], "<#11>")
    assert card.title == "4 new epics seen in game" and card.colour == render.QUALITY_COLOURS[4]
    assert "where they drop isn't known" in card.subtitle and revealed.URL in card.subtitle
    assert card.body == ("**Item level 75** · 2\nStarbreaker Gauntlets (Hands), Gharalis' Nightmare (Neck)\n"
                         "**Item level 65** · 1\nDreampiercer (Two-Hand)\n"
                         "**Item level unknown** · 1\nOdd\\*Name (Legendary)")
    assert [b.label for b in card.buttons] == ["Import", "Not these"] and "<#11>" in card.footer
    done = render.revealed_card([PIERCER, GAUNTLETS], outcome="imported", by="Seren", added=1)
    assert done.buttons == [] and done.footer == "Imported by Seren: 1 new item, 1 already on the list."
    left = render.revealed_card([PIERCER], outcome="skipped", by="Doran")
    assert left.title == "1 new epic seen in game" and left.buttons == []
    assert left.footer.startswith("Left off the list by Doran.")


def test_each_item_is_kept_once(store):
    assert store.note_revealed([GAUNTLETS, PIERCER]) == 2
    assert store.note_revealed([GAUNTLETS, NIGHTMARE]) == 1
    assert store.revealed_waiting() == [PIERCER, GAUNTLETS, NIGHTMARE]
    store.revealed_shown([PIERCER.item_id, GAUNTLETS.item_id], 10, 500)
    assert store.revealed_waiting() == [NIGHTMARE] and store.revealed_on(500) == [PIERCER, GAUNTLETS]
    assert store.close_revealed(500, "skipped", "Seren") and not store.close_revealed(500, "imported", "Doran")
    assert store.note_revealed([GAUNTLETS, PIERCER]) == 0  # never shown twice
    # One that is on the list by the time it would be shown isn't shown.
    store.add_item(NIGHTMARE.item_id, NIGHTMARE.name)
    assert store.revealed_waiting() == [] and store.revealed_on(0) == [NIGHTMARE]


async def test_new_epics_are_shown_to_the_officers_once(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    pages = [[GAUNTLETS, SHARD, PIERCER], None, [GAUNTLETS, SHARD, PIERCER, NIGHTMARE], []]

    async def fetch(session):
        return pages.pop(0)

    bot.fetch_revealed = fetch
    assert await bot.check_revealed() == 2  # the rare shard isn't an epic
    await bot.sync_pending()
    officers = channels[OFFICERS]
    assert officers.sends == 1 and channels[ITEMS].sends == 0
    post = next(iter(officers.messages.values()))
    assert text(post).startswith("### 2 new epics seen in game\n-# Not dropped for us yet")
    assert "Starbreaker Gauntlets (Hands)" in text(post) and "Chillhowl" not in text(post)
    assert buttons(post) == ["Import", "Not these"]
    assert bot.store.item_state(GAUNTLETS.item_id) is None  # nothing is on the list until an officer says so
    # The site not answering, then one more epic: only that one is shown.
    assert await bot.check_revealed() == 0
    await bot.sync_pending()
    assert officers.sends == 1
    assert await bot.check_revealed() == 1
    await bot.sync_pending()
    assert officers.sends == 2 and "### 1 new epic seen in game" in text(list(officers.messages.values())[-1])
    assert await bot.check_revealed() == 0
    # A restart shows nothing again.
    again = make_bot(tmp_path, channels)
    again.store.mark_all_dirty()
    await again.sync_pending()
    assert officers.sends == 2
    for b in (bot, again):
        if b._http:
            await b._http.close()


async def test_the_watcher_reads_the_page_when_it_starts(tmp_path, channels):
    bot = make_bot(tmp_path, channels)

    async def fetch(session):
        return [PIERCER]

    bot.fetch_revealed = fetch
    task = asyncio.create_task(bot._watch_revealed())
    for _ in range(50):
        if bot.store.revealed_waiting():
            break
        await asyncio.sleep(0.01)
    task.cancel()
    assert bot.store.revealed_waiting() == [PIERCER]
    if bot._http:
        await bot._http.close()


async def test_a_post_is_answered_once(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.note_revealed([PIERCER, GAUNTLETS])
    bot.store.revealed_shown([PIERCER.item_id, GAUNTLETS.item_id], OFFICERS, 500)
    said = []

    class Response:
        async def send_message(self, content, ephemeral=False):
            said.append(content)

        async def edit_message(self, view=None):
            said.append(text({"view": view}))

    def press(action, officer, message_id=500):
        return RevealedButton(action).callback(SimpleNamespace(
            client=bot, message=SimpleNamespace(id=message_id), user=SimpleNamespace(display_name=officer),
            response=Response()))

    await press("skip", "Doran")
    assert "-# Left off the list by Doran." in said[-1] and bot.store.item_state(PIERCER.item_id) is None
    await press("import", "Seren")
    assert said[-1] == "Another officer has answered that one already."
    assert bot.store.item_state(PIERCER.item_id) is None
    await press("import", "Seren", message_id=501)
    assert said[-1] == "I no longer know what that post listed."


def test_imported_items_say_where_they_were_seen(store):
    store.import_items([(PIERCER.item_id, PIERCER.name, None, PIERCER.quality)], importer.REVEALED, by="Seren")
    state = store.item_state(PIERCER.item_id)
    assert state.origin == "revealed" and state.quality == 4
    assert render.not_dropped_kicker(state) == "NOT DROPPED FOR US YET · SEEN IN GAME BY OTHER PLAYERS"
