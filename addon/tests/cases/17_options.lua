-- The settings window: every setting, set by clicking, the same as typing its command.

local function opts() return NoctisLootCouncilOptions end

-- Whether a frame is in this test's settings window (earlier tests' windows are still about).
local function inside(f)
    while f do
        if f == opts() then return true end
        f = f.parent
    end
    return false
end

-- A shown button, chip or line of text in the settings window, by its text.
local function find(kind, text)
    for _, f in ipairs(wow.frames) do
        if f.kind == kind and f:IsVisible() and inside(f) then
            local t = kind == "CheckButton" and f.label:GetText() or f:GetText()
            if t == text then return f end
        end
    end
end
local function button(text) return find("Button", text) end
local function chip(text) return find("CheckButton", text) end
local function shows(text)
    for _, f in ipairs(wow.frames) do
        if f.kind == "FontString" and f:IsVisible() and inside(f) and tostring(f:GetText() or ""):find(text, 1, true) then return true end
    end
    return false
end
local function lit(text) return button(text) and not button(text):IsEnabled() end
local function tab(name)
    button(name):Click()
end

local function open(which)
    local ns = start()
    wow.type("/nlc options " .. (which or ""))
    assert(opts():IsShown())
    clearPrinted()
    return ns
end

test("council: from the officer notes, listing who has [LC] and who's in the group", function()
    local ns = open()
    wow.roster = { { name = "Seren Vale", officerNote = "[LC] healer" }, { name = "Doran Pike", officerNote = "[lc]" },
        { name = "Bran Holloway", officerNote = "" } }
    wow.fire("GUILD_ROSTER_UPDATE")
    assert(lit("Officer notes"))
    assert(chip("Seren Vale") and chip("Doran Pike") and not chip("Bran Holloway"))
    wow.raid({ { "Seren", "Vale", class = "PRIEST" } })
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(chip("Seren Vale"):GetChecked(), "in the group: lit")
    assert(not chip("Doran Pike"):GetChecked())
    assert(button("Read the notes again"))
    assert(shows("The game doesn't let addons change notes"))
    assert(not chip("Seren Vale"):GetScript("OnClick"), "nothing to click")
    eq(printed(), "", "nothing said in chat")
end)

test("the settings window carries the owl and who made it", function()
    open()
    eq(opts().logo.texture, "Interface\\AddOns\\NoctisLootCouncil\\media\\icon.tga")
    assert(shows("made by Kadmai"))
end)

test("council: a raid leader who can't read officer notes is told, and can keep their own list", function()
    local ns = open("council")
    wow.player.officer = false
    wow.player.rank = "Raider"
    wow.leader = true
    wow.raid({})
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(shows("Only officers can read officer notes"))
    button("My own list"):Click()
    assert(lit("My own list"))
    assert(shows("Ticked people vote") and chip("Kadmai Moonwhisper"), "you, to pick from")
    -- Typed, and picked from the group.
    opts().tabs.council:Click()
    NoctisLootCouncilOptionsCouncillor:SetText("Doran Pike")
    NoctisLootCouncilOptionsCouncillor:Run("OnEnterPressed")
    eq(table.concat(ns.db.councils["kadmai moonwhisper"], ","), "Doran Pike")
    wow.raid({ { "Seren", "Vale", class = "PRIEST" }, { "Odo", "Fenwick", class = "ROGUE" } })
    wow.fire("GROUP_ROSTER_UPDATE")
    chip("Seren Vale"):Click()
    eq(table.concat(ns.db.councils["kadmai moonwhisper"], ","), "Doran Pike,Seren Vale")
    local council, from = ns.Council()
    eq(from, "set")
    assert(chip("Odo Fenwick") and not chip("Odo Fenwick"):GetChecked())
    -- Unticked again; then back to the officer notes.
    chip("Doran Pike"):Click()
    eq(table.concat(ns.db.councils["kadmai moonwhisper"], ","), "Seren Vale")
    button("Officer notes"):Click()
    eq(ns.db.councils["kadmai moonwhisper"], nil)
    assert(lit("Officer notes"))
end)

