"""The real bot (discord.py, slash commands, buttons, the form) against the fake Discord."""
from __future__ import annotations

import dataclasses

from bot.iteminfo import ItemInfo
from bot.revealed import Revealed
from bot.upload import parse_upload
from bot.warcraftlogs import Fight, Report
from harness.fake_discord import FileUpload

from ..bot.conftest import RAID, sample_body
from .conftest import start_bot, stop_bot

SASH = dict(item="18000", name="Sash of the Unseen", slot="Waist · Cloth", source="Molten Core, Lucifron")


async def add_sash(guild):
    await guild.slash(guild.officers[0], "loot add", **SASH)
    officer = await guild.wait_until(lambda: guild.channel("loot-officers").find("Sash of the Unseen"))
    items = await guild.wait_until(lambda: guild.channel("loot-items").find("Sash of the Unseen"))
    return officer, items


async def test_loot_add_posts_to_both_channels(guild, running):
    r = await guild.slash(guild.officers[0], "loot add", **SASH)
    assert r.ephemeral
    officer, items = await add_sash(guild)
    assert officer.thread is None  # officers start one themselves if an item needs discussing
    assert officer.button_labels == ["Council", "Roll", "Set priority"]
    # The name is drawn in the quality colour and uploaded with the post.
    assert "[image: Sash of the Unseen]\n-# Epic · Waist · Cloth · Molten Core, Lucifron" in officer.text
    assert officer.attachments == ["title.png"] and items.attachments == ["title.png"]
    assert officer.components[0]["accent_color"] == 0xA335EE  # /loot add assumes epic
    assert items.thread is None
    assert items.button_labels == ["Suggest for council · 0"]
    # It hasn't dropped for us: on the public post it's behind a spoiler.
    assert ("-# NOT DROPPED FOR US YET\n[spoiler image: Sash of the Unseen]\n"
            "-# ||Epic · Waist · Cloth · Molten Core, Lucifron||") in items.text
    # Using it again updates the posts instead of adding new ones.
    await guild.slash(guild.officers[0], "loot add", **dict(SASH, name="Sash of the Unseen Eye"))
    await guild.wait_until(lambda: "Unseen Eye" in officer.text, what="the officer post to be edited")
    await guild.quiet()
    assert len(guild.channel("loot-officers").posts) == 1 and len(guild.channel("loot-items").posts) == 1


async def test_raiders_cant_use_officer_commands_or_buttons(guild, running):
    officer, _ = await add_sash(guild)
    ilsa = guild.raiders[0]
    r = await guild.slash(ilsa, "loot add", item="1", name="Nope")
    assert r.ephemeral and "officers" in r.text
    r = await guild.click(ilsa, officer, "Council")
    assert r.ephemeral and "Only officers" in r.text
    r = await guild.slash(ilsa, "loot token")
    assert "officers" in r.text


async def test_three_council_votes_decide_and_the_posts_follow(guild, running):
    officer, items = await add_sash(guild)
    seren, doran, kadmai = guild.officers
    r = await guild.click(seren, officer, "Council")
    assert r.ephemeral and "Council 1 · Roll 0" in r.text
    await guild.click(doran, officer, "Council")
    r = await guild.click(kadmai, officer, "Council")
    assert "Decided: council item" in r.text
    await guild.wait_until(lambda: "Suggest for council" not in " ".join(items.button_labels),
                           what="the public post to drop its Suggest button")
    # Changing a vote undoes it.
    r = await guild.click(kadmai, officer, "Roll")
    assert "Council 2 · Roll 1" in r.text and "Decided" not in r.text
    assert running.bot.store.decisions()["items"]["18000"]["handling"] == "none"


async def test_loot_remove_takes_an_item_off_the_list(guild, running):
    officer, items = await add_sash(guild)
    seren = guild.officers[0]
    await guild.click(seren, officer, "Council")
    r = await guild.slash(guild.raiders[0], "loot remove", item="18000")
    assert r.ephemeral and guild.channel("loot-items").find("Sash of the Unseen")  # officers only
    r = await guild.slash(seren, "loot remove", item="18000")
    assert r.ephemeral and "**Sash of the Unseen** (18000) is off the list" in r.text
    assert not guild.channel("loot-officers").find("Sash of the Unseen")
    assert not guild.channel("loot-items").find("Sash of the Unseen")
    assert running.bot.store.item_state(18000) is None
    assert running.bot.store.decisions()["items"] == {"18000": {"handling": "none", "name": "Sash of the Unseen"}}
    r = await guild.slash(seren, "loot remove", item="18000")
    assert "isn't on the list" in r.text
    # Added again, it starts over.
    officer, items = await add_sash(guild)
    assert running.bot.store.item_state(18000).tally.total == 0 and officer.button_labels[-1] == "Set priority"


