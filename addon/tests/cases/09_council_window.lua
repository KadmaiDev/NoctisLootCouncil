-- The council window.

local SASH = wow.link(18000, "Sash of the Unseen", 4)
local BELT = wow.link(16818, "Netherwind Belt", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local DORAN = { "Doran", "Pike", rank = "Officer", class = "WARRIOR" }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
local ODO = { "Odo", "Fenwick", rank = "Trial", class = "MAGE" }

local function lootMaster()
    local ns = start()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA, ODO })
    wow.type("/nlc councillors Seren Vale, Doran Pike, Kadmai Moonwhisper")
    wow.type("/nlc council " .. SASH .. " Warlock priority")
    wow.cache[16818] = { "Netherwind Belt", 4 }
    clearPrinted()
    return ns
end

local function bid(who, resp, tags, note, gain, gear)
    wow.message(who, "WHISPER", "B", wow.ns.CouncilSession().sid, resp, tags or "", note or "", gain or "", gear or "")
end

local function window() return NoctisLootCouncilCouncil end

test("it opens for the loot master with the item, its priority and the time left to bid", function()
    lootMaster()
    wow.type("/nlc start " .. SASH)
    assert(window():IsShown())
    eq(window().item:GetText(), wow.ns.ItemText(SASH))
    eq(window().priority:GetText(), "Warlock priority")
    eq(window().phase:GetText(), "Bids close in 0:30")
    wow.wait(5)
    eq(window().phase:GetText(), "Bids close in 0:25")
end)

