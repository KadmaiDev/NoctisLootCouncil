import dataclasses
import json

from bot import iteminfo, render
from bot.iteminfo import CLASSIC, FOREVER, ItemInfo
from bot.db import connect
from bot.store import Store
from bot.upload import parse_upload

from .conftest import TZ, link, sample_body

# What nether.wowhead.com/forever/tooltip/item/873 answers (shortened).
STAFF = {
    "name": "Staff of Jordan", "quality": 4, "icon": "inv_staff_13",
    "tooltip": '<table><tr><td><!--nstart--><b class="q4">Staff of Jordan</b><!--nend--><span class="q"><br>'
               'Item Level <!--ilvl-->40</span><!--bo--><br>Binds when equipped<table width="100%"><tr>'
               '<td>Two-Hand</td><th><!--scstart2:10--><span class="q1">Staff</span><!--scend--></th></tr></table>'
               '<!--rf--><table width="100%"><tr>\n    <td><span><!--dmg-->88 - 133 Damage</span></td>\n'
               '    <th>Speed <!--spd-->3.70</th>\n</tr></table></td></tr></table>',
}
GLOVES = {"name": "Felheart Gloves", "quality": 4, "icon": "inv_gauntlets_19",
          "tooltip": '<table width="100%"><tr><td>Hands</td><th><span class="q1">Cloth</span></th></tr></table>'}


def test_parse_takes_quality_from_forever_only():
    assert iteminfo.parse(STAFF, FOREVER) == ItemInfo(
        found=True, env=FOREVER, name="Staff of Jordan", quality=4, icon="inv_staff_13", slot="Two-Hand · Staff",
        stats="Item Level 40 · Binds when equipped\n88 - 133 Damage · Speed 3.70",
        tooltip=iteminfo.tooltip_json(STAFF["tooltip"]))
    gloves = iteminfo.parse(GLOVES, CLASSIC)
    assert gloves.quality is None and gloves.stats == ""  # Classic's may be Season of Discovery's
    assert iteminfo.parse({"name": "Ring", "icon": "../evil"}, FOREVER).icon is None


# What nether.wowhead.com/forever/tooltip/item/278208 answers: a trinket with a use.
SEED = ('<table><tr><td><!--nstart--><b class="q4">Seed of Eternity</b><!--nend--><!--ndstart--><!--ndend-->'
        '<span class="q"><br>Item Level <!--ilvl-->65</span><!--bo--><br>Binds when picked up<br>Unique-Equipped'
        '<!--ue--><!--ue--><table width="100%"><tr><td>Trinket</td><th><!--scstart4:-4--><span class="q1"></span>'
        '<!--scend--></th></tr></table><!--rf--><span><!--amr-->529 Armor</span><br><span><!--stat7-->+10 Stamina'
        '</span><!--ebstats--><!--rs--><!--e--><!--ps--><br>Durability 120 / 120</td></tr></table><table><tr><td>'
        'Requires Level <!--rlvl-->60<br><!--rr--><span class="q2">Equip: Increased Defense +<!--rtg12-->10.</span>'
        '<br><br><!--useText:0:1--><span id="useText1" class="q2">Use: <!--useEffect:0:1--><a href="/forever/'
        'spell=1308118/seed-of-eternity" class="q2">Increases healing received by up to 252 for 20 sec.</a> '
        '(6 Min Cooldown)<!--useEffect:1--></span><!--useText:1--><!--itemEffects:1--><br><!--pvpEquip-->'
        '<div class="whtt-sellprice">Sell Price: <span class="moneygold">3</span> <span class="moneysilver">53'
        '</span></div><div class="whtt-extra whtt-droppedby">Dropped by: Bandalar &amp; friends</div></td></tr>'
        '</table><!--i?278208:1:60:60-->')


