"""An officer who also raids with another guild: that guild's own bot gets its raids, and only those."""
from __future__ import annotations

import asyncio
import os
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest

from bot import history
from bot.api import create_app
from bot.db import connect
from bot.store import Store
from companion import client, config, decisions, savedfile
from companion.app import Companion
from companion.config import SecondBot, Settings
from companion.controller import Controller
from companion.luaparse import load_file

OLD, OURS, THEIRS = 1797500000, 1798290000, 1798424260  # an older addon's raid, ours, theirs (late the day after)
DEEPS, SUMMIT = 3052, 2981


def link(item_id: int, name: str) -> str:
    return f"|cnIQ4:|Hitem:{item_id}::::::::60:::::::::::|h[{name}]|h|r"


def saved(ours_note: str = "Tanks first", extra_ours: str = "") -> str:
    return f'''
NoctisLootCouncilDB = {{
["me"] = "Kadmai Aetherveil",
["decisionsAt"] = 1797433919,
["instances"] = {{ [{DEEPS}] = "The Barrow Deeps", [{SUMMIT}] = "Hyjal Summit" }},
["encounters"] = {{ [3491] = {{ ["name"] = "Chillhowl", ["inst"] = {DEEPS} }}, [3484] = {{ ["name"] = "Amethrax", ["inst"] = {DEEPS} }},
    [3338] = {{ ["name"] = "Old Gloomlurker", ["inst"] = {SUMMIT} }} }},
["items"] = {{
    [278658] = {{ ["link"] = "{link(278658, "Crystalline Rampart")}", ["q"] = 4, ["first"] = {OLD}, ["last"] = {THEIRS}, ["seen"] = 3,
        ["inst"] = {DEEPS}, ["handling"] = "council", ["note"] = "{ours_note}", ["slot"] = "INVTYPE_SHIELD", ["from"] = {{ ["e3484"] = 3 }} }},
    [278615] = {{ ["link"] = "{link(278615, "Crown of the Hollow Queen")}", ["q"] = 4, ["first"] = {THEIRS}, ["last"] = {THEIRS}, ["seen"] = 1,
        ["inst"] = {DEEPS}, ["from"] = {{ ["e3491"] = 1 }} }},
    [278207] = {{ ["link"] = "{link(278207, "Ironoak Breastplate")}", ["q"] = 4, ["first"] = {OURS}, ["last"] = {OURS}, ["seen"] = 1,
        ["inst"] = {SUMMIT}, ["from"] = {{ ["e3338"] = 1 }} }},
}},
["drops"] = {{
    {{ ["id"] = 278658, ["at"] = {OLD}, ["src"] = "e3484", ["inst"] = {DEEPS}, ["n"] = 1 }},
    {{ ["id"] = 278658, ["at"] = {OURS}, ["src"] = "e3484", ["inst"] = {DEEPS}, ["n"] = 1, ["guild"] = "Noctis" }},
    {{ ["id"] = 278207, ["at"] = {OURS}, ["src"] = "e3338", ["inst"] = {SUMMIT}, ["n"] = 1, ["guild"] = "Noctis" }},
    {{ ["id"] = 278615, ["at"] = {THEIRS}, ["src"] = "e3491", ["inst"] = {DEEPS}, ["n"] = 1, ["guild"] = "Discouraged" }},
    {{ ["id"] = 278658, ["at"] = {THEIRS + 800}, ["src"] = "e3484", ["inst"] = {DEEPS}, ["n"] = 1, ["guild"] = "Discouraged" }},
    {extra_ours}
}},
["got"] = {{
    {{ ["id"] = 278658, ["who"] = "Raven Blackcrow", ["class"] = "PALADIN", ["at"] = {OURS + 60}, ["inst"] = {DEEPS}, ["guild"] = "Noctis" }},
    {{ ["id"] = 278615, ["who"] = "Wandren Mage", ["class"] = "MAGE", ["at"] = {THEIRS + 60}, ["inst"] = {DEEPS}, ["guild"] = "Discouraged" }},
    {{ ["id"] = 278658, ["who"] = "Snackal Oathbreaker", ["class"] = "WARRIOR", ["at"] = {THEIRS + 860}, ["inst"] = {DEEPS}, ["guild"] = "Discouraged" }},
}},
["log"] = {{
    {{ ["id"] = 278658, ["who"] = "Raven Blackcrow", ["class"] = "PALADIN", ["at"] = {OURS + 50}, ["how"] = "os", ["inst"] = "The Barrow Deeps", ["note"] = "ours" }},
}},
["undone"] = {{
    {{ ["id"] = 278658, ["who"] = "Final Hit", ["at"] = {THEIRS + 830} }},
    {{ ["id"] = 278207, ["who"] = "Slim Wadey", ["at"] = {OURS + 10} }},
}},
}}
'''


