"""What one officer's game records differently from another's, or takes back, reaching the bot right:
copies of a drop seen in the loot window and in chat, and an award undone, or its winner changed, after it was
uploaded."""
from __future__ import annotations

import time
from zoneinfo import ZoneInfo

import pytest

from bot.db import connect
from bot.store import Store
from bot.upload import parse_upload
from companion import savedfile
from harness.realm import find_luajit

from .helpers import HELM, SASH, companion_pass, token_for

pytestmark = pytest.mark.skipif(find_luajit() is None, reason="LuaJIT not found (set LUAJIT)")


def body_of(player) -> dict:
    """What the companion app on this player's PC uploads."""
    return savedfile.build_upload(savedfile.read_saved_file(player.saved_file))


def test_two_copies_seen_in_the_window_and_in_chat_count_twice_in_either_upload_order(realm, tmp_path):
    r = realm
    r.login()
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(SASH, 4), (SASH, 4)])  # two copies in the loot master's window
    r.wait(60)
    r.give(SASH, r.ilsa)  # everyone sees each copy handed out, a minute apart
    r.wait(60)
    r.give(SASH, r.vespera)
    r.logout()
    lm, seren = body_of(r.lm), body_of(r.seren)
    # The two addons' own records of the same two copies: one entry of two, two entries of one.
    assert [(d["src"], d["n"]) for d in lm["drops"]] == [("e663", 2)]
    assert [(d["src"], d["n"]) for d in seren["drops"]] == [("e663", 1), ("e663", 1)]

    for name, order in (("window first", (lm, seren)), ("chat first", (seren, lm))):
        store = Store(connect(tmp_path / f"{name}.db"), ZoneInfo("Europe/London"))
        for body in (*order, *order):  # and each uploaded again
            store.apply_upload(parse_upload(body), "discord:1", body["uploader"])
            assert store.item_state(18000).drops == 2, name
        store.conn.close()


async def test_an_award_undone_after_its_upload_leaves_the_loot_log(guild, running, realm):
    r = realm
    token = await token_for(guild, guild.officers[2])
    r.login()
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(HELM, 4)])
    r.set_rolls(r.doran, 71)
    r.lm.type("/nlc start " + HELM)
    r.doran.roll()
    r.wait(31)
    assert f"Doran Pike wins {HELM}" in r.said()
    r.logout()  # a /reload: the companion uploads the award and the bot posts it
    await companion_pass(r.lm, running.api_url, token)
    log = guild.channel("loot-log")
    await guild.wait_until(lambda: log.find("Doran Pike"), what="the award in the loot log")

    # It was the wrong winner: the loot master takes it back and rolls the helm again.
    r.login()
    assert [d["who"] for d in r.lm.query("ns.db.log")] == ["Doran Pike"]
    assert r.lm.query("#ns.tonight") == 1 and r.lm.query("ns.CopiesLeft(ns.tonight[1])") == 0  # still listed, and handed out
    r.lm.type("/nlc undo")
    r.set_rolls(r.bran, 50)
    r.lm.type("/nlc start " + HELM)
    r.bran.roll()
    r.wait(31)
    assert [a["who"] for a in r.lm.query("ns.db.log")] == ["Bran Holloway"]
    r.logout()
    await companion_pass(r.lm, running.api_url, token)
    post = await guild.wait_until(lambda: log.find("Bran Holloway"), what="the corrected award")
    await guild.wait_until(lambda: "Doran Pike" not in log.find("Bran Holloway").text, what="the undone award gone")
    assert len(log.posts) == 1 and log.posts[0].id == post.id
    assert [row["who"] for row in running.bot.store.conn.execute("SELECT who FROM awards")] == ["Bran Holloway"]


async def test_a_changed_winner_takes_the_win_along_everywhere(guild, running, realm):
    """The other addons in the raid, the next roll and Discord all go by the new winner."""
    r = realm
    r.clock = int(time.time())
    token = await token_for(guild, guild.officers[2])
    r.login()
    r.kill(663, "Lucifron")
    r.loot(r.lm, [(HELM, 4), (SASH, 4)])
    r.set_rolls(r.doran, 71, 60)
    r.set_rolls(r.vespera, 30, 90)
    r.lm.type("/nlc start " + HELM)
    r.doran.roll()
    r.vespera.roll()
    r.wait(31)
    r.wait(20)
    # Seren's PC has the companion too, and uploads the first winner.
    r.logout(r.seren)
    seren = await token_for(guild, guild.officers[0])
    await companion_pass(r.seren, running.api_url, seren)
    log = guild.channel("loot-log")
    first = await guild.wait_until(lambda: log.find("Doran Pike"), what="the first winner in the loot log")
    r.login()

    r.lm.click("Change winner", near="Helm of Might")
    r.lm.click("Vespera Ashward")
    assert f"{HELM} goes to Vespera Ashward (main spec), not Doran Pike." in r.said()
    r.wait(30)
    for p in (r.lm, r.seren, r.ilsa):
        assert [(a["who"], a["how"]) for a in p.query("ns.db.log")] == [("Vespera Ashward", "ms")], p.name
        assert p.query("ns.WonTonight('vespera ashward')") and not p.query("ns.WonTonight('doran pike')"), p.name

    r.lm.type("/nlc start " + SASH)
    r.doran.roll()
    r.vespera.roll()
    r.wait(31)
    assert f"Doran Pike wins {SASH}" in r.said()  # 60 against 90, but the helm is Vespera's now
    r.wait(20)
    r.logout()
    for p, t in ((r.lm, token), (r.seren, seren)):
        await companion_pass(p, running.api_url, t)
        await guild.wait_until(lambda: "Vespera Ashward" in log.posts[0].text, what="the changed winner")
        rows = running.bot.store.conn.execute("SELECT item_id, who, how FROM awards ORDER BY at").fetchall()
        assert [tuple(row) for row in rows] == [(16866, "Vespera Ashward", "ms"), (18000, "Doran Pike", "ms")]
    assert len(log.posts) == 1 and log.posts[0].id == first.id
