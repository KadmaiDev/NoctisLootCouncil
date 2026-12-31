-- The loot master's window.

local SASH = wow.link(18000, "Sash of the Unseen", 4)
local CHOKER = wow.link(17109, "Choker of Enlightenment", 4)
local GLOVES = wow.link(16805, "Felheart Gloves", 4)
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
local ODO = { "Odo", "Fenwick", rank = "Trial", class = "MAGE" }
local BRAN = { "Bran", "Holloway", rank = "Social", class = "MAGE" }

local function window() return NoctisLootCouncilLoot end

-- Visible rows with this item.
local function dropRow(link)
    for _, f in ipairs(wow.frames) do
        if f.drop and f.drop.link == link and f:IsShown() then return f end
    end
end

local function lootBoss()
    local ns = start()
    wow.leader = true
    wow.raid({ VESPERA, ODO, BRAN })
    wow.type("/nlc council " .. SASH .. " Warlock priority")
    wow.type("/nlc roll " .. CHOKER)
    clearPrinted()
    wow.kill(663, "Lucifron")
    local corpse = wow.npc(12118)
    wow.open({ { SASH, 4, corpse }, { CHOKER, 4, corpse }, { GLOVES, 4, corpse } })
    return ns
end

test("it opens by itself when the loot master loots a boss, listing each drop's decision", function()
    lootBoss()
    assert(window():IsShown())
    eq(dropRow(SASH).state:GetText(), "Lucifron · Council item · Warlock priority")
    eq(dropRow(SASH).start:GetText(), "Council")
    eq(dropRow(CHOKER).state:GetText(), "Lucifron · Roll item")
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · New · first time seen, so it's rolled")
end)

test("a roll from the window: standings with why each is placed, ignored rolls, and the result", function()
    local ns = lootBoss()
    ns.db.log[1] = { id = 1, link = "x", who = "Bran Holloway", at = wow.clock + 1, how = "ms" }
    dropRow(CHOKER).start:Click()
    eq(window().rollItem:GetText(), wow.ns.ItemText(CHOKER))
    eq(window().rollTime:GetText(), "0:30")
    assert(not dropRow(CHOKER).start:IsShown(), "running: no start button")
    wow.roll("Vespera Ashward", 40)
    wow.roll("Odo Fenwick", 95)
    wow.roll("Bran Holloway", 99)
    wow.roll("Kadmai Moonwhisper", 12, 50)
    local rows = {}
    for _, f in ipairs(wow.frames) do
        if f.why and f:IsShown() then rows[tonumber(f.n:GetText())] = f end
    end
    eq(rows[1].name:GetText(), "Vespera Ashward")
    eq(rows[1].why:GetText(), "leading")
    eq(rows[2].name:GetText(), "Odo Fenwick")
    eq(rows[2].why:GetText(), "trial: after members")
    eq(rows[3].kind:GetText(), "second main spec")
    eq(rows[3].why:GetText(), "won a main-spec item tonight")
    assert(window().ignored:GetText():find("Kadmai Moonwhisper rolled 12 (1-50)", 1, true), window().ignored:GetText())
    eq(window().leader:GetText(), "When the time is up: Vespera Ashward wins, announced in raid chat and logged.")
    wow.wait(30)
    eq(dropRow(CHOKER).state:GetText(), "Lucifron · Done · Vespera Ashward, main spec 40")
    eq(window().rollItem:GetText(), "Nothing running")
end)

test("Make it council turns a running roll into a council", function()
    local ns = lootBoss()
    dropRow(GLOVES).start:Click()
    window().toCouncil:Click()
    assert(wow.said():find("Roll for " .. GLOVES .. " called off.", 1, true))
    eq(ns.CouncilSession().link, GLOVES)
    assert(window().openCouncil:IsShown())
end)

test("Council instead and Roll instead override the decision", function()
    local ns = lootBoss()
    dropRow(SASH).other:Click()
    eq(ns.CurrentRoll().link, SASH)
    SlashCmdList.NOCTISLOOTCOUNCIL("cancel")
    dropRow(CHOKER).other:Click()
    eq(ns.CouncilSession().link, CHOKER)
end)

test("not the loot master: it doesn't open by itself; /nlc autoopen off stops it too", function()
    start()
    wow.raid({ VESPERA })
    wow.kill(663, "Lucifron")
    wow.open({ { SASH, 4, wow.npc(12118) } })
    eq(window(), nil)
    start()
    wow.leader = true
    wow.type("/nlc autoopen off")
    wow.kill(663, "Lucifron")
    wow.open({ { SASH, 4, wow.npc(12118) } })
    eq(window(), nil)
    wow.type("/nlc show")
    assert(window():IsShown())
end)

local function logLine() -- the newest award in the loot log tab
    for _, f in ipairs(wow.frames) do
        if f.award and f:IsVisible() then return f.who:GetText() .. " · " .. f.item:GetText() .. " · " .. f.how:GetText() end
    end
end

