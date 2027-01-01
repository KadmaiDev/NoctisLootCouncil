-- The raider's loot window (RaidLoot.lua): what dropped, what's being rolled, who won, and what's best
-- in slot for them. Real items: 279484 Shawl of the Seventh Vision (best for Affliction, just below for
-- Shadow), 279024 a tier chest token, traded for 280450 and others (best for Arcane mages).
local THORNS, FIRST, SECOND = 3347, 250085, 250083
local SHAWL = wow.link(279484, "Shawl of the Seventh Vision", 4)
local TOKEN = wow.link(279024, "Corrupted Chestguard of the Warden", 4)
local BOOTS = wow.link(280003, "Footpads of the Sisterhood", 4)
local BLUE = wow.link(280004, "Thorny Stick", 3)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST" }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }

local function window() return NoctisLootCouncilRaidLoot end
local function shown() return window() ~= nil and window():IsShown() end

local function raid(class, talents, saved)
    local ns = start(saved)
    SEREN.leader = true
    wow.player.class, wow.player.talents, wow.player.rank = class or "HUNTER", talents, "Raider"
    wow.raid({ SEREN, ILSA })
    wow.fire("GROUP_ROSTER_UPDATE")
    return ns
end

local function report(who, link, body, n, age, boss)
    wow.message(who, "RAID", "D", THORNS, "n" .. (body or FIRST), n or 1, age or 0, link, boss or "Council of Thorns")
end

-- The window's rows from the top.
local function rows()
    local out = {}
    for _, f in ipairs(wow.frames) do
        if f.best and f.tag and f.drop and f:IsVisible() then out[#out + 1] = f end
    end
    return out
end
local function lines()
    local out = {}
    for i, f in ipairs(rows()) do
        out[i] = plain(f.item:GetText()):match("|h(.-)|h") .. (f.drop.n > 1 and " x" .. f.drop.n or "") .. ": " .. f.state:GetText()
    end
    return table.concat(out, "\n")
end

test("raid loot: opens for a raider as soon as someone loots, with what's on every body", function()
    raid()
    assert(not shown())
    report("Seren Vale", BOOTS, FIRST, 2)
    assert(shown())
    eq(window().title:GetText(), "LOOT · COUNCIL OF THORNS")
    eq(lines(), "Footpads of the Sisterhood x2: Waiting for the loot master")
    report("Ilsa Marrow", SHAWL, SECOND)
    eq(lines(), "Footpads of the Sisterhood x2: Waiting for the loot master\nShawl of the Seventh Vision: Waiting for the loot master")
    -- Closed by hand it stays closed, until something new drops.
    window().CloseButton:Click()
    report("Ilsa Marrow", BOOTS, FIRST, 2)
    assert(not shown())
    report("Ilsa Marrow", TOKEN, SECOND)
    assert(shown())
    eq(#rows(), 3)
end)

test("raid loot: our own look at a body opens it too, epics only, and it has the item's tooltip", function()
    raid()
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { BLUE, 3, corpse } })
    assert(not shown())
    wow.open({ { BLUE, 3, corpse }, { BOOTS, 4, corpse } })
    assert(shown())
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
    rows()[1].itemTip:Run("OnEnter")
    assert(GameTooltip.link:find("item:280003", 1, true))
end)

test("raid loot: a roll with its time, then who won and with what", function()
    local ns = raid()
    report("Seren Vale", BOOTS)
    report("Seren Vale", SHAWL)
    wow.message("Seren Vale", "RAID", "S", 7, SHAWL, "roll", 30, "2")
    ns.PopupClose()
    eq(lines(), "Shawl of the Seventh Vision: Rolling now · 0:30 left\nFootpads of the Sisterhood: Waiting for the loot master",
        "what's running goes above what waits")
    assert(rows()[1].bar:IsShown() and not rows()[2].bar:IsShown())
    wow.wait(12)
    eq(rows()[1].state:GetText(), "Rolling now · 0:18 left")
    wow.wait(18)
    wow.message("Seren Vale", "RAID", "P", 7, "tie", 15)
    eq(rows()[1].state:GetText(), "Rolling again after a tie · 0:15 left")
    wow.wait(15)
    local at = time()
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 279484, at)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nShawl of the Seventh Vision: Ilsa Marrow")
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 279484, SHAWL, "Ilsa Marrow", "WARLOCK", at, "ms", 88, "", "", "", "", "", "", "Seren Vale")
    eq(rows()[2].state:GetText(), "Ilsa Marrow · main spec 88")
    assert(not rows()[2].bar:IsShown())
    -- And one that we won ourselves.
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "open")
    ns.PopupClose()
    eq(rows()[1].state:GetText(), "Open roll now · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 8, "Kadmai Moonwhisper", 280003, at + 40)
    eq(lines(), "Footpads of the Sisterhood: You won it\nShawl of the Seventh Vision: Ilsa Marrow · main spec 88")
end)

