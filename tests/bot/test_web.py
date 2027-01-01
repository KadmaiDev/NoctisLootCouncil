"""The loot page's web layer (bot/web.py): what a raider and an officer are shown and may do."""
from __future__ import annotations

import pytest
from aiohttp import web

from bot import bis, importer
from bot.iteminfo import FOREVER, ItemInfo
from bot.revealed import Revealed
from bot.web import HEADERS, Site, Viewer, _settle_raids, add_routes

RAIDER = Viewer(50, "Bibble")
OFFICERS = [Viewer(1, "Seren", officer=True), Viewer(2, "Doran", officer=True), Viewer(3, "Kadmai", officer=True)]
PEOPLE = {str(v.user_id): v for v in [RAIDER, *OFFICERS]}

GLOVES, EYE, CLOAK, STAFF = 278205, 278419, 278270, 278229
JPEG = b"\xff\xd8\xff\xe0" + b"0" * 20


def as_(viewer: Viewer) -> dict:
    return {"X-As": str(viewer.user_id)}


@pytest.fixture
def listed(store):
    """Three items on the list, one of which has dropped for us, and two seen by other players."""
    store.add_item(GLOVES, "Longwatch Handguards", quality=4, origin=importer.REVEALED)
    store.save_item_info(GLOVES, ItemInfo(found=True, env=FOREVER, name="Longwatch Handguards", quality=4,
                                          icon="inv_gauntlets_26", slot="Hands · Mail", zone="Hyjal Summit",
                                          boss="Bandalar, Summit Guardian", material=False,
                                          stats="Item Level 65 · Binds when picked up\n260 Armor\n+27 Agility"))
    store.save_icon_image("inv_gauntlets_26", JPEG)
    store.add_item(CLOAK, "Decayer's Drape", quality=4, origin=importer.REVEALED)
    store.save_item_info(CLOAK, ItemInfo(found=True, env=FOREVER, name="Decayer's Drape", quality=4, slot="Back",
                                         boss="Ancient of Decay", material=False))
    store.add_item(EYE, "Old Gloomlurker Eye", slot="Trinket", source="Hyjal Summit, Ancient of Decay", quality=4)
    store.conn.execute("INSERT INTO drops(item_id, src, at, n) VALUES(?, 'e3344', ?, 2)", (EYE, store.now() - 3600))
    store.conn.commit()
    found = [Revealed(STAFF, "Soulrip Staff", 4, 65, "Two-Hand"), Revealed(17078, "Sapphiron Drape", 4, 65, "Back")]
    store.note_revealed(found)
    store.save_item_info(STAFF, ItemInfo(found=True, env=FOREVER, name="Soulrip Staff", quality=4,
                                         slot="Two-Hand · Staff", zone="Hyjal Summit", boss="Kathris", material=False))
    store.save_item_info(17078, ItemInfo(found=True, env=FOREVER, name="Sapphiron Drape", quality=4, slot="Back",
                                         boss="Onyxia", material=False))
    for n, item in enumerate(found):
        store.revealed_shown([item.item_id], 900, 9000 + n)
    return store


@pytest.fixture
async def page(aiohttp_client, listed):
    async def viewer_of(request: web.Request) -> Viewer | None:
        return PEOPLE.get(request.headers.get("X-As", ""))

    changed: list[int] = []
    answered: list[tuple[int, int]] = []
    app = web.Application()
    add_routes(app, Site(listed, viewer_of, raids=("Hyjal Summit", "Onyxia's Lair"), changed=changed.append,
                         answered=lambda channel, message: answered.append((channel, message))))
    client = await aiohttp_client(app)
    client.changed, client.answered, client.store = changed, answered, listed
    return client


async def items(page, viewer: Viewer) -> dict[int, dict]:
    r = await page.get("/loot/api/items", headers=as_(viewer))
    assert r.status == 200
    return {i["id"]: i for i in (await r.json())["items"]}