test("the item list and loot log tabs", function()
    local ns = lootBoss()
    wow.wait(1)
    ns.db.log[1] = { id = 18000, link = SASH, who = "Ilsa Marrow", at = wow.clock, how = "council", note = "Warlock priority" }
    window().tabs.items:Click()
    local text = NoctisLootCouncilLootText:GetText()
    assert(text:find("Lucifron", 1, true) and text:find("Warlock priority", 1, true), text)
    assert(not window().dropsPane:IsShown())
    window().tabs.log:Click()
    eq(logLine(), "Ilsa Marrow · " .. ns.ItemText(SASH) .. " · council · Warlock priority")
    window().tabs.drops:Click()
    assert(window().dropsPane:IsShown())
end)

test("Disenchant gives an item nobody wants to the disenchanter: announced, logged, never a win", function()
    local ns = lootBoss()
    clearPrinted()
    ns.Disenchant(16805, GLOVES)
    assert(printed():find("No disenchanter set: /nlc disenchanter First Last.", 1, true), printed())
    wow.type("/nlc disenchanter Someone Else")
    clearPrinted()
    ns.Disenchant(16805, GLOVES)
    assert(printed():find("Someone Else isn't in the group", 1, true), printed())
    eq(#ns.db.log, 0)
    wow.type("/nlc disenchanter bran") -- a first name is enough when only one raider has it
    dropRow(GLOVES).de:Click()
    local e = ns.db.log[1]
    eq(e.who, "Bran Holloway")
    eq(e.how, "de")
    eq(e.class, "MAGE")
    eq(e.boss, "Lucifron")
    assert(wow.said():find(GLOVES .. " goes to Bran Holloway to disenchant.", 1, true), wow.said())
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · Done · Bran Holloway, disenchanted")
    assert(not dropRow(GLOVES).de:IsShown(), "done: no Disenchant button")
    assert(not dropRow(GLOVES).start:IsShown())
    assert(not ns.WonTonight("bran holloway"), "a disenchant isn't a win")
    clearPrinted()
    wow.type("/nlc wins")
    assert(printed():find("No main-spec wins tonight.", 1, true), printed())
    window().tabs.log:Click()
    assert(logLine():find("Bran Holloway", 1, true) and logLine():find(ns.ItemText(GLOVES) .. " · disenchanted", 1, true), logLine())
    window().tabs.drops:Click()
    wow.type("/nlc undo")
    eq(#ns.db.log, 0)
    assert(dropRow(GLOVES).de:IsShown(), "undone: it can be handed out again")
end)

-- The picker's button for a raider.
local function pick(name)
    for _, f in ipairs(wow.frames) do
        if f.who == name and f:IsShown() then return f end
    end
end

test("the disenchanter is picked from the group in the window", function()
    local ns = lootBoss()
    eq(window().disenchanter:GetText(), "Set a disenchanter")
    window().disenchanter:Click()
    assert(not dropRow(GLOVES), "the names are in place of the drops")
    assert(pick("Vespera Ashward") and pick("Odo Fenwick") and pick("Bran Holloway") and pick("Kadmai Moonwhisper"))
    assert(not window().pickNobody:IsShown(), "nobody to take off")
    pick("Bran Holloway"):Click()
    eq(ns.db.disenchanter, "Bran Holloway")
    eq(window().disenchanter:GetText(), "Disenchanter: Bran Holloway")
    eq(#ns.db.log, 0)
    assert(not window().picker:IsShown())
    dropRow(GLOVES).de:Click()
    eq(ns.db.log[1].who, "Bran Holloway")
    window().disenchanter:Click()
    eq(pick("Bran Holloway").style, "primary")
    window().pickNobody:Click()
    eq(ns.db.disenchanter, nil)
    eq(window().disenchanter:GetText(), "Set a disenchanter")
end)

test("Disenchant with nobody set, or someone who isn't here, asks who and gives it to them", function()
    local ns = lootBoss()
    dropRow(GLOVES).de:Click()
    assert(window().picker:IsShown())
    assert(window().pickFor:GetText():find("Felheart Gloves", 1, true))
    window():Hide() -- closed without picking: forgotten
    wow.type("/nlc show")
    assert(dropRow(GLOVES) and not window().picker:IsShown())
    wow.type("/nlc disenchanter Someone Else")
    eq(window().disenchanter:GetText(), "Disenchanter: Someone Else")
    dropRow(GLOVES).de:Click()
    pick("Odo Fenwick"):Click()
    eq(ns.db.disenchanter, "Odo Fenwick")
    eq(ns.db.log[1].who, "Odo Fenwick")
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · Done · Odo Fenwick, disenchanted")
end)

test("no Disenchant while the item is being rolled; the disenchanter is kept between sessions", function()
    local ns = lootBoss()
    wow.type("/nlc disenchanter Bran Holloway")
    dropRow(CHOKER).start:Click()
    assert(not dropRow(CHOKER).de:IsShown())
    clearPrinted()
    ns.Disenchant(17109, CHOKER)
    assert(printed():find("is still being decided: call it off first.", 1, true), printed())
    eq(#ns.db.log, 0)
    eq(ns.db.disenchanter, "Bran Holloway")
    wow.type("/nlc disenchanter none")
    eq(ns.db.disenchanter, nil)
end)

test("a drop of two copies stays open until both are handed out: two disenchants, or a win then a disenchant", function()
    local ns = start()
    wow.leader = true
    wow.raid({ VESPERA, ODO, BRAN })
    wow.type("/nlc disenchanter Bran Holloway")
    wow.kill(663, "Lucifron")
    local corpse = wow.npc(12118)
    wow.open({ { GLOVES, 4, corpse }, { GLOVES, 4, corpse } })
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].n, 2)
    dropRow(GLOVES).de:Click()
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · 1 of 2 handed out · Bran Holloway, disenchanted · New · first time seen, so it's rolled")
    assert(dropRow(GLOVES).de:IsShown(), "a copy is left")
    dropRow(GLOVES).de:Click()
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · Done · Bran Holloway, disenchanted; Bran Holloway, disenchanted")
    assert(not dropRow(GLOVES).de:IsShown())
    local a, b = ns.db.log[1], ns.db.log[2]
    eq(a.who .. a.id, b.who .. b.id)
    assert(a.at ~= b.at, "the same second: the bot would take them for one award")

    ns = start()
    wow.leader = true
    wow.raid({ VESPERA, ODO, BRAN })
    wow.type("/nlc disenchanter Bran Holloway")
    wow.kill(663, "Lucifron")
    corpse = wow.npc(12118)
    wow.open({ { GLOVES, 4, corpse }, { GLOVES, 4, corpse } })
    dropRow(GLOVES).start:Click()
    wow.roll("Vespera Ashward", 40)
    wow.wait(30)
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · 1 of 2 handed out · Vespera Ashward, main spec 40 · New · first time seen, so it's rolled")
    assert(dropRow(GLOVES).start:IsShown() and dropRow(GLOVES).de:IsShown(), "the second copy can be rolled or disenchanted")
    dropRow(GLOVES).de:Click()
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · Done · Vespera Ashward, main spec 40; Bran Holloway, disenchanted")
end)

test("two drops of one item: an award closes the older one only", function()
    local ns = lootBoss()
    wow.type("/nlc disenchanter Bran Holloway")
    dropRow(GLOVES).de:Click()
    wow.wait(1)
    wow.kill(664, "Magmadar")
    wow.open({ { GLOVES, 4, wow.npc(11982) } })
    eq(#ns.tonight, 4)
    local older, newer
    for _, f in ipairs(wow.frames) do
        if f.drop and f.drop.link == GLOVES and f:IsShown() then
            if f.drop.boss == "Lucifron" then older = f else newer = f end
        end
    end
    eq(older.state:GetText(), "Lucifron · Done · Bran Holloway, disenchanted")
    assert(newer.de:IsShown(), "Magmadar's copy is still to hand out")
end)

test("award times stay in order and unique, across items, seconds and /nlc undo", function()
    local ns = lootBoss()
    wow.type("/nlc disenchanter Bran Holloway")
    -- Two of A and one of B in one second, then A again in the next.
    ns.Disenchant(16805, GLOVES)
    ns.Disenchant(16805, GLOVES)
    ns.Disenchant(18000, SASH)
    wow.wait(1)
    ns.Disenchant(16805, GLOVES)
    -- Undo the last and hand it out again in the same second: not the undone award's time.
    wow.type("/nlc undo")
    ns.Disenchant(16805, GLOVES)
    local log, seen = ns.db.log, {}
    eq(#log, 4)
    for i, e in ipairs(log) do
        local key = e.who .. "|" .. e.id .. "|" .. e.at
        assert(not seen[key], "two awards with one identity: " .. key)
        seen[key] = true
        if i > 1 then assert(e.at > log[i - 1].at, "the log stays in time order") end
    end
    local u = ns.db.undone[1]
    assert(not seen[u.who .. "|" .. u.id .. "|" .. u.at], "the re-award reused the undone award's time")
end)

test("in a raid the window says how many have the addon, and asks them once", function()
    local ns = start()
    wow.raid({ { "Seren", "Vale", rank = "Officer", class = "PRIEST" }, { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" } })
    ns.ShowLootWindow("drops")
    eq(_G.NoctisLootCouncilLoot.addons:GetText(), "Addon: 1 of 3 (/nlc who)")
    wow.fire("CHAT_MSG_ADDON", "NoctisLS", "1:1:1:" .. ns.Encode("LH", "Noctis", "", "", "", "0.1.9"), "RAID", "Seren Vale", "", 0, 0, "", 0)
    eq(_G.NoctisLootCouncilLoot.addons:GetText(), "Addon: 2 of 3 (/nlc who)")
    wow.wait(1)
    local asked = 0
    for _, m in ipairs(wow.addon) do if m.prefix == "NoctisLS" and m.text:find("LW", 1, true) then asked = asked + 1 end end
    eq(asked, 1)
end)


test("a raid's master looter who isn't the leader gets the window by itself; someone else's doesn't", function()
    start()
    wow.raid({ VESPERA })
    wow.masterLooter = { raid = 1 } -- raid1 is us
    wow.kill(663, "Lucifron")
    wow.open({ { SASH, 4, wow.npc(12118) } })
    assert(window() and window():IsShown())
    start()
    wow.raid({ VESPERA })
    wow.masterLooter = { raid = 2 }
    wow.kill(663, "Lucifron")
    wow.open({ { SASH, 4, wow.npc(12118) } })
    eq(window(), nil)
end)

test("an award goes to the drop it was started from: the older one's boss, and that row is done", function()
    local ns = start()
    wow.leader = true
    wow.raid({ VESPERA, BRAN })
    wow.kill(663, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(12118) } })
    wow.close()
    wow.wait(120)
    wow.kill(664, "Gehennas")
    wow.open({ { CHOKER, 4, wow.npc(12259) } })
    wow.close()
    eq(#ns.tonight, 2)
    local first, second = ns.tonight[1], ns.tonight[2]
    eq(first.boss, "Lucifron")
    eq(second.boss, "Gehennas")
    wow.wait(5)
    ns.StartItem(first.id, first.link, "roll", first)
    wow.roll("Vespera Ashward", 50)
    wow.wait(30)
    local e = ns.db.log[1]
    eq(e.boss, "Lucifron")
    eq(e.drop, first.at)
    assert(ns.DropState(first):find("^Done"), ns.DropState(first))
    assert(not ns.DropState(second):find("^Done"), ns.DropState(second))
    -- Started from the newer row instead, the newer boss.
    ns.StartItem(second.id, second.link, "roll", second)
    wow.roll("Bran Holloway", 50)
    wow.wait(30)
    eq(ns.db.log[2].boss, "Gehennas")
    assert(ns.DropState(second):find("^Done"), ns.DropState(second))
end)

test("another loot master's award is matched to the drop of the boss it names", function()
    local ns = start()
    wow.leader = true
    local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
    wow.raid({ VESPERA, BRAN, SEREN })
    wow.kill(663, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(12118) } })
    wow.close()
    wow.wait(120)
    wow.kill(664, "Gehennas")
    wow.open({ { CHOKER, 4, wow.npc(12259) } })
    wow.close()
    local first, second = ns.tonight[1], ns.tonight[2]
    wow.wait(5)
    -- Seren gave out the newer copy first; its award comes shared, with its boss and no row.
    wow.fire("CHAT_MSG_ADDON", "NoctisLS", "1:1:1:" .. ns.Encode("LA", "Noctis", 17109, CHOKER, "Bran Holloway", "MAGE",
        time(), "ms", 60, "", "Molten Core", "Gehennas", 1, 0, "", "Seren Vale"), "RAID", "Seren Vale", "", 0, 0, "", 0)
    eq(#ns.db.log, 1)
    assert(ns.DropState(second):find("^Done"), ns.DropState(second))
    assert(not ns.DropState(first):find("^Done"), ns.DropState(first))
    eq(ns.OpenDrop(17109), first)
end)

test("Disenchant is refused while another loot master runs the item, or once they've handed it out", function()
    local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
    local ns = lootBoss()
    wow.raid({ VESPERA, ODO, BRAN, SEREN })
    wow.type("/nlc disenchanter Bran Holloway")
    local drop = dropRow(GLOVES).drop
    wow.message("Seren Vale", "RAID", "S", 4242, GLOVES, "roll", 30)
    clearPrinted()
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 0)
    assert(printed():find("Seren Vale is running " .. GLOVES, 1, true), printed())
    -- Another item of ours isn't held up.
    ns.Disenchant(17109, CHOKER, dropRow(CHOKER).drop)
    eq(#ns.db.log, 1)
    wow.message("Seren Vale", "RAID", "E", 4242, "") -- called off
    eq(ns.CopiesLeft(drop), 1)
    ns.LogAward({ id = 16805, link = GLOVES, who = "Vespera Ashward", how = "ms", drop = drop })
    eq(ns.CopiesLeft(drop), 0)
    local n = #ns.db.log
    clearPrinted()
    ns.Disenchant(16805, GLOVES, drop) -- the picker was still open
    eq(#ns.db.log, n)
    assert(printed():find("already been handed out", 1, true), printed())
end)

-- Seren, another loot master, ends a roll for the gloves; the award itself comes later. named: with an addon
-- from before 1.1.0, whose end says the winner's name and not which award it is.
local function serenAwards(n, named)
    local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
    local ns = lootBoss()
    wow.raid({ VESPERA, ODO, BRAN, SEREN })
    wow.type("/nlc disenchanter Bran Holloway")
    local drop = dropRow(GLOVES).drop
    drop.n = n
    wow.message("Seren Vale", "RAID", "S", 4242, GLOVES, "roll", 30)
    wow.wait(30)
    local at = time()
    if named then wow.message("Seren Vale", "RAID", "E", 4242, "Vespera Ashward")
    else wow.message("Seren Vale", "RAID", "E", 4242, "Vespera Ashward", 16805, at) end
    clearPrinted()
    local function award()
        wow.message("Seren Vale", "RAID", "LA", "Noctis", 16805, GLOVES, "Vespera Ashward", "WARLOCK", at, "ms", 90)
    end
    return ns, drop, award, at
end

test("between another loot master's roll ending and their award arriving, the copy is taken", function()
    for _, named in ipairs({ false, true }) do
        local ns, drop, award = serenAwards(1, named)
        eq(ns.CopiesLeft(drop), 0)
        ns.Disenchant(16805, GLOVES, drop) -- the picker was open
        eq(#ns.db.log, 0)
        assert(printed():find("already been handed out", 1, true), printed())
        eq(dropRow(GLOVES).state:GetText(), "Lucifron · Done · Vespera Ashward")
        award()
        eq(#ns.db.log, 1)
        eq(ns.CopiesLeft(drop), 0)
        eq(#ns.PromisedAwards(), 0)
    end
end)

test("of two copies, the one another loot master didn't give out can still be disenchanted", function()
    local ns, drop, award = serenAwards(2)
    eq(ns.CopiesLeft(drop), 1)
    assert(ns.Disenchant(16805, GLOVES, drop))
    eq(ns.CopiesLeft(drop), 0)
    award()
    eq(#ns.db.log, 2)
    eq(ns.CopiesLeft(drop), 0)
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 2)
end)

test("another loot master's award that came first, was taken back or called off holds no copy", function()
    local ns, drop, award, at = serenAwards(2)
    award()
    wow.message("Seren Vale", "RAID", "E", 4242, "Vespera Ashward", 16805, at) -- the end again, after the award
    eq(ns.CopiesLeft(drop), 1)

    ns, drop, award, at = serenAwards(1)
    wow.message("Seren Vale", "RAID", "LU", "Noctis", 16805, "Vespera Ashward", at)
    eq(ns.CopiesLeft(drop), 1)

    ns, drop = serenAwards(1)
    wow.message("Seren Vale", "RAID", "LU", "Noctis", 16805, "Vespera Ashward", time())
    wow.message("Seren Vale", "RAID", "S", 4243, GLOVES, "roll", 30)
    wow.message("Seren Vale", "RAID", "E", 4243, "")
    eq(ns.CopiesLeft(drop), 1)
    -- Nor does one from someone who doesn't run the loot.
    wow.message("Odo Fenwick", "RAID", "E", 1, "Odo Fenwick", 16805, time())
    eq(ns.CopiesLeft(drop), 1)
end)

test("the end of our own roll names the award, and a roll called off names none", function()
    local ns = lootBoss()
    dropRow(CHOKER).start:Click()
    wow.type("/nlc cancel")
    eq(wow.messages("E")[1][3], "")
    dropRow(CHOKER).start:Click()
    wow.roll("Vespera Ashward", 40)
    wow.wait(30)
    local e, award = wow.messages("E")[2], ns.db.log[1]
    eq(e[3], "Vespera Ashward")
    eq(e[4], "17109")
    eq(e[5], tostring(award.at))
end)

test("an award heard of first stays on its drop when it comes, though its loot master's clock is behind ours", function()
    local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
    -- The end first, as it should be, or the award first; a minute behind, or two hours.
    for _, behind in ipairs({ 60, 7200 }) do
        for _, awardFirst in ipairs({ false, true }) do
            local ns = lootBoss()
            wow.raid({ VESPERA, ODO, BRAN, SEREN })
            wow.type("/nlc disenchanter Bran Holloway")
            local drop = dropRow(GLOVES).drop
            wow.wait(30)
            local at = time() - behind -- before the drop, by our clock
            local function ended() wow.message("Seren Vale", "RAID", "E", 4242, "Vespera Ashward", 16805, at) end
            local function award()
                wow.message("Seren Vale", "RAID", "LA", "Noctis", 16805, GLOVES, "Vespera Ashward", "WARLOCK", at, "ms", 90)
            end
            if awardFirst then award() ended() else ended() award() end
            eq(#ns.PromisedAwards(), 0)
            eq(ns.CopiesLeft(drop), 0)
            ns.Disenchant(16805, GLOVES, drop)
            eq(#ns.db.log, 1)
            eq(ns.db.log[1].at, at, "the award keeps its own time: it's how the bot knows it")
        end
    end
end)

test("a shared award from before the drop, never heard of here, isn't taken for the new drop's", function()
    local ns = lootBoss()
    wow.raid({ VESPERA, { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true } })
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 16805, GLOVES, "Vespera Ashward", "WARLOCK", time() - 3000, "ms", 90)
    eq(ns.CopiesLeft(dropRow(GLOVES).drop), 1)
end)

test("Disenchant tells the other loot masters at once which copy is gone", function()
    local ns = lootBoss()
    wow.type("/nlc disenchanter Bran Holloway")
    ns.Disenchant(16805, GLOVES, dropRow(GLOVES).drop)
    local e = wow.messages("E")[1]
    eq(e[3], "Bran Holloway")
    eq(e[4], "16805")
    eq(e[5], tostring(ns.db.log[1].at))
end)

test("Disenchant waits for a council that waits for its loot master, however long, and one we came in on", function()
    local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
    local DORAN = { "Doran", "Pike", rank = "Officer", class = "WARRIOR", assist = true }
    local ns = lootBoss()
    wow.raid({ VESPERA, ODO, BRAN, SEREN, DORAN })
    wow.type("/nlc disenchanter Bran Holloway")
    local drop = dropRow(GLOVES).drop
    wow.message("Seren Vale", "RAID", "S", 4242, 16805, "council", 30, "Seren Vale", "Seren Vale", GLOVES, "k")
    wow.message("Seren Vale", "RAID", "P", 4242, "vote", "", "ms")
    for _ = 1, 10 do -- twenty minutes
        wow.wait(120)
        wow.message("Seren Vale", "RAID", "H", 4242, 16805)
    end
    -- A third loot master's item, started and ended meanwhile, doesn't make us forget it.
    wow.message("Doran Pike", "RAID", "S", 77, CHOKER, "roll", 30)
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 0)
    wow.message("Doran Pike", "RAID", "E", 77, "")
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 0)
    wow.message("Seren Vale", "RAID", "E", 4242, "")
    assert(ns.Disenchant(16805, GLOVES, drop))

    -- We never heard it start (a reload): H names the item.
    ns = lootBoss()
    wow.raid({ VESPERA, ODO, BRAN, SEREN })
    wow.type("/nlc disenchanter Bran Holloway")
    wow.message("Vespera Ashward", "RAID", "H", 1, 16805) -- doesn't run the loot
    eq(ns.OtherLoot(), nil)
    wow.message("Seren Vale", "RAID", "H", 4242, 16805)
    ns.Disenchant(16805, GLOVES, dropRow(GLOVES).drop)
    eq(#ns.db.log, 0)
    wow.wait(181) -- they went quiet (a crash): free again
    assert(ns.Disenchant(16805, GLOVES, dropRow(GLOVES).drop))
end)

-- Two more loot masters, and a disenchanter set.
local function twoOthers()
    local ns = lootBoss()
    wow.raid({ VESPERA, ODO, BRAN, { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true },
        { "Doran", "Pike", rank = "Officer", class = "WARRIOR", assist = true } })
    wow.type("/nlc disenchanter Bran Holloway")
    return ns, dropRow(GLOVES).drop
end

test("hearing that a vote is still going never shortens its hold, and tells a latecomer how long it has", function()
    local ns, drop = twoOthers()
    wow.message("Seren Vale", "RAID", "S", 4242, 16805, "council", 30, "Seren Vale", "Seren Vale", GLOVES, "k")
    wow.message("Seren Vale", "RAID", "P", 4242, "vote", 300, "ms")
    wow.wait(12)
    wow.message("Seren Vale", "RAID", "H", 4242, 16805) -- even one that doesn't say how long
    wow.wait(285)
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 0)
    wow.wait(70)
    eq(ns.OtherLoot(), nil)
    -- A latecomer, who missed the start and the vote's.
    ns, drop = twoOthers()
    wow.message("Seren Vale", "RAID", "H", 4242, 16805, 288)
    wow.wait(287)
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 0)
end)

test("two loot masters disenchanting to the same player keep both awards, whatever their clocks say", function()
    local ns, drop = twoOthers()
    drop.n = 2
    local ahead = time() + 5
    wow.message("Seren Vale", "RAID", "E", 0, "Bran Holloway", 16805, ahead)
    wow.wait(5)
    assert(ns.Disenchant(16805, GLOVES, drop)) -- at the very time Seren's says
    eq(ns.CopiesLeft(drop), 0)
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 16805, GLOVES, "Bran Holloway", "MAGE", ahead, "de")
    eq(#ns.db.log, 2)
    assert(ns.db.log[1].at ~= ns.db.log[2].at)
    eq(ns.CopiesLeft(drop), 0)
    ns.Disenchant(16805, GLOVES, drop)
    eq(#ns.db.log, 2)
end)

test("two drops of an item, given out by loot masters whose clocks disagree on the order, are both gone", function()
    local ns, first = twoOthers()
    first.boss = nil
    wow.wait(5)
    local a = time()
    wow.message("Seren Vale", "RAID", "E", 0, "Bran Holloway", 16805, a)
    wow.wait(5)
    local second = { id = 16805, link = GLOVES, n = 1, at = time() }
    ns.tonight[#ns.tonight + 1] = second
    wow.wait(5)
    local b = time() - 60
    wow.message("Doran Pike", "RAID", "E", 0, "Bran Holloway", 16805, b)
    eq(ns.CopiesLeft(first), 0)
    eq(ns.CopiesLeft(second), 0)
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 16805, GLOVES, "Bran Holloway", "MAGE", a, "de")
    eq(ns.CopiesLeft(first), 0)
    eq(ns.CopiesLeft(second), 0)
    wow.message("Doran Pike", "RAID", "LA", "Noctis", 16805, GLOVES, "Bran Holloway", "MAGE", b, "de")
    eq(#ns.db.log, 2)
    eq(ns.CopiesLeft(first), 0)
    eq(ns.CopiesLeft(second), 0)
end)

local function pickRow(name)
    for _, f in ipairs(wow.frames) do
        if f.who == name and f:IsVisible() and f.parent == window().picker then return f end
    end
end

test("the raid's leader sets the master looter from the window, and goes back to group loot", function()
    local ns = lootBoss()
    eq(window().looter:GetText(), "Set a master looter")
    window().looter:Click()
    eq(window().dropsHead:GetText(), "WHO IS MASTER LOOTER?")
    assert(not window().pickNobody:IsShown(), "it's group loot already")
    clearPrinted()
    pickRow("Vespera Ashward"):Click()
    eq(#wow.lootAsked, 1)
    eq(wow.lootAsked[1][1], Enum.LootMethod.Masterlooter)
    eq(wow.lootAsked[1][2], "Vespera Ashward")
    eq(ns.db.disenchanter, nil, "the other picker's business")
    wow.wait(2)
    assert(printed():find("Master looter: Vespera Ashward.", 1, true), printed())
    eq(window().looter:GetText(), "Master looter: Vespera Ashward")
    eq(ns.IsLootMaster(), false)
    window().looter:Click()
    window().pickNobody:Click()
    wow.wait(2)
    eq(wow.lootAsked[2][1], Enum.LootMethod.Group)
    assert(printed():find("Back to group loot.", 1, true), printed())
    eq(window().looter:GetText(), "Set a master looter")
end)

test("a loot method the game didn't change is told, with the script to type; nothing asks by itself", function()
    lootBoss()
    wow.lootRefused = true
    clearPrinted()
    wow.type("/nlc masterlooter me")
    wow.wait(2)
    assert(printed():find('/run C_PartyInfo.SetLootMethod(Enum.LootMethod.Masterlooter, "Kadmai Moonwhisper")', 1, true), printed())
    wow.wait(600)
    eq(#wow.lootAsked, 1)
end)

test("only the group's leader sets the master looter, and only someone in the group", function()
    lootBoss()
    wow.type("/nlc masterlooter Mira Away")
    assert(printed():find("Mira Away isn't in your group.", 1, true), printed())
    window().looter:Click()
    wow.leader = false -- passed on while picking
    wow.fire("PARTY_LEADER_CHANGED")
    assert(not window().picker:IsShown() and not window().looter:IsShown() and window().disenchanter:IsShown())
    eq(window().dropsHead:GetText(), "TONIGHT'S DROPS")
    wow.type("/nlc masterlooter me")
    assert(printed():find("Only the group's leader can set the master looter.", 1, true), printed())
    eq(#wow.lootAsked, 0)
    wow.masterLooter = { raid = 2 }
    wow.type("/nlc masterlooter")
    assert(printed():find("Master looter: Vespera Ashward.", 1, true), printed())
end)

test("Open roll on a drop's row, a council item's too", function()
    local ns = lootBoss()
    assert(dropRow(SASH).open:IsShown())
    dropRow(SASH).open:Click()
    eq(ns.CurrentRoll().open, true)
    assert(window().rollSub:GetText():find("Open roll", 1, true), window().rollSub:GetText())
    assert(not dropRow(SASH).open:IsShown(), "running: no buttons")
    wow.roll("Bran Holloway", 64)
    wow.wait(30)
    eq(dropRow(SASH).state:GetText(), "Lucifron · Done · Bran Holloway, open roll 64")
end)

test("the raid's leader sets the loot threshold from the window, in the heading's place", function()
    local ns = lootBoss()
    eq(plain(window().threshold:GetText()), "Threshold: Uncommon")
    assert(not window().dropsHead:IsShown())
    window().threshold:Click()
    eq(window().dropsHead:GetText(), "WHAT IS THE LOOT THRESHOLD?")
    assert(window().dropsHead:IsShown() and not window().threshold:IsShown() and not window().pickNobody:IsShown())
    clearPrinted()
    local epic
    for _, f in ipairs(wow.frames) do
        if f.quality == 4 and f.parent == window().picker and f:IsVisible() then epic = f end
    end
    eq(plain(epic:GetText()), "Epic and up")
    epic:Click()
    eq(#wow.thresholdAsked, 1)
    eq(wow.thresholdAsked[1], 4)
    eq(#wow.lootAsked, 0, "the master looter is left alone")
    eq(ns.db.disenchanter, nil)
    eq(plain(window().threshold:GetText()), "Threshold: Epic")
    wow.wait(2)
    assert(plain(printed()):find("Loot threshold: Epic and up.", 1, true), printed())
    -- The names are back in the picker's buttons afterwards.
    window().looter:Click()
    pickRow("Vespera Ashward"):Click()
    eq(wow.lootAsked[1][2], "Vespera Ashward")
    eq(#wow.thresholdAsked, 1)
end)

test("only the leader has the threshold's button, and it goes when the lead does", function()
    lootBoss()
    window().threshold:Click()
    wow.leader = false
    wow.fire("PARTY_LEADER_CHANGED")
    assert(not window().picker:IsShown() and not window().threshold:IsShown())
    assert(window().dropsHead:IsShown())
    eq(window().dropsHead:GetText(), "TONIGHT'S DROPS")
end)

test("a game that won't say what the threshold is has no button for it, only the heading", function()
    lootBoss()
    wow.lootUnreadable = true
    wow.fire("PARTY_LOOT_METHOD_CHANGED")
    assert(not window().threshold:IsShown())
    assert(window().dropsHead:IsShown())
    eq(window().dropsHead:GetText(), "DROPS")
end)

test("councilall: every row's button is the council's but a roll item's, and the window says so", function()
    local ns = lootBoss()
    assert(window().decisions:GetText():find("No decisions from Discord yet", 1, true), window().decisions:GetText())
    wow.type("/nlc councilall on")
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · Council item")
    eq(dropRow(GLOVES).start:GetText(), "Council")
    eq(dropRow(GLOVES).other:GetText(), "Roll instead")
    eq(dropRow(SASH).state:GetText(), "Lucifron · Council item · Warlock priority")
    eq(dropRow(CHOKER).start:GetText(), "Roll")
    eq(window().decisions:GetText(), "Every item goes to the council, except 1 marked as roll items")
    assert(window().hint:GetText():find("Council for every item is on", 1, true), window().hint:GetText())
    dropRow(GLOVES).start:Click()
    eq(ns.CouncilSession().link, GLOVES)
    wow.type("/nlc cancel")
    wow.type("/nlc councilall off")
    eq(dropRow(GLOVES).start:GetText(), "Roll")
    eq(dropRow(GLOVES).state:GetText(), "Lucifron · New · first time seen, so it's rolled")
    assert(window().hint:GetText():find("officers' vote", 1, true), window().hint:GetText())
end)

test("councilall: a new item isn't said to be rolled", function()
    start()
    wow.leader = true
    wow.raid({ VESPERA })
    wow.type("/nlc councilall on")
    clearPrinted()
    wow.kill(663, "Lucifron")
    wow.open({ { GLOVES, 4, wow.npc(12118) } })
    assert(printed():find("It goes to the council", 1, true), printed())
    assert(not printed():find("New items are rolled", 1, true), printed())
end)

test("a /reload keeps tonight's drops and what's been handed out, and opening the corpse again adds nothing", function()
    local ns = start()
    wow.leader = true
    wow.raid({ VESPERA, ODO, BRAN })
    wow.kill(663, "Lucifron")
    local corpse = wow.npc(12118)
    local slots = { { SASH, 4, corpse }, { GLOVES, 4, corpse }, { GLOVES, 4, corpse } }
    wow.open(slots)
    dropRow(SASH).start:Click()
    wow.roll("Vespera Ashward", 40)
    wow.wait(31)
    dropRow(GLOVES).start:Click()
    wow.roll("Odo Fenwick", 50)
    wow.wait(31)
    local drops = #ns.db.drops

    local function reload(db, change)
        if change then change(db) end
        ns = start(db)
        wow.leader = true
        wow.raid({ VESPERA, ODO, BRAN })
        clearPrinted()
    end
    reload(ns.db)
    eq(#ns.tonight, 2)
    wow.open({ { wow.link(3, "Grey Thing", 0), 0, wow.npc(1) } })
    eq(window(), nil, "nothing new to hand out: it stays closed")
    wow.type("/nlc show")
    eq(dropRow(SASH).state:GetText(), "Lucifron · Done · Vespera Ashward, main spec 40")
    assert(dropRow(GLOVES).state:GetText():find("1 of 2 handed out", 1, true), dropRow(GLOVES).state:GetText())
    -- The gloves still on the corpse.
    wow.open({ { GLOVES, 4, corpse } })
    eq(#ns.tonight, 2)
    eq(#ns.db.drops, drops, "nor counted as another drop")
    eq(ns.db.items[16805].seen, 2)
    dropRow(GLOVES).start:Click()
    wow.roll("Bran Holloway", 60)
    wow.wait(31)
    assert(dropRow(GLOVES).state:GetText():find("Done", 1, true), dropRow(GLOVES).state:GetText())
    -- The next kill of the same boss is another.
    wow.wait(700)
    wow.kill(663, "Lucifron")
    wow.open({ { SASH, 4, (corpse:gsub("%x+$", "00000ABCDE")) } })
    eq(#ns.tonight, 3)

    -- Another character's list is its own, and kept for it; an old one goes, and so does rubbish.
    reload(ns.db, function(db)
        db.tonight = { ["seren vale"] = db.tonight["kadmai moonwhisper"], ["bran holloway"] = { { id = 1, link = "x", n = 1, at = 1790000000 - 13 * 3600 } },
            ["kadmai moonwhisper"] = { { id = 2, link = "y", n = 1 }, "z", { id = "3" } }, [4] = {}, junk = "junk" }
    end)
    eq(#ns.tonight, 0)
    eq(#ns.db.tonight["seren vale"], 3)
    eq(ns.db.tonight["bran holloway"], nil)
    reload(ns.db, function(db) db.tonight = "junk" end)
    eq(#ns.tonight, 0)
end)

test("the preview's sample drops never reach the saved list", function()
    local ns = start()
    wow.type("/nlc preview master")
    assert(#ns.tonight > 0)
    eq(#NoctisLootCouncilDB.tonight["kadmai moonwhisper"], 0)
    wow.type("/nlc preview off")
    eq(#ns.tonight, 0)
end)
