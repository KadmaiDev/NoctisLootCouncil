"""Epics other players' games have seen: reading the fan site's list, and the officers' post."""
from __future__ import annotations

import asyncio
import dataclasses
from types import SimpleNamespace

from bot import importer, render, revealed
from bot.iteminfo import ItemInfo
from bot.model import ItemState
from bot.revealed import Revealed
from bot.views import RevealedButton, RevealedRaid

from .test_poster import (ITEMS, OFFICERS, FakeWowhead, buttons, channels, make_bot, text,  # noqa: F401 - a fixture
                          uploads)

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


RAIDS = ["Barrow Deeps", "Hyjal Summit"]


def test_the_card_is_the_items_own_with_a_raid_menu():
    state = ItemState(id=278496, name="Starbreaker Gauntlets", quality=4, slot="Hands · Mail",
                      wowhead=("forever", "Starbreaker Gauntlets"))
    card = render.revealed_card(GAUNTLETS, state, RAIDS, "<#11>")
    assert card.title == "Starbreaker Gauntlets" and card.colour == card.title_colour == render.QUALITY_COLOURS[4]
    assert card.kicker == "SEEN IN GAME BY OTHER PLAYERS · NOT ON THE LIST"
    assert card.subtitle == "Epic · Item level 75 · Hands · Mail"
    assert card.url == "https://www.wowhead.com/forever/item=278496/starbreaker-gauntlets"
    assert card.menu.options == (("Barrow Deeps", "Barrow Deeps"), ("Hyjal Summit", "Hyjal Summit"),
                                 ("Raid not known", render.RAID_UNKNOWN))
    assert [b.label for b in card.buttons] == ["Not this one"]
    assert "<#11>" in card.footer and revealed.URL in card.footer
    # Wowhead says where it drops: Import instead of the menu.
    known = render.revealed_card(GAUNTLETS, dataclasses.replace(state, source_text="Hyjal Summit, Kathris the Haunted"),
                                 RAIDS, "<#11>")
    assert known.subtitle == "Epic · Item level 75 · Hands · Mail · Hyjal Summit, Kathris the Haunted"
    assert known.menu is None and [b.label for b in known.buttons] == ["Import", "Not this one"]
    assert known.footer.startswith("Import puts it up for the vote here and in <#11>")
    assert known.footer.endswith("where it drops is Wowhead's.")
    # With Wowhead's stats the item level is theirs.
    stats = render.revealed_card(GAUNTLETS, dataclasses.replace(state, stats="Item Level 75\n298 Armor"), RAIDS)
    assert stats.subtitle == "Epic · Hands · Mail" and stats.stats_text() == "> Item Level 75\n> 298 Armor"
    # Without Wowhead and an item level: the page's own slot, a plain heading.
    plain = render.revealed_card(Revealed(9, "Odd*Name", 5), ItemState(id=9, name="Odd*Name"), [])
    assert plain.subtitle == "" and plain.title_colour is None and plain.menu.options == (("Raid not known", "?"),)


def test_each_item_is_kept_once(store):
    assert store.note_revealed([GAUNTLETS, PIERCER]) == 2
    assert store.note_revealed([GAUNTLETS, NIGHTMARE]) == 1
    assert store.revealed_waiting() == [PIERCER, GAUNTLETS, NIGHTMARE]
    assert store.items_to_look_up() == [PIERCER.item_id, GAUNTLETS.item_id, NIGHTMARE.item_id]
    store.revealed_shown([PIERCER.item_id], 10, 500)
    store.revealed_shown([GAUNTLETS.item_id], 10, 501)
    assert store.revealed_waiting() == [NIGHTMARE] and store.revealed_on(500) == [PIERCER]
    assert store.close_revealed(500, "skipped", "Seren") and not store.close_revealed(500, "imported", "Doran")
    assert store.note_revealed([GAUNTLETS, PIERCER]) == 0  # never shown twice
    # One that is on the list by the time it would be shown isn't shown.
    store.add_item(NIGHTMARE.item_id, NIGHTMARE.name)
    assert store.revealed_waiting() == [] and store.revealed_on(0) == [NIGHTMARE]