async def test_the_pages_files_are_public_and_the_list_is_not(page):
    for name, kind in (("", "text/html"), ("loot.css", "text/css"), ("loot.js", "text/javascript"),
                       ("owl.png", "image/png"), ("Philosopher-Bold.ttf", "font/ttf")):
        r = await page.get("/loot/" + name)
        assert r.status == 200 and r.content_type == kind, name
        assert r.headers["Content-Security-Policy"] == HEADERS["Content-Security-Policy"]
        assert r.headers["X-Content-Type-Options"] == "nosniff"
    r = await page.get("/loot", allow_redirects=False)
    assert r.status == 308 and r.headers["Location"] == "/loot/"
    for path in ("/loot/api/items", "/loot/icon/inv_gauntlets_26.jpg"):
        r = await page.get(path)
        assert r.status == 401 and "Content-Security-Policy" in r.headers, path
    r = await page.post(f"/loot/api/items/{GLOVES}/suggest", json={})
    assert r.status == 401
    assert (await page.get("/loot/loot.py")).status == 404 and (await page.get("/loot/../bot/web.py")).status == 404


async def test_the_page_loads_nothing_from_elsewhere(page):
    html = await (await page.get("/loot/")).text()
    script = await (await page.get("/loot/loot.js")).text()
    assert "http://" not in html and "https://" not in html and "<style" not in html and "onclick" not in html
    assert "innerHTML" not in script and "eval(" not in script and "https://" not in script


async def test_a_raider_sees_the_list_without_the_officers_part(page):
    r = await page.get("/loot/api/items", headers=as_(RAIDER))
    body = await r.json()
    assert r.headers["Cache-Control"] == "no-store"
    assert body["viewer"] == {"name": "Bibble", "officer": False} and body["preview"] is False
    assert "seen" not in body and "raids" not in body
    rows = {i["id"]: i for i in body["items"]}
    gloves = rows[GLOVES]
    assert gloves["name"] == "Longwatch Handguards" and gloves["quality"] == 4
    assert (gloves["slot"], gloves["type"], gloves["kind"]) == ("Hands", "Mail", "Hands · Mail")
    assert gloves["classes"] == ["Hunter", "Paladin", "Shaman", "Warrior"] and gloves["own"] == ["Hunter", "Shaman"]
    assert (gloves["raid"], gloves["boss"]) == ("Hyjal Summit", "Bandalar, Summit Guardian")
    # No whole tooltip kept for it yet: one is put together from what is.
    assert gloves["tip"] == [{"t": "Longwatch Handguards", "c": "q4"}, {"t": "Item Level 65", "c": "q"},
                             {"t": "Binds when picked up"}, {"t": "Hands", "r": "Mail"}, {"t": "260 Armor"},
                             {"t": "+27 Agility"}]
    assert rows[EYE]["tip"] == [{"t": "Old Gloomlurker Eye", "c": "q4"}, {"t": "Trinket"}]
    assert gloves["url"] == "https://www.wowhead.com/forever/item=278205/longwatch-handguards"
    assert gloves["icon"] == "inv_gauntlets_26"
    assert gloves["dropped"] is False and gloves["found"] == "seen in game by other players"
    assert gloves["handling"] is None and gloves["suggestions"] == 0 and gloves["suggested"] is False
    for hidden in ("council", "roll", "vote", "suggested_by", "priority_by"):
        assert hidden not in gloves
    eye = rows[EYE]
    assert eye["dropped"] is True and eye["drops"] == 2 and eye["last"] == "Mon 26 Oct" and eye["found"] is None
    assert (eye["raid"], eye["boss"]) == ("Hyjal Summit", "Ancient of Decay")
    # Wowhead knows the cloak's boss and not its raid; another item of that boss says which raid.
    assert (rows[CLOAK]["raid"], rows[CLOAK]["boss"]) == ("Hyjal Summit", "Ancient of Decay")
    assert rows[CLOAK]["classes"] == body["classes"] and rows[CLOAK]["icon"] is None


