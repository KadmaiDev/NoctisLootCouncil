-- Durability: ours told to the raid in LibDurability's messages, and the raid check's line of who
-- needs a repair.

local NEW, OLD = "LibDRBLT", "Durability"
local function said(prefix)
    local out = {}
    for _, m in ipairs(wow.addon) do if m.prefix == prefix then out[#out + 1] = m.text end end
    return table.concat(out, " ")
end
local function hear(prefix, text, from, channel) wow.fire("CHAT_MSG_ADDON", prefix, text, channel or "RAID", from) end
local function mate(first, class, more)
    local m = more or {}
    m[1], m[2], m.class, m.buffs = first, "Test", class or "MAGE", {}
    return m
end
local function raid(...)
    local ns = start()
    wow.raid({ ... })
    wow.durability = { [1] = { 50, 100 }, [5] = { 0, 100 }, [16] = { 100, 100 } }
    return ns
end
local function row()
    for _, f in ipairs(wow.frames) do
        if f.label and f.tell and f:IsVisible() and f.label:GetText() == "Durability" then return f end
    end
end
local function plain(fs) return (fs:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

test("durability: a ready check or a question is answered once, where it was asked", function()
    local ns = raid(mate("Ann"))
    local percent, broken = ns.MyDurability()
    eq(percent, 50)
    eq(broken, 1)
    wow.fire("READY_CHECK", "Ann Test", 30)
    eq(said(NEW), "", "not all 40 at the same moment")
    wow.wait(3)
    eq(said(NEW), "50,1")
    eq(said(OLD), "")
    hear(OLD, "R", "Ann Test")
    hear(OLD, "R", "Ann Test")
    wow.wait(3)
    eq(said(OLD), "50,1")
    eq(said(NEW), "50,1")
    eq(wow.addon[1].channel, "RAID")
end)

test("durability: another loot addon asking both ways gets one answer", function()
    raid(mate("Ann"))
    hear(NEW, "R", "Ann Test")
    hear(OLD, "R", "Ann Test")
    wow.wait(3)
    eq(said(NEW), "50,1")
    eq(said(OLD), "")
end)

test("durability: an instance group is spoken to in its own chat, and each chat is answered by itself", function()
    local ns = raid(mate("Ann"))
    local function where(prefix)
        local out = {}
        for _, m in ipairs(wow.addon) do if m.prefix == prefix then out[#out + 1] = m.channel .. " " .. m.text end end
        table.sort(out)
        return table.concat(out, ", ")
    end
    wow.fire("READY_CHECK", "Ann Test", 30)
    hear(NEW, "R", "Ann Test", "INSTANCE_CHAT") -- while the first answer is on its way
    hear(NEW, "R", "Ann Test", "RAID")
    wow.wait(3)
    eq(where(NEW), "INSTANCE_CHAT 50,1, RAID 50,1")
    wow.wait(10)
    hear(NEW, "R", "Ann Test", "INSTANCE_CHAT")
    hear(OLD, "R", "Ann Test", "RAID")
    hear(NEW, "50,1", "Kadmai Moonwhisper", "RAID") -- DBM's answer, somewhere else
    wow.wait(3)
    eq(where(NEW), "INSTANCE_CHAT 50,1, INSTANCE_CHAT 50,1, RAID 50,1")
    eq(where(OLD), "RAID 50,1")
    wow.instanceGroup = true
    ns.RequestDurability()
    eq(wow.addon[#wow.addon].channel, "INSTANCE_CHAT")
    wow.instanceGroup = nil
end)

-- A raid of raid checks and library users: how many questions one ready check brings.
test("durability: a ready check is the question; the open window asks later, and one asks for all", function()
    raid(mate("Ann"), mate("Bea"))
    wow.type("/nlc raidcheck ready any")
    wow.fire("READY_CHECK", "Ann Test", 30)
    assert(row(), "it opened")
    wow.wait(1)
    hear(NEW, "80,0", "Ann Test")
    hear(NEW, "70,1", "Bea Test")
    wow.wait(2)
    eq(said(NEW), "50,1", "our own answer, no question")
    eq(plain(row().names), "Kadmai Moonwhisper 50% (1 broken), Bea Test 70% (1 broken)")
    wow.wait(24)
    hear(NEW, "R", "Bea Test") -- Bea's window asked first
    hear(OLD, "R", "Bea Test")
    wow.wait(28)
    eq(said(NEW), "50,1 50,1", "ours needn't")
    wow.wait(26)
    eq(said(NEW), "50,1 50,1 R")
end)

test("durability: a question to only the newer or only the older libraries doesn't stand in for ours", function()
    for _, prefix in ipairs({ NEW, OLD }) do
        local ns = raid(mate("Ann"))
        wow.type("/nlc raidcheck")
        for _ = 1, 3 do
            wow.wait(18)
            hear(prefix, "R", "Ann Test")
        end
        local asked = 0
        for _, m in ipairs(wow.addon) do if m.prefix == NEW and m.text == "R" then asked = asked + 1 end end
        eq(asked, 2, prefix)
        NoctisLootCouncilRaidCheck:Hide()
    end
end)

test("durability: opened by hand it asks at once, after a ready check and in a new group too", function()
    raid(mate("Ann"))
    wow.fire("READY_CHECK", "Ann Test", 30)
    wow.wait(5)
    wow.type("/nlc raidcheck")
    eq(said(NEW), "50,1 R")
    NoctisLootCouncilRaidCheck:Hide()
    wow.group, wow.inRaid = {}, false
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.raid({ mate("Cal") })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.type("/nlc raidcheck")
    eq(said(NEW), "50,1 R R")
end)

test("durability: with DBM answering for us, we don't", function()
    raid(mate("Ann"))
    hear(NEW, "R", "Ann Test")
    hear(NEW, "50,1", "Kadmai Moonwhisper") -- DBM's answer, come back to us
    wow.wait(3)
    eq(said(NEW), "")
    wow.wait(10)
    hear(NEW, "R", "Ann Test")
    wow.wait(3)
    eq(said(NEW), "50,1", "that was the last question's")
end)

test("durability: nothing said on our own, to our own question, or when nothing worn can break", function()
    local ns = start()
    wow.durability = { [1] = { 50, 100 } }
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    wow.wait(3)
    eq(#wow.addon, 0)
    ns = raid(mate("Ann"))
    hear(NEW, "R", "Kadmai Moonwhisper")
    wow.wait(3)
    eq(said(NEW), "")
    wow.durability = {}
    eq(ns.MyDurability(), nil)
    hear(NEW, "R", "Ann Test")
    wow.wait(3)
    eq(said(NEW), "")
    wow.durability = { [1] = { wow.SECRET, wow.SECRET } }
    eq(ns.MyDurability(), nil)
end)

test("durability in the raid check: only those with something broken, most broken first, and who hasn't answered; the dead and the far too", function()
    local ns = raid(mate("Ann"), mate("Bea", "ROGUE", { dead = true }), mate("Cal", "PRIEST", { far = true }), mate("Dee"),
        mate("Eve", "MAGE", { offline = true }), mate("Fay"))
    wow.durability = { [1] = { 90, 100 } }
    wow.type("/nlc raidcheck")
    eq(said(NEW), "R")
    eq(said(OLD), "R")
    hear(NEW, "41,0", "Ann Test")
    hear(OLD, "23,2", "Bea Test")
    hear(NEW, "88,1", "Cal Test")
    hear(NEW, "50,0", "Dee Test")
    hear(NEW, "10,0", "Zed Stranger")
    hear(NEW, "junk", "Fay Test")
    hear(NEW, "900,0", "Fay Test")
    wow.wait(2)
    eq(plain(row().names), "Bea Test 23% (2 broken), Cal Test 88% (1 broken)\nNo answer from: Fay Test")
    eq(row().count:GetText(), "3/5")
    row().tell:Click()
    eq(wow.sent[1][1], "Needs a repair: Bea Test 23% (2 broken), Cal Test 88% (1 broken)")
    -- Asked again while it's open, so a repair shows.
    hear(NEW, "100,0", "Ann Test")
    hear(NEW, "100,0", "Bea Test")
    hear(NEW, "100,0", "Cal Test")
    hear(NEW, "0,0", "Dee Test") -- wears nothing that can break
    hear(NEW, "99,0", "Fay Test")
    wow.wait(2)
    eq(plain(row().names), "Nobody needs a repair\nNo answer from: Dee Test")
    assert(not row().tell:IsShown())
    wow.wait(24) -- the next question comes 30 to 50 seconds after the last
    eq(said(NEW), "R")
    wow.wait(24)
    eq(said(NEW), "R R")
    -- An old answer says nothing about now.
    wow.wait(300)
    eq(ns.DurabilityOf({ key = "ann test", unit = "raid2" }), nil)
end)

test("durability: not asked during a fight, and a long list of no answers is cut short", function()
    local mates = {}
    for i = 1, 12 do mates[i] = mate("R" .. string.char(96 + i)) end
    raid(unpack(mates))
    wow.type("/nlc raidcheck")
    assert(plain(row().names):find("No answer from: Ra Test, Rb Test, Rc Test, Rd Test, Re Test, Rf Test and 6 more$"), plain(row().names))
    wow.combat = true
    wow.wait(60)
    eq(said(NEW), "R")
end)

test("durability without the raid tools: still told to others", function()
    wow.noRaidTools = true
    local ok, err = pcall(function()
        raid(mate("Ann"))
        hear(NEW, "R", "Ann Test")
        hear(NEW, "80,0", "Ann Test")
        wow.wait(3)
        eq(said(NEW), "50,1")
    end)
    wow.noRaidTools = nil
    assert(ok, err)
end)

test("durability in the preview: sample gear, repaired once told, and nothing sent", function()
    start()
    wow.type("/nlc preview raidcheck")
    eq(plain(row().names), "Doran Pike 23% (1 broken)\nNo answer from: Mira Thornfield")
    row().tell:Click()
    wow.wait(6)
    eq(plain(row().names), "Nobody needs a repair\nNo answer from: Mira Thornfield")
    wow.type("/nlc preview raidcheck")
    assert(plain(row().names):find("Doran Pike 23%", 1, true))
    eq(#wow.addon, 0)
end)

-- The tooltip's lines, "left | right".
local function tip()
    if not GameTooltip:IsShown() then return nil end
    local out = {}
    for i, l in ipairs(GameTooltip.tipLines) do out[i] = (l[1] .. (l[2] and " | " .. l[2] or "")):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
    return table.concat(out, "\n")
end

test("raid check: a line under the mouse lists everyone, one to a line, and follows the raid", function()
    raid(mate("Ann"), mate("Bea"), mate("Cal"), mate("Pia", "PRIEST"))
    wow.type("/nlc raidcheck")
    hear(NEW, "41,0", "Ann Test")
    hear(NEW, "23,1", "Bea Test")
    hear(NEW, "77,0", "Cal Test")
    wow.wait(2)
    wow.durability = { [1] = { 96, 100 } }
    wow.wait(2)
    row():Run("OnEnter")
    eq(tip(), "Durability | 3/4\n \nNeeds a repair (1)\nBea Test | 23% (1 broken)\n \nNo answer (1)\nPia Test"
        .. "\n \nFine (3)\nAnn Test | 41%\nCal Test | 77%\nKadmai Moonwhisper | 96%")
    hear(NEW, "38,2", "Ann Test")
    wow.wait(2)
    assert(tip():find("Needs a repair (2)\nAnn Test | 38% (2 broken)\nBea Test", 1, true), tip())
    row():Run("OnLeave")
    eq(tip(), nil)
    wow.wait(4)
    eq(tip(), nil, "it doesn't come back by itself")
    row():Run("OnEnter")
    NoctisLootCouncilRaidCheck:Hide()
    eq(tip(), nil)
end)

test("raid check: a buff's list under the mouse, by paladin and what's running out", function()
    raid(mate("Ann"), mate("Rolf", "ROGUE"), mate("Pal", "PALADIN"), mate("Pam", "PALADIN"))
    for _, m in ipairs(wow.group) do
        if m[1] == "Rolf" then m.buffs = { { "Elixir of the Mongoose", 17538, 130, 3600 } } end
    end
    hear("PLPWR", "SELF nn@030000000", "Pal Test")
    hear("PLPWR", "SELF nn@000000300", "Pam Test")
    wow.type("/nlc raidcheck")
    local function over(label)
        for _, f in ipairs(wow.frames) do
            if f.label and f.tell and f:IsVisible() and f.label:GetText() == label then f:Run("OnEnter") return tip() end
        end
    end
    eq(over("Blessing of Kings"), "Blessing of Kings | 0/2\nFrom Pal, Pam\n \nMissing, from Pal (1)\nRolf Test\n \nMissing, from Pam (1)\nAnn Test")
    for _, m in ipairs(wow.group) do
        if m[1] == "Ann" then m.buffs = { { "Flask of the Titans", 17626, 5000, 7200 } } end
        if m[1] == "Pal" then m.buffs = { { "Elixir of the Mongoose", 17538, 3000, 3600 }, { "Well Fed", 1, 800, 900 }, { "Greater Armor", 11348, 3000, 3600 } } end
    end
    wow.wait(2)
    eq(over("Flask or elixir"), "Flask or elixir | 3/5\n \nMissing (2)\nKadmai Moonwhisper\nPam Test\n \nRunning out (1)\nRolf Test | Elixir of the Mongoose, 2 min"
        .. "\n \nHas one (2)\nAnn Test | Flask of the Titans\nPal Test | Elixir of the Mongoose, Greater Armor")
    -- The row left says so only after the next one was entered.
    for _, f in ipairs(wow.frames) do
        if f.label and f.tell and f:IsVisible() and f.label:GetText() == "Blessing of Kings" then f:Run("OnLeave") end
    end
    assert(tip():find("Flask or elixir", 1, true))
end)