test("candidates: main spec first, with what they wear, earlier loot, tags and note, and no upgrade %", function()
    local ns = lootMaster()
    ns.db.log[1] = { id = 1, link = "x", who = "Ilsa Marrow", at = wow.clock - 4 * 86400, how = "ms" }
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms", "BIS", "last piece of my set", "14.2", "16818")
    bid("Vespera Ashward", "os")
    wow.roll("Odo Fenwick", 70)
    local text = {}
    for _, f in ipairs(wow.frames) do
        if f.kind == "FontString" and f.text and f:IsVisible() then text[#text + 1] = f.text end
    end
    local all = table.concat(text, "\n")
    assert(all:find("Ilsa Marrow", 1, true), all)
    assert(all:find("Netherwind Belt", 1, true), all)
    assert(not all:find("14%", 1, true), "an upgrade % from 0.1.0 isn't shown")
    assert(all:find("1 item, 4 days ago", 1, true), all)
    assert(all:find('BIS  "last piece of my set"', 1, true), all)
    assert(all:find("Odo Fenwick · trial", 1, true), all)
    assert(all:find("no addon: rolled 70", 1, true), all)
    assert(all:find("Off spec, not candidates: Vespera Ashward", 1, true), all)
end)

-- The row frame showing this candidate.
local function rowOf(name)
    for _, f in ipairs(wow.frames) do
        if f.bid and f.bid.name == name and f:IsShown() then return f end
    end
end

test("what a candidate wears shows the game's tooltip under the mouse, and so does the item itself", function()
    lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms", "", "", "", "16818,19999")
    bid("Vespera Ashward", "ms", "", "", "", "0")
    bid("Odo Fenwick", "ms")
    local row = rowOf("Ilsa Marrow")
    -- Two slots (rings, trinkets): each its own, by the client's link; one not loaded is asked for once.
    assert(row.worn[1]:IsShown() and row.worn[2]:IsShown())
    eq(row.worn[1].text:GetText(), wow.ns.ItemText(BELT))
    eq(row.worn[2].text:GetText(), "item:19999")
    wow.wait(3)
    local asks = 0
    for _, id in ipairs(wow.requested) do if id == 19999 then asks = asks + 1 end end
    eq(asks, 1)
    assert(not GameTooltip:IsShown())
    row.worn[1]:Run("OnEnter")
    assert(GameTooltip:IsShown())
    eq(GameTooltip.link, "item:16818")
    eq(GameTooltip.owner, row.worn[1])
    row.worn[1]:Run("OnLeave")
    assert(not GameTooltip:IsShown())
    -- An empty slot and no addon: words, and nothing to show.
    local empty = rowOf("Vespera Ashward")
    eq(empty.worn[1].text:GetText(), "nothing")
    assert(not empty.worn[2]:IsShown())
    empty.worn[1]:Run("OnEnter")
    assert(not GameTooltip:IsShown())
    local none = rowOf("Odo Fenwick")
    assert(not none.worn[1]:IsShown())
    eq(none.wears:GetText(), "-")
    -- The item being decided.
    window().itemTip:Run("OnEnter")
    assert(GameTooltip:IsShown())
    eq(GameTooltip.link, "item:18000::::::::60:::::::::")
end)

test("voting from the window: the button sends the vote, and again takes it back", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    assert(not rowOf("Ilsa Marrow").vote:IsShown(), "no voting during bids")
    assert(not window().why[1]:IsShown(), "no reasons during bids")
    wow.wait(30)
    local row = rowOf("Ilsa Marrow")
    assert(row.vote:IsShown())
    assert(window().whyLabel:IsShown())
    eq(window().why[2].label:GetText(), "Biggest upgrade")
    row.vote:Click()
    assert(printed():find("Tick at least one reason first", 1, true), printed())
    eq(ns.CouncilSession().votes["kadmai moonwhisper"], nil)
    window().why[2]:SetChecked(true)
    window().why[2]:Run("OnClick")
    row.vote:Click()
    eq(ns.CouncilSession().votes["kadmai moonwhisper"], "ilsa marrow")
    eq(ns.CouncilSession().why["kadmai moonwhisper"][1], "upgrade")
    assert(window().why[2]:GetChecked())
    eq(row.vote:GetText(), "Voted")
    eq(row.votes:GetText(), "1")
    assert(window().council:GetText():find("Kadmai Moonwhisper (you) · voted", 1, true), window().council:GetText())
    row.vote:Click()
    eq(ns.CouncilSession().votes["kadmai moonwhisper"], nil)
end)

test("the loot master's Award needs a reason, then awards with it", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(30)
    local row = rowOf("Vespera Ashward")
    row.award:Click()
    assert(printed():find("Give a reason first", 1, true))
    eq(ns.CouncilSession().phase, "vote")
    window().reason:SetText("Ilsa won the last one")
    row.award:Click()
    eq(ns.db.log[1].who, "Vespera Ashward")
    eq(window().phase:GetText(), "Awarded to Vespera Ashward.")
end)

test("Roll off is between the most-voted candidates", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    bid("Odo Fenwick", "ms")
    wow.wait(30)
    wow.message("Seren Vale", "WHISPER", "V", ns.CouncilSession().sid, "ilsa marrow", "fit")
    wow.message("Doran Pike", "WHISPER", "V", ns.CouncilSession().sid, "odo fenwick", "loot")
    eq(window().rolloff:GetText(), "Roll off: Ilsa, Odo")
    window().rolloff:Click()
    assert(wow.said():find("Roll-off for " .. SASH .. " between Ilsa Marrow, Odo Fenwick", 1, true), wow.said())
end)

test("a council member's window: no Award, and they sit out their own bid", function()
    local ns = start()
    wow.raid({ SEREN, ILSA })
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    assert(window():IsShown())
    wow.message("Ilsa Marrow", "WHISPER", "B", 301, "ms", "", "", "", "")
    wow.message("Kadmai Moonwhisper", "WHISPER", "B", 301, "ms", "", "", "", "")
    wow.message("Seren Vale", "WHISPER", "P", 301, "vote", 300)
    local row = rowOf("Ilsa Marrow")
    assert(not row.award:IsShown())
    assert(not row.vote:IsShown(), "a candidate can't vote")
    assert(window().council:GetText():find("(you) · sits out", 1, true), window().council:GetText())
    assert(not window().reason:IsShown())
    assert(not window().why[1]:IsShown(), "no reasons for a candidate")
end)

test("more candidates than rows: a page at a time, and the ninth can be voted in", function()
    local ns = start()
    local members = { SEREN, DORAN }
    for i = 1, 9 do members[#members + 1] = { "Raider" .. i, "Test", rank = "Raider", class = "MAGE" } end
    wow.raid(members)
    wow.type("/nlc councillors Seren Vale, Doran Pike, Kadmai Moonwhisper")
    wow.type("/nlc start " .. SASH .. " council")
    -- In name order, so Raider9 Test is on the second page.
    for i = 1, 9 do bid("Raider" .. i .. " Test", "ms") end
    wow.wait(30)
    assert(not rowOf("Raider9 Test"), "not on the first page")
    eq(window().more:GetText(), "Candidates 1-8 of 9")
    assert(window().nextPage:IsShown())
    assert(not window().prev:IsEnabled())
    window().nextPage:Click()
    eq(window().more:GetText(), "Candidates 9-9 of 9")
    assert(rowOf("Raider9 Test"), "the ninth has a row on the second page")
    assert(not rowOf("Raider1 Test"))
    local sid = ns.CouncilSession().sid
    wow.message("Seren Vale", "WHISPER", "V", sid, "raider9 test", "loot")
    wow.message("Doran Pike", "WHISPER", "V", sid, "raider9 test", "loot")
    window().why[3]:SetChecked(true)
    window().why[3]:Run("OnClick")
    rowOf("Raider9 Test").vote:Click()
    eq(ns.db.log[1].who, "Raider9 Test")
    eq(ns.db.log[1].note, "council vote, 3 of 3: less loot so far")
    window().prev:Click()
    eq(window().more:GetText(), "Candidates 1-8 of 9")
end)

test("candidates' names are in their class colour", function()
    lootMaster()
    RAID_CLASS_COLORS = { WARLOCK = { colorStr = "ff8788ee" } }
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    local text = rowOf("Ilsa Marrow").name:GetText()
    RAID_CLASS_COLORS = nil
    eq(text, "|cff8788eeIlsa Marrow|r")
end)

test("the reason typed for one award doesn't carry over to the next item", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(30)
    window().reason:SetText("first tier piece")
    ns.CouncilAward("ilsa marrow", window().reason:GetText())
    wow.type("/nlc council " .. BELT)
    wow.type("/nlc start " .. BELT)
    assert(window():IsShown())
    eq(window().reason:GetText(), "")
end)

-- 1.4.0: who voted for whom and why, before you've voted yourself
local function councillor(names)
    local ns = start()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA, { "Seren", "Hale", rank = "Officer", class = "MAGE" } })
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 30, "Seren Vale", names or "Seren Vale,Doran Pike,Kadmai Moonwhisper", SASH, "k")
    wow.message("Ilsa Marrow", "WHISPER", "B", 301, "ms", "BIS", "", "", "")
    wow.message("Vespera Ashward", "WHISPER", "B", 301, "ms", "", "", "", "")
    return ns