async def test_a_raider_suggests_an_item_and_takes_it_back(page):
    r = await page.post(f"/loot/api/items/{GLOVES}/suggest", json={}, headers=as_(RAIDER))
    row = (await r.json())["item"]
    assert r.status == 200 and row["suggested"] is True and row["suggestions"] == 1
    assert page.changed == [GLOVES]
    assert (await items(page, OFFICERS[0]))[GLOVES]["suggested_by"] == ["Bibble"]
    assert (await items(page, OFFICERS[0]))[GLOVES]["suggested"] is False  # the officer's own didn't
    r = await page.post(f"/loot/api/items/{GLOVES}/suggest", json={}, headers=as_(RAIDER))
    assert (await r.json())["item"]["suggestions"] == 0
    r = await page.post("/loot/api/items/999/suggest", json={}, headers=as_(RAIDER))
    assert r.status == 404


async def test_only_officers_vote_set_priorities_and_answer(page):
    for path, body in ((f"items/{GLOVES}/vote", {"choice": "council"}), (f"items/{GLOVES}/priority", {"text": "x"}),
                       (f"seen/{STAFF}", {"action": "import"})):
        r = await page.post("/loot/api/" + path, json=body, headers=as_(RAIDER))
        assert r.status == 403, path
    assert page.changed == [] and (await items(page, RAIDER))[GLOVES]["priority"] is None


async def test_three_officers_votes_decide_and_the_game_is_told(page):
    for officer in OFFICERS[:2]:
        r = await page.post(f"/loot/api/items/{GLOVES}/vote", json={"choice": "council"}, headers=as_(officer))
        assert (await r.json())["item"]["handling"] is None
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", json={"choice": "council"}, headers=as_(OFFICERS[2]))
    row = (await r.json())["item"]
    assert row["handling"] == "council" and row["council"] == ["Seren", "Doran", "Kadmai"] and row["vote"] == "council"
    assert page.changed == [GLOVES] * 3
    assert page.store.decisions()["items"][str(GLOVES)]["handling"] == "council"
    # A council item takes no more suggestions; a vote changed takes the decision back.
    r = await page.post(f"/loot/api/items/{GLOVES}/suggest", json={}, headers=as_(RAIDER))
    assert r.status == 409
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", json={"choice": "roll"}, headers=as_(OFFICERS[0]))
    row = (await r.json())["item"]
    assert row["handling"] is None and row["roll"] == ["Seren"] and row["vote"] == "roll"
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", json={"choice": "everyone"}, headers=as_(OFFICERS[0]))
    assert r.status == 400


async def test_an_officer_sets_and_clears_a_priority(page):
    r = await page.post(f"/loot/api/items/{EYE}/priority", json={"text": "  Healer   priority " + "x" * 200},
                        headers=as_(OFFICERS[0]))
    row = (await r.json())["item"]
    assert row["priority"].startswith("Healer priority x") and len(row["priority"]) == 100
    assert row["priority_by"] == "Seren"
    assert (await items(page, RAIDER))[EYE]["priority"] == row["priority"]
    r = await page.post(f"/loot/api/items/{EYE}/priority", json={"text": ""}, headers=as_(OFFICERS[0]))
    assert (await r.json())["item"]["priority"] is None
    r = await page.post(f"/loot/api/items/{EYE}/priority", json={"text": 5}, headers=as_(OFFICERS[0]))
    assert r.status == 400


async def test_only_the_page_itself_may_change_things(page):
    headers = as_(OFFICERS[0])
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", json={"choice": "roll"},
                        headers={**headers, "Origin": "https://elsewhere.example"})
    assert r.status == 403
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", data={"choice": "roll"}, headers=headers)  # a form
    assert r.status == 415
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", data=b"[1]", headers={**headers, "Content-Type": "application/json"})
    assert r.status == 400
    assert (await items(page, OFFICERS[0]))[GLOVES]["roll"] == [] and page.changed == []
    origin = f"http://{page.host}:{page.port}"
    r = await page.post(f"/loot/api/items/{GLOVES}/vote", json={"choice": "roll"}, headers={**headers, "Origin": origin})
    assert r.status == 200