test("raid loot: closes a while after everything is handed out, and at the next pull", function()
    local ns = raid()
    report("Seren Vale", BOOTS)
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, time())
    wow.wait(50)
    assert(shown())
    wow.wait(11)
    assert(not shown())
    -- Something new within that minute keeps it open.
    report("Seren Vale", SHAWL)
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 279484, time() + 1)
    wow.wait(40)
    report("Seren Vale", TOKEN)
    wow.wait(40)
    assert(shown())
    -- The next boss: away, and back after it for what nobody was given yet.
    wow.fire("ENCOUNTER_START", 663, "Lucifron", 9, 40)
    assert(not shown())
    report("Ilsa Marrow", BOOTS, SECOND)
    assert(not shown(), "not in the middle of a fight")
    wow.kill(663, "Lucifron")
    assert(shown())
end)

test("raid loot: a drop reported in a fight waits for its end", function()
    raid()
    InCombatLockdown = function() return true end
    report("Seren Vale", BOOTS)
    assert(not shown())
    InCombatLockdown = function() return false end
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(shown())
end)

test("raid loot: a council item goes through its bids, vote and roll-off", function()
    local ns = raid()
    report("Seren Vale", SHAWL)
    wow.message("Seren Vale", "RAID", "S", 9, 279484, "council", 30, "Seren Vale", "Seren Vale", SHAWL)
    ns.PopupClose()
    eq(rows()[1].state:GetText(), "Council: taking bids · 0:30 left")
    wow.message("Seren Vale", "RAID", "P", 9, "vote", "", "ms")
    eq(rows()[1].state:GetText(), "The council is voting")
    wow.wait(400)
    wow.message("Seren Vale", "RAID", "H", 9, 279484, "") -- still on it
    wow.wait(400)
    eq(rows()[1].state:GetText(), "The council is voting")
    wow.message("Seren Vale", "RAID", "P", 9, "rolloff", 30)
    eq(rows()[1].state:GetText(), "Council: roll-off now · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 9, "") -- called off
    eq(rows()[1].state:GetText(), "Waiting for the loot master")
end)

test("raid loot: the two winners of one roll, and an item nobody reported", function()
    local ns = raid()
    -- A loot master with an older addon: the first anyone hears of it is its roll.
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
    ns.PopupClose()
    assert(shown())
    eq(lines(), "Footpads of the Sisterhood x2: Rolling now · top 2 win · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, time())
    wow.message("Seren Vale", "RAID", "E", 7, "Seren Vale", 280003, time() + 1)
    wow.wait(3)
    eq(lines(), "Footpads of the Sisterhood x2: Ilsa Marrow; Seren Vale")
    -- One called off leaves nothing behind.
    wow.message("Seren Vale", "RAID", "S", 8, BLUE, "roll", 30, "2")
    ns.PopupClose()
    eq(#rows(), 2, "whatever its quality, if the loot master starts it")
    wow.message("Seren Vale", "RAID", "E", 8, "")
    eq(#rows(), 1)
    -- One of two handed out.
    report("Seren Vale", TOKEN, FIRST, 2)
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 279024, time() + 2)
    eq(lines():match("^[^\n]+"), "Corrupted Chestguard of the Warden x2: 1 of 2 handed out · Ilsa Marrow")
end)

test("raid loot: without the loot master's word, loot chat says who has it", function()
    raid()
    report("Ilsa Marrow", BOOTS)
    wow.wait(20)
    wow.receives("Ilsa Marrow", BOOTS)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow")
    -- The master looter holding it hasn't given it to anyone.
    raid()
    wow.masterLooter = { raid = 2 }
    report("Ilsa Marrow", BOOTS)
    wow.wait(20)
    wow.receives("Seren Vale", BOOTS)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
end)

test("raid loot: only leaders and assistants run it, and nonsense shows nothing", function()
    raid()
    report("Seren Vale", BOOTS)
    wow.message("Ilsa Marrow", "RAID", "S", 7, BOOTS, "roll", 30, "")
    wow.message("Ilsa Marrow", "RAID", "H", 7, 280003, 20)
    wow.message("Seren Vale", "RAID", "S", "x", BOOTS, "roll", 30, "")
    wow.message("Seren Vale", "RAID", "S", 7, "Boots", "roll", 30, "")
    wow.message("Seren Vale", "RAID", "P", 7, "vote", 30)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
end)

test("raid loot: not for the loot master, nor with it off; /nlc drops show opens it for anyone", function()
    raid()
    wow.type("/nlc drops off")
    report("Seren Vale", BOOTS)
    assert(not shown())
    wow.type("/nlc drops show")
    assert(shown())
    eq(#rows(), 1)
    wow.type("/nlc drops on")
    assert(printed():find("The raid's loot window opens when", 1, true), printed())
    raid()
    SEREN.leader, wow.leader = nil, true
    report("Seren Vale", BOOTS)
    assert(not shown())
    wow.type("/nlc drops show")
    assert(shown())
    -- Out of the group it goes.
    wow.group, wow.inRaid = {}, false
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(not shown())
    wow.type("/nlc drops show")
end)

test("raid loot: recommended for our spec, and not had, is in gold on top, in the pop-up too", function()
    local ns = raid("WARLOCK", { 31, 20, 0 })
    report("Seren Vale", BOOTS)
    report("Seren Vale", SHAWL)
    local top = rows()[1]
    eq(top.drop.id, 279484)
    assert(top.tag:IsShown() and top.gold:IsShown())
    eq(top.tag.label.shadow[4], 0, "dark letters without a dark shadow")
    eq(top.best:GetText(), "Recommended for Affliction · Wowhead")
    eq(top.fill.colour[1], 0.17)
    assert(not rows()[2].tag:IsShown())
    eq(rows()[2].best:GetText(), "")
    wow.message("Seren Vale", "RAID", "S", 7, SHAWL, "roll", 30, "")
    eq(rows()[1].bar.full.colour[3], 1, "its time in white, apart from the gold frame")
    eq(rows()[2].bar.full.colour[3], 0)
    assert(NoctisLootCouncilPopup.gold:IsShown())
    eq(NoctisLootCouncilPopup.bis:GetText(), "Recommended on Wowhead (Affliction)")
    -- Once we have it, worn, in our bags or in the bank, there's nothing to shout about.
    wow.message("Seren Vale", "RAID", "E", 7, "")
    wow.owned[279484] = { bags = 0, bank = 1 }
    ns.DropsChanged()
    eq(rows()[1].drop.id, 280003, "in the order they dropped")
    assert(not rows()[2].tag:IsShown())
    eq(rows()[2].best:GetText(), "Recommended for Affliction: you have it · Wowhead")
    wow.message("Seren Vale", "RAID", "S", 8, SHAWL, "roll", 30, "")
    assert(not NoctisLootCouncilPopup.gold:IsShown())
    eq(NoctisLootCouncilPopup.bis:GetText(), "Recommended on Wowhead (Affliction): you have it")
    -- Hidden with the rest of what's recommended.
    wow.owned = {}
    ns.PopupClose()
    wow.type("/nlc recommended none")
    for _, r in ipairs(rows()) do assert(not r.tag:IsShown() and r.best:GetText() == "") end
end)

test("raid loot: a tier token is had once one of its pieces for our spec is", function()
    local ns = raid("MAGE", { 40, 11, 0 })
    report("Seren Vale", TOKEN)
    assert(rows()[1].tag:IsShown())
    wow.owned[280896] = 1 -- another class's piece of the same token
    ns.DropsChanged()
    assert(rows()[1].tag:IsShown())
    wow.owned[280450] = 1
    ns.DropsChanged()
    assert(not rows()[1].tag:IsShown())
    eq(rows()[1].best:GetText(), "Recommended for Arcane: you have it")
end)

test("spec: by the talents until one is picked, and then by that, for this character", function()
    local ns = raid("WARLOCK", { 0, 11, 40 }) -- Destruction: the shawl isn't theirs
    report("Seren Vale", SHAWL)
    assert(not rows()[1].tag:IsShown())
    wow.type("/nlc spec")
    assert(printed():find("your talents' spec: Destruction", 1, true), printed())
    wow.type("/nlc spec affl")
    assert(rows()[1].tag:IsShown(), "at once")
    assert(printed():find("Items are recommended for Affliction, as you picked", 1, true), printed())
    wow.type("/nlc spec destruction, affliction")
    eq(table.concat(ns.db.bisSpecs["kadmai moonwhisper"], ","), "destruction,affliction")
    assert(rows()[1].tag:IsShown())
    clearPrinted()
    wow.type("/nlc spec holy")
    assert(printed():find("No spec of yours is called holy. Yours are: Affliction, Demonology, Destruction.", 1, true), printed())
    eq(#ns.db.bisSpecs["kadmai moonwhisper"], 2)
    -- Kept, and not another character's.
    ns = raid("WARLOCK", { 0, 11, 40 }, NoctisLootCouncilDB)
    eq(select(2, ns.BisSpecs()), true)
    wow.player[1] = "Vespera"
    eq(select(2, ns.BisSpecs()), false)
    wow.player[1] = "Kadmai"
    wow.type("/nlc spec auto")
    eq(ns.db.bisSpecs, nil)
    -- A druid may want the bear's or the cat's alone; the talents mean both.
    ns = raid("DRUID", { 0, 51, 0 })
    local n = 0
    for _ in pairs(ns.BisSpecs()) do n = n + 1 end
    eq(n, 2)
    wow.type("/nlc spec feral bear")
    n = 0
    for _ in pairs(ns.BisSpecs()) do n = n + 1 end
    eq(n, 1)
    -- Without talents to go by, and nothing picked: nothing's in gold.
    ns = raid("WARLOCK", nil)
    report("Seren Vale", SHAWL)
    assert(not rows()[1].tag:IsShown())
    clearPrinted()
    wow.type("/nlc spec")
    assert(printed():find("Your talents can't be read", 1, true), printed())
end)

test("spec: the council is told the spec we picked, with a bid", function()
    local ns = raid("WARLOCK", { 0, 11, 40 })
    local function bid(sid)
        wow.message("Seren Vale", "RAID", "S", sid, 279484, "council", 30, "Seren Vale", "Seren Vale", SHAWL, "k", "", "gc")
        NoctisLootCouncilPopup.ms:Click()
        local sent = wow.messages("B")
        wow.message("Seren Vale", "RAID", "E", sid, "")
        return sent[#sent]
    end
    eq(bid(1)[9], "3")
    wow.type("/nlc spec demonology, affliction")
    eq(bid(2)[9], "1", "the one of them the item is best for")
    wow.type("/nlc spec demonology")
    eq(bid(3)[9], "2")
end)

test("raid loot: after a /reload the winners another guild's loot master told of are still known", function()
    raid()
    report("Seren Vale", BOOTS)
    report("Seren Vale", SHAWL)
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, time())
    local now = time()
    raid(nil, nil, NoctisLootCouncilDB)
    assert(not shown(), "nothing new")
    wow.wait(5)
    report("Seren Vale", SHAWL, FIRST, 1, 5) -- the loot master's addon, answering our hello
    assert(shown())
    eq(lines(), "Shawl of the Seventh Vision: Waiting for the loot master\nFootpads of the Sisterhood: Ilsa Marrow")
end)

test("raid loot: more than fit are counted, and where it's dragged is kept", function()
    local ns = raid()
    for i = 1, 10 do report("Seren Vale", wow.link(290000 + i, "Thing " .. i, 4)) end
    eq(#rows(), 8)
    eq(window().hint:GetText(), "And 2 more.")
    window().GetLeft, window().GetTop = function() return 300 end, function() return 500 end
    window():Run("OnDragStop")
    eq(ns.db.raidLootAt.x, 300)
    window():Hide()
    window():Show()
    eq(window().points[1][4], 300)
end)

test("spec: with dual specs it's the active one's talents, and follows a switch", function()
    local ns = raid("HUNTER", { 7, 39, 5 })
    wow.player.secondary = { 41, 10, 0 }
    eq(ns.TalentTab(), 2, "Marksmanship is active, whichever the game lists first")
    wow.type("/nlc spec")
    assert(printed():find("your talents' spec: Marksmanship", 1, true), printed())
    wow.player.group = 2
    eq(ns.TalentTab(), 1)
    -- The windows follow, without a click.
    ns = raid("WARLOCK", { 0, 11, 40 })
    wow.player.secondary, wow.player.group = { 40, 11, 0 }, 1
    report("Seren Vale", SHAWL)
    assert(not rows()[1].tag:IsShown())
    wow.player.group = 2
    wow.fire("ACTIVE_TALENT_GROUP_CHANGED", 2, 1)
    wow.wait(1)
    assert(rows()[1].tag:IsShown())
    -- A game that can't say which is active: the first it lists, as before.
    C_SpecializationInfo = nil
    eq(ns.TalentTab(), 1)
end)
