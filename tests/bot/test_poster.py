"""The Discord-facing poster, against fake channels: no network, no token."""
from __future__ import annotations

import dataclasses
import itertools
import re
from types import SimpleNamespace

import discord
import pytest

from bot import render
from bot.client import LootBot
from bot.config import Config
from bot.iteminfo import ItemInfo
from bot.rules import COUNCIL
from bot.upload import parse_upload
from bot.views import DYNAMIC_ITEMS, PriorityButton, RevealedButton, SuggestButton, VoteButton

from .conftest import RAID, sample_body

OFFICERS, ITEMS, PRIORITIES, LOG = 10, 11, 12, 13
_ids = itertools.count(1000)


class FakeChannel:
    def __init__(self, cid: int):
        self.id = cid
        self.messages: dict[int, dict] = {}
        self.sends = 0
        self.edits = 0
        self.threads: list[str] = []
        self.fail_deletes: set[int] = set()  # these messages' next delete fails, as Discord sometimes does

    async def send(self, content=None, **kwargs):
        self.sends += 1
        mid = next(_ids)
        self.messages[mid] = {"content": content, **kwargs}
        channel = self

        class Msg:
            id = mid

            async def create_thread(self, name, auto_archive_duration):
                channel.threads.append(name)
                return SimpleNamespace(id=next(_ids))
        return Msg()

    def get_partial_message(self, mid: int):
        channel = self

        class Partial:
            async def edit(self, **kwargs):
                if mid not in channel.messages:
                    raise discord.NotFound(SimpleNamespace(status=404, reason="Not Found"), "Unknown Message")
                old = channel.messages[mid]
                # Discord won't turn an old-style (embed) post into a layout, or a layout back into one.
                if ((old.get("embed") is not None and kwargs.get("view") is not None)
                        or (old.get("view") is not None and kwargs.get("embed") is not None)):
                    raise discord.HTTPException(SimpleNamespace(status=400, reason="Bad Request"), "Invalid Form Body")
                channel.edits += 1
                channel.messages[mid].update(kwargs)

            async def delete(self):
                if mid in channel.fail_deletes:
                    channel.fail_deletes.discard(mid)
                    raise discord.HTTPException(SimpleNamespace(status=500, reason="Server Error"), "try again")
                channel.messages.pop(mid, None)
        return Partial()


def text(msg: dict) -> str:
    """What a sent layout message says (a picture by its alt text), or an embed: its title,
    description, then each field's name and value."""
    embed = msg.get("embed")
    if isinstance(embed, discord.Embed):
        parts = [embed.title or "", embed.description or ""] + [f"{f.name}\n{f.value}" for f in embed.fields]
        return "\n".join(p for p in parts if p)
    parts = []
    for c in msg["view"].walk_children():
        if isinstance(c, discord.ui.TextDisplay):
            parts.append(c.content)
        elif isinstance(c, discord.ui.MediaGallery):
            parts += [f"[{'spoiler ' if i.spoiler else ''}image: {i.description}]" for i in c.items]
    return "\n".join(parts)


def uploads(msg: dict) -> list[str]:
    """The files sent with the message (or with its last edit)."""
    return [f.filename for f in msg.get("attachments", msg.get("files")) or []]


def buttons(msg: dict) -> list[str]:
    items = (getattr(c, "item", c) for c in msg["view"].walk_children())  # the buttons are DynamicItems
    return [b.label for b in items if isinstance(b, discord.ui.Button)]


def make_bot(tmp_path, channels) -> LootBot:
    cfg = Config(token="x", guild_id=1, officer_role_id=2, ch_officers=OFFICERS, ch_items=ITEMS,
                 ch_priorities=PRIORITIES, ch_log=LOG, api_host="127.0.0.1", api_port=0, votes_to_decide=3,
                 db_path=tmp_path / "loot.db", timezone="Europe/London", wowhead=False,
                 release_check=False)
    bot = LootBot(cfg)
    bot._text_channel = lambda cid: channels.get(cid)  # type: ignore[method-assign]
    return bot


@pytest.fixture
def channels():
    return {cid: FakeChannel(cid) for cid in (OFFICERS, ITEMS, PRIORITIES, LOG)}