async def test_officers_answer_the_newly_seen(page):
    body = await (await page.get("/loot/api/items", headers=as_(OFFICERS[0]))).json()
    assert body["raids"] == ["Hyjal Summit", "Onyxia's Lair"]
    seen = {i["id"]: i for i in body["seen"]}
    assert set(seen) == {STAFF, 17078}
    assert (seen[STAFF]["raid"], seen[STAFF]["boss"], seen[STAFF]["level"]) == ("Hyjal Summit", "Kathris", 65)
    assert (seen[17078]["raid"], seen[17078]["boss"], seen[17078]["slot"]) == (None, "Onyxia", "Back")

    # Wowhead places the staff: the officer's raid is beside the point.
    r = await page.post(f"/loot/api/seen/{STAFF}", json={"action": "import", "raid": "Onyxia's Lair"},
                        headers=as_(OFFICERS[0]))
    row = (await r.json())["item"]
    assert r.status == 200 and (row["raid"], row["boss"]) == ("Hyjal Summit", "Kathris")
    assert row["found"] == "seen in game by other players" and row["dropped"] is False
    assert page.changed == [STAFF] and page.answered == [(900, 9000)]
    r = await page.post(f"/loot/api/seen/{STAFF}", json={"action": "skip"}, headers=as_(OFFICERS[1]))
    assert r.status == 404  # the first answer stands

    # Wowhead knows the cloak's boss only: the officer says which raid, and the boss is kept.
    r = await page.post(f"/loot/api/seen/17078", json={"action": "import", "raid": "Molten Core"},
                        headers=as_(OFFICERS[1]))
    assert r.status == 400  # not one of our raids
    r = await page.post(f"/loot/api/seen/17078", json={"action": "import", "raid": "Onyxia's Lair"},
                        headers=as_(OFFICERS[1]))
    row = (await r.json())["item"]
    assert (row["raid"], row["boss"]) == ("Onyxia's Lair", "Onyxia")
    body = await (await page.get("/loot/api/items", headers=as_(OFFICERS[0]))).json()
    assert body["seen"] == [] and {i["id"] for i in body["items"]} == {GLOVES, CLOAK, EYE, STAFF, 17078}


async def test_an_officer_says_where_an_item_drops(page):
    def place(item, viewer=OFFICERS[0], **where):
        return page.post(f"/loot/api/items/{item}/place", json=where, headers=as_(viewer))

    rows = await items(page, OFFICERS[0])
    assert (rows[GLOVES]["raid"], rows[GLOVES]["boss"], rows[GLOVES]["raid_fixed"]) == (
        "Hyjal Summit", "Bandalar, Summit Guardian", False)
    assert "raid_fixed" not in (await items(page, RAIDER))[GLOVES]
    assert (await place(GLOVES, RAIDER, raid="Hyjal Summit", boss="Kathris")).status == 403
    # The officer knows better than Wowhead: theirs is shown from then on.
    r = await place(GLOVES, raid="Hyjal Summit", boss="  Old   Gloomlurker ")
    row = (await r.json())["item"]
    assert r.status == 200 and (row["raid"], row["boss"]) == ("Hyjal Summit", "Old Gloomlurker")
    assert page.changed == [GLOVES] and page.store.item_state(GLOVES).source_text == "Hyjal Summit, Old Gloomlurker"
    # A raid alone, a boss with a comma in its name, and both empty: back to what Wowhead says.
    row = (await (await place(GLOVES, raid="Onyxia's Lair", boss="")).json())["item"]
    assert (row["raid"], row["boss"]) == ("Onyxia's Lair", None)
    row = (await (await place(GLOVES, raid="Hyjal Summit", boss="Bandalar, Summit Guardian")).json())["item"]
    assert (row["raid"], row["boss"]) == ("Hyjal Summit", "Bandalar, Summit Guardian")
    row = (await (await place(GLOVES, raid=None, boss="")).json())["item"]
    assert (row["raid"], row["boss"]) == ("Hyjal Summit", "Bandalar, Summit Guardian")
    assert page.store.conn.execute("SELECT source FROM items WHERE id = ?", (GLOVES,)).fetchone()[0] is None
    # Trash, however it's typed: kept as the game's uploads word it, and "Trash" on the page.
    row = (await (await place(CLOAK, raid="Onyxia's Lair", boss=" TRASH ")).json())["item"]
    assert (row["raid"], row["boss"]) == ("Onyxia's Lair", "Trash")
    assert page.store.item_state(CLOAK).source_text == "Onyxia's Lair, trash"
    # Every raid has trash: one raid's doesn't place another's items.
    rows = [{"boss": "Trash", "raid": "Onyxia's Lair"}, {"boss": "Trash", "raid": None},
            {"boss": "Kathris", "raid": "Hyjal Summit"}, {"boss": "Kathris", "raid": None}]
    _settle_raids(rows)
    assert [r["raid"] for r in rows] == ["Onyxia's Lair", None, "Hyjal Summit", "Hyjal Summit"]
    # Not just anything.
    assert (await place(GLOVES, raid="Molten Core", boss="Lucifron")).status == 400
    r = await place(GLOVES, raid=None, boss="Kathris")
    assert r.status == 400 and "raid" in (await r.json())["error"]
    assert (await place(GLOVES, raid="Hyjal Summit", boss=7)).status == 400
    assert (await place(1, raid="Hyjal Summit", boss="Kathris")).status == 404
    assert len((await (await place(GLOVES, raid="Hyjal Summit", boss="x" * 500)).json())["item"]["boss"]) == 80