end

test("the council sees who voted for whom and why before voting themselves, and it follows changed votes", function()
    councillor()
    local ilsa, vespera = rowOf("Ilsa Marrow"), rowOf("Vespera Ashward")
    eq(ilsa:GetHeight(), 40)
    eq(ilsa.voters:GetText(), "")
    wow.message("Seren Vale", "WHISPER", "P", 301, "vote", 300, "ms")
    local tall, window0 = ilsa:GetHeight(), window():GetHeight()
    assert(tall > 40, "room for the votes from the start of the vote")
    assert(not ilsa.votersTip:IsShown(), "nothing to point at yet")
    wow.message("Seren Vale", "WHISPER", "V", 301, "ilsa marrow", "loot,upgrade", 1)
    wow.message("Doran Pike", "WHISPER", "V", 301, "vespera ashward", "fit", 1)
    assert(ilsa.vote:IsShown())
    eq(ilsa.vote:GetText(), "Vote") -- we haven't voted
    eq(ilsa.voters:GetText(), "Seren: biggest upgrade, less loot so far")
    eq(vespera.voters:GetText(), "Doran: class fit")
    -- No row (nor its Vote button) moved as they came in.
    eq(ilsa:GetHeight(), tall)
    eq(vespera:GetHeight(), tall)
    eq(window():GetHeight(), window0)
    -- Doran changes his mind, then takes it back.
    wow.message("Doran Pike", "WHISPER", "V", 301, "ilsa marrow", "effort", 2)
    eq(vespera.voters:GetText(), "")
    eq(ilsa.voters:GetText(), "Seren: biggest upgrade, less loot so far   Doran: effort")
    wow.message("Doran Pike", "WHISPER", "V", 301, "", "", 3)
    eq(ilsa.voters:GetText(), "Seren: biggest upgrade, less loot so far")
    -- Ours is there too.
    window().why[1]:SetChecked(true)
    window().why[1]:Run("OnClick")
    ilsa.vote:Click()
    eq(ilsa.voters:GetText(), "Seren: biggest upgrade, less loot so far   You: class fit")
end)

test("votes under the mouse: a line each; two on the council with one first name are told apart", function()
    councillor("Seren Vale,Seren Hale,Kadmai Moonwhisper")
    wow.message("Seren Vale", "WHISPER", "P", 301, "vote", 300, "ms")
    wow.message("Seren Vale", "WHISPER", "V", 301, "ilsa marrow", "fit", 1)
    wow.message("Seren Hale", "WHISPER", "V", 301, "ilsa marrow", "loot", 1)
    local row = rowOf("Ilsa Marrow")
    eq(row.voters:GetText(), "Seren Vale: class fit   Seren Hale: less loot so far")
    local lines = {}
    GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
    GameTooltip.AddDoubleLine = function(_, left, right) lines[#lines + 1] = left .. " = " .. right end
    row.votersTip:Run("OnEnter")
    assert(GameTooltip:IsShown())
    eq(table.concat(lines, "\n"), "Votes for Ilsa Marrow\nSeren Vale = class fit\nSeren Hale = less loot so far")
    row.votersTip:Run("OnLeave")
    assert(not GameTooltip:IsShown())
end)
