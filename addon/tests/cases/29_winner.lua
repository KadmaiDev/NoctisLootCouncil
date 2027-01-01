-- Changing who got an item after it was awarded (Winner.lua), and with it whose main-spec win it is.
local BOOTS = wow.link(16805, "Felheart Boots", 4)
local SASH = wow.link(18000, "Sash of the Unseen", 4)
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
local TARNIA = { "Tarnia", "Moonwhisper", rank = "Core", class = "PRIEST" }
local BRAN = { "Bran", "Holloway", rank = "Social", class = "MAGE" }
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }

-- Us as loot master with a boss looted: the boots (one, or two) and a sash.
local function looted(boots)
    local ns = start()
    wow.leader = true
    wow.raid({ VESPERA, TARNIA, BRAN, SEREN })
    wow.kill(663, "Lucifron")
    local corpse, slots = wow.npc(12118), { { SASH, 4 }, { BOOTS, 4 } }
    if boots == 2 then slots[3] = { BOOTS, 4 } end
    for _, s in ipairs(slots) do s[3] = corpse end
    wow.open(slots)
    return ns
end

local function rolls(item, ...) -- name, roll, name, roll...
    local list = { ... }
    wow.type("/nlc start " .. item)
    for i = 1, #list, 2 do wow.roll(list[i], list[i + 1]) end
    wow.wait(31)
end

local function row(link)
    for _, f in ipairs(wow.frames) do
        if f.drop and f.drop.link == link and f:IsVisible() then return f end
    end
end

local function logRow(n)
    for _, f in ipairs(wow.frames) do
        if f.award and f:IsVisible() then
            n = n - 1
            if n == 0 then return f end
        end
    end
end

local function press(text)
    for _, f in ipairs(wow.frames) do
        if (f.kind == "Button" or f.kind == "CheckButton") and f:IsVisible() and (f:GetText() == text or f.label and f.label:GetText() == text
            or type(f:GetText()) == "string" and f:GetText():find("|c%x+" .. text .. "|r")) then
            return f:Click()
        end
    end
    error("no button " .. text)
end

local function log(ns)
    local out = {}
    for i, e in ipairs(ns.db.log) do out[i] = e.who .. " " .. e.how end
    return table.concat(out, ", ")
end

