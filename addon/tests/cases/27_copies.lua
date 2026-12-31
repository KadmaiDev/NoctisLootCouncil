-- Several copies of an item in one roll (/nlc copies on, /nlc start <item> x2): the top rolls win one each.
local TOKEN = wow.link(279024, "Corrupted Chestguard of the Warden", 4)
local SASH = wow.link(18000, "Sash of the Unseen", 4)
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
local TARNIA = { "Tarnia", "Moonwhisper", rank = "Core", class = "PRIEST" }
local BRAN = { "Bran", "Holloway", rank = "Social", class = "MAGE" }
local ODO = { "Odo", "Fenwick", rank = "Trial", class = "MAGE" }
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }

-- Us as loot master with a boss looted: n tokens and a sash.
local function looted(n, on)
    local ns = start()
    wow.leader = true
    wow.raid({ VESPERA, TARNIA, BRAN, ODO, SEREN })
    if on then wow.type("/nlc copies on") end
    wow.kill(663, "Lucifron")
    local corpse, slots = wow.npc(12118), { { SASH, 4 } }
    for _ = 1, n do slots[#slots + 1] = { TOKEN, 4 } end
    for _, s in ipairs(slots) do s[3] = corpse end
    wow.open(slots)
    clearPrinted()
    return ns
end

local function row(link)
    for _, f in ipairs(wow.frames) do
        if f.drop and f.drop.link == link and f:IsShown() then return f end
    end
end

local function saidLines(from)
    local out = {}
    for i = from or 1, #wow.sent do out[#out + 1] = wow.sent[i][1] end
    return table.concat(out, "\n")
end

local function winners(ns)
    local out = {}
    for i, e in ipairs(ns.db.log) do out[i] = e.who .. " " .. e.how .. " " .. e.roll end
    return table.concat(out, ", ")
end

test("copies: off by default, two of an item each have their own roll", function()
    local ns = looted(2)
    eq(ns.db.rollCopies, nil)
    eq(row(TOKEN).item:GetText(), ns.ItemText(TOKEN) .. " ×2")
    eq(row(TOKEN).start:GetText(), "Roll")
    row(TOKEN).start:Click()
    eq(wow.sent[1][1], "Roll for " .. TOKEN .. ": /roll for main spec, /roll 99 for off spec. 30 seconds.")
    eq(#wow.messages("S")[1], 6)
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.wait(30)
    eq(winners(ns), "Vespera Ashward ms 90")
    assert(row(TOKEN).start:IsShown(), "the other is still to go")
end)

test("copies on: one roll for both, and the top two win one each", function()
    local ns = looted(2, true)
    eq(row(SASH).start:GetText(), "Roll", "only one of those")
    eq(row(SASH).open:GetText(), "Open roll")
    eq(row(TOKEN).start:GetText(), "Roll ×2")
    eq(row(TOKEN).open:GetText(), "Open ×2")
    row(TOKEN).start:Click()
    eq(wow.sent[1][1], "Roll for 2 of " .. TOKEN .. ": /roll for main spec, /roll 99 for off spec. The top 2 win one each. 30 seconds.")
    eq(wow.messages("S")[1][7], "2")
    wow.roll("Bran Holloway", 70)
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 80)
    local w = NoctisLootCouncilLoot
    eq(w.rollItem:GetText(), ns.ItemText(TOKEN) .. " ×2")
    eq(w.leader:GetText(), "When the time is up: Vespera Ashward, Tarnia Moonwhisper win one each, announced in raid chat and logged.")
    eq(ns.RollStandings()[2].why, "leading")
    eq(ns.RollStandings()[3].why, "")
    wow.wait(30)
    eq(winners(ns), "Vespera Ashward ms 90, Tarnia Moonwhisper ms 80")
    assert(saidLines():find("Vespera Ashward wins " .. TOKEN .. " (main spec, 90).\nTarnia Moonwhisper wins " .. TOKEN .. " (main spec, 80).", 1, true), saidLines())
    eq(ns.db.log[1].nms, 3)
    eq(ns.db.log[1].drop, ns.db.log[2].drop)
    assert(ns.db.log[1].at ~= ns.db.log[2].at, "the bot tells them apart by their time")
    eq(row(TOKEN).state:GetText(), "Lucifron · Done · Vespera Ashward, main spec 90; Tarnia Moonwhisper, main spec 80")
    -- Others' addons are told of both.
    local e = wow.messages("E")
    eq(#e, 2)
    eq(e[1][3], "Vespera Ashward")
    eq(e[2][3], "Tarnia Moonwhisper")
    -- Each counts as a main-spec win; taking the last one back leaves one to go.
    eq(ns.WonTonight("vespera ashward"), true)
    eq(ns.WonTonight("tarnia moonwhisper"), true)
    wow.type("/nlc undo")
    eq(row(TOKEN).start:GetText(), "Roll", "one left: an ordinary roll")
end)

test("copies: with fewer who want it than there are, each gets one and the rest is left over", function()
    local ns = looted(3, true)
    row(TOKEN).start:Click()
    wow.roll("Vespera Ashward", 90)
    wow.roll("Bran Holloway", 90, 99)
    wow.wait(30)
    eq(winners(ns), "Vespera Ashward ms 90, Bran Holloway os 90")
    eq(wow.sent[#wow.sent][1], "Nobody else rolled for " .. TOKEN .. ": 1 left over.")
    eq(ns.CopiesLeft(row(TOKEN).drop), 1)
    eq(row(TOKEN).start:GetText(), "Roll")
    row(TOKEN).start:Click()
    wow.wait(30)
    eq(wow.sent[#wow.sent][1], "Nobody rolled for " .. TOKEN .. ".")
end)

test("copies: a tie that doesn't decide who wins isn't rolled again", function()
    local ns = looted(2, true)
    row(TOKEN).start:Click()
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 90)
    wow.roll("Bran Holloway", 20)
    wow.wait(30)
    eq(ns.CurrentRoll(), nil)
    eq(#ns.db.log, 2)
    assert(not saidLines():find("Tie", 1, true))
end)

test("copies: a tie for the last one is rolled again by those in it, and the first keeps theirs", function()
    local ns = looted(2, true)
    row(TOKEN).start:Click()
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 60)
    wow.roll("Bran Holloway", 60)
    wow.roll("Seren Vale", 10)
    wow.wait(30)
    assert(saidLines():find("Getting one " .. TOKEN .. " already: Vespera Ashward.\nTie for " .. TOKEN .. ": Bran Holloway, Tarnia Moonwhisper. Roll again, 30 seconds.", 1, true), saidLines())
    eq(#ns.db.log, 0, "handed out together, once it's settled")
    wow.roll("Vespera Ashward", 1) -- not theirs to roll
    wow.roll("Seren Vale", 100)
    wow.roll("Tarnia Moonwhisper", 5)
    assert(ns.CurrentRoll())
    wow.roll("Bran Holloway", 50) -- everyone in the tie has: over at once
    eq(ns.CurrentRoll(), nil)
    eq(winners(ns), "Vespera Ashward ms 90, Bran Holloway ms 50")
end)

test("copies: three level for two; one is through, the others tie again", function()
    local ns = looted(2, true)
    row(TOKEN).start:Click()
    for _, who in ipairs({ "Vespera Ashward", "Tarnia Moonwhisper", "Bran Holloway" }) do wow.roll(who, 60) end
    wow.wait(30)
    assert(not saidLines():find("already:", 1, true), "nobody is through yet")
    local n = #wow.sent
    wow.roll("Vespera Ashward", 30)
    wow.roll("Tarnia Moonwhisper", 70)
    wow.roll("Bran Holloway", 30)
    assert(saidLines(n + 1):find("Getting one " .. TOKEN .. " already: Tarnia Moonwhisper.\nTie for " .. TOKEN .. ": Bran Holloway, Vespera Ashward.", 1, true), saidLines(n + 1))
    wow.roll("Bran Holloway", 2)
    wow.roll("Vespera Ashward", 1)
    eq(winners(ns), "Tarnia Moonwhisper ms 70, Bran Holloway ms 2")
end)

test("copies: nobody re-rolls for the last one: the first still wins, the loot master decides the rest", function()
    local ns = looted(2, true)
    row(TOKEN).start:Click()
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 60)
    wow.roll("Bran Holloway", 60)
    wow.wait(60)
    eq(ns.CurrentRoll(), nil)
    eq(winners(ns), "Vespera Ashward ms 90")
    eq(wow.sent[#wow.sent][1], "Nobody re-rolled for " .. TOKEN .. "; the loot master decides.")
    eq(ns.CopiesLeft(row(TOKEN).drop), 1)
    -- One who does roll again beats those who don't.
    ns = looted(2, true)
    row(TOKEN).start:Click()
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 60)
    wow.roll("Bran Holloway", 60)
    wow.wait(30)
    wow.roll("Bran Holloway", 1)
    wow.wait(30)
    eq(winners(ns), "Vespera Ashward ms 90, Bran Holloway ms 1")
end)

test("copies: someone leaving during the tie makes room for the next", function()
    local function Tie()
        local ns = looted(2, true)
        row(TOKEN).start:Click()
        wow.roll("Vespera Ashward", 90)
        wow.roll("Tarnia Moonwhisper", 60)
        wow.roll("Bran Holloway", 60)
        wow.wait(30)
        return ns
    end
    local function Leaves(name)
        for i, m in ipairs(wow.group) do if m[1] == name then table.remove(wow.group, i) break end end
    end
    -- The one who was through: both in the tie have one now.
    local ns = Tie()
    Leaves("Vespera")
    wow.roll("Tarnia Moonwhisper", 5)
    wow.roll("Bran Holloway", 50)
    eq(ns.CurrentRoll(), nil)
    eq(#ns.db.log, 2)
    for _, e in ipairs(ns.db.log) do assert(e.who ~= "Vespera Ashward") end
    -- One of the tied: the other has it.
    ns = Tie()
    Leaves("Bran")
    wow.wait(30)
    eq(winners(ns), "Vespera Ashward ms 90, Tarnia Moonwhisper ms 60")
end)

test("copies: the guild's order holds, and raid chat says who was passed over", function()
    local ns = looted(2, true)
    ns.db.log[1] = { id = 1, link = "x", who = "Bran Holloway", at = time() - 60, how = "ms" }
    ns.db.log[2] = { id = 1, link = "x", who = "Seren Vale", at = time() - 60, how = "ms" }
    row(TOKEN).start:Click()
    wow.roll("Bran Holloway", 99) -- won tonight
    wow.roll("Seren Vale", 50) -- so has Seren
    wow.roll("Vespera Ashward", 60)
    wow.roll("Odo Fenwick", 98) -- a trial
    wow.roll("Tarnia Moonwhisper", 40)
    wow.wait(30)
    eq(ns.db.log[3].who .. ", " .. ns.db.log[4].who, "Vespera Ashward, Tarnia Moonwhisper")
    eq(wow.sent[#wow.sent][1], "Tarnia Moonwhisper goes first: these higher rolls have already won a main-spec item tonight: Bran Holloway (99), Seren Vale (50)")
    -- One of each: the higher second main spec has the other, so nobody was passed over but Seren.
    ns = looted(2, true)
    ns.db.log[1] = { id = 1, link = "x", who = "Bran Holloway", at = time() - 60, how = "ms" }
    ns.db.log[2] = { id = 1, link = "x", who = "Seren Vale", at = time() - 60, how = "ms" }
    row(TOKEN).start:Click()
    wow.roll("Bran Holloway", 99)
    wow.roll("Seren Vale", 50)
    wow.roll("Vespera Ashward", 4)
    wow.wait(30)
    eq(ns.db.log[3].how .. " " .. ns.db.log[4].how, "ms ms2")
    eq(wow.sent[#wow.sent][1], "Seren Vale rolled 50 but has already won a main-spec item tonight, so Vespera Ashward goes first.")
end)

test("/nlc start <item> x2 does it for once, with or without a lane, in either order", function()
    local ns = looted(1)
    for _, typed in ipairs({ TOKEN .. " x2", TOKEN .. " roll x2", TOKEN .. " X2 roll" }) do
        wow.type("/nlc start " .. typed)
        eq(ns.CurrentRoll().copies, 2, typed)
        eq(ns.CurrentRoll().link, TOKEN)
        wow.type("/nlc cancel")
    end
    wow.sent = {}
    wow.type("/nlc start " .. TOKEN .. " open x3")
    eq(wow.sent[1][1], "Open roll for 3 of " .. TOKEN .. ": /roll, the top 3 win one each. Everyone counts the same, and it isn't a main-spec win. 30 seconds.")
    wow.roll("Bran Holloway", 99, 99)
    wow.roll("Vespera Ashward", 12)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.roll("Odo Fenwick", 81)
    wow.wait(30)
    eq(winners(ns), "Bran Holloway open 99, Odo Fenwick open 81, Tarnia Moonwhisper open 80")
    for typed, n in pairs({ x0 = 1, x1 = 1, x500 = 10 }) do
        wow.type("/nlc start " .. TOKEN .. " " .. typed)
        eq(ns.CurrentRoll().copies, n, typed)
        wow.type("/nlc cancel")
    end
    -- x1 is one of them, though the setting is on.
    ns = looted(2, true)
    wow.type("/nlc start " .. TOKEN)
    eq(ns.CurrentRoll().copies, 2, "typed, from tonight's drops")
    wow.type("/nlc cancel")
    wow.type("/nlc start " .. TOKEN .. " x1")
    eq(ns.CurrentRoll().copies, 1)
    wow.type("/nlc cancel")
    -- An item's own name may end in anything.
    wow.type("/nlc roll " .. TOKEN)
    wow.type("/nlc start corrupted chestguard of the warden x2")
    eq(ns.CurrentRoll().copies, 2)
end)

test("copies: the council decides one at a time, and says so when asked for more", function()
    local ns = looted(2, true)
    wow.type("/nlc council " .. TOKEN)
    wow.wait(1) -- the window's own clock
    eq(row(TOKEN).start:GetText(), "Council")
    eq(row(TOKEN).other:GetText(), "Roll ×2")
    clearPrinted()
    row(TOKEN).start:Click()
    eq(ns.CouncilSession().phase, "bids")
    assert(not printed():find("one at a time", 1, true))
    wow.type("/nlc cancel")
    wow.type("/nlc start " .. TOKEN .. " x2")
    assert(printed():find("The council decides one at a time, so this is for one " .. TOKEN, 1, true), printed())
    -- Its roll-off is for the one, with the setting on.
    wow.roll("Vespera Ashward", 60)
    wow.roll("Tarnia Moonwhisper", 40)
    wow.wait(330)
    eq(ns.CurrentRoll().copies, 1)
    wow.roll("Vespera Ashward", 60)
    wow.roll("Tarnia Moonwhisper", 40)
    wow.wait(30)
    eq(#ns.db.log, 1)
end)

test("copies: a raider's pop-up says how many win, and an older loot master's start is as it was", function()
    start()
    wow.raid({ SEREN, VESPERA })
    wow.message("Seren Vale", "RAID", "S", 1, TOKEN, "roll", 30, "2", 2)
    local f = NoctisLootCouncilPopup
    eq(f.what:GetText(), "Roll · top 2 win")
    assert(f.item:GetText():find("×2", 1, true))
    wow.message("Seren Vale", "RAID", "E", 1, "Vespera Ashward", 279024, time())
    wow.message("Seren Vale", "RAID", "S", 2, TOKEN, "roll", 30, "open", 3)
    eq(f.what:GetText(), "Open roll · top 3 win")
    wow.message("Seren Vale", "RAID", "S", 3, TOKEN, "roll", 30, "2")
    eq(f.what:GetText(), "Roll")
    assert(not f.item:GetText():find("×", 1, true))
end)

test("copies: another loot master's addon knows both are gone before the awards come", function()
    local ns = looted(2)
    wow.message("Seren Vale", "RAID", "S", 5, TOKEN, "roll", 30, "2", 2)
    eq(ns.OtherLoot(279024).name, "Seren Vale")
    local at = time()
    wow.message("Seren Vale", "RAID", "E", 5, "Vespera Ashward", 279024, at)
    wow.message("Seren Vale", "RAID", "E", 5, "Tarnia Moonwhisper", 279024, at + 1)
    eq(ns.OtherLoot(), nil)
    eq(ns.CopiesLeft(row(TOKEN).drop), 0)
end)

test("copies: the settings' Rolls tab switches it, and the preview's belt shows it", function()
    local ns = start()
    wow.type("/nlc options rolls")
    for _, f in ipairs(wow.frames) do
        if f.kind == "Button" and f:IsVisible() and f:GetText() == "All in one roll" then f:Click() break end
    end
    eq(ns.db.rollCopies, true)
    clearPrinted()
    wow.type("/nlc copies")
    assert(printed():find("Several of the same item go in one roll", 1, true), printed())
    wow.type("/nlc preview master")
    for _, f in ipairs(wow.frames) do
        if f.start and f.drop and f.drop.id == 279517 and f:IsShown() then eq(f.start:GetText(), "Roll ×2") end
        if f.start and f.drop and f.drop.id == 278426 and f:IsShown() then eq(f.start:GetText(), "Roll", "one of its two is gone") end
    end
    wow.type("/nlc preview off")
    wow.type("/nlc copies off")
    eq(ns.db.rollCopies, nil)
    eq(ns.db.log[1], nil)
end)
