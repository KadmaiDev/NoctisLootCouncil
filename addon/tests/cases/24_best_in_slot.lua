-- Best in slot (Bis.lua, BestInSlot.lua): who the guides call an item best for, on tooltips, in the
-- pop-up and in the loot windows. Real items: 279484 Shawl of the Seventh Vision (on Wowhead alone,
-- best for Affliction and just below for Shadow), 279024 a tier chest token, 278457 Starsong Circlet
-- (best for Balance and Elemental on both), 278473 Sky-Shorn Bracers (on Icy Veins alone, for
-- hunters), 278520 Moonscribe Trousers (Fire's: just below the best on Wowhead, best on Icy Veins).
local SHAWL, TOKEN, CIRCLET, BRACERS, TROUSERS = 279484, 279024, 278457, 278473, 278520
local LINK = wow.link(SHAWL, "Shawl of the Seventh Vision", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }

local function popup() return NoctisLootCouncilPopup end
local function hover(id)
    GameTooltip:SetOwner(UIParent, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink("item:" .. id)
    local out = {}
    for _, l in ipairs(GameTooltip.tipLines) do out[#out + 1] = plain(l[1]) end
    return table.concat(out, "\n")
end

test("best in slot: every entry names a spec, a known level, and an item that isn't blank", function()
    local ns = start()
    for guide, items in pairs({ wowhead = ns.BIS_ITEMS, icy = ns.BIS_ICY }) do
        wow.type("/nlc bis " .. guide)
        local n = 0
        for id, text in pairs(items) do
            n = n + 1
            assert(type(id) == "number" and #ns.Bis(id) > 0, id)
            for _, e in ipairs(ns.Bis(id)) do
                assert(e.class and e.name and e.tab >= 1 and e.tab <= 3, id)
                assert(({ b = true, s = true, g = true, p = true })[e.how], id .. ": " .. text)
                assert(e.how ~= "s" or e.note, id .. ": best in some fights, but which?")
                eq(e.guide, nil, "one guide's needn't be named")
            end
        end
        assert(n > 400, n)
    end
    eq(#ns.BIS_SPECS, 28)
    for token in pairs(ns.TOKEN_SLOTS) do assert(ns.Bis(token), token) end
end)

test("best in slot: specs are numbered by their talent tab, both kinds of Feral as the second", function()
    local ns = start()
    local tabs = {}
    for id in pairs(ns.BIS_ITEMS) do
        for _, e in ipairs(ns.Bis(id)) do tabs[e.class .. " " .. e.name] = e.tab end
    end
    eq(tabs["DRUID Balance"], 1)
    eq(tabs["DRUID Feral bear"], 2)
    eq(tabs["DRUID Feral cat"], 2)
    eq(tabs["DRUID Restoration"], 3)
    eq(tabs["WARRIOR Protection"], 3)
    eq(tabs["MAGE Fire"], 2)
end)

test("best in slot: item tooltips say who it's best for, best first; /nlc bis off takes it away", function()
    local ns = start()
    local text = hover(SHAWL)
    assert(text:find("Best in slot on Wowhead: Warlock (Affliction)", 1, true), text)
    assert(text:find("Just below the best on Wowhead: Priest (Shadow)", 1, true), text)
    assert(text:find("Best in slot", 1, true) < text:find("Just below", 1, true))
    eq(hover(1), "", "an item no guide names")
    assert(hover(TOKEN):find("Best in slot: ", 1, true), "a tier token has its pieces' specs")
    wow.type("/nlc bis off")
    eq(ns.db.bisOff, true)
    eq(hover(SHAWL), "")
    wow.type("/nlc bis on")
    eq(ns.db.bisOff, nil)
    assert(hover(SHAWL) ~= "")
end)

test("best in slot: a tooltip that isn't the game's own, or whose item is secret, is left alone", function()
    start()
    local other = CreateFrame("GameTooltip", "SomeTooltip")
    other:SetOwner(UIParent)
    wow.afterItem[1](other, { type = 0, id = SHAWL })
    eq(#other.tipLines, 0)
    GameTooltip:SetOwner(UIParent)
    wow.afterItem[1](GameTooltip, { type = 0, id = wow.SECRET })
    wow.afterItem[1](GameTooltip, wow.SECRET)
    eq(#GameTooltip.tipLines, 0)
end)

test("best in slot: our own class comes first in the list", function()
    local ns = start()
    wow.player.class = "ROGUE"
    local _, names = unpack(ns.BisLines(TOKEN + 1)[1])
    assert(plain(names):find("^Rogue"), plain(names))
    wow.player.class = "PALADIN"
    _, names = unpack(ns.BisLines(TOKEN + 1)[1])
    assert(plain(names):find("^Paladin"), plain(names))
end)

test("/nlc bis with an item says who it's best for", function()
    start()
    clearPrinted()
    wow.type("/nlc bis " .. LINK)
    assert(plain(printed()):find("Best in slot on Wowhead: Warlock (Affliction)", 1, true), printed())
    clearPrinted()
    wow.type("/nlc bis 1")
    assert(printed():find("No guide names that item", 1, true), printed())
    -- With one guide picked it can only speak for that one: the other may well name it.
    for guide, name in pairs({ wowhead = "Wowhead", icy = "Icy Veins" }) do
        wow.type("/nlc bis " .. guide)
        clearPrinted()
        wow.type("/nlc bis " .. (guide == "icy" and SHAWL or BRACERS))
        assert(printed():find(name .. " doesn't name that item", 1, true), printed())
        assert(printed():find("/nlc bis both", 1, true) and not printed():find("No guide", 1, true), printed())
    end
end)

test("best in slot: what an item is best for can be translated like everything else", function()
    local ns = start()
    rawset(ns.L, "for survivability", "zum Ueberleben")
    assert(hover(280908):find("Protection zum Ueberleben", 1, true), hover(280908))
end)

local function rollFor(class, talents)
    local ns = start()
    wow.player.class, wow.player.talents = class, talents
    wow.raid({ SEREN, ILSA })
    wow.message("Seren Vale", "RAID", "S", 101, LINK, "roll", 30)
    assert(popup():IsShown())
    return ns
end

test("best in slot: the pop-up says when it's best for your spec, from your talents", function()
    local ns = rollFor("WARLOCK", { 31, 20, 0 })
    eq(popup().bis:GetText(), "Best in slot on Wowhead (Affliction)")
    eq(popup().bis.textColour[1], ns.C.gold[1])
    assert(popup().down > 0)
end)

test("best in slot: for another of your class's specs the pop-up names it, without the gold", function()
    local ns = rollFor("WARLOCK", { 0, 11, 40 })
    eq(plain(popup().bis:GetText()), "Best in slot on Wowhead for Warlock (Affliction)")
    eq(popup().bis.textColour[1], ns.C.dim[1])
end)

test("best in slot: talents that can't be read name the class's specs; another class sees nothing", function()
    rollFor("WARLOCK", nil)
    eq(plain(popup().bis:GetText()), "Best in slot on Wowhead for Warlock (Affliction)")
    local height = popup():GetHeight()
    rollFor("MAGE", { 0, 51, 0 })
    eq(popup().bis:GetText(), "")
    assert(popup():GetHeight() < height, "no gap where the line would be")
end)

test("best in slot: a flag on the loot master's drops, with the classes", function()
    local ns = start()
    wow.raid({ SEREN, ILSA })
    wow.leader = true
    wow.kill(3344, "Ancient of Decay")
    wow.open({ { LINK, 4, wow.npc(250076) }, { wow.link(18000, "Sash of the Unseen", 4), 4, wow.npc(250076) } })
    local flags = {}
    for _, f in ipairs(wow.frames) do
        if f.bis and f.drop and f:IsShown() then flags[f.drop.id] = plain(f.bis:GetText()) end
    end
    eq(flags[SHAWL], "BiS: Warlock")
    eq(flags[18000], "")
end)

test("best in slot: the council window names the specs, and marks the candidates it's best for", function()
    local ns = start()
    wow.raid({ SEREN, ILSA, { "Odo", "Fenwick", rank = "Raider", class = "MAGE" }, { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" } })
    wow.leader = true
    wow.type("/nlc councillors Seren Vale")
    ns.StartItem(SHAWL, LINK, "council")
    local sid = ns.CouncilSession().sid
    wow.message("Ilsa Marrow", "WHISPER", "B", sid, "ms", "", "", "", "0", "61.2", "1")
    wow.message("Vespera Ashward", "WHISPER", "B", sid, "ms", "", "", "", "0", "61.2", "3")
    wow.message("Odo Fenwick", "WHISPER", "B", sid, "ms", "", "so pretty", "", "0", "59.1", "2")
    local w = NoctisLootCouncilCouncil
    eq(plain(w.bis:GetText()), "Best in slot: Warlock (Affliction)")
    local said = {}
    for _, f in ipairs(wow.frames) do
        if f.said and f.bid and f:IsShown() then said[f.bid.name] = plain(f.said:GetText()) end
    end
    eq(said["Ilsa Marrow"], "Best in slot on Wowhead (Affliction)")
    eq(said["Vespera Ashward"], "no note", "a warlock of another spec")
    eq(said["Odo Fenwick"], '"so pretty"')
end)

test("best in slot: a tooltip's item ID the game hides is never tested for truth", function()
    local ns = start()
    -- Reading a secret's truth is an error in the game, which the fake one can't show: so the source
    -- must check the ID with ns.Plain before anything else looks at it.
    local f = assert(io.open("BestInSlot.lua"))
    local source = f:read("*a")
    f:close()
    assert(not source:find("data%.id%s+or") and not source:find("and%s+data%.id"), "data.id is used before ns.Plain has seen it")
    wow.afterItem[1](GameTooltip, { type = 0, id = wow.SECRET })
    wow.afterItem[1](GameTooltip, {})
end)

test("best in slot: a raider and an officer can each switch it off in the settings", function()
    for _, officer in ipairs({ false, true }) do
        local ns = start()
        wow.player.officer = officer
        wow.type("/nlc options loot") -- the same tab for both
        eq(ns.SeesAllSettings(), officer)
        local function press(label)
            for _, f in ipairs(wow.frames) do
                if f.kind == "Button" and f:IsVisible() and f:GetText() == label then
                    f:Click()
                    assert(not f:IsEnabled(), label .. " is the one picked")
                    return
                end
            end
            error("no button " .. label)
        end
        eq(ns.BisGuide(), "both", "unless they've picked")
        press("None")
        eq(hover(SHAWL) .. hover(BRACERS), "")
        press("Icy Veins")
        eq(hover(SHAWL), "")
        assert(hover(BRACERS) ~= "")
        press("Wowhead")
        assert(hover(SHAWL) ~= "")
        eq(hover(BRACERS), "")
        press("Both")
        assert(hover(SHAWL) ~= "" and hover(BRACERS) ~= "")
        eq(ns.db.bisOff, nil)
        eq(ns.db.bisGuide, nil)
    end
end)

test("best in slot: with both guides, one is named only where the other doesn't say the same", function()
    start()
    local function has(id, text) assert(hover(id):find(text, 1, true), hover(id)) end
    has(CIRCLET, "Best in slot: Druid (Balance), Shaman (Elemental)")
    assert(not hover(CIRCLET):find("Best in slot on", 1, true), hover(CIRCLET))
    has(BRACERS, "Best in slot on Icy Veins: Hunter")
    -- The better of the two, and not the other one's as well.
    has(TROUSERS, "Best in slot on Icy Veins: Mage (Fire)")
    for line in hover(TROUSERS):gmatch("[^\n]+") do
        assert(not (line:find("Just below", 1, true) and line:find("Fire", 1, true)), line)
    end
    has(280908, "Best in slot on Icy Veins: Warrior (Protection for survivability)")
    -- One guide's alone is as it always was.
    wow.type("/nlc bis icy veins")
    has(BRACERS, "Best in slot: Hunter")
    has(TROUSERS, "Best in slot: Mage (Arcane, Fire)")
    eq(hover(SHAWL), "")
    wow.type("/nlc bis wowhead")
    has(TROUSERS, "Just below the best: Mage (")
    eq(hover(BRACERS), "")
end)

test("best in slot: both guides together are never less than either, for every item and spec", function()
    local ns = start()
    local RANK = { b = 1, s = 2, g = 3, p = 4 }
    local function read(guide)
        wow.type("/nlc bis " .. guide)
        local out = {}
        for _, items in ipairs({ ns.BIS_ITEMS, ns.BIS_ICY }) do
            for id in pairs(items) do
                out[id] = {}
                local last = 0
                for _, e in ipairs(ns.Bis(id) or {}) do
                    assert(e.spec > last, id .. ": each spec once, in order")
                    last = e.spec
                    out[id][e.spec] = e
                end
            end
        end
        return out
    end
    local w, i, both = read("wowhead"), read("icy"), read("both")
    local agreed, one = 0, 0
    for id, specs in pairs(both) do
        for spec = 1, #ns.BIS_SPECS do
            local a, b, e = w[id][spec], i[id][spec], specs[spec]
            local ra, rb = a and RANK[a.how] or 9, b and RANK[b.how] or 9
            eq(e and RANK[e.how] or 9, math.min(ra, rb), id .. " for " .. spec)
            if e then
                eq(e.guide, ra < rb and "Wowhead" or rb < ra and "Icy Veins" or nil, id .. " for " .. spec)
                if e.guide then one = one + 1 else agreed = agreed + 1 end
            end
        end
    end
    assert(agreed > 700 and one > 700, agreed .. ", " .. one)
end)

test("best in slot: what's picked is kept, also while it's off, and nonsense in the saved file is not", function()
    local ns = start()
    wow.type("/nlc bis icy")
    wow.type("/nlc bis off")
    eq(ns.BisGuide(), "none")
    ns = start(ns.db)
    eq(ns.BisGuide(), "none")
    wow.type("/nlc bis on")
    eq(ns.BisGuide(), "icy")
    clearPrinted()
    wow.type("/nlc bis")
    assert(printed():find("the class guides on Icy Veins (" .. ns.BIS_ICY_DATE .. ")", 1, true), printed())
    clearPrinted()
    wow.type("/nlc bis both")
    assert(printed():find("on Wowhead (" .. ns.BIS_DATE .. ") and Icy Veins (" .. ns.BIS_ICY_DATE .. ")", 1, true), printed())
    for _, junk in ipairs({ 5, "both", "petopia", true }) do
        ns = start({ bisGuide = junk })
        eq(ns.BisGuide(), "both")
        eq(ns.db.bisGuide, nil)
    end
    eq(start({ bisOff = true }).BisGuide(), "none", "off in 1.5 to 1.8 stays off")
end)

test("best in slot: gold for what either guide calls our spec's best, and only the picked one's", function()
    local ns = start()
    wow.player.class, wow.player.talents = "HUNTER", { 0, 51, 0 }
    wow.raid({ SEREN, ILSA })
    wow.message("Seren Vale", "RAID", "S", 101, wow.link(BRACERS, "Sky-Shorn Bracers", 4), "roll", 30)
    assert(popup().gold:IsShown())
    eq(popup().bis:GetText(), "Best in slot on Icy Veins (Marksmanship)")
    wow.type("/nlc bis wowhead")
    assert(not popup().gold:IsShown())
    eq(popup().bis:GetText(), "")
    wow.type("/nlc bis icy")
    assert(popup().gold:IsShown())
    eq(popup().bis:GetText(), "Best in slot for your spec (Marksmanship)")
end)

test("best in slot: two specs, each by another guide, say whose", function()
    local ns = start()
    wow.player.class, wow.player.talents = "MAGE", { 0, 51, 0 }
    wow.type("/nlc spec fire, frost")
    -- Made up: Fire's best on both, Frost's on one only.
    ns.BIS_ITEMS[999001], ns.BIS_ICY[999001] = "9b", "9b,10b"
    eq(ns.BisForMe(999001), "Best in slot for your spec (Fire, Frost on Icy Veins)")
    local _, names, guide = ns.BisWanted(999001)
    eq(names, "Fire, Frost on Icy Veins")
    eq(guide, nil)
    -- A note counts when neither says it's best without one.
    ns.BIS_ITEMS[999002], ns.BIS_ICY[999002] = "9bfor Trolls", "9b"
    eq(ns.BisForMe(999002), "Best in slot for your spec (Fire)")
    ns.BIS_ITEMS[999003], ns.BIS_ICY[999003] = "9bfor Trolls", "9bfor Gnomes"
    eq(ns.BisForMe(999003), "Best in slot for your spec (Fire for Trolls)")
end)

test("best in slot: a token is had by the piece the picked guide calls best", function()
    local ns = start()
    wow.player.class, wow.player.talents = "WARRIOR", { 0, 0, 51 }
    local HARBINGER, CHESTGUARD = 279026, 280908 -- the second on Icy Veins alone, for survivability
    eq(ns.BisWanted(HARBINGER), "bis")
    -- What a set is for is left out where there's little room.
    local want, names, guide = ns.BisWanted(CHESTGUARD)
    eq(want .. ", " .. names .. ", " .. guide, "bis, Protection, Icy Veins")
    eq(ns.BisForMe(CHESTGUARD), "Best in slot on Icy Veins (Protection for survivability)")
    wow.owned[CHESTGUARD] = { bags = 0, bank = 1 }
    eq(ns.BisWanted(HARBINGER), "have")
    wow.type("/nlc bis wowhead")
    eq(ns.BisWanted(HARBINGER), "bis", "not the one Wowhead means")
    wow.type("/nlc bis icy")
    eq(ns.BisWanted(HARBINGER), "have")
end)