async def test_loot_remove_not_loot_takes_off_what_has_dropped(guild, running):
    store = running.bot.store
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    store.add_item(277172, "Corrupted Chillhowl Shard", by="Seren")
    running.bot.notify()
    await guild.wait_until(lambda: guild.channel("loot-items").find("Corrupted Chillhowl Shard"))
    await guild.wait_until(lambda: guild.channel("loot-items").find("Felheart Gloves"))
    seren = guild.officers[0]
    # A drop stays unless the officer says it isn't loot; one that was handed out stays either way.
    r = await guild.slash(seren, "loot remove", item="16805")
    assert "has dropped for us, so it stays" in r.text and "`not_loot: True`" in r.text
    r = await guild.slash(seren, "loot remove", item="16805", not_loot=True)
    assert r.ephemeral and "**Felheart Gloves** was handed out in a raid, so it stays" in r.text
    assert store.item_state(16805) is not None
    r = await guild.slash(guild.raiders[0], "loot remove", item="277172", not_loot=True)
    assert r.ephemeral and store.item_state(277172) is not None  # officers only
    r = await guild.slash(seren, "loot remove", item="277172", not_loot=True)
    assert r.ephemeral and "**Corrupted Chillhowl Shard** (277172) is off the list and stays off" in r.text
    assert not guild.channel("loot-items").find("Corrupted Chillhowl Shard")
    assert not guild.channel("loot-officers").find("Corrupted Chillhowl Shard")
    assert store.item_state(277172) is None and store.is_not_loot(277172)


async def test_loot_otherguild_marks_a_raid_night_as_not_ours(guild, running):
    store = running.bot.store
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    running.bot.notify()
    items = await guild.wait_until(lambda: guild.channel("loot-items").find("Felheart Gloves"))
    await guild.wait_until(lambda: guild.channel("loot-log").find("Molten Core"))
    assert "||" not in items.text
    seren = guild.officers[0]
    choices = await guild.autocomplete(seren, "loot otherguild", "raid", raid="molten")
    assert [(c["name"], c["value"]) for c in choices] == [("Molten Core · Monday 26 Oct", "409|2026-10-26")]
    r = await guild.slash(guild.raiders[0], "loot otherguild", raid="409|2026-10-26")
    assert r.ephemeral and store.has_dropped(16805)  # officers only
    r = await guild.slash(seren, "loot otherguild", raid="last night")
    assert r.ephemeral and "Pick the raid night from the list" in r.text
    r = await guild.slash(seren, "loot otherguild", raid="409|2026-10-26")
    assert r.ephemeral and "**Molten Core, Monday 26 Oct** was another guild's raid" in r.text
    assert "(2 drops, 2 items)" in r.text
    await guild.wait_until(lambda: "||" in items.text, what="the public post to go behind the spoiler")
    await guild.wait_until(lambda: not guild.channel("loot-log").find("Molten Core"), what="the night's log post to go")
    assert not store.has_dropped(16805) and store.item_state(16805).origin == "other_raid"
    choices = await guild.autocomplete(seren, "loot otherguild", "raid", raid="")
    assert [c["name"] for c in choices] == ["Molten Core · Monday 26 Oct · another guild's"]
    r = await guild.slash(seren, "loot otherguild", raid="409|2026-10-26", ours=True)
    assert "counts as our raid again" in r.text
    # Its drops are back with the game's next upload; until then the night isn't on the list.
    assert await guild.autocomplete(seren, "loot otherguild", "raid", raid="") == []
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    assert store.has_dropped(16805)
    r = await guild.slash(seren, "loot otherguild", raid="409|2026-10-26", ours=True)
    assert "isn't marked as another guild's raid" in r.text


async def test_priority_form(guild, running):
    officer, items = await add_sash(guild)
    seren = guild.officers[0]
    opened = await guild.click(seren, officer, "Set priority")
    assert opened.modal is not None
    r = await guild.submit(seren, opened, "Warlock priority")
    assert "Warlock priority" in r.text
    await guild.wait_until(lambda: "Warlock priority" in items.text, what="the public post to show the priority")
    assert "Warlock priority" in officer.text


