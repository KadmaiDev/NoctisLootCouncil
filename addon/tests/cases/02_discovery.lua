-- Loot discovery: drops seen in raids go into the list, with their boss and a count.

local LUCIFRON, LUCIFRON_NPC = 663, 12118
local CHOKER = wow.link(17109, "Choker of Enlightenment", 4)
local BOOTS = wow.link(18870, "Felheart Gloves", 4)
local BLUE = wow.link(16802, "Blue Trash Ring", 3)
local GREEN = wow.link(16800, "Green Belt", 2)

test("a boss's corpse: its items are listed under the boss, and the corpse is learned", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.wait(20)
    local corpse = wow.npc(LUCIFRON_NPC)
    wow.open({ { CHOKER, 4, corpse }, { BOOTS, 4, corpse }, { GREEN, 2, corpse } })
    local item = ns.db.items[17109]
    eq(item.seen, 1)
    eq(item.from.e663, 1)
    eq(item.q, 4)
    eq(item.inst, 409)
    eq(ns.db.items[16800], nil, "below rare is not recorded")
    eq(ns.db.bossSources["n" .. LUCIFRON_NPC], LUCIFRON)
    eq(ns.db.encounters[LUCIFRON].name, "Lucifron")
    eq(ns.db.instances[409], "Molten Core")
    assert(printed():find("First time seen: " .. CHOKER .. " from Lucifron", 1, true), printed())
end)

test("opening the same window again, or LOOT_READY and LOOT_OPENED both, counts once and tells once", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    local corpse = wow.npc(LUCIFRON_NPC)
    wow.open({ { CHOKER, 4, corpse } })
    wow.close()
    wow.open({ { CHOKER, 4, corpse } })
    eq(ns.db.items[17109].seen, 1)
    local _, told = printed():gsub("First time seen", "")
    eq(told, 1)
end)

test("two copies in the window are two drops; chat lines for them add nothing", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    local corpse = wow.npc(LUCIFRON_NPC)
    wow.open({ { CHOKER, 4, corpse }, { CHOKER, 4, corpse } })
    wow.close()
    wow.receives("Tarnia Moonwhisper", CHOKER)
    wow.receives("Vespera Ashward", CHOKER)
    eq(ns.db.items[17109].seen, 2)
    eq(ns.db.items[17109].from.e663, 2)
end)

test("a later kill is recognised by the corpse alone, even opened long after", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } })
    wow.close()
    wow.wait(7 * 24 * 3600)
    clearPrinted()
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } }) -- no ENCOUNTER_END seen this time
    eq(ns.db.items[17109].seen, 2)
    eq(ns.db.items[17109].from.e663, 2)
    assert(not printed():find("First time seen"), printed())
end)

test("the list carries over to the next session", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } })
    local saved = NoctisLootCouncilDB
    ns = start(saved)
    eq(ns.db.items[17109].seen, 1)
    wow.wait(7 * 24 * 3600)
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } })
    eq(ns.db.items[17109].seen, 2)
end)

test("a known item's decision is shown when it drops", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } })
    wow.type("/nlc council " .. CHOKER .. " Priest priority")
    wow.close()
    clearPrinted()
    wow.wait(3600)
    wow.kill(LUCIFRON, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } })
    assert(printed():find(CHOKER .. ": council item · Priest priority", 1, true), printed())
end)

test("trash loot in a raid is listed without a boss", function()
    local ns = start()
    wow.open({ { BLUE, 3, wow.npc(11666) } })
    local item = ns.db.items[16802]
    eq(item.seen, 1)
    eq(item.from.n11666, 1)
    assert(printed():find("from trash", 1, true), printed())
end)

test("the first corpse after a kill is the boss's; trash opened later is not", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(LUCIFRON_NPC) } })
    wow.close()
    wow.open({ { BLUE, 3, wow.npc(11666) } })
    eq(ns.db.items[16802].from.n11666, 1)
    eq(ns.db.items[16802].from.e663, nil)
    eq(ns.db.bossSources.n11666, nil)
end)

