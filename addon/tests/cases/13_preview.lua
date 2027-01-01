-- /nlc preview: the windows on a sample raid, with nothing sent and nothing saved.

local MACE, BREAST, SHAWL = 278555, 279486, 279484
local ME = "kadmai moonwhisper"

local function lootWindow() return NoctisLootCouncilLoot end
local function councilWindow() return NoctisLootCouncilCouncil end
local function popup() return NoctisLootCouncilPopup end
local function bar() return NoctisLootCouncilPreview end

-- The row of the loot master's window showing this item.
local function dropRow(id)
    for _, f in ipairs(wow.frames) do
        if f.drop and f.drop.id == id and f:IsShown() then return f end
    end
end

-- The council window's row for this candidate.
local function rowOf(name)
    for _, f in ipairs(wow.frames) do
        if f.bid and f.bid.name == name and f:IsShown() then return f end
    end
end

-- A button of this window, by its text.
local function button(window, text)
    for _, f in ipairs(wow.frames) do
        if f.kind == "Button" and f.parent == window and f.text == text then return f end
    end
    error("no button " .. text)
end

-- Everything the windows show, joined.
local function shown()
    local text = {}
    for _, f in ipairs(wow.frames) do
        if f.kind == "FontString" and f.text and f:IsVisible() then text[#text + 1] = f.text end
    end
    return table.concat(text, "\n")
end

-- Nothing left the game, and the saved file knows nothing of the preview.
local function untouched()
    eq(wow.rolled, nil, "a real /roll")
    eq(#wow.sent, 0, "chat lines sent")
    eq(#wow.addon, 0, "addon messages sent")
    eq(next(NoctisLootCouncilDB.items), nil, "items in the saved data")
    eq(#NoctisLootCouncilDB.log, 0, "awards in the saved data")
    eq(#NoctisLootCouncilDB.drops, 0, "drops in the saved data")
    eq(NoctisLootCouncilDB.council, nil)
    eq(NoctisLootCouncilDB.disenchanter, nil)
end

local function vote(name, reason)
    local w = councilWindow()
    w.why[reason or 2]:SetChecked(true)
    w.why[reason or 2]:Run("OnClick")
    rowOf(name).vote:Click()
end

test("preview: the loot master's window on a sample night, with a roll that runs by itself", function()
    local ns = start()
    wow.type("/nlc preview master")
    assert(bar():IsShown() and lootWindow():IsShown())
    eq(ns.PreviewView(), "master")
    eq(dropRow(278519).state:GetText(), "Bandalar, Summit Guardian · Done · Bran Holloway, main spec 84")
    eq(dropRow(278426).state:GetText(), "Old Gloomlurker · 1 of 2 handed out · Mira Thornfield, off spec 61 · Roll item")
    eq(dropRow(BREAST).state:GetText(), "Ancient of Decay · Council item · Tanks first, then plate damage dealers")
    eq(dropRow(278658).state:GetText(), "Amethrax · New · first time seen, so it's rolled")
    eq(dropRow(279517).state:GetText(), "Not decided · rolled")
    wow.wait(1)
    -- The mace's roll starts: announced to the player only, and the pop-up opens as it would in a raid.
    assert(ns.CurrentRoll() and ns.CurrentRoll().id == MACE)
    assert(printed():find("Raid chat (preview): Roll for ", 1, true), printed())
    assert(popup():IsShown() and popup().what:GetText() == "Roll")
    -- The sample items are real ones: the pop-up's and the drop's show the game's tooltip.
    popup().itemTip:Run("OnEnter")
    eq(GameTooltip.link, "item:278555::::::::60::::::::::")
    dropRow(BREAST).itemTip:Run("OnEnter")
    eq(GameTooltip.link, "item:279486::::::::60::::::::::")
    lootWindow().rollTip:Run("OnEnter")
    eq(GameTooltip.link, "item:278555::::::::60::::::::::")
    wow.wait(14)
    -- One of each: a main-spec roll leads, then the trial, the second main spec and the off spec.
    local s = ns.RollStandings()
    eq(#s, 5)
    eq(s[1].name .. " " .. s[1].roll .. " " .. s[1].why, "Corvin Dusk 91 leading")
    eq(s[2].name, "Odo Fenwick")
    eq(s[3].name .. " " .. s[3].why, "Tobin Ashgrove trial: after members")
    eq(s[4].name .. " " .. s[4].kind, "Bran Holloway second main spec")
    eq(s[5].name .. " " .. s[5].kind, "Mira Thornfield off spec")
    assert(lootWindow().ignored:GetText():find("Ilsa Marrow rolled 37 (1-50)", 1, true), lootWindow().ignored:GetText())
    eq(dropRow(MACE).state:GetText(), "Chillhowl · Rolling, 0:16")
    wow.wait(16)
    assert(printed():find("Raid chat (preview): Corvin Dusk wins ", 1, true), printed())
    eq(dropRow(MACE).state:GetText(), "Chillhowl · Done · Corvin Dusk, main spec 91")
    assert(not popup():IsShown())
    eq(ns.db.log[#ns.db.log].who, "Corvin Dusk")
    untouched()
end)

test("preview: a council item from the loot master's window, bid on and voted by the sample raid", function()
    local ns = start()
    wow.type("/nlc preview master")
    wow.wait(1)
    lootWindow().callOff:Click()
    wow.cache[12618], wow.cache[14624] = { "Enchanted Thorium Breastplate", 3 }, { "Deathbone Chestplate", 3 }
    RAID_CLASS_COLORS = { WARRIOR = { colorStr = "ffc79c6e" } }
    dropRow(BREAST).start:Click()
    assert(councilWindow():IsShown())
    eq(councilWindow().priority:GetText(), "Tanks first, then plate damage dealers")
    wow.wait(10)
    local all = shown()
    RAID_CLASS_COLORS = nil
    assert(all:find("|cffc79c6eDoran Pike|r", 1, true), all) -- a sample raider's class colour
    assert(all:find("Enchanted Thorium Breastplate", 1, true), all)
    assert(all:find('Long-term upgrade  "Main tank, and the last piece I\'m missing"', 1, true), all)
    assert(all:find("Tobin Ashgrove|r · trial", 1, true) and all:find("no addon: rolled 63", 1, true), all)
    assert(all:find("1 item, 7 days ago", 1, true), all)
    assert(all:find("Off spec, not candidates: Mira Thornfield", 1, true), all)
    wow.wait(20)
    eq(ns.CouncilSession().phase, "vote")
    wow.wait(5)
    -- Doran bid, so he sits out; Seren has voted for a raider; the vote waits for you.
    local council = councilWindow().council:GetText()
    assert(council:find("Kadmai Moonwhisper (you) · not yet", 1, true), council)
    assert(council:find("Seren Vale · voted", 1, true) and council:find("Doran Pike · sits out: a candidate", 1, true), council)
    eq(rowOf("Bran Holloway").votes:GetText(), "1")
    vote("Bran Holloway")
    eq(councilWindow().phase:GetText(), "Awarded to Bran Holloway.")
    local last = ns.db.log[#ns.db.log]
    eq(last.who .. " · " .. last.how, "Bran Holloway · council")
    assert(last.note:find("council vote, 2 of 2", 1, true), last.note)
    eq(dropRow(BREAST).state:GetText(), "Ancient of Decay · Done · Bran Holloway, council")
    untouched()
end)

test("preview: a split vote goes to a roll-off the sample raiders roll in", function()
    local ns = start()
    wow.type("/nlc preview master")
    wow.wait(1)
    lootWindow().callOff:Click()
    dropRow(BREAST).start:Click()
    wow.wait(35)
    vote("Doran Pike")
    assert(printed():find("Raid chat (preview): The council is split on ", 1, true), printed())
    eq(ns.CouncilSession().phase, "rolloff")
    assert(ns.CurrentRoll() and ns.CurrentRoll().only)
    -- Both roll; should they tie, they roll again until one wins.
    for _ = 1, 20 do
        if ns.CouncilSession().phase == "done" then break end
        wow.wait(31)
    end
    local s = ns.CouncilSession()
    eq(s.phase, "done")
    assert(s.winner == "Bran Holloway" or s.winner == "Doran Pike", tostring(s.winner))
    untouched()
end)

test("preview: a council member's view, where your vote decides", function()
    local ns = start()
    wow.type("/nlc preview council")
    eq(ns.PreviewView(), "council")
    local s = ns.CouncilSession()
    assert(s and not s.mine and s.lm == "Seren Vale")
    assert(councilWindow():IsShown() and popup():IsShown())
    eq(councilWindow().phase:GetText(), "Bids close in 0:15")
    popup().pass:Click()
    wow.wait(15)
    eq(s.phase, "vote")
    assert(rowOf("Bran Holloway").vote:IsShown())
    assert(not rowOf("Bran Holloway").award:IsShown(), "only the loot master awards")
    wow.wait(8)
    eq(rowOf("Bran Holloway").votes:GetText(), "1")
    eq(rowOf("Corvin Dusk").votes:GetText(), "1")
    vote("Corvin Dusk")
    wow.wait(5)
    eq(councilWindow().phase:GetText(), "Awarded to Corvin Dusk.")
    assert(printed():find("Raid chat (preview): Corvin Dusk wins ", 1, true), printed())
    assert(printed():find("council vote, 2 of 3", 1, true), printed())
    untouched()
end)

test("preview: a raider's view is the roll pop-up, then the council one", function()
    local ns = start()
    wow.type("/nlc preview raider")
    -- First the raid's loot window: what's on the body the loot master opened, then on the other.
    local drops = NoctisLootCouncilRaidLoot
    local function row(name)
        for _, f in ipairs(wow.frames) do
            if f.best and f.drop and f:IsShown() and f.drop.link:find(name, 1, true) then return f end
        end
    end
    assert(drops:IsShown())
    assert(row("Dynastic Breastplate") and not row("Deepscar Knucklebreaker"))
    eq(plain(row("Frost Giant Belt").item:GetText()):match("×%d"), "×2")
    wow.wait(3)
    assert(row("Deepscar Knucklebreaker").tag:IsShown(), "in gold in the preview, whatever we play")
    assert(row("Gloomrunner's Ring").tag:IsShown() and not row("Dynastic Breastplate").tag:IsShown())
    assert(not popup() or not popup():IsShown())
    wow.wait(4)
    local p = popup()
    assert(p:IsShown() and p.gold:IsShown())
    eq(p.bis:GetText(), "Recommended for your spec (Beast Mastery)")
    eq(p.what:GetText(), "Roll")
    eq(row("Deepscar Knucklebreaker").state:GetText(), "Rolling now · 0:30 left")
    assert(not p.note:IsShown())
    p.ms:Click() -- the roll is the preview's own: nothing goes to the server
    eq(wow.rolled, nil)
    assert(printed():find("Your roll %(preview%): Kadmai Moonwhisper rolls %d+ %(1%-100%)"), printed())
    assert(not p:IsShown())
    wow.wait(4)
    -- A council item that's recommended too.
    assert(p:IsShown() and p.gold:IsShown())
    eq(p.what:GetText(), "Council item")
    assert(plain(p.item:GetText()):find("Gloomrunner's Ring", 1, true))
    eq(p.bis:GetText(), "Recommended for your spec (Beast Mastery)")
    eq(row("Gloomrunner's Ring").state:GetText(), "Council: taking bids · 0:29 left")
    eq(row("Deepscar Knucklebreaker").state:GetText(), "Corvin Dusk · main spec 91")
    p.ms:Click()
    wow.wait(3)
    eq(row("Gloomrunner's Ring").state:GetText(), "Corvin Dusk · council")
    wow.wait(3)
    -- And one that isn't.
    assert(p:IsShown() and not p.gold:IsShown())
    eq(p.what:GetText(), "Council item")
    assert(p.note:IsShown() and p.chips[1]:IsShown())
    p.chips[1]:SetChecked(true)
    p.note:SetText("for my tank set")
    p.ms:Click()
    assert(not p:IsShown())
    assert(not printed():find("Couldn't send", 1, true), printed())
    wow.wait(4)
    assert(printed():find("that's all a raider sees", 1, true), printed())
    eq(ns.CouncilSession(), nil)
    untouched()
end)

test("preview: what a raider's told of the gold is what they see, whatever they play and show", function()
    -- The breastplate is Retribution's by the guides; the belt's shown but never put up.
    for _, as in ipairs({ { "HUNTER", { 51, 0, 0 }, "both" }, { "PALADIN", { 0, 0, 51 }, "both" }, { "PALADIN", { 0, 0, 51 }, "none" } }) do
        local ns = start()
        wow.player.class, wow.player.talents = as[1], as[2]
        wow.type("/nlc recommended " .. as[3])
        local on = as[3] ~= "none"
        clearPrinted()
        wow.type("/nlc preview raider")
        eq(printed():find("The mace and the ring are in gold", 1, true) ~= nil, on)
        local seen = {}
        for _ = 1, 90 do
            wow.wait(1)
            local p = popup()
            if p and p:IsShown() then
                seen[#seen + 1] = p.gold:IsShown()
                p.pass:Click()
            end
        end
        eq(#seen, 3)
        eq(seen[1], on)
        eq(seen[2], on)
        eq(seen[3], on and as[1] == "PALADIN")
        eq(printed():find("recommended for your spec again", 1, true) ~= nil, on)
        eq(printed():find("isn't recommended for your spec: no gold", 1, true) ~= nil, as[1] == "HUNTER")
        eq(printed():find("recommended for your spec as well", 1, true) ~= nil, seen[3])
        untouched()
    end
end)

test("preview: your own roll from the pop-up is made by the preview and counts in the roll", function()
    local ns = start()
    wow.type("/nlc preview master")
    wow.wait(1)
    popup().os:Click()
    eq(wow.rolled, nil)
    assert(printed():find("Your roll %(preview%): Kadmai Moonwhisper rolls %d+ %(1%-99%)"), printed())
    local s = ns.RollStandings()
    eq(#s, 1)
    eq(s[1].name .. " " .. s[1].kind, "Kadmai Moonwhisper off spec")
    untouched()
end)

test("preview: a pop-up closed by its cross is done with, and the raider's view goes on", function()
    local ns = start()
    wow.type("/nlc preview raider")
    wow.wait(7)
    local p = popup()
    assert(p:IsShown() and ns.PopupOpen())
    p.CloseButton:Click()
    assert(not p:IsShown())
    eq(ns.PopupOpen(), nil)
    wow.wait(4)
    assert(p:IsShown())
    eq(p.what:GetText(), "Council item")
    eq(p.timer:GetText(), "0:29") -- its own clock, a second in
    -- The council one too, well past the time the first would have run out.
    p.CloseButton:Click()
    wow.wait(40)
    assert(not p:IsShown())
    assert(printed():find("that's all a raider sees", 1, true), printed())
    untouched()
end)

test("preview: ending it puts your own data back, and a setting changed meanwhile is kept", function()
    local saved = { items = { [18000] = { link = wow.link(18000, "Sash of the Unseen", 4), q = 4, seen = 1, handling = "council" } },
        log = { { id = 18000, who = "Ilsa Marrow", at = 1789000000, how = "council" } }, council = { "Kadmai Moonwhisper" } }
    local ns = start(saved)
    local db, tonight = ns.db, ns.tonight
    wow.type("/nlc preview")
    assert(bar():IsShown())
    eq(ns.PreviewView(), "")
    assert(ns.db ~= db and ns.db.items[18000] == nil and ns.db.items[MACE] ~= nil)
    eq(#ns.db.councils["kadmai moonwhisper"], 3)
    assert(ns.GroupMember("Seren Vale") and ns.GroupMember("seren vale").class == "PRIEST")
    wow.type("/nlc scale 120")
    wow.type("/nlc preview master")
    wow.wait(5)
    wow.type("/nlc preview off")
    assert(rawequal(ns.db, db) and rawequal(ns.db, NoctisLootCouncilDB) and rawequal(ns.tonight, tonight))
    eq(ns.previewing, nil)
    eq(ns.PreviewView(), nil)
    eq(ns.CurrentRoll(), nil)
    eq(ns.GroupMember("Seren Vale"), nil)
    assert(not bar():IsShown() and not lootWindow():IsShown() and not popup():IsShown())
    eq(db.scale, 1.2)
    eq(#db.log, 1)
    eq(db.items[18000].handling, "council")
    eq(db.items[MACE], nil)
    eq(#db.councils["kadmai moonwhisper"], 1) -- 0.1.9's list, now this character's
    -- Timers the preview left behind do nothing.
    clearPrinted()
    wow.wait(60)
    eq(printed(), "")
    eq(#wow.sent, 0)
    eq(#wow.addon, 0)
end)

test("preview: closing its bar ends it, and so does joining a group; it won't start in one", function()
    local ns = start()
    wow.type("/nlc preview council")
    bar():Hide()
    eq(ns.previewing, nil)
    eq(ns.CouncilSession(), nil)
    assert(not councilWindow():IsShown() and not popup():IsShown())
    assert(printed():find("The preview is over", 1, true), printed())
    wow.type("/nlc preview master")
    wow.wait(3)
    assert(ns.previewing and ns.CurrentRoll())
    wow.raid({ { "Seren", "Vale", rank = "Officer", class = "PRIEST" } })
    wow.fire("GROUP_ROSTER_UPDATE")
    eq(ns.previewing, nil)
    eq(ns.CurrentRoll(), nil)
    assert(rawequal(ns.db, NoctisLootCouncilDB))
    clearPrinted()
    wow.type("/nlc preview master")
    eq(ns.previewing, nil)
    assert(printed():find("leave the group first", 1, true), printed())
    assert(not bar():IsShown())
    -- A real roll in the group afterwards is the real thing again.
    wow.leader = true
    wow.type("/nlc start " .. wow.link(18000, "Sash of the Unseen", 4))
    eq(#wow.sent, 1)
    eq(wow.sent[1][2], "RAID")
end)

test("preview: a boss pull or a loading screen ends it too, and a running roll keeps it from starting", function()
    local ns = start()
    wow.type("/nlc preview raider")
    wow.fire("ENCOUNTER_START", 663, "Lucifron", 9, 40)
    eq(ns.previewing, nil)
    wow.type("/nlc preview raider")
    wow.wait(8)
    assert(popup():IsShown() and NoctisLootCouncilRaidLoot:IsShown())
    wow.fire("PLAYER_ENTERING_WORLD", false, false)
    assert(not NoctisLootCouncilRaidLoot:IsShown())
    eq(ns.previewing, nil)
    assert(not popup():IsShown())
    wow.type("/nlc start " .. wow.link(18000, "Sash of the Unseen", 4))
    clearPrinted()
    wow.type("/nlc preview")
    eq(ns.previewing, nil)
    assert(printed():find("A roll or a council item is running", 1, true), printed())
end)