def test_the_tooltip_becomes_lines_of_stats_a_number_each():
    assert iteminfo.parse_stats(SEED) == (
        "Item Level 65 · Binds when picked up · Unique-Equipped\n"
        "529 Armor\n"
        "+10 Stamina\n"
        "Equip: Increased Defense +10.\n"
        "Use: Increases healing received by up to 252 for 20 sec. (6 Min Cooldown)")
    # No slot (a token): what kind of thing it is, and its text.
    token = ('<table><tr><td><b class="q1">Token of the Wild King</b><span class="q"><br>Item Level 60</span><br>'
             'Quest Item<br>Unique<br><span class="q">&quot;A crude *necklace*.&quot;</span></td></tr></table>')
    assert iteminfo.parse_stats(token) == 'Item Level 60 · Quest Item · Unique · "A crude *necklace*."'
    assert iteminfo.parse_stats("") == "" and iteminfo.parse_stats("<table><tr><td><b>Name</b></td></tr></table>") == ""
    assert len(iteminfo.parse_stats("<br>".join("Equip: " + "x" * 400 for _ in range(9)))) <= iteminfo.STATS_MAX


def test_stats_are_on_the_posts_quoted_or_behind_the_spoiler(store):
    store.add_item(278208, "Seed of Eternity")
    store.save_item_info(278208, ItemInfo(found=True, env=FOREVER, name="Seed of Eternity", quality=4,
                                          stats="Item Level 65 · Unique-Equipped\n+10 Stamina\nEquip: *Odd* text."))
    state = store.item_state(278208)
    officer = render.officer_card(state, TZ)
    assert officer.stats_text() == "> Item Level 65 · Unique-Equipped\n> +10 Stamina\n> Equip: \\*Odd\\* text."
    assert officer.text().split("\n")[2] == "> Item Level 65 · Unique-Equipped"  # under the heading
    public = render.items_card(state, TZ)  # not dropped for us: hidden with the rest
    assert public.stats_text() == "||Item Level 65 · Unique-Equipped\n+10 Stamina\nEquip: \\*Odd\\* text.||"
    assert render.officer_card(dataclasses.replace(state, stats=""), TZ).stats_text() == ""


# A cloak's tooltip (shortened): the slot is a row of one column.
CLOAK = ('<table><tr><td><!--nstart--><b class="q4">Decayer\'s Drape</b><!--nend--><span class="q"><br>Item Level '
         '<!--ilvl-->65</span><!--bo--><br>Binds when picked up<table width="100%"><tr><td>Back</td></tr></table>'
         '<!--rf--><span><!--amr-->50 Armor</span><br><span><!--stat7-->+8 Stamina</span></td></tr></table><table>'
         '<tr><td>Requires Level <!--rlvl-->60<br><span class="q2">Equip: Improves your chance to hit by 1.0%.</span>'
         '</td></tr></table>')


def test_a_cloaks_slot_is_read_though_it_names_no_type():
    info = iteminfo.parse({"name": "Decayer's Drape", "quality": 4, "icon": "inv_misc_cape_01", "tooltip": CLOAK},
                          FOREVER)
    assert info.slot == "Back"
    assert info.stats == ("Item Level 65 · Binds when picked up\n50 Armor\n+8 Stamina\n"
                          "Equip: Improves your chance to hit by 1.0%.")


def test_items_read_without_a_slot_are_asked_about_once_more(tmp_path):
    conn = connect(tmp_path / "old.db")
    store = Store(conn, TZ, votes_to_decide=3)
    store.add_item(278270, "Decayer's Drape")
    store.save_item_info(278270, ItemInfo(found=True, env=FOREVER, name="Decayer's Drape", material=False,
                                          stats="Item Level 65 · Binds when picked up · Back · 50 Armor"))
    store.add_item(873, "Staff of Jordan")
    store.save_item_info(873, ItemInfo(found=True, env=FOREVER, name="Staff of Jordan", slot="Two-Hand · Staff",
                                       material=False, stats="Item Level 40"))
    assert store.items_to_look_up() == []
    conn.execute("DELETE FROM meta WHERE key = 'slot_rows'")  # as the database was on 12 Dec 2026
    conn.commit()
    conn.close()
    store = Store(connect(tmp_path / "old.db"), TZ, votes_to_decide=3)
    assert store.items_to_look_up() == [278270]  # the one whose slot was read isn't
    store.save_item_info(278270, iteminfo.parse({"name": "Decayer's Drape", "quality": 4, "tooltip": CLOAK}, FOREVER))
    store.conn.close()
    store = Store(connect(tmp_path / "old.db"), TZ, votes_to_decide=3)
    assert store.item_state(278270).slot == "Back" and store.items_to_look_up() == []
    store.conn.close()