test("a boss's chest is learned like a corpse", function()
    local ns = start()
    wow.kill(671, "Majordomo Executus")
    wow.open({ { CHOKER, 4, wow.object(179703) } })
    eq(ns.db.bossSources.o179703, 671)
    eq(ns.db.items[17109].from.e671, 1)
end)

test("only raids are recorded, unless dungeons are switched on", function()
    local ns = start()
    wow.instance = { "Ragefire Chasm", "party", 1, "Normal", 5, 0, false, 389 }
    wow.open({ { CHOKER, 4, wow.npc(11520) } })
    eq(ns.db.items[17109], nil)
    wow.instance = { "Elwynn Forest", "none", 0, "", 0, 0, false, 0 }
    wow.open({ { CHOKER, 4, wow.npc(100) } })
    eq(ns.db.items[17109], nil)
    wow.type("/nlc dungeons on")
    wow.instance = { "Ragefire Chasm", "party", 1, "Normal", 5, 0, false, 389 }
    wow.open({ { CHOKER, 4, wow.npc(11520) } })
    eq(ns.db.items[17109].seen, 1)
    eq(ns.db.instances[389], "Ragefire Chasm")
end)

test("chat: a receipt after a kill counts as the boss's when the item is new to the list", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.receives("Tarnia Moonwhisper", BOOTS)
    eq(ns.db.items[18870].seen, 1)
    eq(ns.db.items[18870].from.e663, 1)
end)

test("chat: an item known from elsewhere isn't credited to the recent boss", function()
    local ns = start()
    wow.open({ { BLUE, 3, wow.npc(11666) } })
    wow.close()
    wow.kill(LUCIFRON, "Lucifron")
    wow.receives("Tarnia Moonwhisper", BLUE)
    eq(ns.db.items[16802].seen, 1)
    eq(ns.db.items[16802].from.e663, nil)
end)

test("chat: roll and choice lines don't count, and nothing counts long after a kill", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.fire("CHAT_MSG_LOOT", LOOT_ROLL_NEED:format("Tarnia Moonwhisper", BOOTS))
    eq(ns.db.items[18870], nil)
    wow.wait(3600)
    wow.receives("Tarnia Moonwhisper", BOOTS)
    eq(ns.db.items[18870].seen, 0, "listed, but no kill to count it under")
    eq(ns.db.items[18870].from, nil)
end)