def test_what_wowhead_says_is_on_the_post(store):
    assert store.revealed_state(PIERCER) == ItemState(id=278202, name="Dreampiercer", quality=4, slot="Two-Hand",
                                                      origin="revealed")
    store.save_item_info(PIERCER.item_id, ItemInfo(found=True, env="forever", name="Dreampiercer", quality=4,
                                                   icon="inv_polearm", slot="Two-Hand · Polearm"))
    state = store.revealed_state(PIERCER)
    assert state.slot == "Two-Hand · Polearm" and state.wowhead == ("forever", "Dreampiercer")
    assert state.icon == "inv_polearm" and not state.icon_image


async def test_each_new_epic_gets_a_post_of_its_own_once(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    pages = [[GAUNTLETS, SHARD, PIERCER], None, [GAUNTLETS, SHARD, PIERCER, NIGHTMARE], []]

    async def fetch(session):
        return pages.pop(0)

    bot.fetch_revealed = fetch
    assert await bot.check_revealed() == 2  # the rare shard isn't an epic
    await bot.sync_pending()
    officers = channels[OFFICERS]
    assert officers.sends == 2 and channels[ITEMS].sends == 0
    first, second = officers.messages.values()
    assert text(first) == ("-# SEEN IN GAME BY OTHER PLAYERS · NOT ON THE LIST\n[image: Dreampiercer]\n"
                           "-# Epic · Item level 65 · Two-Hand\n"
                           "-# Picking its raid puts it up for the vote here and in <#11>, behind a spoiler until it "
                           "drops for us. `/loot remove` takes it off again.\n"
                           f"-# Seen by other players' games, from [ForeverChanges]({revealed.URL}); "
                           "Wowhead doesn't say where it drops yet.")
    assert "[image: Starbreaker Gauntlets]" in text(second) and uploads(first) == ["title.png"]
    assert buttons(first) == ["Not this one"]
    menu = next(c.item for c in first["view"].walk_children() if isinstance(c, RevealedRaid))
    assert [o.label for o in menu.options] == ["Barrow Deeps", "Hyjal Summit", "Onyxia's Lair", "Raid not known"]
    assert bot.store.item_state(GAUNTLETS.item_id) is None  # nothing is on the list until an officer says so
    # The site not answering, then one more epic: only that one is shown.
    assert await bot.check_revealed() == 0
    await bot.sync_pending()
    assert officers.sends == 2
    assert await bot.check_revealed() == 1
    await bot.sync_pending()
    assert officers.sends == 3 and "[image: Gharalis' Nightmare]" in text(list(officers.messages.values())[-1])
    assert await bot.check_revealed() == 0
    # A restart shows nothing again.
    again = make_bot(tmp_path, channels)
    again.store.mark_all_dirty()
    await again.sync_pending()
    assert officers.sends == 3
    for b in (bot, again):
        if b._http:
            await b._http.close()


async def test_posts_wait_for_wowhead_and_go_out_a_few_a_pass(tmp_path, channels, monkeypatch):
    import bot.client as client
    monkeypatch.setattr(client, "REVEALED_PER_PASS", 2)
    bot = make_bot(tmp_path, channels)
    wowhead = FakeWowhead({PIERCER.item_id: ItemInfo(found=True, env="forever", name="Dreampiercer", quality=4,
                                                     icon="inv_polearm", slot="Two-Hand · Polearm")})
    wowhead.install(bot)
    bot.store.note_revealed([PIERCER, GAUNTLETS, NIGHTMARE])
    await bot.sync_pending()
    officers = channels[OFFICERS]
    assert sorted(wowhead.asked) == [278202, 278496, 278504] and officers.sends == 2 and bot._wake.is_set()
    first = next(iter(officers.messages.values()))
    assert "-# Epic · Item level 65 · Two-Hand · Polearm · [Wowhead](https://www.wowhead.com/forever/item=278202/" in text(first)
    await bot.sync_pending()
    assert officers.sends == 3 and len(wowhead.asked) == 3
    # Wowhead down: the post goes out without its icon and link rather than wait.
    wowhead.up = False
    bot.store.note_revealed([Revealed(279493, "Chillhowl's Dominion", 4, 75, "Hands")])
    await bot.sync_pending()
    assert officers.sends == 4 and "Wowhead" not in text(list(officers.messages.values())[-1]).split("\n")[2]
    await bot._http.close()


GRASP = Revealed(278209, "Bandalar's Grasp", 4, 65, "One-Hand")
GRASP_INFO = ItemInfo(found=True, env="forever", name="Bandalar's Grasp", quality=4, slot="One-Hand · Fist Weapon",
                      boss="Bandalar, Summit Guardian", zone="Hyjal Summit")


async def test_where_wowhead_says_it_drops_is_on_the_post_and_import_uses_it(tmp_path, channels, clock):
    bot = make_bot(tmp_path, channels)
    bot.store._clock = clock
    wowhead = FakeWowhead({GRASP.item_id: GRASP_INFO})
    wowhead.install(bot)
    bot.store.note_revealed([GRASP, PIERCER])
    await bot.sync_pending()
    officers = channels[OFFICERS]
    piercer, grasp = officers.messages
    assert "-# Epic · Item level 65 · One-Hand · Fist Weapon · Hyjal Summit, Bandalar, Summit Guardian · [Wowhead](" in text(
        officers.messages[grasp])
    assert buttons(officers.messages[grasp]) == ["Import", "Not this one"]
    assert not any(isinstance(c, RevealedRaid) for c in officers.messages[grasp]["view"].walk_children())
    assert buttons(officers.messages[piercer]) == ["Not this one"]
    # A day later Wowhead knows the other one too: its post changes to match, once.
    wowhead.known[PIERCER.item_id] = ItemInfo(found=True, env="forever", name="Dreampiercer", quality=4,
                                              boss="Bandalar, Summit Guardian", zone="Hyjal Summit")
    await bot.sync_pending()
    assert officers.edits == 0 and wowhead.asked.count(PIERCER.item_id) == 1
    clock.t += 86400
    await bot.sync_pending()
    assert officers.edits == 1 and buttons(officers.messages[piercer]) == ["Import", "Not this one"]
    await bot.sync_pending()
    assert officers.edits == 1 and officers.sends == 2

    it = Pressed(bot, officers, grasp, "Seren")
    await RevealedButton("import").callback(it)
    assert it.said == ["**Bandalar's Grasp** is on the list under Hyjal Summit, Bandalar, Summit Guardian: "
                       "this post is now its vote, and it's in <#11>."]
    state = bot.store.item_state(GRASP.item_id)
    assert state.raid == "Hyjal Summit" and buttons(officers.messages[grasp]) == ["Council", "Roll", "Set priority"]
    assert "Hyjal Summit, Bandalar, Summit Guardian" in text(officers.messages[grasp])
    # A post an officer deleted by hand is an answer too: it isn't sent again.
    del officers.messages[piercer]
    wowhead.known[PIERCER.item_id] = dataclasses.replace(wowhead.known[PIERCER.item_id], boss="Old Gloomlurker")
    bot.store.save_item_info(PIERCER.item_id, wowhead.known[PIERCER.item_id])
    await bot.sync_pending()
    await bot.sync_pending()
    assert officers.sends == 2 and bot.store.revealed_open() == [] and bot.store.item_state(PIERCER.item_id) is None
    await bot._http.close()


def test_only_our_raids_loot_is_wanted():
    ours = ("Hyjal Summit", "Onyxia's Lair")
    assert revealed.wanted("Hyjal Summit", ours) and revealed.wanted("  onyxia\u2019s  lair", ours)
    assert revealed.wanted(None, ours) and revealed.wanted("", ours)  # nobody can place it yet: the officers say
    assert not revealed.wanted("Barrow Deeps", ours) and not revealed.wanted("Stratholme", ours)
    assert not revealed.wanted("Hyjal Summit", ())


async def test_items_wowhead_places_outside_our_raids_are_not_shown(tmp_path, channels, clock):
    bot = make_bot(tmp_path, channels)
    bot.store._clock = clock
    bot.config = dataclasses.replace(bot.config, raids=("Hyjal Summit", "Onyxia's Lair"))
    deeps = ItemInfo(found=True, env="forever", name="Starbreaker Gauntlets", quality=4, stats="Item Level 75",
                     boss="The Barrow King", zone="Barrow Deeps", material=False)
    wowhead = FakeWowhead({GRASP.item_id: dataclasses.replace(GRASP_INFO, material=False), GAUNTLETS.item_id: deeps,
                           PIERCER.item_id: ItemInfo(found=True, env="forever", name="Dreampiercer", quality=4,
                                                     material=False)})
    wowhead.install(bot)
    bot.store.note_revealed([GRASP, GAUNTLETS, PIERCER])
    await bot.sync_pending()
    officers = channels[OFFICERS]
    piercer, grasp = officers.messages  # the gauntlets, from a raid that isn't ours, got no post
    assert officers.sends == 2 and [i.item_id for i in bot.store.revealed_set_aside()] == [GAUNTLETS.item_id]
    assert bot.store.revealed_waiting() == []
    # The menu offers our raids only.
    menu = next(c for c in officers.messages[piercer]["view"].walk_children() if isinstance(c, RevealedRaid))
    assert [o.label for o in menu.item.options] == ["Hyjal Summit", "Onyxia's Lair", "Raid not known"]
    # A day later Wowhead places the unknown one there too: its post goes.
    wowhead.known[PIERCER.item_id] = dataclasses.replace(wowhead.known[PIERCER.item_id], zone="Barrow Deeps")
    clock.t += 86400
    await bot.sync_pending()
    await bot.sync_pending()
    assert list(officers.messages) == [grasp] and officers.sends == 2 and officers.edits == 0
    assert [o[0].item_id for o in bot.store.revealed_open()] == [GRASP.item_id]
    assert wowhead.asked.count(GAUNTLETS.item_id) == 1  # one left out isn't asked about again
    # The guild starts on that raid: both come back, with Import. The one last looked up a day ago is
    # looked up again first, as its stats may have changed, and shown on the pass after.
    bot.config = dataclasses.replace(bot.config, raids=("Hyjal Summit", "Onyxia's Lair", "Barrow Deeps"))
    await bot.sync_pending()
    await bot.sync_pending()
    assert officers.sends == 4 and len(bot.store.revealed_open()) == 3 and bot.store.revealed_set_aside() == []
    assert all(buttons(m) == ["Import", "Not this one"] for m in officers.messages.values())
    await bot._http.close()


async def test_enchanting_materials_other_players_saw_are_not_shown(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    essence = revealed.Revealed(274030, "Malleable Essence of Nature", 4, 60, None)
    wowhead = FakeWowhead({GRASP.item_id: dataclasses.replace(GRASP_INFO, material=False),
                           essence.item_id: ItemInfo(found=True, env="forever", name=essence.name, quality=4,
                                                     material=True)})
    wowhead.install(bot)
    bot.store.note_revealed([GRASP, essence])
    await bot.sync_pending()
    await bot.sync_pending()
    officers = channels[OFFICERS]
    assert officers.sends == 1 and [o[0].item_id for o in bot.store.revealed_open()] == [GRASP.item_id]
    assert [i.item_id for i in bot.store.revealed_set_aside()] == [essence.item_id]
    assert "Malleable Essence" not in " ".join(text(m) for m in officers.messages.values())
    await bot._http.close()



async def test_a_post_of_several_items_is_replaced_by_one_each(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    officers = channels[OFFICERS]
    old = await officers.send(content="60 new epics seen in game")
    bot.store.note_revealed([PIERCER, GAUNTLETS])
    bot.store.revealed_shown([PIERCER.item_id, GAUNTLETS.item_id], OFFICERS, old.id)
    assert bot.store.revealed_grouped() == [(OFFICERS, old.id)]
    await bot.sync_pending()
    assert old.id not in officers.messages and len(officers.messages) == 2
    assert bot.store.revealed_grouped() == [] and bot.store.revealed_waiting() == []
    await bot.sync_pending()
    assert officers.sends == 3  # the old one and the two new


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


class Pressed:
    """An officer's press on the post with this message ID, as the buttons see it."""

    def __init__(self, bot, channel, message_id, officer, values=()):
        self.client, self.data, self.said, self.deleted = bot, {"values": list(values)}, [], False
        self.user = SimpleNamespace(display_name=officer)
        self.message = SimpleNamespace(id=message_id, channel=channel, delete=self._delete)
        self.response = SimpleNamespace(send_message=self._say, defer=self._defer)
        self.followup = SimpleNamespace(send=self._say)

    async def _delete(self):
        self.deleted = True

    async def _say(self, content, ephemeral=False):
        self.said.append(content)

    async def _defer(self, ephemeral=False, thinking=False):
        pass


async def test_picking_the_raid_turns_the_post_into_the_items_vote(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.note_revealed([PIERCER, GAUNTLETS, NIGHTMARE])
    await bot.sync_pending()
    officers = channels[OFFICERS]
    piercer, gauntlets, nightmare = officers.messages

    it = Pressed(bot, officers, piercer, "Seren", ["Hyjal Summit"])
    await RevealedRaid().callback(it)
    assert it.said == ["**Dreampiercer** is on the list under Hyjal Summit: this post is now its vote, and it's in <#11>."]
    state = bot.store.item_state(PIERCER.item_id)
    assert state.source_text == "Hyjal Summit" and state.raid == "Hyjal Summit" and state.origin == "revealed"
    # The same message, edited: no new post in the officers' channel, one in #loot-items.
    assert officers.sends == 3 and officers.edits == 1 and channels[ITEMS].sends == 1
    assert buttons(officers.messages[piercer]) == ["Council", "Roll", "Set priority"]
    assert "-# Epic · Hyjal Summit" in text(officers.messages[piercer])
    assert "-# Not dropped for us yet · seen in game by other players" in text(officers.messages[piercer])
    await bot.sync_pending()
    assert officers.sends == 3 and officers.edits == 1  # and it stays that one post

    it = Pressed(bot, officers, gauntlets, "Doran", [render.RAID_UNKNOWN])
    await RevealedRaid().callback(it)
    assert it.said == ["**Starbreaker Gauntlets** is on the list: this post is now its vote, and it's in <#11>."]
    assert bot.store.item_state(GAUNTLETS.item_id).source_text is None

    # A raid that isn't offered, a second answer, an item put on the list another way meanwhile.
    it = Pressed(bot, officers, nightmare, "Doran", ["Molten Bore"])
    await RevealedRaid().callback(it)
    assert it.said == ["I don't know that raid any more. Pick again."] and bot.store.item_state(NIGHTMARE.item_id) is None
    it = Pressed(bot, officers, gauntlets, "Seren", ["Hyjal Summit"])
    await RevealedRaid().callback(it)
    assert it.said == ["Another officer has answered that one already."]
    bot.store.add_item(NIGHTMARE.item_id, NIGHTMARE.name)
    it = Pressed(bot, officers, nightmare, "Seren", ["Barrow Deeps"])
    await RevealedRaid().callback(it)
    assert it.said == ["**Gharalis' Nightmare** is on the list already."] and it.deleted


async def test_not_this_one_removes_the_post_and_the_item_stays_off(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.note_revealed([PIERCER])
    await bot.sync_pending()
    officers = channels[OFFICERS]
    (piercer,) = officers.messages
    it = Pressed(bot, officers, piercer, "Doran")
    await RevealedButton().callback(it)
    assert it.deleted and it.said == ["**Dreampiercer** stays off the list. `/loot import text:278202` adds it after all."]
    assert bot.store.item_state(PIERCER.item_id) is None
    again = Pressed(bot, officers, piercer, "Seren")
    await RevealedButton().callback(again)
    assert again.said == ["Another officer has answered that one already."] and not again.deleted
    gone = Pressed(bot, officers, 999, "Seren")
    await RevealedButton().callback(gone)
    assert gone.said == ["I no longer know what that post offered."]
    await bot.sync_pending()
    assert officers.sends == 1  # not offered again


def test_imported_items_say_where_they_were_seen(store):
    store.import_items([(PIERCER.item_id, PIERCER.name, None, PIERCER.quality)], importer.REVEALED, by="Seren")
    state = store.item_state(PIERCER.item_id)
    assert state.origin == "revealed" and state.quality == 4
    assert render.not_dropped_kicker(state) == "NOT DROPPED FOR US YET · SEEN IN GAME BY OTHER PLAYERS"