def test_stats_kept_several_to_a_line_are_forgotten_once(tmp_path):
    conn = connect(tmp_path / "old.db")
    store = Store(conn, TZ, votes_to_decide=3)
    store.add_item(873, "Staff of Jordan", source="Stratholme")
    store.save_item_info(873, ItemInfo(found=True, env=FOREVER, name="Staff of Jordan",
                                       stats="Item Level 40\n88 - 133 Damage · Speed 3.70 · +20 Intellect"))
    store.add_item(5, "Token")
    store.save_item_info(5, ItemInfo(found=True, env=FOREVER, name="Token"))
    conn.execute("DELETE FROM meta WHERE key = 'stats_lines'")  # as the database was on 10 Dec 2026
    conn.commit()
    conn.close()
    store = Store(connect(tmp_path / "old.db"), TZ, votes_to_decide=3)
    assert store.item_state(873).stats == "" and store.items_to_look_up() == [873]  # the one without any isn't
    store.save_item_info(873, iteminfo.parse(STAFF, FOREVER))
    store.conn.close()
    store = Store(connect(tmp_path / "old.db"), TZ, votes_to_decide=3)
    assert store.item_state(873).stats.splitlines()[1] == "88 - 133 Damage · Speed 3.70"
    assert store.items_to_look_up() == []
    store.conn.close()


SET_PIECE = ('<table><tr><td><b class="q4">Helm of Might</b><span class="q"><br>Item Level <!--ilvl-->66</span><br>'
             'Binds when picked up<table width="100%"><tr><td>Head</td><th><span class="q1">Plate</span></th></tr>'
             '</table><span><!--amr-->608 Armor</span><br>Durability 100 / 100<div class="wowhead-tooltip-item-classes">'
             'Classes: <a href="/classic/class=1/warrior" class="c1">Warrior</a></div></td></tr></table><table><tr><td>'
             'Requires Level 60<br><span class="q2">Equip: <a href="/x" class="q2">Increased Defense +7.</a></span>'
             '<br /><br /><span class="q"><a href="/classic/item-set=209/battlegear-of-might" class="q">Battlegear of '
             'Might</a> (0/8)</span><div class="q0 indent"><span><a href="/a">Belt of Might</a></span><br /><span>'
             '<a href="/b">Helm of Might</a></span></div><br /><span class="q0"><span>(3) Set : <a href="/c">More '
             'block.</a></span><br /><span>(5) Set : <a href="/d">More &lt;rage&gt;.</a></span></span><br>'
             '<div class="whtt-sellprice">Sell Price: <span class="moneygold">2</span> <span class="moneysilver">71'
             '</span> <span class="moneycopper">70</span></div><script>alert(1)</script></td></tr></table>')
WEAPON = ('<table><tr><td><b class="q5">Thunderfury</b><span class="q"><br>Item Level 80</span><br>Unique'
          '<table width="100%"><tr><td>One-Hand</td><th><span class="q1">Sword</span></th></tr></table>'
          '<table width="100%"><tr>\n    <td><span><!--dmg-->44 - 115 Damage</span></td>\n    <th>Speed <!--spd-->1.90'
          '</th>\n</tr></table><!--dps-->(41.84 damage per second)<br><span>+5 Agility</span></td></tr></table>')