async def test_suggestions_count_on_the_public_post(guild, running):
    officer, items = await add_sash(guild)
    ilsa, vespera = guild.raiders
    await guild.click(ilsa, items, "Suggest for council · 0")
    await guild.wait_until(lambda: items.button_labels == ["Suggest for council · 1"])
    await guild.click(vespera, items, "Suggest for council · 1")
    await guild.wait_until(lambda: items.button_labels == ["Suggest for council · 2"])
    # The officers see who; the public post only the count.
    await guild.wait_until(lambda: f"Suggested for council by {ilsa.name}, {vespera.name}" in officer.text,
                           what="the officer post to name the raiders")
    assert ilsa.name not in items.text
    r = await guild.click(ilsa, items, "Suggest for council · 2")  # takes it back
    assert r.ephemeral
    await guild.wait_until(lambda: items.button_labels == ["Suggest for council · 1"])


async def test_status_autocomplete_token_and_priorities(guild, running):
    officer, _ = await add_sash(guild)
    for o in guild.officers:
        await guild.click(o, officer, "Council")
    choices = await guild.autocomplete(guild.raiders[0], "loot status", "item", item="sash")
    assert [c["name"] for c in choices] and "Sash" in choices[0]["name"]
    r = await guild.slash(guild.raiders[0], "loot status", item="18000")
    assert r.ephemeral and "council item (decided by the officers, 3 of 3)" in r.text
    r = await guild.slash(guild.officers[0], "loot token")
    assert r.ephemeral and "nlc_" in r.text
    r = await guild.slash(guild.officers[0], "loot priorities", day="Thursday 30 Oct")
    assert "Posted" in r.text
    post = await guild.wait_until(lambda: guild.channel("loot-priorities").find("Thursday 30 Oct"))
    assert "Sash of the Unseen" in post.text


STAFF = ItemInfo(found=True, env="forever", name="Staff of Jordan", quality=4, slot="Two-Hand · Staff")


def fake_wowhead(bot, known):
    """Wowhead knowing these items (without icons, so no emojis to make)."""
    bot.config = dataclasses.replace(bot.config, wowhead=True)

    async def lookup(session, item_id):
        return known.get(item_id, ItemInfo(found=False))
    bot.lookup = lookup


async def test_loot_add_with_just_a_wowhead_link(guild, running):
    fake_wowhead(running.bot, {873: STAFF})
    r = await guild.slash(guild.officers[0], "loot add", item="https://www.wowhead.com/forever/item=873/staff-of-jordan",
                          found="wowhead")
    assert "Added **Staff of Jordan** (873)" in r.text
    officer = await guild.wait_until(lambda: guild.channel("loot-officers").find("Staff of Jordan"))
    assert "-# Not dropped for us yet · spotted on Wowhead" in officer.text
    assert "Epic · Two-Hand · Staff · [Wowhead](https://www.wowhead.com/forever/item=873/staff-of-jordan)" in officer.text
    items = await guild.wait_until(lambda: guild.channel("loot-items").find("Staff of Jordan"))
    assert "NOT DROPPED FOR US YET · SPOTTED ON WOWHEAD\n[spoiler image: Staff of Jordan]" in items.text
    r = await guild.slash(guild.officers[0], "loot add", item="99999")
    assert "I need item 99999's name: Wowhead doesn't know it" in r.text
    r = await guild.slash(guild.officers[0], "loot add", item="Staff of Jordan")
    assert "That isn't an item" in r.text