test("enchanting materials aren't recorded: a disenchanted drop's crystal is no drop", function()
    local CRYSTAL = wow.link(20725, "Nexus Crystal", 4)
    local ns = start()
    wow.equip[20725] = { "Tradeskill", "Enchanting", "INVTYPE_NON_EQUIP_IGNORE", class = 7, sub = 12 }
    wow.equip[18870] = { "Armor", "Cloth", "INVTYPE_HAND", class = 4, sub = 1 }
    wow.equip[18259] = { "Recipe", "Enchanting", "INVTYPE_NON_EQUIP_IGNORE", class = 9, sub = 8 }
    wow.kill(LUCIFRON, "Lucifron")
    wow.receives("Tarnia Moonwhisper", BOOTS)
    wow.receives("Tarnia Moonwhisper", CRYSTAL) -- the boots, disenchanted
    wow.open({ { CRYSTAL, 4, "Item-4-0-0-0-18870-0000000001" } })
    wow.close()
    eq(ns.db.items[20725], nil)
    eq(#ns.db.drops, 1)
    eq(ns.db.items[18870].seen, 1)
    wow.receives("Tarnia Moonwhisper", wow.link(18259, "Formula: Enchant Weapon - Spell Power", 4))
    eq(ns.db.items[18259].seen, 1, "an enchanting formula is a drop")
end)

test("enchanting materials noted by an older version are forgotten at login, unless decided on", function()
    local CRYSTAL = wow.link(20725, "Nexus Crystal", 4)
    local saved = { items = {
        [20725] = { link = CRYSTAL, q = 4, first = 1, last = 2, seen = 1, from = { e663 = 1 } },
        [274030] = { link = wow.link(274030, "Malleable Essence of Nature", 4), q = 4, first = 1, last = 2, seen = 0, handling = "council" },
        [17109] = { link = CHOKER, q = 4, first = 1, last = 2, seen = 1, from = { e663 = 1 } } },
        drops = { { id = 20725, at = 2, src = "e663", inst = 409, n = 1 }, { id = 17109, at = 2, src = "e663", inst = 409, n = 1 } } }
    wow.saved = saved
    local ns = wow.load(FILES) -- the game knows its items before anyone logs in
    wow.equip[20725] = { "Tradeskill", "Enchanting", "INVTYPE_NON_EQUIP_IGNORE", class = 7, sub = 12 }
    wow.equip[274030] = { "Tradeskill", "Enchanting", "INVTYPE_NON_EQUIP_IGNORE", class = 7, sub = 12 }
    wow.login()
    eq(ns.db.items[20725], nil)
    assert(ns.db.items[274030], "an officer chose how to hand it out: kept")
    assert(ns.db.items[17109])
    eq(#ns.db.drops, 1)
    eq(ns.db.drops[1].id, 17109)
end)

test("chat: the receipt pattern comes from the client's own text, including %1$s forms", function()
    local ns = start()
    local p = ns.ChatPattern("%1$s erhält Beute: %2$s.")
    assert(("Tarnia erhält Beute: " .. BOOTS .. "."):find(p), p)
    assert(not ("Tarnia würfelt: " .. BOOTS):find(p))
end)

test("group loot roll windows count, one per window", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.rolls[1] = { BOOTS, 4 }
    wow.rolls[2] = { BOOTS, 4 }
    wow.fire("START_LOOT_ROLL", 1, 60000)
    wow.fire("START_LOOT_ROLL", 2, 60000)
    wow.receives("Tarnia Moonwhisper", BOOTS)
    eq(ns.db.items[18870].seen, 2)
end)

test("ENCOUNTER_LOOT_RECEIVED names its boss directly", function()
    local ns = start()
    wow.fire("ENCOUNTER_LOOT_RECEIVED", 664, 18870, BOOTS, 1, "Magmadar", "HUNTER")
    eq(ns.db.items[18870].from.e664, 1)
end)

test("quality: the item cache first, then the link's colour, including the newer colour codes", function()
    local ns = start()
    wow.fire("CHAT_MSG_LOOT", LOOT_ITEM:format("Tarnia", "|cnIQ4:|Hitem:20001::::|h[New Epic]|h|r"))
    eq(ns.db.items[20001].q, 4)
    wow.qualities[20002] = 2
    wow.fire("CHAT_MSG_LOOT", LOOT_ITEM:format("Tarnia", wow.link(20002, "Looks Epic", 4)))
    eq(ns.db.items[20002], nil, "the cache says uncommon")
end)

test("secret values are skipped, never looked at", function()
    local ns = start()
    wow.kill(LUCIFRON, "Lucifron")
    wow.fire("CHAT_MSG_LOOT", wow.SECRET)
    wow.open({ { wow.SECRET, 4, wow.npc(LUCIFRON_NPC) }, { CHOKER, 4, wow.SECRET } })
    eq(ns.db.items[17109].seen, 1)
    wow.fire("ENCOUNTER_END", wow.SECRET, "x", 9, 40, 1)
    wow.instance = { wow.SECRET, wow.SECRET, 9, "", 40, 0, false, wow.SECRET }
    wow.open({ { BOOTS, 4, wow.npc(1) } })
    eq(ns.db.items[18870], nil)
end)

test("money in the window is ignored", function()
    local ns = start()
    wow.open({ { money = true }, { CHOKER, 4, wow.npc(5) } })
    eq(ns.db.items[17109].seen, 1)
end)

test("who received a raid drop is noted from loot chat, ours by our own name", function()
    local ns = start()
    local SASH, BLUE, GREEN = wow.link(18000, "Sash of the Unseen", 4), wow.link(17109, "Choker", 3), wow.link(1, "Cloth Scrap", 2)
    wow.raid({ { "Vespera", "Ashward", class = "WARLOCK" } })
    wow.kill(663, "Lucifron")
    wow.receives("Vespera Ashward", SASH)
    wow.fire("CHAT_MSG_LOOT", LOOT_ITEM_SELF:format(BLUE), "", "", "", "", "", 0, 0, "", 0, 1, nil, 0, false, false)
    wow.receives("Vespera Ashward", GREEN)
    wow.receives("Gone Already", SASH)
    eq(#ns.db.got, 3)
    local a, b, c = ns.db.got[1], ns.db.got[2], ns.db.got[3]
    eq(a.id, 18000)
    eq(a.who, "Vespera Ashward")
    eq(a.class, "WARLOCK")
    eq(a.inst, ns.db.drops[1].inst)
    eq(b.id, 17109)
    eq(b.who, "Kadmai Moonwhisper")
    eq(c.who, "Gone Already")
    eq(c.class, nil)
end)

test("a damaged list of who received what is repaired", function()
    local ns = start()
    local db = ns.Repair({ got = { { id = 1, who = "A B", at = 2, class = 5 }, "junk", { id = 1 } } })
    eq(#db.got, 1)
    eq(db.got[1].class, nil)
    eq(#ns.Repair({ got = "x" }).got, 0)
end)

test("a loot window without a readable source is one drop, even read on two frames; the next window is another", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    wow.loot = { { CH, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    wow.wait(0.5)
    wow.fire("LOOT_OPENED", false, false)
    eq(#ns.tonight, 1)
    eq(ns.db.items[17109].seen, 1)
    wow.close()
    wow.wait(60)
    wow.open({ { CH, 4, wow.SECRET } })
    eq(#ns.tonight, 2)
    eq(ns.db.items[17109].seen, 2)
end)

test("a copy whose link only reads on the second look is added to the drop's row", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    local corpse = wow.npc(12118)
    wow.kill(663, "Lucifron")
    wow.loot = { { nil, 4, corpse }, { CH, 4, corpse } }
    wow.fire("LOOT_READY", false)
    eq(ns.tonight[1].n, 1)
    clearPrinted()
    wow.loot[1][1] = CH
    wow.fire("LOOT_OPENED", false, false)
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].n, 2)
    eq(ns.db.items[17109].seen, 2)
    eq(printed(), "", "told once")
end)

test("a slot whose source reads only on the second look is one drop, the boss's", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    local corpse = wow.npc(12118)
    wow.kill(663, "Lucifron")
    wow.loot = { { CH, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    wow.wait(0.5)
    wow.loot[1][3] = corpse
    wow.fire("LOOT_OPENED", false, false)
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].boss, "Lucifron")
    eq(ns.db.items[17109].seen, 1)
    eq(#ns.db.drops, 1)
    eq(ns.db.drops[1].src, "e663")
    eq(ns.db.items[17109].from.e663, 1)
end)

test("a slot whose source reads on the first look but not the second is still one drop, the boss's", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    wow.kill(663, "Lucifron")
    wow.loot = { { CH, 4, wow.npc(12118) } }
    wow.fire("LOOT_READY", false)
    wow.wait(0.5)
    wow.loot[1][3] = wow.SECRET
    wow.fire("LOOT_OPENED", false, false)
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].boss, "Lucifron")
    eq(ns.db.items[17109].seen, 1)
    eq(#ns.db.drops, 1)
    eq(ns.db.items[17109].from.e663, 1)
end)

test("a drop seen in chat, then in a window whose source reads only on the second look, is one drop", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    wow.kill(663, "Lucifron")
    wow.receives("Tarnia Moonwhisper", CH)
    eq(ns.db.items[17109].seen, 1)
    wow.loot = { { CH, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    wow.wait(0.5)
    wow.loot[1][3] = wow.npc(12118)
    wow.fire("LOOT_OPENED", false, false)
    eq(ns.db.items[17109].seen, 1)
    eq(ns.db.items[17109].from.e663, 1)
    eq(#ns.db.drops, 1)
    eq(#ns.tonight, 1)
end)

test("one copy in chat, two in a window resolved late, is two drops", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    wow.kill(663, "Lucifron")
    wow.receives("Tarnia Moonwhisper", CH)
    wow.loot = { { CH, 4, wow.SECRET }, { CH, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    wow.wait(0.5)
    local corpse = wow.npc(12118)
    wow.loot[1][3], wow.loot[2][3] = corpse, corpse
    wow.fire("LOOT_OPENED", false, false)
    local copies = 0
    for _, d in ipairs(ns.db.drops) do copies = copies + d.n end
    eq(copies, 2)
    eq(ns.db.items[17109].seen, 2)
    eq(ns.db.items[17109].from.e663, 2)
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].n, 2)
end)

test("whose raid it was goes with each drop, receipt and award: most of the raid's guild, else its leader's", function()
    local LINK = wow.link(18000, "Sash of the Unseen", 4)
    -- guilds: the others' (the player's own is Noctis); leads: which of them leads, 0 for us.
    local function raidOf(guilds, leads)
        local ns = start()
        local others = {}
        for i, guild in ipairs(guilds) do
            others[i] = { "Raider", "Number" .. string.char(96 + i), class = "MAGE", guild = guild, leader = i == leads }
        end
        wow.raid(others)
        wow.leader = leads == 0
        return ns
    end
    local D = "Discouraged"
    eq(raidOf({ D, D, D }, 1).RaidGuild(), D)
    eq(raidOf({ D, D, D }, 0).RaidGuild(), D, "we lead, in their raid")
    eq(raidOf({ "Noctis", "Noctis", D }, 3).RaidGuild(), "Noctis", "a guest leads")
    eq(raidOf({ D, "Third", D }, 2).RaidGuild(), "Third", "no guild has most of it")
    eq(raidOf({ D, false, false }, 2).RaidGuild(), nil, "nor has its leader a guild")
    eq(start().RaidGuild(), nil, "on our own")

    local ns = raidOf({ D, D, D }, 0)
    wow.kill(663, "Lucifron")
    wow.open({ { LINK, 4, wow.npc(12118) } })
    wow.close()
    wow.fire("CHAT_MSG_LOOT", "Raider Numbera receives loot: " .. LINK .. ".")
    ns.LogAward({ id = 18000, link = LINK, who = "Raider Numbera", how = "ms" }, "raid2")
    eq(ns.db.drops[1].guild, D)
    eq(ns.db.got[1].guild, D)
    eq(ns.db.log[1].guild, D)
end)

test("an award and a receipt keep the guild of their drop, though the raid has changed since", function()
    local LINK = wow.link(18000, "Sash of the Unseen", 4)
    local function guest(first, guild, leader) return { first, "Guest", class = "MAGE", guild = guild, leader = leader } end
    for _, case in ipairs({ { "Noctis", "Discouraged" }, { "Discouraged", "Noctis" } }) do
        local whose, later = case[1], case[2]
        local ns = start()
        wow.raid({ guest("Ann", whose), guest("Bea", whose), guest("Cal", whose), guest("Dee", later, true) })
        wow.kill(663, "Lucifron")
        wow.open({ { LINK, 4, wow.npc(12118) } })
        wow.close()
        eq(ns.tonight[1].guild, whose)
        wow.raid({ guest("Ann", whose), guest("Dee", later, true), guest("Eve", later), guest("Fay", later) })
        eq(ns.RaidGuild(), later)
        wow.fire("CHAT_MSG_LOOT", "Ann Guest receives loot: " .. LINK .. ".")
        ns.LogAward({ id = 18000, link = LINK, who = "Ann Guest", how = "ms" }, "raid2", ns.tonight[1])
        eq(ns.db.log[1].guild, whose)
        eq(ns.db.got[1].guild, whose)
        -- One for nothing we saw drop is the raid's as it is now.
        ns.LogAward({ id = 18001, link = LINK, who = "Ann Guest", how = "ms" }, "raid2")
        eq(ns.db.log[2].guild, later)
    end
end)

test("a receipt never takes its guild from another character's drop, another raid's, or a copy already received", function()
    local RING = wow.link(278519, "Votive Ring", 4)
    local function mate(first, guild) return { first, "Mate", class = "MAGE", guild = guild } end
    local function raidOf(guild) return { mate("Ann", guild), mate("Bea", guild), mate("Cal", guild) } end
    local function got(ns) return ns.db.got[#ns.db.got].guild end
    for _, case in ipairs({ { "Noctis", "Discouraged" }, { "Discouraged", "Noctis" } }) do
        local now, before = case[1], case[2]
        -- An alt's trash drop, saved earlier tonight; then this character sees one only in loot chat.
        local ns = start({ drops = { { id = 278519, at = 1790000000 - 600, inst = 409, n = 1, guild = before } } })
        wow.raid(raidOf(now))
        wow.fire("CHAT_MSG_LOOT", "Ann Mate receives loot: " .. RING .. ".")
        eq(#ns.db.drops, 1, "the alt's")
        eq(got(ns), now)

        -- The same character: a drop nobody took in one raid, then another raid.
        ns = start()
        wow.raid(raidOf(before))
        wow.open({ { RING, 4, wow.npc(250070) } })
        wow.close()
        eq(ns.db.drops[1].guild, before)
        wow.group, wow.inRaid = {}, false
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.raid(raidOf(now))
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.fire("CHAT_MSG_LOOT", "Ann Mate receives loot: " .. RING .. ".")
        eq(got(ns), now)
        ns.LogAward({ id = 278519, link = RING, who = "Ann Mate", how = "ms" }, "raid2")
        eq(ns.db.log[1].guild, now)

        -- One copy, received while it was one guild's raid: the next receipt is of a drop we didn't see.
        ns = start()
        wow.raid(raidOf(before))
        wow.open({ { RING, 4, wow.npc(250070) } })
        wow.close()
        wow.raid(raidOf(now))
        wow.fire("CHAT_MSG_LOOT", "Ann Mate receives loot: " .. RING .. ".")
        eq(got(ns), before)
        wow.fire("CHAT_MSG_LOOT", "Bea Mate receives loot: " .. RING .. ".")
        eq(got(ns), now)
    end
end)

test("a drop seen in chat, then in a window resolved late with the raid changed, has one guild throughout", function()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    local function mate(first, guild) return { first, "Mate", class = "MAGE", guild = guild } end
    for copies = 1, 2 do
        local ns = start()
        wow.raid({ mate("Ann", "Noctis"), mate("Bea", "Noctis") })
        wow.kill(663, "Lucifron")
        wow.fire("CHAT_MSG_LOOT", "Ann Mate receives loot: " .. CH .. ".")
        wow.raid({ mate("Dee", "Discouraged"), mate("Eve", "Discouraged"), mate("Fay", "Discouraged") })
        eq(ns.RaidGuild(), "Discouraged")
        wow.loot = {}
        for i = 1, copies do wow.loot[i] = { CH, 4, wow.SECRET } end
        wow.fire("LOOT_READY", false)
        wow.wait(0.5)
        local corpse = wow.npc(12118)
        for i = 1, copies do wow.loot[i][3] = corpse end
        wow.fire("LOOT_OPENED", false, false)
        eq(ns.db.items[17109].seen, copies)
        eq(#ns.db.drops, copies)
        for _, d in ipairs(ns.db.drops) do eq(d.guild, "Noctis") end
        eq(#ns.tonight, 1)
        eq(ns.tonight[1].guild, "Noctis")
        ns.LogAward({ id = 17109, link = CH, who = "Dee Mate", how = "ms" }, "raid2", ns.tonight[1])
        eq(ns.db.log[1].guild, "Noctis")
    end
end)

test("a boss killed with another raid says nothing about this one's drops", function()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    local function mate(first, guild) return { first, "Mate", class = "MAGE", guild = guild } end
    local function raidOf(guild) wow.raid({ mate("Ann", guild), mate("Bea", guild), mate("Cal", guild) }) end
    local receives = "Ann Mate receives loot: " .. CH .. "."
    for _, case in ipairs({ { "Noctis", "Discouraged" }, { "Discouraged", "Noctis" } }) do
        local now, before = case[1], case[2]
        for _, how in ipairs({ "chat", "encounter" }) do
            local ns = start()
            local function drops()
                if how == "encounter" then wow.fire("ENCOUNTER_LOOT_RECEIVED", 663, 17109, CH, 1, "Ann Mate", "MAGE") end
                wow.fire("CHAT_MSG_LOOT", receives)
            end
            raidOf(before)
            if how == "chat" then wow.kill(663, "Lucifron") end -- else its loot comes without the kill
            drops()
            local had = #ns.db.drops
            eq(ns.db.drops[1].guild, before)
            wow.group, wow.inRaid = {}, false
            wow.fire("GROUP_ROSTER_UPDATE")
            raidOf(now)
            wow.fire("GROUP_ROSTER_UPDATE")
            eq(ns.RecentBoss(), nil)
            wow.wait(60)
            drops()
            for i = had + 1, #ns.db.drops do eq(ns.db.drops[i].guild, now) end
            if how == "encounter" then eq(#ns.db.drops, had + 1, "a drop of its own") end
            eq(ns.db.got[#ns.db.got].guild, now)
        end
    end
end)

test("a boss killed in one raid instance isn't where the next one's drops come from", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    wow.raid({ { "Ann", "Mate", class = "MAGE", guild = "Noctis" } })
    wow.kill(663, "Lucifron")
    wow.fire("CHAT_MSG_LOOT", "Ann Mate receives loot: " .. CH .. ".")
    eq(ns.db.items[17109].from.e663, 1)
    wow.instance = { "Hyjal Summit", "raid", 9, "20 Player", 20, 0, false, 2981 }
    wow.fire("CHAT_MSG_LOOT", "Ann Mate receives loot: " .. CH .. ".")
    wow.open({ { wow.link(278519, "Votive Ring", 4), 4, wow.npc(250070) } })
    wow.close()
    eq(ns.db.items[17109].from.e663, 1)
    eq(ns.db.bossSources.n250070, nil, "nor is a corpse there the boss's")
    eq(ns.db.items[278519].from.n250070, 1)
end)

test("a loot window never closed isn't carried into another instance", function()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    local CORPSE = wow.npc(250070)
    for _, sources in ipairs({ { nil, CORPSE }, { CORPSE, nil }, { nil, nil } }) do
        local ns = start()
        wow.raid({ { "Ann", "Mate", class = "MAGE", guild = "Noctis" } })
        wow.open({ { CH, 4, sources[1] } })
        wow.instance = { "Hyjal Summit", "raid", 9, "20 Player", 20, 0, false, 2981 }
        wow.open({ { CH, 4, sources[2] } }) -- LOOT_CLOSED never came, seconds later
        eq(#ns.db.drops, 2)
        assert(ns.db.drops[1].inst ~= 2981)
        eq(ns.db.drops[2].inst, 2981)
        eq(ns.db.items[17109].seen, 2)
        eq(#ns.tonight, 2)
    end
end)

test("an award in a dungeon isn't the raid boss's, though dungeons aren't recorded; in the city it is", function()
    local ns = start()
    local CH = wow.link(17109, "Choker of Enlightenment", 4)
    wow.raid({ { "Ann", "Mate", class = "MAGE", guild = "Noctis" } })
    wow.kill(663, "Lucifron")
    wow.instance = { "Zul'Farrak", "party", 1, "Normal", 5, 0, false, 209 }
    ns.LogAward({ id = 17109, link = CH, who = "Ann Mate", how = "ms" }, "raid2")
    eq(ns.db.log[1].inst, "Zul'Farrak")
    eq(ns.db.log[1].boss, nil)
    wow.instance = { "Orgrimmar", "none", 0, "", 5, 0, false, 1 }
    ns.LogAward({ id = 17109, link = CH, who = "Ann Mate", how = "ms" }, "raid2")
    eq(ns.db.log[2].boss, "Lucifron")
end)