def test_the_whole_tooltip_is_kept_as_the_games_lines():
    assert iteminfo.parse_tooltip(SEED) == [
        {"t": "Seed of Eternity", "c": "q4"}, {"t": "Item Level 65", "c": "q"}, {"t": "Binds when picked up"},
        {"t": "Unique-Equipped"}, {"t": "Trinket"}, {"t": "529 Armor"}, {"t": "+10 Stamina"},
        {"t": "Durability 120 / 120"}, {"t": "Requires Level 60"},
        {"t": "Equip: Increased Defense +10.", "c": "q2"},
        {"t": "Use: Increases healing received by up to 252 for 20 sec. (6 Min Cooldown)", "c": "q2"},
        {"t": "Sell Price:", "m": [3, 53, 0]}]  # and not Wowhead's own "Dropped by" note
    # Two-column rows keep their sides: the slot and the type, a weapon's damage and its speed.
    assert iteminfo.parse_tooltip(WEAPON)[3:] == [
        {"t": "One-Hand", "r": "Sword"}, {"t": "44 - 115 Damage", "r": "Speed 1.90"},
        {"t": "(41.84 damage per second)"}, {"t": "+5 Agility"}]
    # A set: its name after a gap, its pieces indented and grey, its bonuses after another gap.
    lines = iteminfo.parse_tooltip(SET_PIECE)
    assert lines[6:] == [
        {"t": "Classes: Warrior"}, {"t": "Requires Level 60"}, {"t": "Equip: Increased Defense +7.", "c": "q2"},
        {"t": "Battlegear of Might (0/8)", "c": "q", "g": 1},
        {"t": "Belt of Might", "c": "q0", "i": 1}, {"t": "Helm of Might", "c": "q0", "i": 1},
        {"t": "(3) Set: More block.", "c": "q0", "g": 1}, {"t": "(5) Set: More <rage>.", "c": "q0"},
        {"t": "Sell Price:", "m": [2, 71, 70]}]  # text only: a script's isn't, and no markup is kept
    assert iteminfo.parse_tooltip("") == [] and iteminfo.tooltip_json("") == ""
    long = iteminfo.parse_tooltip("<br>".join("x" * 900 for _ in range(200)))
    assert len(long) == iteminfo.TIP_LINES and all(len(line["t"]) == iteminfo.TIP_TEXT for line in long)
    info = iteminfo.parse({"name": "Seed of Eternity", "quality": 4, "icon": "x", "tooltip": SEED}, FOREVER)
    assert json.loads(info.tooltip) == iteminfo.parse_tooltip(SEED)
    assert iteminfo.parse({"name": "Seed", "icon": "x", "tooltip": SEED}, CLASSIC).tooltip == ""


def test_items_looked_up_before_the_tooltip_was_kept_are_asked_about_again(store):
    store.add_item(873, "Staff of Jordan", source="Stratholme")
    store.save_item_info(873, iteminfo.parse(STAFF, FOREVER))
    assert store.items_to_look_up() == [] and json.loads(store.item_state(873).tooltip)[0]["t"] == "Staff of Jordan"
    store.conn.execute("UPDATE item_info SET tooltip = NULL")  # as a database from before the column has them
    assert store.items_to_look_up() == [873] and store.item_state(873).tooltip == ""
    store.save_item_info(873, ItemInfo(found=True, env=FOREVER, name="Staff of Jordan"))  # none: asked once
    assert store.items_to_look_up() == []


def test_items_looked_up_before_stats_were_kept_are_asked_about_again(store):
    store.add_item(873, "Staff of Jordan", source="Stratholme")
    store.save_item_info(873, iteminfo.parse(STAFF, FOREVER))
    store.add_item(16805, "Felheart Gloves", source="Molten Core")
    store.save_item_info(16805, iteminfo.parse(GLOVES, CLASSIC))
    assert store.items_to_look_up() == []
    store.conn.execute("UPDATE item_info SET stats = NULL")  # as a database from before the column has them
    assert store.items_to_look_up() == [873]  # Classic's has no stats to wait for
    store.save_item_info(873, ItemInfo(found=True, env=FOREVER, name="Staff of Jordan"))  # none: asked once
    assert store.items_to_look_up() == []


def test_urls():
    assert iteminfo.icon_url("inv_staff_13") == "https://wow.zamimg.com/images/wow/icons/large/inv_staff_13.jpg"
    assert iteminfo.page_url(873, "Staff of Jordan") == "https://www.wowhead.com/forever/item=873/staff-of-jordan"
    assert iteminfo.page_url(17076, "Bonereaver's Edge", CLASSIC) == \
        "https://www.wowhead.com/classic/item=17076/bonereavers-edge"
    assert iteminfo.slug("Sulfuras, Hand of Ragnaros") == "sulfuras-hand-of-ragnaros"


class FakeResponse:
    def __init__(self, status, data=None):
        self.status, self.data = status, data

    async def __aenter__(self):
        return self

    async def __aexit__(self, *exc):
        return False

    async def json(self, content_type=None):
        return self.data

    @property
    def content(self):
        data = self.data

        class Body:
            async def iter_chunked(self, size):
                yield data.encode()
        return Body()