test("winner: the item goes to someone else, and the main-spec win with it", function()
    local ns = looted()
    rolls(BOOTS, "Vespera Ashward", 90, "Tarnia Moonwhisper", 40)
    local old = ns.db.log[1]
    assert(ns.WonTonight("vespera ashward"))
    row(BOOTS).change:Click()
    local w = NoctisLootCouncilLoot
    eq(w.dropsHead:GetText(), "WHO GETS IT INSTEAD?")
    assert(w.pickFor:GetText():find("went to Vespera Ashward (main spec)", 1, true), w.pickFor:GetText())
    press("Tarnia Moonwhisper")
    eq(log(ns), "Tarnia Moonwhisper ms")
    local e = ns.db.log[1]
    eq(e.id, 16805)
    eq(e.class, "PRIEST")
    eq(e.boss, "Lucifron")
    eq(e.at, old.at + 1, "its place in the night, but not the same second")
    eq(e.drop, old.drop)
    eq(e.roll, nil, "that was the other one's")
    eq(e.note, "changed by the loot master, was Vespera Ashward")
    eq(#ns.db.undone, 1)
    eq(ns.db.undone[1].who, "Vespera Ashward")
    eq(ns.db.undone[1].at, old.at)
    assert(not ns.WonTonight("vespera ashward") and ns.WonTonight("tarnia moonwhisper"))
    assert(wow.said():find(BOOTS .. " goes to Tarnia Moonwhisper (main spec), not Vespera Ashward.", 1, true), wow.said())
    eq(row(BOOTS).state:GetText(), "Lucifron · Done · Tarnia Moonwhisper, main spec")
    -- The next roll goes by it: Vespera first though lower.
    rolls(SASH, "Tarnia Moonwhisper", 95, "Vespera Ashward", 10)
    eq(log(ns), "Tarnia Moonwhisper ms, Vespera Ashward ms")
end)

test("winner: changed while a roll is running, the standings follow", function()
    local ns = looted()
    rolls(BOOTS, "Vespera Ashward", 90)
    wow.type("/nlc start " .. SASH)
    wow.roll("Vespera Ashward", 80)
    wow.roll("Tarnia Moonwhisper", 30)
    eq(ns.RollStandings()[1].name, "Tarnia Moonwhisper")
    wow.type("/nlc winner " .. BOOTS .. " Tarnia Moonwhisper")
    eq(ns.RollStandings()[1].name, "Vespera Ashward")
end)

test("winner: what it counts as can change, with the winner or without", function()
    local ns = looted()
    rolls(BOOTS, "Vespera Ashward", 90)
    row(BOOTS).change:Click()
    press("Off spec")
    press("Vespera Ashward")
    eq(log(ns), "Vespera Ashward os")
    eq(ns.db.log[1].roll, 90, "still their roll")
    assert(not ns.WonTonight("vespera ashward"))
    assert(wow.said():find("Vespera Ashward's " .. BOOTS .. " counts as off spec.", 1, true), wow.said())
    wow.type("/nlc winner bran, ms") -- the last award; a first name will do
    eq(log(ns), "Bran Holloway ms")
    wow.type("/nlc winner 16805 Bran Holloway, disenchant")
    eq(log(ns), "Bran Holloway de")
    assert(not ns.WonTonight("bran holloway"))
    clearPrinted()
    wow.type("/nlc winner bran")
    assert(printed():find("Bran Holloway already has", 1, true), printed())
    eq(#ns.db.undone, 3)
end)

test("winner: a second main spec for one who had won before it; a council's stays the council's", function()
    local ns = looted()
    rolls(BOOTS, "Tarnia Moonwhisper", 90)
    wow.wait(60)
    rolls(SASH, "Vespera Ashward", 50)
    wow.type("/nlc winner " .. SASH .. " Tarnia Moonwhisper")
    eq(log(ns), "Tarnia Moonwhisper ms, Tarnia Moonwhisper ms2")
    wow.type("/nlc winner " .. BOOTS .. " Bran Holloway")
    wow.type("/nlc winner " .. BOOTS .. " Tarnia Moonwhisper")
    eq(ns.db.log[1].how, "ms", "the sash came later")
    ns.db.log[2] = { id = 18000, link = SASH, who = "Vespera Ashward", at = time(), how = "council", tags = "Long-term upgrade", note = "council vote, 3 of 4; bid: Long-term upgrade" }
    wow.type("/nlc winner " .. SASH .. " Bran Holloway")
    local e = ns.db.log[2]
    eq(e.how, "council")
    eq(e.tags, nil)
    eq(e.note, "changed by the loot master, was Vespera Ashward")
end)

test("winner: nobody, and the item can be rolled for again", function()
    local ns = looted()
    rolls(BOOTS, "Vespera Ashward", 90)
    assert(not row(BOOTS).start:IsShown())
    row(BOOTS).change:Click()
    press("Nobody")
    eq(#ns.db.log, 0)
    eq(#ns.db.undone, 1)
    assert(row(BOOTS).start:IsShown() and not row(BOOTS).change:IsShown())
    assert(wow.said():find(BOOTS .. " no longer goes to Vespera Ashward.", 1, true), wow.said())
    rolls(BOOTS, "Vespera Ashward", 20)
    wow.type("/nlc winner nobody")
    eq(#ns.db.log, 0)
end)

test("winner: two copies are told apart in the loot log, and no two awards of an item share a second", function()
    local ns = looted(2)
    wow.type("/nlc start " .. BOOTS .. " x2")
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.wait(31)
    local first, second = ns.db.log[1].at, ns.db.log[2].at
    eq(second, first + 1)
    row(BOOTS).change:Click()
    assert(NoctisLootCouncilLoot.logPane:IsShown(), "which of the two?")
    eq(logRow(1).award.who, "Tarnia Moonwhisper", "newest first")
    logRow(2).change:Click()
    press("Bran Holloway")
    assert(NoctisLootCouncilLoot.logPane:IsShown(), "back to the log")
    eq(log(ns), "Tarnia Moonwhisper ms, Bran Holloway ms")
    eq(ns.db.log[2].at, second + 1)
    -- Back again: not the time of the one taken back either.
    wow.type("/nlc winner Vespera Ashward")
    eq(ns.db.log[2].at, second + 2)
    NoctisLootCouncilLoot.tabs.drops:Click()
    assert(not row(BOOTS).start:IsShown(), "both still handed out")
end)

test("winner: the loot log a page at a time, tonight's wins in gold", function()
    local ns = start()
    for i = 1, 40 do
        ns.db.log[i] = { id = 100 + i, link = SASH, who = "Raider " .. i, at = time() - (40 - i) * 3600, how = i == 39 and "os" or "ms", roll = i }
    end
    wow.type("/nlc winner")
    local w, gold = NoctisLootCouncilLoot, ns.C.gold
    eq(logRow(1).who:GetText(), "Raider 40")
    eq(logRow(1).how:GetText(), "main spec 40")
    eq(logRow(1).how.textColour[1], gold[1])
    assert(logRow(2).how.textColour[1] ~= gold[1], "off spec")
    assert(logRow(16).how.textColour[1] ~= gold[1], "last night's")
    assert(not w.newer:IsShown())
    w.older:Click()
    eq(logRow(1).who:GetText(), "Raider 24")
    w.older:Click()
    eq(logRow(1).who:GetText(), "Raider 16", "the last page is full")
    assert(not w.older:IsShown())
    w.newer:Click()
    w.newer:Click()
    eq(logRow(1).who:GetText(), "Raider 40")
end)

test("winner: after the raid, from that night's names or the guild's, and only told to us", function()
    local ns = start()
    local at = time() - 15 * 3600
    ns.db.log = { { id = 16805, link = BOOTS, who = "Vespera Ashward", class = "WARLOCK", at = at, how = "ms", roll = 12, nms = 1, nos = 0, inst = "Molten Core", guild = "Noctis" } }
    ns.db.got = { { id = 18000, who = "Tarnia Moonwhisper", class = "PRIEST", at = at + 600 } }
    wow.type("/nlc show log")
    logRow(1).change:Click()
    press("Tarnia Moonwhisper")
    local e = ns.db.log[1]
    eq(e.who, "Tarnia Moonwhisper")
    eq(e.class, "PRIEST")
    eq(e.at, at + 1, "still that night's")
    eq(e.inst, "Molten Core")
    eq(e.guild, "Noctis")
    eq(e.nms, nil, "somebody else did want it")
    eq(#wow.sent, 0)
    wow.roster = { { name = "Odo Fenwick", class = "MAGE" } }
    clearPrinted()
    wow.type("/nlc winner " .. BOOTS .. " Odo Fenwik")
    assert(printed():find("Nobody called Odo Fenwik", 1, true), printed())
    eq(ns.db.log[1], e)
    wow.type("/nlc winner " .. BOOTS .. " odo fenwick")
    eq(ns.db.log[1].who, "Odo Fenwick")
    eq(ns.db.log[1].class, "MAGE")
end)

test("winner: only for who runs the loot; raiders have no buttons for it", function()
    local ns = looted()
    rolls(BOOTS, "Vespera Ashward", 90)
    wow.leader = false
    clearPrinted()
    wow.type("/nlc winner Tarnia Moonwhisper")
    assert(printed():find("Only the raid's leader", 1, true), printed())
    eq(log(ns), "Vespera Ashward ms")
    wow.type("/nlc show log")
    assert(logRow(1) and not logRow(1).change:IsShown())
    wow.type("/nlc show")
    assert(not row(BOOTS).change:IsShown())
end)

test("winner: another loot master's award can be changed; one taken back while picking closes the question", function()
    local ns = looted()
    local at = time()
    local function hear(...) wow.fire("CHAT_MSG_ADDON", "NoctisLS", "1:1:1:" .. ns.Encode(...), "RAID", "Seren Vale", "", 0, 0, "", 0) end
    hear("LA", "Noctis", 16805, BOOTS, "Vespera Ashward", "WARLOCK", at, "ms", 88, nil, "Molten Core", "Lucifron", 3, 1, nil, "Seren Vale")
    row(BOOTS).change:Click()
    press("Bran Holloway")
    eq(log(ns), "Bran Holloway ms")
    eq(ns.db.log[1].by, nil, "ours now")
    eq(ns.db.log[1].nms, 3)
    row(BOOTS).change:Click()
    hear("LU", "Noctis", 16805, "Bran Holloway", ns.db.log[1].at)
    eq(#ns.db.log, 0)
    assert(not NoctisLootCouncilLoot.picker:IsShown())
    assert(row(BOOTS).start:IsShown())
end)

test("winner: wrong words change nothing", function()
    local ns = looted()
    wow.type("/nlc winner Bran Holloway")
    assert(printed():find("The loot log is empty.", 1, true), printed())
    rolls(BOOTS, "Vespera Ashward", 90)
    clearPrinted()
    wow.type("/nlc winner " .. SASH .. " Bran Holloway")
    assert(printed():find("That item isn't in the loot log.", 1, true), printed())
    wow.type("/nlc winner " .. BOOTS)
    wow.type("/nlc winner Bran Holloway, maybe")
    local _, n = printed():gsub("Who won it%?", "")
    eq(n, 2)
    eq(log(ns), "Vespera Ashward ms")
end)
