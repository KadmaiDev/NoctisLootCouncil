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

test("durability in the raid check: worst first, broken items, who hasn't answered; the dead and the far too", function()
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
    eq(plain(row().names), "Bea Test 23% (2 broken), Ann Test 41%, Cal Test 88% (1 broken)\nNo answer from: Fay Test")
    eq(row().count:GetText(), "2/5")
    row().tell:Click()
    eq(wow.sent[1][1], "Needs a repair: Bea Test 23% (2 broken), Ann Test 41%, Cal Test 88% (1 broken)")
    -- Asked again while it's open, so a repair shows.
    hear(NEW, "100,0", "Ann Test")
    hear(NEW, "100,0", "Bea Test")
    hear(NEW, "100,0", "Cal Test")
    hear(NEW, "0,0", "Dee Test") -- wears nothing that can break
    hear(NEW, "99,0", "Fay Test")
    wow.wait(2)
    eq(plain(row().names), "Nobody needs a repair\nNo answer from: Dee Test")
    assert(not row().tell:IsShown())
    wow.wait(30)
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
    eq(plain(row().names), "Doran Pike 23% (1 broken), Ilsa Marrow 41%\nNo answer from: Mira Thornfield")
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
    eq(tip(), "Durability | 2/4\n \nNeeds a repair (2)\nBea Test | 23% (1 broken)\nAnn Test | 41%\n \nNo answer (1)\nPia Test"
        .. "\n \nFine (2)\nCal Test | 77%\nKadmai Moonwhisper | 96%")
    hear(NEW, "100,0", "Bea Test")
    wow.wait(2)
    assert(tip():find("Needs a repair (1)\nAnn Test | 41%", 1, true), tip())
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
    eq(over("Blessing of Kings"), "Blessing of Kings | 0/2\n \nMissing, from Pal (1)\nRolf Test\n \nMissing, from Pam (1)\nAnn Test")
    assert(over("Flask or elixir"):find("Running out (1)\nRolf Test | 2 min", 1, true), tip())
    -- The row left says so only after the next one was entered.
    for _, f in ipairs(wow.frames) do
        if f.label and f.tell and f:IsVisible() and f.label:GetText() == "Blessing of Kings" then f:Run("OnLeave") end
    end
    assert(tip():find("Flask or elixir", 1, true))
end)