class FakeSession:
    def __init__(self, pages):
        self.pages, self.asked = pages, []

    def get(self, url, timeout=None):
        self.asked.append(url)
        return FakeResponse(*self.pages.get(url, (404, {"error": "Entity not found"})))


async def test_fetch_asks_forever_then_classic():
    forever = iteminfo.TOOLTIP_URL.format(env=FOREVER, id=873)
    classic = iteminfo.TOOLTIP_URL.format(env=CLASSIC, id=16805)
    session = FakeSession({forever: (200, STAFF), classic: (200, GLOVES)})
    assert (await iteminfo.fetch(session, 873)).env == FOREVER
    assert session.asked == [forever, iteminfo.SOURCE_URL.format(id=873)]  # and where it drops (not known)
    gloves = await iteminfo.fetch(session, 16805)
    assert (gloves.env, gloves.icon, gloves.quality) == (CLASSIC, "inv_gauntlets_19", None)
    assert await iteminfo.fetch(session, 18000) == ItemInfo(found=False)
    assert await iteminfo.fetch(FakeSession({iteminfo.TOOLTIP_URL.format(env=FOREVER, id=1): (503, None)}), 1) is None


# What www.wowhead.com/forever/item=278209&xml answers (shortened).
FEED = ("""<?xml version="1.0" encoding="UTF-8"?><wowhead><item id="278209"><name><![CDATA[Bandalar's Grasp]]></name>
<htmlTooltip><![CDATA[<div class="whtt-extra whtt-droppedby">Dropped by: Bandalar, Summit Guardian</div>]]></htmlTooltip>
<json><![CDATA["classs":2,"id":278209,"level":65,"name":"Bandalar's Grasp","quality":4,"source":[2],"""
        """"sourcemore":[{"n":"Bandalar, Summit Guardian","t":1,"ti":249790,"z":16597}],"subclass":13]]></json>
<jsonEquip><![CDATA["dps":31.54]]></jsonEquip></item></wowhead>""")


def test_the_feed_says_which_items_are_enchanting_materials():
    crystal = '<json><![CDATA["classs":7,"id":20725,"name":"Nexus Crystal","quality":4,"slot":0,"subclass":12]]></json>'
    assert iteminfo.parse_material(crystal) is True
    assert iteminfo.parse_material(FEED) is False  # a weapon
    formula = '<json><![CDATA["classs":9,"id":18259,"subclass":8]]></json>'  # an enchanting formula is a drop
    ore = '<json><![CDATA["classs":7,"id":18562,"subclass":7]]></json>'      # so are other professions' materials
    assert iteminfo.parse_material(formula) is False and iteminfo.parse_material(ore) is False
    for unknown in ("", "<wowhead><error>Item not found!</error></wowhead>", '<json><![CDATA["id":1]]></json>',
                    '<json><![CDATA[not json]]></json>', '<json><![CDATA["classs":true,"subclass":12]]></json>'):
        assert iteminfo.parse_material(unknown) is None


def test_the_feed_says_what_drops_an_item_and_in_which_zone():
    assert iteminfo.parse_source(FEED) == ("Bandalar, Summit Guardian", 16597)
    only_zone = '<json><![CDATA["id":268967,"source":[2],"sourcemore":[{"z":616}]]]></json>'
    assert iteminfo.parse_source(only_zone) == (None, 616)
    quest = '<json><![CDATA["id":1,"sourcemore":[{"n":"A Quest <b>x</b>","t":5,"ti":7}]]]></json>'
    assert iteminfo.parse_source(quest) == (None, None)  # only a creature's name is a boss
    for nothing in ("", "<wowhead><error>Item not found!</error></wowhead>", '<json><![CDATA["id":1]]></json>',
                    '<json><![CDATA[not json]]></json>', '<json><![CDATA["sourcemore":"x"]]></json>',
                    '<json><![CDATA["sourcemore":[1,{"z":true},{"z":-4}]]]></json>'):
        assert iteminfo.parse_source(nothing) == (None, None)
    assert iteminfo.source_text("Hyjal Summit", "Bandalar, Summit Guardian") == "Hyjal Summit, Bandalar, Summit Guardian"
    assert iteminfo.source_text(None, None) is None