test("rolls: in a big raid the disenchanter is picked in the loot master's window, and the page fits the screen", function()
    local ns = open("rolls")
    local members = { { "Vespera", "Ashward", class = "MAGE" } }
    for i = 1, 39 do members[#members + 1] = { "Raider" .. i, "Longsurname", class = "MAGE" } end
    wow.raid(members)
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(not chip("Raider7 Longsurname"))
    button("Pick from your group"):Click()
    assert(NoctisLootCouncilLoot:IsShown())
    eq(NoctisLootCouncilLoot.dropsHead:GetText(), "WHO DISENCHANTS WHAT NOBODY WANTS?")
    for _, f in ipairs(wow.frames) do if f.who == "Vespera Ashward" and f:IsVisible() then f:Click() break end end
    eq(ns.db.disenchanter, "Vespera Ashward")
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(chip("Vespera Ashward"):GetChecked(), "and listed here once picked")
    -- A page taller than the screen, at the size set, is drawn smaller; the others as set.
    UIParent:SetHeight(768)
    wow.type("/nlc scale 200")
    local f = NoctisLootCouncilOptions
    assert(f:GetHeight() * f:GetScale() <= 768 - 19, f:GetHeight() .. " at " .. f:GetScale())
    assert(f:GetScale() < 2)
    eq(NoctisLootCouncilLoot:GetScale(), 2)
    wow.type("/nlc scale 60")
    eq(f:GetScale(), 0.6)
end)

test("rolls: second main spec, trial ranks from the guild's, and the disenchanter", function()
    local ns = open("rolls")
    assert(lit("On (guild rule)"))
    button("Off"):Click()
    eq(ns.db.secondMainOff, true)
    button("On (guild rule)"):Click()
    eq(ns.db.secondMainOff, nil)
    -- Trials: by default any rank with "trial" in it.
    assert(chip("Trial"):GetChecked() and not chip("Raider"):GetChecked())
    assert(not button("Back to the default"))
    chip("Raider"):Click()
    eq(table.concat(ns.db.trialRanks, ","), "Raider,Trial")
    chip("Trial"):Click()
    chip("Raider"):Click()
    eq(#ns.db.trialRanks, 0, "none ticked: nobody is a trial")
    button("Back to the default"):Click()
    eq(ns.db.trialRanks, nil)
    assert(chip("Trial"):GetChecked())
    -- The disenchanter: picked from the group, or typed.
    wow.raid({ { "Vespera", "Ashward", class = "MAGE" }, { "Bran", "Holloway", class = "WARLOCK" } })
    wow.fire("GROUP_ROSTER_UPDATE")
    chip("Vespera Ashward"):Click()
    eq(ns.db.disenchanter, "Vespera Ashward")
    assert(shows("Vespera Ashward gets items nobody wants"))
    chip("Vespera Ashward"):Click()
    eq(ns.db.disenchanter, nil)
    NoctisLootCouncilOptionsDisenchanter:SetText("Odo Fenwick")
    NoctisLootCouncilOptionsDisenchanter:Run("OnEnterPressed")
    eq(ns.db.disenchanter, "Odo Fenwick")
    assert(chip("Odo Fenwick"):GetChecked(), "not in the group, still listed")
    button("Nobody"):Click()
    eq(ns.db.disenchanter, nil)
    eq(printed(), "")
end)

test("rolls: without the guild's ranks, they're typed", function()
    local ns = start()
    wow.player.guild = nil
    wow.leader = true
    wow.raid({})
    wow.type("/nlc options rolls")
    assert(not chip("Trial"))
    NoctisLootCouncilOptionsTrials:SetText("Recruit, Trial")
    NoctisLootCouncilOptionsTrials:Run("OnEnterPressed")
    eq(table.concat(ns.db.trialRanks, ","), "Recruit,Trial")
    assert(shows("Trial ranks: Recruit, Trial."))
end)

test("loot: the pop-up, the raid's loot window, best in slot, and whose", function()
    local ns = open("loot")
    local function press(label, field, want) -- the button of that name that sets it
        for _, f in ipairs(wow.frames) do
            if f.kind == "Button" and f:IsVisible() and inside(f) and f:GetText() == label and ns.db[field] ~= want then f:Click() end
        end
        eq(ns.db[field], want, field)
    end
    press("Off", "popupOff", true)
    press("Off", "raidLootOff", true)
    press("On", "raidLootOff", nil)
    -- A hunter: a chip for each spec, and one for the talents'.
    assert(chip("From my talents"):GetChecked())
    assert(shows("Your talents can't be read yet"))
    chip("Survival"):Click()
    chip("Marksmanship"):Click()
    assert(chip("Survival"):GetChecked() and chip("Marksmanship"):GetChecked() and not chip("From my talents"):GetChecked())
    eq(table.concat(ns.db.bisSpecs["kadmai moonwhisper"], ","), "marksmanship,survival")
    chip("Survival"):Click()
    chip("Marksmanship"):Click()
    assert(chip("From my talents"):GetChecked(), "none ticked: by the talents again")
    eq(ns.db.bisSpecs, nil)
    wow.player.talents = { 0, 31, 20 }
    wow.type("/nlc options loot")
    assert(shows("Goes by your talents (now Marksmanship)"))
end)

test("windows: the loot master's window opening by itself, and the size", function()
    local ns = open("windows")
    button("When I ask"):Click()
    eq(ns.db.autoOpenOff, true)
    button("By itself"):Click()
    eq(ns.db.autoOpenOff, nil)
    assert(shows("100%"))
    button("+"):Click()
    eq(ns.db.scale, 1.1)
    eq(opts():GetScale(), 1.1)
    button("Default"):Click()
    eq(ns.db.scale, nil)
end)

test("recording: quality, dungeons and the combat log", function()
    local ns = open("recording")
    assert(lit("Rare"))
    button("Epic"):Click()
    eq(ns.db.minQuality, 4)
    button("Raids and dungeons"):Click()
    eq(ns.db.dungeons, true)
    assert(lit("If officer"))
    button("Off"):Click()
    eq(ns.db.logging, false)
    button("Always"):Click()
    eq(ns.db.logging, true)
    button("If officer"):Click()
    eq(ns.db.logging, nil)
end)

test("milestones: officers only; tell, sound and levels once it's on", function()
    local ns = open("milestones")
    assert(not button("Tell me in chat"))
    button("On"):Click()
    eq(ns.db.milestones.on, true)
    assert(shows("Tell me in chat") and shows("Sound"))
    eq(NoctisLootCouncilOptionsLevels:GetText(), "10, 20, 30, 40, 50, 60")
    NoctisLootCouncilOptionsLevels:SetText("20, 40, 60")
    NoctisLootCouncilOptionsLevels:Run("OnEnterPressed")
    eq(table.concat(ns.Levels(), ","), "20,40,60")
    -- Not an officer, but leading a raid: the tab says it does nothing here.
    wow.player.officer = false
    wow.leader = true
    wow.raid({})
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(shows("For officers: this character isn't one"))
    assert(not NoctisLootCouncilOptionsLevels:IsVisible())
end)

test("the loot master's window has a Settings button; each tab fits its settings", function()
    local ns = start()
    wow.type("/nlc show")
    NoctisLootCouncilLoot.settings:Click()
    assert(opts():IsShown())
    for _, name in ipairs({ "loot", "council", "rolls", "timers", "windows", "recording", "milestones", "invites" }) do
        opts().tabs[name]:Click()
        assert(not opts().tabs[name]:IsEnabled(), name .. " is the open tab")
        assert(opts():GetHeight() >= 300)
    end
end)

test("a guild member who doesn't run the loot sees only their own settings: the pop-up, the size, the combat log", function()
    local ns = start()
    wow.player.officer = false
    wow.player.rank = "Raider"
    wow.type("/nlc")
    assert(opts():IsShown())
    for _, name in ipairs({ "council", "rolls", "timers", "windows", "recording", "milestones", "invites" }) do
        eq(opts().tabs[name]:IsShown(), false, name .. " tab")
    end
    assert(shows("Loot pop-up") and shows("Raid's loot window") and shows("Show recommended items"))
    button("Off"):Click()
    eq(ns.db.popupOff, true)
    tab("General")
    assert(shows("Window size") and shows("Combat log in raids") and not shows("Loot pop-up"))
    assert(not shows("Who votes on council items") and not shows("Second main spec") and not shows("Disenchanter")
        and not shows("Drops noted from") and not shows("Guild level milestones"))
    -- In a raid as a raider: the same. A tab named in the command doesn't change it.
    wow.raid({ { "Seren", "Vale", class = "PRIEST", leader = true } })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.type("/nlc options council")
    assert(not shows("Who votes on council items"))
    assert(shows("Loot pop-up"))
    tab("General")
    -- Its settings work.
    find("Button", "On in raids"):Click()
    eq(ns.db.logging, true)
    button("Off"):Click() -- the first on the page: the combat log's
    eq(ns.db.logging, nil, "Off is the default, off for raiders")
    button("+"):Click()
    eq(ns.db.scale, 1.1)
    -- Made an assistant (or leader, or master looter): everything, as they may run the loot.
    wow.player.assist = true
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(opts().tabs.council:IsShown() and not opts().tabs.raider:IsShown())
    tab("Council")
    assert(shows("Who votes on council items"))
    wow.player.assist = nil
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(not opts().tabs.council:IsShown())
end)

test("the break timer is on the raider's page and the windows tab, and gone with the raid tools", function()
    local function press(text) -- the button of that text in the break timer's row: the last made
        local last
        for _, f in ipairs(wow.frames) do if f.kind == "Button" and f:IsVisible() and inside(f) and f:GetText() == text then last = f end end
        last:Click()
    end
    for _, officer in ipairs({ true, false }) do
        local ns = start()
        wow.player.officer, wow.player.rank = officer, officer and "Officer" or "Raider"
        wow.type("/nlc options windows")
        assert(shows("Break timer"))
        press("Off") -- on by default, with no other addon to show breaks
        eq(ns.db.breakTimer, false)
        press("On")
        eq(ns.db.breakTimer, true)
        wow.noRaidTools = true
        start()
        wow.noRaidTools = nil
        wow.player.officer = officer
        wow.type("/nlc options windows")
        assert(shows("Window size") and not shows("Break timer"))
    end
end)

test("council: one candidate each by default, several when the loot master says so", function()
    local ns = open("council")
    wow.leader = true
    wow.raid({})
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(shows("Candidates each may vote for") and lit("One"))
    button("Several"):Click()
    eq(ns.db.multiVote, true)
    assert(lit("Several"))
    button("One"):Click()
    eq(ns.db.multiVote, nil)
end)

test("council: every item to the council, off until it's switched on", function()
    local ns = open("council")
    wow.leader = true
    wow.raid({})
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(shows("Council for every item") and lit("Off"))
    button("On"):Click()
    eq(ns.CouncilAll(), true)
    assert(lit("On"))
    button("Off"):Click()
    eq(ns.db.councilAll, nil)
end)