async def test_upload_posts_once_and_survives_restart(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert channels[OFFICERS].sends == 3 and channels[ITEMS].sends == 3
    assert channels[LOG].sends == 1
    assert channels[OFFICERS].threads == []
    log_text = text(next(iter(channels[LOG].messages.values())))
    assert log_text.startswith("### Molten Core · Monday 26 Oct\n-# 2 items")

    # Restart: a new client on the same database posts nothing new.
    bot2 = make_bot(tmp_path, channels)
    bot2.store.mark_all_dirty()
    await bot2.sync_pending()
    assert channels[OFFICERS].sends == 3 and channels[ITEMS].sends == 3 and channels[LOG].sends == 1
    assert channels[OFFICERS].edits == 0 and channels[LOG].edits == 0

    # The same upload again from another officer: nothing new either.
    bot2.store.apply_upload(parse_upload(sample_body("Seren Ashvale")), "discord:2", "Seren")
    await bot2.sync_pending()
    assert channels[LOG].sends == 1 and channels[OFFICERS].sends == 3


async def test_votes_edit_posts_and_remove_suggest_button(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.add_item(16805, "Felheart Gloves")
    await bot.sync_pending()
    items_msg = next(iter(channels[ITEMS].messages.values()))
    assert buttons(items_msg) == ["Suggest for council · 0"]
    for uid in (1, 2, 3):
        bot.store.cast_vote(16805, uid, f"O{uid}", COUNCIL)
    await bot.sync_item(16805)
    assert channels[OFFICERS].sends == 1 and channels[OFFICERS].edits == 1
    assert buttons(items_msg) == []  # council items have no Suggest button
    assert "**Council item**" in text(items_msg)


async def test_old_style_posts_are_replaced_by_layout_posts(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.add_item(16805, "Felheart Gloves")
    await bot.sync_pending()
    for ch in (channels[OFFICERS], channels[ITEMS]):
        next(iter(ch.messages.values()))["embed"] = object()  # as the bot posted before the redesign
    bot.store.toggle_suggestion(16805, 5)
    await bot.sync_pending()
    assert channels[ITEMS].sends == 2 and len(channels[ITEMS].messages) == 1
    assert "Suggest for council · 1" in buttons(next(iter(channels[ITEMS].messages.values())))
    assert not bot.store.dirty_items()


async def test_more_awards_edit_the_nights_log_post(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    body = sample_body()
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    body["awards"].append({"id": 17069, "who": "Doran Pike", "at": body["awards"][-1]["at"] + 600, "how": "os",
                           "roll": 12, "inst": "Molten Core", "nms": 0, "nos": 1})
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert channels[LOG].sends == 1 and channels[LOG].edits == 1
    log_text = text(next(iter(channels[LOG].messages.values())))
    assert "3 items" in log_text and "Doran Pike" in log_text


async def test_awards_taken_back_in_game_edit_the_nights_log_post_or_delete_it(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    body = sample_body()
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    [msg] = channels[LOG].messages.values()
    body["undone"] = [{k: body["awards"][-1][k] for k in ("id", "who", "at")}]  # /nlc undo
    body["awards"].pop()
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert channels[LOG].sends == 1 and channels[LOG].edits == 1
    assert "1 item" in text(msg) and "Corvin Dusk" not in text(msg) and "Ilsa Marrow" in text(msg)
    body["undone"].append({k: body["awards"][0][k] for k in ("id", "who", "at")})  # and the other one
    body["awards"].pop()
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert channels[LOG].messages == {} and bot.store.get_post("log", "Molten Core|2026-10-26|0") is None
    assert not bot.store.dirty_log_groups()


async def test_log_parts_left_after_a_failed_delete_go_on_the_next_pass(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    body = sample_body()
    award = body["awards"][1]
    body["awards"] = [dict(award, at=award["at"] + i, who=f"Raider{i:02} With A Rather Long Name Indeed",
                           ) for i in range(150)]
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    keys = bot.store.post_keys("log", "Molten Core|2026-10-26|")
    assert len(keys) >= 3, keys
    last = bot.store.get_post("log", keys[-1]).message_id
    channels[LOG].fail_deletes.add(last)  # the last part's delete fails once
    body["undone"] = [{k: a[k] for k in ("id", "who", "at")} for a in body["awards"][1:]]  # all but one
    body["awards"] = body["awards"][:1]
    bot.store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert bot.store.post_keys("log", "Molten Core|2026-10-26|") == ["Molten Core|2026-10-26|0", keys[-1]]
    assert bot.store.dirty_log_groups(), "left to try again"
    await bot.sync_pending()
    assert bot.store.post_keys("log", "Molten Core|2026-10-26|") == ["Molten Core|2026-10-26|0"]
    assert len(channels[LOG].messages) == 1 and not bot.store.dirty_log_groups()


async def test_deleted_post_is_posted_again(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.add_item(18000, "Sash of the Unseen")
    await bot.sync_pending()
    channels[ITEMS].messages.clear()  # someone deleted it
    bot.store.toggle_suggestion(18000, 5)
    await bot.sync_pending()
    assert channels[ITEMS].sends == 2


async def test_missing_channel_keeps_work_for_later(tmp_path, channels):
    del channels[ITEMS]
    bot = make_bot(tmp_path, channels)
    bot.store.add_item(18000, "Sash")
    await bot.sync_pending()
    assert [i for i, _ in bot.store.dirty_items()] == [18000]


async def test_priorities_post(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    bot.store.add_item(18000, "Sash of the Unseen", source="Molten Core, Gehennas")
    for uid in (1, 2, 3):
        bot.store.cast_vote(18000, uid, f"O{uid}", COUNCIL)
    bot.store.set_priority(18000, "Warlock priority", "Seren")
    assert await bot.post_priorities("Thursday 29 Oct", "Molten Core") == 1
    post = text(next(iter(channels[PRIORITIES].messages.values())))
    # It hasn't dropped for us, so it's behind a spoiler, as on #loot-items.
    assert post.splitlines()[:3] == ["### Molten Core · Thursday 29 Oct", "-# Council items",
                                     "- ||**Sash of the Unseen**|| · Warlock priority"]


class FakeWowhead:
    """Stands in for Wowhead and the bot's application emojis."""

    def __init__(self, known: dict[int, ItemInfo], up: bool = True):
        self.known, self.up = known, up
        self.asked: list[int] = []
        self.emojis: list[str] = []

    def install(self, bot: LootBot) -> None:
        bot.config = dataclasses.replace(bot.config, wowhead=True)
        bot.lookup = self.lookup
        bot.fetch_icon = self.fetch_icon
        bot.fetch_application_emojis = self.fetch_application_emojis
        bot.create_application_emoji = self.create_application_emoji

    async def lookup(self, session, item_id):
        self.asked.append(item_id)
        return self.known.get(item_id, ItemInfo(found=False)) if self.up else None

    async def fetch_icon(self, session, icon):
        return b"jpeg"

    async def fetch_application_emojis(self):
        return []

    async def create_application_emoji(self, *, name, image):
        self.emojis.append(name)
        return f"<:{name}:{len(self.emojis)}>"


async def test_posts_get_the_icon_link_and_emoji(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    wowhead = FakeWowhead({16805: ItemInfo(found=True, env="forever", name="Felheart Gloves", quality=4,
                                           icon="inv_gauntlets_19", slot="Hands · Cloth")})
    wowhead.install(bot)
    bot.store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert sorted(wowhead.asked) == [16805, 17069, 18000] and wowhead.emojis == ["inv_gauntlets_19"]
    officer = next(m for m in channels[OFFICERS].messages.values() if "Felheart" in text(m))
    # The title is drawn in the quality colour, with the icon, and uploaded with the post.
    assert text(officer).startswith("-# NEW IN OUR RAID ON MONDAY 26 OCT\n[image: Felheart Gloves]\n"
                                    "-# Epic · Hands · Cloth · ")
    assert uploads(officer) == ["title.png"]
    assert "[Wowhead](https://www.wowhead.com/forever/item=16805/felheart-gloves)" in text(officer)
    log_text = text(next(iter(channels[LOG].messages.values())))
    assert ("<:inv_gauntlets_19:1> [Felheart Gloves](https://www.wowhead.com/forever/item=16805/felheart-gloves)"
            " → **Corvin Dusk**") in log_text
    # Items Wowhead doesn't know go without, and nothing is asked again on the next pass.
    sash = next(m for m in channels[OFFICERS].messages.values() if "Sash" in text(m))
    assert "[image: Sash of the Unseen]" in text(sash)  # drawn without an icon
    bot.store.mark_all_dirty()
    await bot.sync_pending()
    assert len(wowhead.asked) == 3 and channels[OFFICERS].edits == 0


async def test_wowhead_down_posts_without_icons_and_pauses_lookups(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    wowhead = FakeWowhead({}, up=False)
    wowhead.install(bot)
    bot.store.add_item(16805, "Felheart Gloves")
    await bot.sync_pending()
    assert channels[ITEMS].sends == 1 and "### ||Felheart Gloves||" in text(next(iter(channels[ITEMS].messages.values())))
    # (No quality known yet, so the plain heading: the drawn title needs the item's colour.)
    bot.store.toggle_suggestion(16805, 5)
    await bot.sync_pending()
    assert wowhead.asked == [16805]  # paused, not asked on every change
    assert bot.store.items_to_look_up() == [16805]  # still owed a lookup


def test_button_custom_ids_round_trip():
    for item, cid in ((VoteButton(18000, "council"), "nlc:vote:council:18000"),
                      (VoteButton(18000, "roll"), "nlc:vote:roll:18000"),
                      (PriorityButton(18000), "nlc:prio:18000"),
                      (SuggestButton(18000), "nlc:suggest:18000"),
                      (RevealedButton("import"), "nlc:revealed:import"),
                      (RevealedButton("skip"), "nlc:revealed:skip")):
        assert item.custom_id == cid
        assert any(re.fullmatch(cls.__discord_ui_compiled_template__, cid) for cls in DYNAMIC_ITEMS)


async def test_an_item_taken_off_the_list_stays_off(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    store = bot.store
    store.add_item(873, "Staff of Jordan", by="Kadmai")
    for officer in (1, 2, 3):
        store.cast_vote(873, officer, f"Officer {officer}", "council")
    store.set_priority(873, "Kadmai's staff", "Kadmai")
    await bot.sync_pending()
    assert channels[OFFICERS].sends == 1 and channels[ITEMS].sends == 1
    at = store.decisions()["at"]
    assert store.decisions()["items"] == {"873": {"handling": "council", "name": "Staff of Jordan",
                                                  "note": "Kadmai's staff"}}
    # An officer had deleted the public post by hand: removing copes, and both posts are gone.
    channels[ITEMS].messages.clear()
    assert await bot.remove_item(873, "Kadmai")
    assert channels[OFFICERS].messages == {} and store.item_state(873) is None and store.item_posts(873) == []
    assert store.find_items("staff") == [] and not await bot.remove_item(873, "Kadmai")
    # The game is told to forget the decision...
    assert store.decisions()["items"] == {"873": {"handling": "none", "name": "Staff of Jordan"}}
    assert store.decisions()["at"] > at
    # ...and its copy of it, uploaded from then on, doesn't bring the item back.
    body = sample_body()
    body["items"]["873"] = {"link": "item:873 [Staff of Jordan]", "first": body["items"]["16805"]["first"],
                            "seen": 0, "handling": "council", "note": "Kadmai's staff"}
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert store.item_state(873) is None and "Staff of Jordan" not in " ".join(
        text(m) for ch in (OFFICERS, ITEMS) for m in channels[ch].messages.values())
    # One that has dropped for us is part of the record: it stays.
    dropped = 16805
    assert store.has_dropped(dropped) and not await bot.remove_item(dropped, "Kadmai")
    assert store.item_state(dropped) is not None
    # /loot add puts a removed one back, undecided; so does the game once it has seen it drop.
    store.add_item(873, "Staff of Jordan", by="Seren")
    gone = {"handling": "none", "name": "Staff of Jordan"}
    assert store.item_state(873).handling is None and store.decisions()["items"]["873"] == gone
    # A game that hasn't heard it was forgotten can't bring the old decision back, either way.
    body["decisions_at"] = at
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.item_state(873).handling is None and store.decisions()["items"]["873"] == gone
    assert await bot.remove_item(873, "Seren")
    body["items"]["873"]["seen"] = 1
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.item_state(873) is not None and store.has_dropped(873)
    assert store.item_state(873).handling is None and store.decisions()["items"]["873"]["handling"] == "none"
    # One that has heard, and was decided on in game since, counts.
    body["decisions_at"] = store.decisions()["at"]
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.item_state(873).handling == "council"


async def test_enchanting_materials_from_loot_chat_stay_off_the_list(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    store = bot.store
    crystal = {"link": "|cnIQ4:|Hitem:20725::::::::60:1485|h[Nexus Crystal]|h|r", "q": 4, "first": 1761600000,
               "last": 1761600000, "seen": 1, "from": {"e663": 1}, "inst": 409,
               "slot": "INVTYPE_NON_EQUIP_IGNORE", "sub": "Enchanting"}
    body = sample_body()
    body["items"]["20725"] = crystal
    body["drops"].append({"id": 20725, "at": 1761600000, "src": "e663", "inst": 409, "n": 1})
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    # Someone disenchanted a drop, and the game took the crystal in loot chat for the boss's.
    assert store.has_dropped(20725)
    # Wowhead says what it is before it's posted: it's taken off, with its drop, and nothing is posted.
    store.save_item_info(20725, ItemInfo(found=True, env="forever", name="Nexus Crystal", quality=4, material=True))
    store.save_item_info(16805, ItemInfo(found=True, env="forever", name="Felheart Gloves", quality=4, material=False))
    await bot.sync_pending()
    assert store.item_state(20725) is None and store.item_state(16805) is not None
    assert store.conn.execute("SELECT COUNT(*) FROM drops WHERE item_id = 20725").fetchone()[0] == 0
    posted = " ".join(text(m) for ch in (OFFICERS, ITEMS) for m in channels[ch].messages.values())
    assert "Nexus Crystal" not in posted and "Felheart Gloves" in posted
    # The game goes on uploading it: it stays off, however often it was "seen".
    crystal["seen"] = 2
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert store.item_state(20725) is None
    assert store.conn.execute("SELECT COUNT(*) FROM drops WHERE item_id = 20725").fetchone()[0] == 0
    # A lookup that couldn't read the feed doesn't forget what it is.
    store.save_item_info(20725, ItemInfo(found=True, env="forever", name="Nexus Crystal", quality=4))
    assert store.is_material(20725)
    # One an officer puts on the list is theirs to keep, and so is one the loot master handed out.
    store.add_item(20725, "Nexus Crystal", by="Seren")
    await bot.sync_pending()
    assert store.item_state(20725) is not None and store.materials_listed() == []
    assert not await bot.remove_item(16805, "Seren", material=True)  # only materials go once they've dropped


async def test_what_drops_but_isnt_loot_is_taken_off_and_stays_off(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    store = bot.store
    shard = {"link": "|cnIQ4:|Hitem:277172::::::::60:1486:::::::::|h[Corrupted Chillhowl Shard]|h|r", "q": 4,
             "first": RAID + 900, "last": RAID + 900, "seen": 1, "from": {"e663": 1}, "inst": 409,
             "slot": "INVTYPE_NON_EQUIP_IGNORE", "sub": "Other"}
    body = sample_body()
    body["items"]["277172"] = shard
    body["drops"].append({"id": 277172, "at": RAID + 900, "src": "e663", "inst": 409, "n": 1})
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()

    def posted():
        return " ".join(text(m) for ch in (OFFICERS, ITEMS) for m in channels[ch].messages.values())

    def drops():
        return store.conn.execute("SELECT COUNT(*) FROM drops WHERE item_id = 277172").fetchone()[0]

    # Every boss gives one, so the game took it for a drop: a plain removal leaves it, as any drop.
    assert store.has_dropped(277172) and "Corrupted Chillhowl Shard" in posted()
    assert not await bot.remove_item(277172, "Kadmai") and store.item_state(277172) is not None
    # An officer says it isn't loot: it goes, with its drop and its posts.
    at = store.decisions()["at"]
    assert await bot.remove_item(277172, "Kadmai", not_loot=True)
    assert store.item_state(277172) is None and drops() == 0 and store.is_not_loot(277172)
    assert "Corrupted Chillhowl Shard" not in posted() and "Felheart Gloves" in posted()
    assert store.decisions()["items"]["277172"] == {"handling": "none", "name": "Corrupted Chillhowl Shard"}
    assert store.decisions()["at"] > at
    # The game goes on uploading it, and sees the next week's too: it stays off.
    shard.update(seen=2, last=RAID + 86400 * 7)
    body["drops"].append({"id": 277172, "at": RAID + 86400 * 7, "src": "e663", "inst": 409, "n": 1})
    result = store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert store.item_state(277172) is None and drops() == 0 and result.new_items == 0
    assert "Corrupted Chillhowl Shard" not in posted()
    # One taken off before it ever drops stays off too, where a plain removal ends once it drops.
    store.add_item(873, "Staff of Jordan", by="Seren")
    assert await bot.remove_item(873, "Seren", not_loot=True)
    body["items"]["873"] = {"link": "item:873 [Staff of Jordan]", "q": 4, "first": RAID, "last": RAID, "seen": 1}
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.item_state(873) is None
    # /loot add puts one back, and the uploads count again.
    store.add_item(873, "Staff of Jordan", by="Seren")
    assert not store.is_not_loot(873)
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.has_dropped(873)
    # So does the loot master handing one out: it's in the raids' record then, and stays there.
    body["awards"].append({"id": 277172, "link": shard["link"], "who": "Ilsa Marrow", "class": "WARLOCK",
                           "at": RAID + 86400 * 7 + 60, "how": "ms", "roll": 51, "inst": "Molten Core",
                           "boss": "Lucifron", "nms": 4, "nos": 1})
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.has_dropped(277172) and drops() == 2 and not store.is_not_loot(277172)
    assert not await bot.remove_item(277172, "Kadmai", not_loot=True) and store.item_state(277172) is not None


async def test_an_award_taken_back_doesnt_bring_back_what_isnt_loot(tmp_path, channels):
    store = make_bot(tmp_path, channels).store
    store.add_item(277172, "Corrupted Chillhowl Shard", by="Seren")
    assert store.remove_item(277172, "Seren", not_loot=True)
    award = {"id": 277172, "who": "Ilsa Marrow", "at": RAID + 960, "how": "ms", "inst": "Molten Core"}
    body = sample_body()
    body["items"]["277172"] = {"link": "item:277172 [Corrupted Chillhowl Shard]", "q": 4, "first": RAID, "last": RAID, "seen": 1}
    body["drops"].append({"id": 277172, "at": RAID + 900, "src": "e663", "inst": 409, "n": 1})
    body["awards"].append(award)
    body["undone"] = [{k: award[k] for k in ("id", "who", "at")}]

    def left_out():
        store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
        return (store.item_state(277172) is None and store.is_not_loot(277172)
                and not store.conn.execute("SELECT 1 FROM drops WHERE item_id = 277172").fetchone())

    assert left_out()  # made and taken back in one upload
    del body["undone"]
    assert left_out()  # another officer's older copy still has the award
    # Nor does it list an item the upload has nowhere else.
    del body["items"]["277172"]
    assert left_out()


async def test_rares_the_game_saw_drop_stay_off_the_list(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    store = bot.store
    card = {"link": "|cnIQ3:|Hitem:19231::::::::60:1486:::::::::|h[Three of Beasts]|h|r", "q": 3,
            "first": RAID + 900, "last": RAID + 900, "seen": 1, "from": {"e663": 1}, "inst": 409}
    body = sample_body()
    body["items"]["19231"] = card
    body["drops"].append({"id": 19231, "at": RAID + 900, "src": "e663", "inst": 409, "n": 1})

    def upload():
        store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
        return store.conn.execute("SELECT COUNT(*) FROM drops WHERE item_id = 19231").fetchone()[0]

    assert upload() == 0 and store.item_state(19231) is None and store.item_state(16805) is not None
    await bot.sync_pending()
    assert "Three of Beasts" not in " ".join(text(m) for m in channels[ITEMS].messages.values())
    # One an officer adds is on the list, and its drops count from then on.
    store.add_item(19231, "Three of Beasts", by="Seren")
    assert upload() == 1 and store.has_dropped(19231)
    assert store.remove_item(19231, "Seren", not_loot=True) and upload() == 0
    # One the loot master hands out is part of the raid's record.
    body["awards"].append({"id": 19231, "link": card["link"], "who": "Ilsa Marrow", "class": "WARLOCK",
                           "at": RAID + 960, "how": "ms", "roll": 51, "inst": "Molten Core",
                           "boss": "Lucifron", "nms": 4, "nos": 1})
    assert upload() == 1 and store.has_dropped(19231)


async def test_a_rare_decided_on_in_game_goes_on_the_list(tmp_path, channels):
    store = make_bot(tmp_path, channels).store
    body = sample_body()
    body["items"]["19231"] = {"link": "|cnIQ3:|Hitem:19231::::::::60|h[Three of Beasts]|h|r", "q": 3, "first": RAID,
                              "last": RAID, "seen": 1, "from": {"e663": 1}, "inst": 409, "handling": "council"}
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    assert store.item_state(19231) is not None


async def test_a_raid_with_another_guild_doesnt_count_as_our_drops(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    store = bot.store
    body = sample_body()
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    gloves = next(m for m in channels[ITEMS].messages.values() if "Felheart Gloves" in text(m))
    assert store.has_dropped(16805) and "||" not in text(gloves) and channels[LOG].sends == 1
    assert store.raid_nights() == [(409, "Molten Core", "2026-10-26", False)]
    # The officer was there with another guild: nothing that dropped that night is ours.
    assert store.set_other_raid(409, "2026-10-26", "Kadmai") == (2, 2)
    await bot.sync_pending()
    for item_id in (18000, 16805):
        state = store.item_state(item_id)
        assert not state.dropped and state.origin == "other_raid" and state.first_award is None
        assert state.source_text == "Molten Core, Lucifron"  # where it drops is still worth knowing
    assert "[spoiler image: Felheart Gloves]" in text(gloves) and "||Epic" in text(gloves)
    assert "NOT DROPPED FOR US YET · SEEN IN ANOTHER GUILD'S RAID" in text(gloves)
    assert channels[LOG].messages == {} and channels[ITEMS].sends == 3
    assert store.raid_nights() == [(409, "Molten Core", "2026-10-26", True)]
    # The game goes on uploading that night: still not ours.
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert not store.has_dropped(16805) and not store.has_dropped(18000) and channels[LOG].messages == {}
    assert store.conn.execute("SELECT COUNT(*) FROM drops").fetchone()[0] == 0
    assert store.conn.execute("SELECT COUNT(*) FROM awards").fetchone()[0] == 0
    # A week later the gloves drop in our own raid: that one counts, and the spoiler goes.
    week = 7 * 86400
    body["items"]["16805"].update(seen=2, last=RAID + week, **{"from": {"e663": 2}})
    body["drops"].append({"id": 16805, "at": RAID + week, "src": "e663", "inst": 409, "n": 1})
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    state = store.item_state(16805)
    assert state.dropped and state.drops == 1 and "||" not in text(gloves)
    assert not store.has_dropped(18000)
    # It was our raid after all: the next upload brings its drops and awards back.
    assert store.clear_other_raid(409, "2026-10-26") and not store.clear_other_raid(409, "2026-10-26")
    store.apply_upload(parse_upload(body), "discord:1", "Kadmai")
    await bot.sync_pending()
    assert store.item_state(16805).drops == 2 and store.has_dropped(18000) and len(channels[LOG].messages) == 1


async def test_cog_loads_with_the_commands(tmp_path, channels):
    bot = make_bot(tmp_path, channels)
    await bot.load_extension("bot.cogs.loot")
    group = bot.tree.get_command("loot")
    assert sorted(c.name for c in group.commands) == ["add", "import", "otherguild", "priorities", "remove", "status",
                                                    "token", "wcl", "winner"]


async def test_posts_without_pictures_are_edited_without_naming_attachments(tmp_path, channels):
    # Discord wants Attach Files for an edit that names attachments, even an empty list (2026-12-17).
    bot = make_bot(tmp_path, channels)
    for body in ("Corvin Dusk", "Fenn Harrow"):
        assert await bot._upsert_card("history", "x", LOG, render.Card("A night", 0, body=body))
    (post,) = channels[LOG].messages.values()
    assert channels[LOG].edits == 1 and "Fenn Harrow" in text(post) and "attachments" not in post
    for body in ("Corvin Dusk", "Fenn Harrow"):
        assert await bot._upsert_card("items", "7", ITEMS, render.Card("An item", 0, body=body), 7)
    assert next(iter(channels[ITEMS].messages.values()))["attachments"] == []