async def test_loot_import_previews_then_posts(guild, running):
    fake_wowhead(running.bot, {873: STAFF})
    await add_sash(guild)
    csv = ("player,date,time,id,item,itemID,itemString,response,votes,class,instance,boss,difficultyID,mapID,"
           "groupSize,gear1,gear2,responseID,isAwardReason,subType,equipLoc,note,owner\n"
           "Them,2026/10/26,21:05:00,1-1,[Staff of Jordan],873,item:873,Main spec,,MAGE,Molten Core,Garr,,,,,,1,false,,,,X\n"
           "Them,2026/10/26,21:09:00,1-2,[Lava Shard],77777,item:77777,Off spec,,MAGE,Molten Core,Garr,,,,,,3,false,,,,X\n"
           "Them,2026/10/26,21:10:00,1-3,[Sash of the Unseen],18000,item:18000,Main spec,,MAGE,Molten Core,,,,,,,1,false,,,,X\n")
    r = await guild.slash(guild.officers[0], "loot import", file=FileUpload("rclc.csv", csv.encode()))
    preview = r.messages[-1]
    assert r.ephemeral and preview.button_labels == ["Import", "Cancel"]
    assert ("**2 new items**, seen in another guild's raid: Staff of Jordan, Lava Shard." in preview.text
            and "1 item already on the list" in preview.text)
    assert guild.channel("loot-officers").find("Lava Shard") is None  # nothing until Import
    # Only the officer who asked can press it.
    r = await guild.click(guild.officers[1], preview, "Import")
    assert r.ephemeral and "another officer's import" in r.text
    assert guild.channel("loot-officers").find("Lava Shard") is None
    done = await guild.click(guild.officers[0], preview, "Import")
    assert preview.button_labels == [] and "Imported 2 new items" in preview.text, done
    lava = await guild.wait_until(lambda: guild.channel("loot-officers").find("Lava Shard"))
    assert "Molten Core, Garr" in lava.text and "seen in another guild's raid" in lava.text
    # Pasted links, cancelled.
    r = await guild.slash(guild.officers[0], "loot import", text="16805 https://www.wowhead.com/forever/item=873/x")
    assert "Left out, no name (Wowhead doesn't know them): 16805" in r.messages[-1].text
    assert "1 item already on the list" in r.messages[-1].text
    r = await guild.slash(guild.officers[0], "loot import", text="nothing here")
    assert "couldn't find any items" in r.text


async def test_epics_seen_by_other_players_wait_for_an_officer(guild, running, tmp_path):
    seen = [Revealed(278496, "Starbreaker Gauntlets", 4, 75, "Hands"), Revealed(278202, "Dreampiercer", 4, 65, "Two-Hand"),
            Revealed(18000, "Sash of the Unseen", 4, 60, "Waist"), Revealed(277172, "Corrupted Chillhowl Shard", 3, 1)]

    async def fetch(session):
        return seen

    await add_sash(guild)  # on the list already: not shown again
    running.bot.fetch_revealed = fetch
    assert await running.bot.check_revealed() == 3
    officers = guild.channel("loot-officers")
    gauntlets = await guild.wait_until(lambda: officers.find("[image: Starbreaker Gauntlets]"))
    piercer = officers.find("[image: Dreampiercer]")
    assert piercer.text.startswith("-# SEEN IN GAME BY OTHER PLAYERS · NOT ON THE LIST\n[image: Dreampiercer]\n"
                                   "-# Epic · Item level 65 · Two-Hand\n-# Picking its raid puts it up for the vote")
    assert piercer.attachments == ["title.png"] and piercer.components[0]["accent_color"] == 0xA335EE
    assert piercer.menu_options == ["Barrow Deeps", "Hyjal Summit", "Onyxia's Lair", "Raid not known"]
    assert piercer.button_labels == ["Not this one"]
    await guild.quiet()
    assert len(officers.posts) == 3  # the sash and one post for each of the two
    assert guild.channel("loot-items").find("Starbreaker Gauntlets") is None  # nothing until an officer says so
    r = await guild.choose(guild.raiders[0], piercer, "Hyjal Summit")
    assert r.ephemeral and "Only officers" in r.text
    r = await guild.click(guild.raiders[0], piercer, "Not this one")
    assert r.ephemeral and "Only officers" in r.text
    # The menu and the button still work after a restart.
    await stop_bot(running)
    again = await start_bot(guild.fake, tmp_path / "bot.db")
    try:
        r = await guild.choose(guild.officers[0], piercer, "Hyjal Summit")
        assert r.ephemeral and "**Dreampiercer** is on the list under Hyjal Summit: this post is now its vote" in r.text
        # The post itself has become the item's vote.
        await guild.wait_until(lambda: piercer.button_labels == ["Council", "Roll", "Set priority"],
                               what="the post to become the vote")
        assert piercer.menus == [] and "[image: Dreampiercer]\n-# Epic · Hyjal Summit" in piercer.text
        assert "-# Not dropped for us yet · seen in game by other players" in piercer.text
        items = await guild.wait_until(lambda: guild.channel("loot-items").find("Dreampiercer"))
        assert "NOT DROPPED FOR US YET · SEEN IN GAME BY OTHER PLAYERS\n[spoiler image: Dreampiercer]" in items.text
        r = await guild.click(guild.officers[1], piercer, "Council")
        assert "Council 1 · Roll 0" in r.text
        # The other one, left off the list: its post goes.
        r = await guild.click(guild.officers[1], gauntlets, "Not this one")
        assert r.ephemeral and "**Starbreaker Gauntlets** stays off the list. `/loot import text:278496`" in r.text
        await guild.wait_until(lambda: officers.find("Starbreaker Gauntlets") is None, what="the post to go")
        await guild.quiet()
        assert len(officers.posts) == 2 and guild.channel("loot-items").find("Starbreaker Gauntlets") is None
        # It isn't offered again; the next ones seen are. Wowhead says where one of them drops.
        fake_wowhead(again.bot, {278209: ItemInfo(found=True, env="forever", name="Bandalar's Grasp", quality=4,
                                                  slot="One-Hand · Fist Weapon", boss="Bandalar, Summit Guardian",
                                                  zone="Hyjal Summit")})
        seen.append(Revealed(279493, "Chillhowl's Dominion", 4, 75, "Hands"))
        seen.append(Revealed(278209, "Bandalar's Grasp", 4, 65, "One-Hand"))
        again.bot.fetch_revealed = fetch
        assert await again.bot.check_revealed() == 2
        dominion = await guild.wait_until(lambda: officers.find("[image: Chillhowl's Dominion]"))
        r = await guild.choose(guild.officers[0], dominion, "Raid not known")
        assert "**Chillhowl's Dominion** is on the list: this post is now its vote" in r.text
        grasp = officers.find("[image: Bandalar's Grasp]")
        assert "· One-Hand · Fist Weapon · Hyjal Summit, Bandalar, Summit Guardian · [Wowhead](" in grasp.text
        assert grasp.menus == [] and grasp.button_labels == ["Import", "Not this one"]
        r = await guild.click(guild.officers[0], grasp, "Import")
        assert "**Bandalar's Grasp** is on the list under Hyjal Summit, Bandalar, Summit Guardian" in r.text
        await guild.wait_until(lambda: grasp.button_labels == ["Council", "Roll", "Set priority"],
                               what="the post to become the vote")
        assert "Hyjal Summit, Bandalar, Summit Guardian" in grasp.text
        await guild.quiet()
        assert len(officers.posts) == 4
    finally:
        await stop_bot(again)


