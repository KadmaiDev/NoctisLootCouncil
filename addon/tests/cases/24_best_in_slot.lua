-- Recommended items (Bis.lua, BestInSlot.lua): which specs the guides name an item for, on tooltips, in
-- the pop-up and in the loot windows. Real items: 279484 Shawl of the Seventh Vision (on Wowhead alone,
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

test("recommended: every entry names a spec, a known level, and an item that isn't blank", function()
    local ns = start()
    for guide, items in pairs({ wowhead = ns.BIS_ITEMS, icy = ns.BIS_ICY }) do
        wow.type("/nlc recommended " .. guide)
        local n = 0
        for id, text in pairs(items) do
            n = n + 1
            assert(type(id) == "number" and #ns.Bis(id) > 0, id)
            for _, e in ipairs(ns.Bis(id)) do
                assert(e.class and e.name and e.tab >= 1 and e.tab <= 3, id)
                assert(e.how == "r" and e.order < 4 or e.how == "p" and e.order == 4, id .. ": " .. text)
                assert(e.order ~= 2 or e.note, id .. ": best in some fights, but which?")
                eq(e.guide, nil, "one guide's needn't be named")
            end
        end
        assert(n > 400, n)
    end
    eq(#ns.BIS_SPECS, 28)
    for token in pairs(ns.TOKEN_SLOTS) do assert(ns.Bis(token), token) end
end)

test("recommended: specs are numbered by their talent tab, both kinds of Feral as the second", function()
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

test("recommended: item tooltips say for whom, as one thing; /nlc recommended none takes it away", function()
    local ns = start()
    local text = hover(SHAWL)
    assert(text:find("Recommended on Wowhead for Priest (Shadow), Warlock (Affliction)", 1, true), text)
    assert(not text:lower():find("best", 1, true), text)
    eq(hover(1), "", "an item no guide names")
    assert(hover(TOKEN):find("Recommended for ", 1, true), "a tier token has its pieces' specs")
    wow.type("/nlc recommended none")
    eq(ns.db.bisOff, true)
    eq(hover(SHAWL), "")
    wow.type("/nlc recommended on")
    eq(ns.db.bisOff, nil)
    assert(hover(SHAWL) ~= "")
end)

test("recommended: a tooltip that isn't the game's own, or whose item is secret, is left alone", function()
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

test("recommended: our own class comes first in the list", function()
    local ns = start()
    wow.player.class = "ROGUE"
    local _, names = unpack(ns.BisLines(TOKEN + 1)[1])
    assert(plain(names):find("^Rogue"), plain(names))
    wow.player.class = "PALADIN"
    _, names = unpack(ns.BisLines(TOKEN + 1)[1])
    assert(plain(names):find("^Paladin"), plain(names))
end)

test("/nlc recommended with an item says who it's for, and so does its old name", function()
    start()
    clearPrinted()
    wow.type("/nlc recommended " .. LINK)
    assert(plain(printed()):find("Recommended on Wowhead for Priest (Shadow), Warlock (Affliction)", 1, true), printed())
    clearPrinted()
    wow.type("/nlc bis " .. LINK)
    assert(plain(printed()):find("Recommended on Wowhead for ", 1, true), printed())
    clearPrinted()
    wow.type("/nlc recommended 1")
    assert(printed():find("No guide names that item", 1, true), printed())
    assert(printed():find("can still be an upgrade", 1, true), printed())
    -- With one guide picked it can only speak for that one: the other may well name it.
    for guide, name in pairs({ wowhead = "Wowhead", icy = "Icy Veins" }) do
        wow.type("/nlc recommended " .. guide)
        clearPrinted()
        wow.type("/nlc recommended " .. (guide == "icy" and SHAWL or BRACERS))
        assert(printed():find(name .. " doesn't name that item", 1, true), printed())
        assert(printed():find("/nlc recommended both", 1, true) and not printed():find("No guide", 1, true), printed())
    end
end)

test("recommended: what an item is best for can be translated like everything else", function()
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

test("recommended: the pop-up says when it's best for your spec, from your talents", function()
    local ns = rollFor("WARLOCK", { 31, 20, 0 })
    eq(popup().bis:GetText(), "Recommended on Wowhead (Affliction)")
    eq(popup().bis.textColour[1], ns.C.gold[1])
    assert(popup().down > 0)
end)

test("recommended: for another of your class's specs the pop-up names it, without the gold", function()
    local ns = rollFor("WARLOCK", { 0, 11, 40 })
    eq(plain(popup().bis:GetText()), "Recommended on Wowhead for Warlock (Affliction)")
    eq(popup().bis.textColour[1], ns.C.dim[1])
end)

test("recommended: talents that can't be read name the class's specs; another class sees nothing", function()
    rollFor("WARLOCK", nil)
    eq(plain(popup().bis:GetText()), "Recommended on Wowhead for Warlock (Affliction)")
    local height = popup():GetHeight()
    rollFor("MAGE", { 0, 51, 0 })
    eq(popup().bis:GetText(), "")
    assert(popup():GetHeight() < height, "no gap where the line would be")
end)

test("recommended: a flag on the loot master's drops, with the classes", function()
    local ns = start()
    wow.raid({ SEREN, ILSA })
    wow.leader = true
    wow.kill(3344, "Ancient of Decay")
    wow.open({ { LINK, 4, wow.npc(250076) }, { wow.link(18000, "Sash of the Unseen", 4), 4, wow.npc(250076) } })
    local flags = {}
    for _, f in ipairs(wow.frames) do
        if f.bis and f.drop and f:IsShown() then flags[f.drop.id] = plain(f.bis:GetText()) end
    end
    eq(flags[SHAWL], "For: Priest, Warlock")
    eq(flags[18000], "")
end)

test("recommended: the council window names the specs, and marks the candidates it's best for", function()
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
    eq(plain(w.bis:GetText()), "Recommended for Priest (Shadow), Warlock (Affliction)")
    local said = {}
    for _, f in ipairs(wow.frames) do
        if f.said and f.bid and f:IsShown() then said[f.bid.name] = plain(f.said:GetText()) end
    end
    eq(said["Ilsa Marrow"], "Recommended on Wowhead (Affliction)")
    eq(said["Vespera Ashward"], "no note", "a warlock of another spec")
    eq(said["Odo Fenwick"], '"so pretty"')
end)

test("recommended: a tooltip's item ID the game hides is never tested for truth", function()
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

test("recommended: a raider and an officer can each switch it off in the settings", function()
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

test("recommended: with both guides, one is named only where the other doesn't say the same", function()
    start()
    local function has(id, text) assert(hover(id):find(text, 1, true), hover(id)) end
    has(CIRCLET, "Recommended for Druid (Balance), Shaman (Elemental)")
    assert(not hover(CIRCLET):find("Recommended on", 1, true), hover(CIRCLET))
    has(BRACERS, "Recommended on Icy Veins for Hunter")
    -- Best on one and just below it on the other is no difference: both recommend it.
    has(TROUSERS, "Recommended for Mage (Arcane, Fire)")
    has(TROUSERS, "Recommended on Wowhead for Mage (Frost), Warlock (Affliction, Destruction)")
    has(280908, "Recommended on Icy Veins for Warrior (Protection for survivability)")
    -- One guide's alone is as it always was.
    wow.type("/nlc recommended icy veins")
    has(BRACERS, "Recommended for Hunter")
    has(TROUSERS, "Recommended for Mage (Arcane, Fire)")
    eq(hover(SHAWL), "")
    wow.type("/nlc recommended wowhead")
    has(TROUSERS, "Recommended for Mage, Warlock (Affliction, Destruction)")
    eq(hover(BRACERS), "")
end)

test("recommended: both guides together are never less than either, for every item and spec", function()
    local ns = start()
    local RANK = { r = 1, p = 2 }
    local function read(guide)
        wow.type("/nlc recommended " .. guide)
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

test("recommended: what's picked is kept, also while it's off, and nonsense in the saved file is not", function()
    local ns = start()
    wow.type("/nlc recommended icy")
    wow.type("/nlc recommended none")
    eq(ns.BisGuide(), "none")
    ns = start(ns.db)
    eq(ns.BisGuide(), "none")
    wow.type("/nlc recommended on")
    eq(ns.BisGuide(), "icy")
    clearPrinted()
    wow.type("/nlc recommended")
    assert(printed():find("the class guides on Icy Veins (" .. ns.BIS_ICY_DATE .. ")", 1, true), printed())
    clearPrinted()
    wow.type("/nlc recommended both")
    assert(printed():find("on Wowhead (" .. ns.BIS_DATE .. ") and Icy Veins (" .. ns.BIS_ICY_DATE .. ")", 1, true), printed())
    for _, junk in ipairs({ 5, "both", "petopia", true }) do
        ns = start({ bisGuide = junk })
        eq(ns.BisGuide(), "both")
        eq(ns.db.bisGuide, nil)
    end
    eq(start({ bisOff = true }).BisGuide(), "none", "off in 1.5 to 1.8 stays off")
end)

test("recommended: gold for what either guide recommends to our spec, and only the picked one's", function()
    local ns = start()
    wow.player.class, wow.player.talents = "HUNTER", { 0, 51, 0 }
    wow.raid({ SEREN, ILSA })
    wow.message("Seren Vale", "RAID", "S", 101, wow.link(BRACERS, "Sky-Shorn Bracers", 4), "roll", 30)
    assert(popup().gold:IsShown())
    eq(popup().bis:GetText(), "Recommended on Icy Veins (Marksmanship)")
    wow.type("/nlc recommended wowhead")
    assert(not popup().gold:IsShown())
    eq(popup().bis:GetText(), "")
    wow.type("/nlc recommended icy")
    assert(popup().gold:IsShown())
    eq(popup().bis:GetText(), "Recommended for your spec (Marksmanship)")
end)

test("recommended: two specs, each by another guide, say whose", function()
    local ns = start()
    wow.player.class, wow.player.talents = "MAGE", { 0, 51, 0 }
    wow.type("/nlc spec fire, frost")
    -- Made up: Fire's best on both, Frost's on one only.
    ns.BIS_ITEMS[999001], ns.BIS_ICY[999001] = "9b", "9b,10b"
    eq(ns.BisForMe(999001), "Recommended for your spec (Fire, Frost on Icy Veins)")
    local _, names, guide = ns.BisWanted(999001)
    eq(names, "Fire, Frost on Icy Veins")
    eq(guide, nil)
    -- A note counts when neither recommends it without one.
    ns.BIS_ITEMS[999002], ns.BIS_ICY[999002] = "9bfor Trolls", "9b"
    eq(ns.BisForMe(999002), "Recommended for your spec (Fire)")
    ns.BIS_ITEMS[999003], ns.BIS_ICY[999003] = "9bfor Trolls", "9bfor Gnomes"
    eq(ns.BisForMe(999003), "Recommended for your spec (Fire for Trolls)")
end)

test("recommended: a token is had by the piece the picked guide recommends", function()
    local ns = start()
    wow.player.class, wow.player.talents = "WARRIOR", { 0, 0, 51 }
    local HARBINGER, CHESTGUARD = 279026, 280908 -- the second on Icy Veins alone, for survivability
    eq(ns.BisWanted(HARBINGER), "want")
    -- What a set is for is left out where there's little room.
    local want, names, guide = ns.BisWanted(CHESTGUARD)
    eq(want .. ", " .. names .. ", " .. guide, "want, Protection, Icy Veins")
    eq(ns.BisForMe(CHESTGUARD), "Recommended on Icy Veins (Protection for survivability)")
    wow.owned[CHESTGUARD] = { bags = 0, bank = 1 }
    eq(ns.BisWanted(HARBINGER), "have")
    wow.type("/nlc recommended wowhead")
    eq(ns.BisWanted(HARBINGER), "want", "not the one Wowhead means")
    wow.type("/nlc recommended icy")
    eq(ns.BisWanted(HARBINGER), "have")
end)

test("recommended: an item a guide puts just below the best is in gold as well, and kept apart only before raids", function()
    local ns = start()
    wow.player.class, wow.player.talents = "PRIEST", { 0, 0, 51 } -- Shadow: the shawl is just below its best
    wow.raid({ SEREN, ILSA })
    wow.message("Seren Vale", "RAID", "S", 101, LINK, "roll", 30)
    assert(popup().gold:IsShown())
    eq(popup().bis:GetText(), "Recommended on Wowhead (Shadow)")
    -- Before raids on both, and for raids on one: recommended, by that one.
    ns.BIS_ITEMS[999001], ns.BIS_ICY[999001] = "16p", "16p"
    eq(ns.BisForMe(999001), "Recommended before raids for your spec (Shadow)")
    eq(ns.BisWanted(999001), nil, "no gold")
    ns.BIS_ITEMS[999002], ns.BIS_ICY[999002] = "16p", "16b"
    eq(ns.BisForMe(999002), "Recommended on Icy Veins (Shadow)")
end)

test("recommended: of several picked specs a bid is for the one it's best for on the list", function()
    local ns = start()
    wow.player.class, wow.player.talents = "MAGE", { 51, 0, 0 }
    wow.type("/nlc spec arcane, fire, frost")
    ns.BIS_ITEMS[999001] = "8g,9sfor Trolls,10b"
    eq(ns.BisForMe(999001), "Recommended on Wowhead (Arcane, Fire for Trolls, Frost)")
    eq(ns.MyTab(999001), 3)
end)

test("recommended: the council's line names the classes alone when the specs wouldn't fit", function()
    local ns = start()
    wow.raid({ SEREN, ILSA })
    wow.leader = true
    wow.type("/nlc councillors Seren Vale")
    local function line(id)
        ns.StartItem(id, wow.link(id, "Something", 4), "council")
        local text = plain(NoctisLootCouncilCouncil.bis:GetText())
        wow.type("/nlc cancel")
        return text
    end
    eq(line(SHAWL), "Recommended for Priest (Shadow), Warlock (Affliction)")
    local long, seen = 0, {}
    for _, items in ipairs({ ns.BIS_ITEMS, ns.BIS_ICY }) do
        for id in pairs(items) do
            local classes = not seen[id] and ns.BisClasses(id)
            seen[id] = true
            if classes then
                local full = "Recommended for " .. plain(ns.BisLines(id, { p = true }, true)[1][2])
                local text = line(id)
                if #full > 140 then
                    long = long + 1
                    eq(text, "Recommended for " .. plain(classes), id)
                    assert(#text <= 140, text)
                else
                    eq(text, full, id)
                end
            end
        end
    end
    assert(long > 0, "none was too long")
end)

test("recommended: nothing a player reads calls an item best in slot any more", function()
    for _, file in ipairs(FILES) do
        if file:find("%.lua$") then
            local f = assert(io.open(file))
            for line in f:lines() do
                for text in line:gmatch('L%["(.-)"%]') do
                    local low = text:lower()
                    assert(not low:find("best in slot", 1, true) and not low:find("%f[%a]bis%f[%A]"), file .. ": " .. text)
                end
            end
            f:close()
        end
    end
end)
