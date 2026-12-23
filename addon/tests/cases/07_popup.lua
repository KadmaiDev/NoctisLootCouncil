-- Addon messages and the raider's pop-up.

local SASH = wow.link(18000, "Sash of the Unseen", 4)
local BELT = wow.link(16818, "Netherwind Belt", 4)
local HELM = wow.link(16866, "Helm of Might", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local DORAN = { "Doran", "Pike", rank = "Officer", class = "WARRIOR" }

-- The player as a raider in Seren's raid (Seren is the loot master).
local function raider()
    local ns = start()
    wow.player.class = "WARLOCK"
    wow.raid({ SEREN, DORAN })
    clearPrinted()
    return ns
end

local function popup() return NoctisLootCouncilPopup end

test("messages: fields with tabs and line breaks survive the trip", function()
    local ns = start()
    local f = ns.Decode(ns.Encode("B", 12, "a\tb", "line\nnext", "back\\slash", ""))
    eq(f[1], "B")
    eq(f[2], "12")
    eq(f[3], "a\tb")
    eq(f[4], "line\nnext")
    eq(f[5], "back\\slash")
    eq(f[6], "")
end)

test("a roll from the loot master opens the pop-up; Main spec rolls 1-100 and closes it", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    assert(popup():IsShown())
    eq(popup().item:GetText(), wow.ns.ItemText(HELM)) -- the name in its colour, without the brackets chat adds
    assert(not popup().note:IsShown(), "no note on a roll item")
    popup().ms:Click()
    eq(wow.rolled[1], 1)
    eq(wow.rolled[2], 100)
    assert(not popup():IsShown())
end)

test("Off spec rolls 1-99; Pass just closes; the loot master ending it closes it too", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    popup().os:Click()
    eq(wow.rolled[2], 99)
    wow.rolled = nil
    wow.message("Seren Vale", "RAID", "S", 102, HELM, "roll", 30)
    popup().pass:Click()
    eq(wow.rolled, nil)
    wow.message("Seren Vale", "RAID", "S", 103, HELM, "roll", 30)
    wow.message("Seren Vale", "RAID", "E", 103)
    assert(not popup():IsShown())
end)

test("the pop-up closes itself when time is up", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    wow.wait(29)
    assert(popup():IsShown())
    eq(popup().timer:GetText(), "0:01")
    wow.wait(1)
    assert(not popup():IsShown())
end)

test("the loot master's own roll: everyone in the raid gets the pop-up, the loot master too", function()
    local ns = start()
    wow.raid({ SEREN })
    wow.type("/nlc start " .. HELM)
    local s = wow.messages("S")[1]
    eq(s.channel, "RAID")
    eq(s[3], HELM)
    eq(s[4], "roll")
    assert(popup():IsShown())
    popup().ms:Click() -- the loot master's roll counts like anyone's
    wow.wait(30)
    assert(wow.said():find("Kadmai Moonwhisper wins", 1, true), wow.said())
    eq(#wow.messages("E"), 1)
end)

test("a message from someone outside the group is ignored", function()
    raider()
    wow.message("Stranger Danger", "WHISPER", "S", 101, HELM, "roll", 30)
    eq(popup(), nil)
end)

test("council item: tags and a note, and Main spec sends the bid to the loot master and council only", function()
    local ns = raider()
    wow.equip[18000] = { "Armor", "Cloth", "INVTYPE_WAIST", class = 4, sub = 1 }
    wow.gear[6] = BELT
    wow.message("Seren Vale", "RAID", "S", 201, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH)
    assert(popup():IsShown())
    assert(popup().note:IsShown())
    eq(popup().info:GetText(), "For the council; shown with the award if you win.", "no upgrade % for the raider to lean on")
    popup().chips[1]:SetChecked(true) -- BIS
    popup().chips[3]:SetChecked(true) -- Sidegrade
    popup().note:SetText("first upgrade in weeks")
    popup().ms:Click()
    eq(wow.rolled, nil, "no roll for a council item")
    local bids = wow.messages("B")
    eq(#bids, 2)
    eq(bids[1].channel, "WHISPER")
    eq(bids[1].target, "Seren Vale")
    eq(bids[2].target, "Doran Pike")
    eq(bids[1][2], "201")
    eq(bids[1][3], "ms")
    eq(bids[1][4], "BIS,Sidegrade")
    eq(bids[1][5], "first upgrade in weeks")
    eq(bids[1][6], "", "where 0.1.0 sent an upgrade %")
    eq(bids[1][7], "16818")
end)

test("a council item without its link in the message is looked up by its ID", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 201, 18000, "council", 30, "Seren Vale", "Seren Vale")
    eq(popup().item:GetText(), "item:18000")
    eq(wow.requested[#wow.requested], 18000)
end)

test("if whispers can't be sent, the bid never goes raid-wide: it becomes a roll instead", function()
    raider()
    wow.whisperFails = true
    wow.message("Seren Vale", "RAID", "S", 201, 18000, "council", 30, "Seren Vale", "Doran Pike", SASH)
    popup().chips[1]:SetChecked(true)
    popup().note:SetText("private note")
    popup().os:Click()
    for _, b in ipairs(wow.messages("B")) do
        assert(b.channel == "WHISPER", "a bid went " .. tostring(b.channel))
    end
    eq(wow.rolled[1], 1)
    eq(wow.rolled[2], 99, "an off-spec roll")
    assert(printed():find("Couldn't send your bid privately to Seren Vale, Doran Pike, so it's a roll instead", 1, true), printed())
end)

test("if the game blocks addon messages, the loot master is told once and rolls still work", function()
    local ns = start()
    wow.raid({ SEREN })
    wow.addonResult = 11
    wow.type("/nlc start " .. HELM)
    wow.roll("Seren Vale", 60)
    wow.wait(30)
    assert(wow.said():find("Seren Vale wins", 1, true), wow.said())
    local _, n = printed():gsub("wouldn't send our addon's messages", "")
    eq(n, 1)
end)

test("/nlc popup off: no pop-up", function()
    raider()
    wow.type("/nlc popup off")
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    eq(popup(), nil)
end)

test("pop-ups only open for someone running the loot, and a council's only from the loot master it names", function()
    raider()
    wow.raid({ SEREN, DORAN })
    wow.message("Doran Pike", "RAID", "S", 101, HELM, "roll", 30)
    assert(not popup() or not popup():IsShown(), "Doran neither leads nor assists")
    wow.message("Seren Vale", "RAID", "S", 201, 18000, "council", 30, "Doran Pike", "Doran Pike", SASH)
    assert(not popup() or not popup():IsShown(), "Seren naming Doran as loot master")
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    assert(popup():IsShown())
    wow.message("Doran Pike", "RAID", "E", 101)
    assert(popup():IsShown(), "only Seren can close it")
    wow.message("Seren Vale", "RAID", "E", 101)
    assert(not popup():IsShown())
end)

test("a council item without its link: the cached link if the client has it, else the link once it loads", function()
    raider()
    wow.cache[18000] = { "Sash of the Unseen", 4 }
    wow.message("Seren Vale", "RAID", "S", 201, 18000, "council", 30, "Seren Vale", "Seren Vale")
    assert(popup().item:GetText():find("|hSash of the Unseen|h", 1, true), popup().item:GetText())
    wow.message("Seren Vale", "RAID", "E", 201)
    wow.cache[18000] = nil
    wow.message("Seren Vale", "RAID", "S", 202, 18000, "council", 30, "Seren Vale", "Seren Vale")
    eq(popup().item:GetText(), "item:18000")
    wow.itemLoads(18000, "Sash of the Unseen", 4)
    assert(popup().item:GetText():find("|hSash of the Unseen|h", 1, true), popup().item:GetText())
end)

test("an appointed master looter who neither leads nor assists runs the loot too", function()
    raider()
    wow.message("Doran Pike", "RAID", "S", 101, HELM, "roll", 30)
    assert(not popup() or not popup():IsShown(), "not before Doran is master looter")
    wow.masterLooter = { raid = 3 } -- raid1 is the player, raid2 Seren, raid3 Doran
    wow.message("Doran Pike", "RAID", "S", 102, HELM, "roll", 30)
    assert(popup():IsShown())
    popup().pass:Click()
    wow.message("Doran Pike", "RAID", "S", 201, 18000, "council", 30, "Doran Pike", "Doran Pike", SASH)
    assert(popup():IsShown())
    eq(popup().what:GetText(), "Council item")
end)

test("the pop-up closes when the loot master's addon closes bids, for a vote or a roll-off", function()
    raider()
    for _, phase in ipairs({ "vote", "rolloff" }) do
        wow.message("Seren Vale", "RAID", "S", 210, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH, "k")
        assert(popup():IsShown())
        wow.wait(3)
        wow.message("Seren Vale", "RAID", "P", 210, phase, phase == "vote" and 300 or 30)
        assert(not popup():IsShown(), phase)
    end
end)

test("a council bid the loot master's addon doesn't confirm becomes a roll while bids are open", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 211, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH, "k")
    popup().ms:Click()
    wow.wait(4)
    eq(wow.rolled, nil)
    wow.wait(1)
    eq(wow.rolled and wow.rolled[2], 100)
    assert(printed():find("didn't confirm your bid, so it's a roll instead", 1, true), printed())
    -- Confirmed: no roll.
    wow.rolled = nil
    wow.message("Seren Vale", "RAID", "S", 212, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH, "k")
    popup().os:Click()
    wow.message("Seren Vale", "WHISPER", "K", 212, "B", "os")
    wow.wait(10)
    eq(wow.rolled, nil)
    -- A loot master's addon from before 0.1.9 confirms nothing, and nothing is asked of it.
    wow.message("Seren Vale", "RAID", "S", 213, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH)
    popup().ms:Click()
    wow.wait(10)
    eq(wow.rolled, nil)
end)

-- 07_popup
test("an unconfirmed bid whose bids closed, or whose item gave way to another, never rolls", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 220, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH, "k")
    popup().ms:Click()
    wow.wait(2)
    wow.message("Seren Vale", "RAID", "P", 220, "vote", 300, "ms") -- closed early, our K lost
    assert(printed():find("didn't confirm your bid before bids closed", 1, true), printed())
    wow.message("Seren Vale", "RAID", "S", 221, HELM, "roll", 30) -- the next item
    wow.wait(10)
    eq(wow.rolled, nil)
    -- An item called off and another started before the five seconds: the same.
    wow.message("Seren Vale", "RAID", "S", 222, 18000, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", SASH, "k")
    popup().ms:Click()
    wow.wait(1)
    wow.message("Seren Vale", "RAID", "S", 223, HELM, "roll", 30)
    wow.wait(10)
    eq(wow.rolled, nil)
end)

test("the loot master's own council bid is confirmed as it's sent: no roll", function()
    local ns = start()
    wow.leader = true
    wow.raid({ SEREN, DORAN })
    wow.type("/nlc councillors Seren Vale, Kadmai Moonwhisper")
    wow.type("/nlc council " .. SASH)
    wow.type("/nlc start " .. SASH)
    assert(popup():IsShown())
    popup().ms:Click()
    eq(ns.CouncilSession().bids["kadmai moonwhisper"].resp, "ms")
    wow.wait(6)
    eq(wow.rolled, nil)
end)

test("a raider who's won a main-spec item tonight is told they can still roll main spec, after others", function()
    local ns = raider()
    local NOTE = "You've won " .. ns.ItemText(wow.link(17109, "Choker of Enlightenment", 4))
        .. " tonight. You can still roll main spec: those who haven't won one yet come first."
    -- Nothing won yet: no note.
    wow.message("Seren Vale", "RAID", "S", 230, HELM, "roll", 30, "2")
    eq(popup().won:IsShown(), false)
    local height = popup():GetHeight()
    -- A win shared by the loot master's addon (or our own log): the next roll says so.
    ns.db.log[#ns.db.log + 1] = { id = 17109, link = wow.link(17109, "Choker of Enlightenment", 4), who = ns.PlayerName(), how = "ms", at = time() - 60 }
    wow.message("Seren Vale", "RAID", "S", 231, HELM, "roll", 30, "2")
    eq(popup().won:IsShown(), true)
    eq(popup().won.text:GetText(), NOTE)
    assert(popup():GetHeight() > height)
    assert(popup().ms:IsShown(), "Main spec is still there")
    -- The rule off on the loot master's side, or an older loot master's addon: no note.
    wow.message("Seren Vale", "RAID", "S", 232, HELM, "roll", 30, "")
    eq(popup().won:IsShown(), false)
    eq(popup():GetHeight(), height)
    wow.message("Seren Vale", "RAID", "S", 233, HELM, "roll", 30)
    eq(popup().won:IsShown(), false)
    -- An off-spec or disenchant award isn't a main-spec win.
    ns.db.log[#ns.db.log].how = "os"
    wow.message("Seren Vale", "RAID", "S", 234, HELM, "roll", 30, "2")
    eq(popup().won:IsShown(), false)
end)

test("the loot master's roll says whether the second main spec rule is on", function()
    local ns = start()
    wow.leader = true
    wow.raid({ { "Vespera", "Ashward", class = "MAGE" } })
    wow.type("/nlc start " .. HELM)
    local s = wow.messages("S")
    eq(s[#s][6], "2")
    wow.type("/nlc cancel")
    wow.type("/nlc secondms off")
    wow.type("/nlc start " .. HELM)
    s = wow.messages("S")
    eq(s[#s][6], "")
end)

test("an open roll's pop-up has one Roll button and no word of earlier wins; the next has all three again", function()
    local ns = start()
    wow.raid({ { "Seren", "Vale", class = "PRIEST", assist = true } })
    ns.db.log[1] = { id = 1, link = HELM, who = "Kadmai Moonwhisper", at = time() - 60, how = "ms" }
    wow.message("Seren Vale", "RAID", "S", 300, HELM, "roll", 30, "open")
    local f = popup()
    assert(f:IsShown())
    eq(f.what:GetText(), "Open roll")
    eq(f.ms:GetText(), "Roll")
    eq(f.os:IsShown(), false)
    eq(f.won:IsShown(), false)
    local rolled
    local real = RandomRoll
    RandomRoll = function(low, high) rolled = low .. "-" .. high end
    f.ms:Click()
    RandomRoll = real
    eq(rolled, "1-100")
    wow.message("Seren Vale", "RAID", "S", 301, HELM, "roll", 30, "2")
    eq(f.ms:GetText(), "Main spec")
    eq(f.os:IsShown(), true)
    eq(f.won:IsShown(), true)
end)