async def test_fetch_adds_where_a_forever_item_drops(monkeypatch):
    monkeypatch.setattr(iteminfo, "_zones", {})
    tooltip = iteminfo.TOOLTIP_URL.format(env=FOREVER, id=278209)
    feed, zone = iteminfo.SOURCE_URL.format(id=278209), iteminfo.ZONE_URL.format(id=16597)
    session = FakeSession({tooltip: (200, dict(STAFF, name="Bandalar's Grasp")), feed: (200, FEED),
                           zone: (200, {"name": "Hyjal Summit", "tooltip": "<b>Hyjal Summit</b>"})})
    info = await iteminfo.fetch(session, 278209)
    assert (info.boss, info.zone) == ("Bandalar, Summit Guardian", "Hyjal Summit")
    assert session.asked == [tooltip, feed, zone]
    await iteminfo.fetch(session, 278209)
    assert session.asked[3:] == [tooltip, feed]  # the zone's name is asked for once
    # The feed not answering doesn't cost the item its icon and link.
    down = FakeSession({tooltip: (200, STAFF), feed: (403, "")})
    info = await iteminfo.fetch(down, 278209)
    assert info.found and (info.boss, info.zone) == (None, None)


def test_wowheads_source_shows_until_we_have_our_own(store, clock):
    store.add_item(278209, "Bandalar's Grasp")
    store.save_item_info(278209, ItemInfo(found=True, env=FOREVER, name="Bandalar's Grasp", quality=4,
                                          boss="Bandalar, Summit Guardian", zone="Hyjal Summit"))
    s = store.item_state(278209)
    assert s.source_text == "Hyjal Summit, Bandalar, Summit Guardian" and s.raid == "Hyjal Summit"
    assert store.raid_names() == ["Hyjal Summit"]
    # A later lookup the feed didn't answer keeps what was known.
    store.save_item_info(278209, ItemInfo(found=True, env=FOREVER, name="Bandalar's Grasp", quality=4))
    assert store.item_state(278209).raid == "Hyjal Summit"
    store.add_item(278209, "Bandalar's Grasp", source="Hyjal Summit, first boss")
    s = store.item_state(278209)
    assert s.source_text == "Hyjal Summit, first boss" and s.raid == "Hyjal Summit"


def test_store_asks_again_daily_until_forever_has_it(store, clock):
    for item_id in (873, 16805, 99999):
        store.add_item(item_id, f"Item {item_id}")
    assert store.items_to_look_up() == [873, 16805, 99999]
    store.save_item_info(873, iteminfo.parse(STAFF, FOREVER))
    store.save_item_info(16805, iteminfo.parse(GLOVES, CLASSIC))
    store.save_item_info(99999, ItemInfo(found=False))
    assert store.items_to_look_up() == []
    clock.t += iteminfo.RETRY_SECONDS
    # The staff is in Forever's database, but not where it drops: asked again while it has no source.
    assert store.items_to_look_up() == [873, 16805, 99999]
    # (So is one the feed hasn't said the kind of: whether it's an enchanting material.)
    store.save_item_info(873, dataclasses.replace(iteminfo.parse(STAFF, FOREVER), zone="Stratholme"))
    clock.t += iteminfo.RETRY_SECONDS
    assert store.items_to_look_up() == [873, 16805, 99999]


def test_changed_stats_are_picked_up_and_a_poor_answer_loses_nothing(store, clock):
    def staff(stats):
        return ItemInfo(found=True, env=FOREVER, name="Staff of Jordan", quality=4, slot="Two-Hand · Staff", stats=stats,
                        tooltip=json.dumps([{"t": stats}]), boss="Ras Frostwhisper", zone="Stratholme", material=False)
    store.add_item(873, "Staff of Jordan", source="Stratholme")
    store.save_item_info(873, staff("+20 Intellect"))
    clock.t += iteminfo.RETRY_SECONDS - 1
    assert store.items_to_look_up() == []
    clock.t += 1
    assert store.items_to_look_up() == [873]  # all known, with a source of ours: still asked, once a day
    store.save_item_info(873, staff("+24 Intellect"))
    assert store.item_state(873).stats == "+24 Intellect" and store.items_to_look_up() == []
    for poor in (ItemInfo(found=False), ItemInfo(found=True, env=CLASSIC, name="Staff of Jordan", slot="Off-hand"),
                 ItemInfo(found=True, env=FOREVER, name="Staff of Jordan", quality=4, slot="Two-Hand · Staff")):
        clock.t += iteminfo.RETRY_SECONDS
        store.save_item_info(873, poor)
        s = store.item_state(873)
        assert (s.stats, s.tooltip, s.slot) == ("+24 Intellect", '[{"t": "+24 Intellect"}]', "Two-Hand · Staff")
        assert store.items_to_look_up() == []