async def test_the_raid_the_game_saw_a_drop_in_stays(page):
    store = page.store
    store.conn.execute("INSERT INTO instances(id, name) VALUES(2981, 'Hyjal Summit')")
    store.conn.execute("UPDATE items SET inst = 2981, source = NULL WHERE id = ?", (EYE,))
    store.conn.commit()
    assert (await items(page, OFFICERS[0]))[EYE]["raid_fixed"] is True
    r = await page.post(f"/loot/api/items/{EYE}/place", json={"raid": "Onyxia's Lair", "boss": "Old Gloomlurker"},
                        headers=as_(OFFICERS[0]))
    row = (await r.json())["item"]
    assert r.status == 200 and (row["raid"], row["boss"]) == ("Hyjal Summit", "Old Gloomlurker")
    r = await page.post(f"/loot/api/items/{EYE}/place", json={"raid": None, "boss": "Kathris"}, headers=as_(OFFICERS[0]))
    assert (await r.json())["item"]["boss"] == "Kathris"  # the raid is known: the boss alone will do


async def test_an_officer_names_the_boss_of_a_newly_seen_item(page):
    store = page.store
    store.note_revealed([Revealed(555, "Mystery Band", 4, 65, "Finger")])
    store.revealed_shown([555], 900, 9100)

    def answer(item, **body):
        return page.post(f"/loot/api/seen/{item}", json=dict(body, action="import"), headers=as_(OFFICERS[0]))

    # Wowhead knows nothing of the band: a boss needs its raid, and a refused answer leaves it waiting.
    r = await answer(555, boss="Kathris")
    assert r.status == 400 and "raid" in (await r.json())["error"]
    assert (await answer(555, raid="Hyjal Summit", boss=["Kathris"])).status == 400
    row = (await (await answer(555, raid="Hyjal Summit", boss=" trash ")).json())["item"]
    assert (row["raid"], row["boss"]) == ("Hyjal Summit", "Trash")
    # Wowhead names the cloak's boss: that one is kept, whatever is typed.
    row = (await (await answer(17078, raid="Onyxia's Lair", boss="Somebody Else")).json())["item"]
    assert (row["raid"], row["boss"]) == ("Onyxia's Lair", "Onyxia")
    # Wowhead places the staff entirely: nothing of ours is kept, so what it learns later still shows.
    await answer(STAFF, raid="Onyxia's Lair", boss="Somebody Else")
    assert store.conn.execute("SELECT source FROM items WHERE id = ?", (STAFF,)).fetchone()[0] is None