def write(wow: Path, text: str, tick: int = 0) -> Path:
    path = wow / "WTF" / "Account" / "123#1" / "SavedVariables" / savedfile.SAVED_FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")
    os.utime(path, (1_798_500_000 + tick, 1_798_500_000 + tick))
    return path


def body(tmp_path, guild="Discouraged", **kw):
    return savedfile.only_guild(savedfile.build_upload(savedfile.read_saved_file(write(tmp_path, saved(**kw)))), guild)


def test_only_that_guilds_raids(tmp_path):
    b = body(tmp_path, " discouraged ")
    assert [(d["id"], d["at"]) for d in b["drops"]] == [(278615, THEIRS), (278658, THEIRS + 800)]
    assert [g["who"] for g in b["got"]] == ["Wandren Mage", "Snackal Oathbreaker"]
    assert b["awards"] == [] and b["decisions_at"] is None
    assert b["instances"] == {"3052": "The Barrow Deeps"} and set(b["encounters"]) == {"3491", "3484"}
    # An item both guilds have seen: no word of our drops of it, our decision or our note.
    assert b["items"]["278658"] == {"link": link(278658, "Crystalline Rampart"), "q": 4, "slot": "INVTYPE_SHIELD",
                                    "name": "Crystalline Rampart", "first": THEIRS + 800, "last": THEIRS + 860, "seen": 1,
                                    "from": {"e3484": 1}, "inst": DEEPS}
    assert set(b["items"]) == {"278658", "278615"}
    assert [u["who"] for u in b["undone"]] == ["Final Hit"]
    said = repr(b)
    assert not any(ours in said for ours in ("Noctis", "Raven", "Slim", "Tanks first", "Ironoak", "Hyjal", "council"))


def test_nothing_of_theirs_is_nothing_to_send(tmp_path):
    assert body(tmp_path, "Somebody Else") is None
    assert body(tmp_path, "  ") is None  # never what has no guild noted


def test_the_settings_file(tmp_path):
    path = tmp_path / "companion.ini"
    second = SecondBot("https://theirs.example.org", "theirs", "Discouraged")
    config.save(path, Settings(tmp_path, "https://ours.example.org", "ours", second=second))
    assert config.load(path).second == second and config.load(path).token == "ours"
    config.save(path, Settings(tmp_path, "https://ours.example.org", "ours"))
    assert config.load(path).second is None and "[second]" not in path.read_text(encoding="utf-8")
    path.write_text("\ufeff[companion]\nwow_folder = C:\\x\nbot_url = https://ours.example.org\ntoken = ours\n"
                    "[second]\nguild = Discouraged\nbot_url = https://theirs.example.org/\ntoken =\n", encoding="utf-8")
    half = config.load(path)
    assert half.complete and half.second == SecondBot("https://theirs.example.org", "", "Discouraged") and not half.second.complete


def test_setup_and_not_now_keep_the_second_bot(tmp_path):
    write(tmp_path, saved())
    second = SecondBot("https://theirs.example.org", "theirs", "Discouraged")
    path = tmp_path / "companion.ini"
    settings = Settings(tmp_path, "https://ours.example.org", "ours", second=second)
    controller = Controller(path, settings, fetch=lambda *a: {"at": 1, "items": {}},
                            make_companion=lambda s: Companion(s, upload=lambda *a: {}, fetch=lambda *a: {"at": 1, "items": {}}))
    controller.start = lambda: None
    assert controller.save_setup(str(tmp_path), "https://ours.example.org", "newer")["ok"]
    assert config.load(path).second == second and config.load(path).token == "newer"
    controller.companion.status.update = "9.9.9"
    controller.dismiss_update()
    assert config.load(path).second == second and config.load(path).skip_update == "9.9.9"


@pytest.fixture
async def two_bots(tmp_path, aiohttp_server):
    stores, urls, tokens = [], [], []
    for name, guild, zone in (("ours", "Noctis", "Australia/Perth"), ("theirs", "Discouraged", "America/Chicago")):
        store = Store(connect(tmp_path / f"{name}.db"), ZoneInfo(zone))
        store.set_milestone_settings(guild=guild)
        server = await aiohttp_server(create_app(store))
        stores.append(store)
        urls.append(str(server.make_url("")).rstrip("/"))
        tokens.append(store.issue_token("discord:1", "Kadmai"))
    wow = tmp_path / "wow"
    write(wow, saved())
    return stores, Settings(wow, urls[0], tokens[0], second=SecondBot(urls[1], tokens[1], "Discouraged"))


