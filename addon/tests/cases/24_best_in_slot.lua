-- Best in slot (Bis.lua, BestInSlot.lua): who the guides call an item best for, on tooltips, in the
-- pop-up and in the loot windows. Real items: 279484 Shawl of the Seventh Vision (best for
-- Affliction, just below for Shadow), 278426 Gloomrunner's Ring, 279024 a tier chest token.
local SHAWL, RING, TOKEN = 279484, 278426, 279024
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
    local n = 0
    for id, text in pairs(ns.BIS_ITEMS) do
        n = n + 1
        assert(type(id) == "number" and #ns.Bis(id) > 0, id)
        for _, e in ipairs(ns.Bis(id)) do
            assert(e.class and e.name and e.tab >= 1 and e.tab <= 3, id)
            assert(({ b = true, s = true, g = true, p = true })[e.how], id .. ": " .. text)
            assert(e.how ~= "s" or e.note, id .. ": best in some fights, but which?")
        end
    end
    assert(n > 500, n)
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
    assert(text:find("Best in slot: Warlock (Affliction)", 1, true), text)
    assert(text:find("Just below the best: Priest (Shadow)", 1, true), text)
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
    assert(plain(printed()):find("Best in slot: Warlock (Affliction)", 1, true), printed())
    clearPrinted()
    wow.type("/nlc bis 1")
    assert(printed():find("No guide names that item", 1, true), printed())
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
    eq(popup().bis:GetText(), "Best in slot for your spec (Affliction)")
    eq(popup().bis.textColour[1], ns.C.gold[1])
    assert(popup().down > 0)
end)

test("best in slot: for another of your class's specs the pop-up names it, without the gold", function()
    local ns = rollFor("WARLOCK", { 0, 11, 40 })
    eq(plain(popup().bis:GetText()), "Best in slot for Warlock (Affliction)")
    eq(popup().bis.textColour[1], ns.C.dim[1])
end)

test("best in slot: talents that can't be read name the class's specs; another class sees nothing", function()
    rollFor("WARLOCK", nil)
    eq(plain(popup().bis:GetText()), "Best in slot for Warlock (Affliction)")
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
    eq(said["Ilsa Marrow"], "Best in slot (Affliction)")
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
        wow.type("/nlc options windows") -- a raider's few settings, or the Windows tab
        eq(ns.SeesAllSettings(), officer)
        -- Clicks each button of this name until the one that's best in slot's.
        local function press(label, want)
            for _, f in ipairs(wow.frames) do
                if f.kind == "Button" and f:IsVisible() and f:GetText() == label and ns.db.bisOff ~= want then f:Click() end
            end
            eq(ns.db.bisOff, want, label)
        end
        press("Off", true)
        eq(hover(SHAWL), "")
        press("On", nil)
        assert(hover(SHAWL) ~= "")
    end
end)