def test_epics_waiting_on_the_page_are_asked_about_again_until_answered(store, clock):
    store.conn.execute("INSERT INTO revealed(item_id, name, quality, seen_at, message_id) VALUES(5, 'Seen', 4, 0, -1)")
    store.save_item_info(5, ItemInfo(found=True, env=FOREVER, name="Seen", stats="x", tooltip="[]", zone="Hyjal Summit", material=False))
    assert store.items_to_look_up() == []
    clock.t += iteminfo.RETRY_SECONDS
    assert store.items_to_look_up() == [5]
    store.conn.execute("UPDATE revealed SET outcome = 'skipped'")
    assert store.items_to_look_up() == []


def test_item_state_gets_the_icon_slot_quality_and_link(store):
    store.add_item(873, "Staff of Jordan")
    store.save_item_info(873, iteminfo.parse(STAFF, FOREVER))
    assert store.icons_without_emoji() == ["inv_staff_13"]
    store.save_icon_emoji("inv_staff_13", "<:inv_staff_13:42>")
    s = store.item_state(873)
    assert (s.icon, s.emoji, s.quality, s.slot) == ("inv_staff_13", "<:inv_staff_13:42>", 4, "Two-Hand · Staff")
    assert store.icons_without_emoji() == []
    card = render.officer_card(s, TZ)
    assert card.head() == ("### <:inv_staff_13:42> Staff of Jordan\n"
                           "-# Epic · Two-Hand · Staff · [Wowhead](https://www.wowhead.com/forever/item=873/staff-of-jordan)")
    assert card.colour == 0xA335EE
    # A slot typed in with /loot add wins over Wowhead's.
    store.add_item(873, "Staff of Jordan", slot="Two-Hand · Staff (Forever)")
    assert store.item_state(873).slot == "Two-Hand · Staff (Forever)"


def test_the_games_quality_wins_over_wowheads(store):
    store.add_item(16805, "Felheart Gloves", quality=4)
    store.save_item_info(16805, ItemInfo(found=True, env=FOREVER, name="Felheart Gloves", quality=3))
    assert store.item_state(16805).quality == 3  # Forever's data beats /loot add's guess
    store.conn.execute("UPDATE items SET link = ?, quality = 4 WHERE id = 16805", (link(16805, "Felheart Gloves"),))
    assert store.item_state(16805).quality == 4  # the game's beats both


def test_classic_only_item_links_to_classic(store):
    store.add_item(16805, "Felheart Gloves")
    store.save_item_info(16805, iteminfo.parse(GLOVES, CLASSIC))
    assert render.items_card(store.item_state(16805), TZ).url == \
        "https://www.wowhead.com/classic/item=16805/felheart-gloves"


def test_log_awards_link_to_wowhead(store):
    store.apply_upload(parse_upload(sample_body()), "discord:1", "Kadmai")
    store.save_item_info(16805, iteminfo.parse(GLOVES, CLASSIC))
    store.save_item_info(18000, ItemInfo(found=False))
    urls = {a.item_name: a.url for a in store.log_group("Molten Core", "2026-10-26").awards}
    assert urls == {"Felheart Gloves": "https://www.wowhead.com/classic/item=16805/felheart-gloves",
                    "Sash of the Unseen": None}


def test_unknown_item_has_no_link_or_icon(store):
    store.add_item(99999, "Forever's own")
    store.save_item_info(99999, ItemInfo(found=False))
    card = render.officer_card(store.item_state(99999), TZ)
    assert (card.url, card.emoji) == ("", "")
    assert card.head() == "### Forever's own"