class FakeWcl:
    """Warcraft Logs, knowing one report: Lucifron killed just before the sample night's loot."""

    async def report(self, session, host, code):
        return Report(host=host, code=code, title="MC", start_at=RAID - 600, end_at=RAID + 3 * 3600,
                      fights=(Fight(5, "Lucifron", RAID + 650),))


async def test_wcl_links_the_report_on_the_loot_log(guild, running):
    running.bot.wcl = FakeWcl()
    running.bot.store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    running.bot.notify()
    log = await guild.wait_until(lambda: guild.channel("loot-log").find("Molten Core"))
    link = "https://classic.warcraftlogs.com/reports/8Td6NXf7AyhbpMWL"
    r = await guild.slash(guild.raiders[0], "loot wcl", link=link)
    assert "officers" in r.text
    r = await guild.slash(guild.officers[0], "loot wcl", link="https://example.com/reports/x")
    assert r.ephemeral and "isn't a Warcraft Logs report link" in r.text
    r = await guild.slash(guild.officers[0], "loot wcl", link=link)
    assert r.ephemeral and "Linked **MC** (1 boss kill) to [Molten Core · Monday 26 Oct](" in r.text
    await guild.wait_until(lambda: f"[Warcraft Logs]({link})" in log.text, what="the log post to link the report")
    assert f"__[Lucifron]({link}#fight=5)__" in log.text


async def test_a_restart_edits_instead_of_reposting_and_a_deleted_post_comes_back(guild, running, tmp_path):
    officer, items = await add_sash(guild)
    await stop_bot(running)
    again = await start_bot(guild.fake, tmp_path / "bot.db")
    try:
        r = await guild.click(guild.officers[0], officer, "Council")  # buttons from before the restart still work
        assert "Council 1 · Roll 0" in r.text
        await guild.quiet()
        assert len(guild.channel("loot-officers").posts) == 1
        # A deleted post comes back at the next change to what it shows (votes aren't on the public post).
        guild.delete_message(items)
        opened = await guild.click(guild.officers[1], officer, "Set priority")
        await guild.submit(guild.officers[1], opened, "Warlock priority")
        back = await guild.wait_until(lambda: guild.channel("loot-items").find("Warlock priority"),
                                      what="the public post to come back")
        assert back.id != items.id and len(guild.channel("loot-items").posts) == 1
    finally:
        await stop_bot(again)