async def test_not_this_one_leaves_it_off_the_list(page):
    r = await page.post(f"/loot/api/seen/{STAFF}", json={"action": "skip"}, headers=as_(OFFICERS[0]))
    assert r.status == 200 and (await r.json())["item"] is None
    # Its post can go, and the bot hears of it: one fewer waits for the officers.
    assert page.answered == [(900, 9000)] and page.changed == [STAFF]
    assert STAFF not in await items(page, OFFICERS[0])
    r = await page.post(f"/loot/api/seen/{STAFF}", json={"action": "bin"}, headers=as_(OFFICERS[0]))
    assert r.status == 400


async def test_a_newly_seen_item_with_no_post_of_its_own_is_answered_the_same(page):
    """With Discord as notices the newly seen wait on the page alone."""
    store = page.store
    store.note_revealed([Revealed(555, "Mystery Band", 4, 65, "Finger"), Revealed(556, "Not Shown Yet", 4, 65, "Finger")])
    store.show_revealed_on_page(555)
    r = await page.get("/loot/api/items", headers=as_(OFFICERS[0]))
    seen = [s["name"] for s in (await r.json())["seen"]]
    assert "Mystery Band" in seen and "Not Shown Yet" not in seen
    r = await page.post("/loot/api/seen/555", json={"action": "import", "raid": "Hyjal Summit"}, headers=as_(OFFICERS[0]))
    assert r.status == 200 and (await r.json())["item"]["raid"] == "Hyjal Summit"
    assert page.answered == [] and page.changed == [555]  # no post to delete
    r = await page.post("/loot/api/seen/555", json={"action": "skip"}, headers=as_(OFFICERS[1]))
    assert r.status == 404
    assert (await page.post("/loot/api/seen/556", json={"action": "skip"}, headers=as_(OFFICERS[0]))).status == 404


async def test_icons_are_the_bots_own_copies(page):
    r = await page.get("/loot/icon/inv_gauntlets_26.jpg", headers=as_(RAIDER))
    assert r.status == 200 and r.content_type == "image/jpeg" and await r.read() == JPEG
    assert "max-age" in r.headers["Cache-Control"]
    assert (await page.get("/loot/icon/inv_nothing.jpg", headers=as_(RAIDER))).status == 404
    assert (await page.get("/loot/icon/..%2Fx.jpg", headers=as_(RAIDER))).status == 404


async def test_a_priority_set_in_game_is_shown_until_an_officer_sets_one(page):
    store = page.store
    store.conn.execute("UPDATE items SET game_handling = 'council', game_note = 'Warlock priority', game_by = 'Kadmai' "
                       "WHERE id = ?", (EYE,))
    assert (await items(page, RAIDER))[EYE]["priority"] == "Warlock priority"
    row = (await items(page, OFFICERS[0]))[EYE]
    assert (row["priority"], row["own_priority"]) == ("Warlock priority", None)
    assert "own_priority" not in (await items(page, RAIDER))[EYE]
    assert store.decisions()["items"][str(EYE)]["note"] == row["priority"]  # the page and the game agree
    r = await page.post(f"/loot/api/items/{EYE}/priority", json={"text": "Healers"}, headers=as_(OFFICERS[0]))
    row = (await r.json())["item"]
    assert row["priority"] == row["own_priority"] == "Healers"


async def test_each_item_says_which_specs_the_guides_recommend_it_for(page):
    page.store.add_item(278426, "Gloomrunner's Ring", quality=4)
    r = await page.get("/loot/api/items", headers=as_(OFFICERS[0]))
    data = await r.json()
    ring = next(i for i in data["items"] if i["id"] == 278426)
    named = {(data["specs"][e[0]]["cls"], data["specs"][e[0]]["name"]): e[1] for e in ring["bis"]}
    assert named[("Hunter", "Marksmanship")] == "b" and named[("Rogue", "Assassination")] == "g"
    assert len(data["specs"]) == 28 and data["bis_date"]
    assert next(i for i in data["items"] if i["id"] == GLOVES)["bis"] == bis.of(GLOVES)
    assert all("bis" in i for i in data["seen"])
    assert bis.of(1) == []