def posted(store: Store) -> str:
    return "\n".join(f"{c.title}\n{c.body}" for n in store.history_nights() for c in history.cards(n))


async def test_two_real_bots(two_bots):
    (ours, theirs), settings = two_bots
    ours.add_item(19019, "Thunderfury")  # something for our bot's decisions
    comp = Companion(settings)
    await asyncio.to_thread(comp.run_once)
    here, there = posted(ours), posted(theirs)
    assert "Wandren Mage" in there and "Snackal Oathbreaker" in there and there.count("The Barrow Deeps") == 1
    assert "Raven" not in there and "Ironoak" not in there and len(theirs.history_nights()) == 1
    assert "Raven Blackcrow" in here and "Ironoak Breastplate" in here and "Wandren" not in here
    assert theirs.decisions()["items"] == {}
    # What the game loads is our bot's.
    written = load_file(decisions.addon_dir(settings.wow_dir) / "Decisions.lua")["NoctisLootDecisions"]
    assert written["at"] == ours.decisions()["at"]


async def test_their_bots_trouble_stays_theirs(two_bots, caplog):
    (ours, theirs), settings = two_bots
    down, calls = [True], []

    def upload(url, token, sent):
        calls.append(url)
        if url == settings.second.bot_url and down[0]:
            raise client.BotError("can't reach the bot (test)")
        return client.post_upload(url, token, sent)

    comp = Companion(settings, upload=upload)
    await asyncio.to_thread(comp.run_once)
    assert comp.status.connected and not comp.status.token_refused and comp.status.decisions
    assert "Upload to Discouraged's bot failed" in comp.status.problem and theirs.history_nights() == []
    await asyncio.to_thread(comp.run_once)
    assert calls.count(settings.bot_url) == 1 and "Discouraged" in comp.status.problem  # ours isn't sent again; still told
    down[0] = False
    await asyncio.to_thread(comp.run_once)
    assert comp.status.problem is None and len(theirs.history_nights()) == 1
    # A change in our raids alone isn't news for them; one in theirs is.
    before = calls.count(settings.second.bot_url)
    write(settings.wow_dir, saved(ours_note="Healers first"), tick=60)
    await asyncio.to_thread(comp.run_once)
    assert calls.count(settings.second.bot_url) == before and calls.count(settings.bot_url) == 2
    more = f'{{ ["id"] = 278615, ["at"] = {THEIRS + 5000}, ["src"] = "e3491", ["inst"] = {DEEPS}, ["n"] = 1, ["guild"] = "Discouraged" }},'
    write(settings.wow_dir, saved(extra_ours=more), tick=120)
    await asyncio.to_thread(comp.run_once)
    assert calls.count(settings.second.bot_url) == before + 1


async def test_a_token_their_bot_refuses(two_bots):
    (ours, theirs), settings = two_bots
    settings.second = SecondBot(settings.second.bot_url, "nlc_wrong", "Discouraged")
    calls = []

    def upload(url, token, sent):
        calls.append(url)
        return client.post_upload(url, token, sent)

    comp = Companion(settings, upload=upload)
    for _ in range(3):
        await asyncio.to_thread(comp.run_once)
    assert calls.count(settings.second.bot_url) == 1  # not again and again
    assert comp.status.connected and not comp.status.token_refused and "Discouraged's bot didn't accept" in comp.status.problem
    settings.second = SecondBot(settings.second.bot_url, theirs.issue_token("discord:1", "Kadmai"), "Discouraged")
    await asyncio.to_thread(comp.upload_second, True)  # Upload now
    assert comp.status.problem is None and len(theirs.history_nights()) == 1


async def test_without_one_or_half_filled_in_nothing_is_sent(two_bots):
    (_, theirs), settings = two_bots
    calls = []

    def upload(url, token, sent):
        calls.append(url)
        return client.post_upload(url, token, sent)

    whole = settings.second
    for second, line in ((None, None), (SecondBot(whole.bot_url, "", "Discouraged"), "isn't filled in"),
                         (SecondBot(whole.bot_url, whole.token, ""), "isn't filled in")):
        settings.second = second
        comp = Companion(settings, upload=upload)
        await asyncio.to_thread(comp.run_once)
        assert comp.second_line() is None if line is None else line in comp.second_line()
    assert set(calls) == {settings.bot_url} and theirs.history_nights() == []
