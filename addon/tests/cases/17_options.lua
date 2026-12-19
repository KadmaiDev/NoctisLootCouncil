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

test("council: an officer whose rank can't edit notes sees who has [LC] and who's in the group", function()
    local ns = open()
    wow.player.editNotes = false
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
    assert(shows("Your rank can't change officer notes"))
    assert(not chip("Seren Vale"):GetScript("OnClick"), "nothing to click")
    eq(printed(), "", "nothing said in chat")
end)

local function guild()
    wow.roster = { { name = "Seren Vale", officerNote = "Main healer" }, { name = "Doran Pike", officerNote = "Alt [lc] tank" },
        { name = "Bran Holloway", officerNote = "" }, { name = "Odo Fenwick", officerNote = "Officer note that is long now" } }
    wow.fire("GUILD_ROSTER_UPDATE")
end

test("council: an officer ticks a name to put [LC] in their officer note, and unticks to take it out", function()
    local ns = open()
    guild()
    assert(chip("Doran Pike"):GetChecked(), "tagged, in any case")
    assert(not chip("Seren Vale"), "not tagged and not in the group: not listed")
    wow.raid({ { "Seren", "Vale", class = "PRIEST" }, { "Doran", "Pike", class = "WARRIOR" }, { "Wil", "Stranger", class = "MAGE" } })
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(chip("Seren Vale") and not chip("Seren Vale"):GetChecked(), "the group, to pick from")
    assert(not chip("Wil Stranger"), "not in the guild")
    assert(shows("In your group, so they vote on the next council item: Doran Pike."))
    chip("Seren Vale"):Click()
    eq(wow.notesSet[#wow.notesSet].note, "Main healer [LC]")
    eq(wow.notesSet[#wow.notesSet].public, false)
    assert(shows("Seren Vale is on the council: [LC] added to their officer note."))
    assert(chip("Seren Vale"):GetChecked(), "ticked while the server answers")
    wow.wait(1)
    assert(chip("Seren Vale"):GetChecked(), "and after")
    eq(#ns.Council(), 2)
    -- Taken out again: the rest of the note kept.
    chip("Doran Pike"):Click()
    eq(wow.notesSet[#wow.notesSet].note, "Alt tank")
    wow.wait(5)
    assert(not chip("Doran Pike"):GetChecked())
    eq(table.concat(ns.Council(), ","), "Seren Vale")
    eq(printed(), "", "nothing said in chat")
end)

test("council: a guild member typed in is tagged; a full note, a stranger and a silent refusal are told", function()
    local ns = open()
    guild()
    NoctisLootCouncilOptionsCouncillor:SetText("Bran")
    NoctisLootCouncilOptionsCouncillor:Run("OnEnterPressed")
    eq(wow.notesSet[#wow.notesSet].note, "[LC]", "an empty note: just the tag")
    wow.wait(5)
    assert(chip("Bran Holloway"):GetChecked())
    NoctisLootCouncilOptionsCouncillor:SetText("Odo Fenwick")
    NoctisLootCouncilOptionsCouncillor:Run("OnEnterPressed")
    assert(shows("Odo Fenwick's officer note is full"))
    NoctisLootCouncilOptionsCouncillor:SetText("Wil Stranger")
    NoctisLootCouncilOptionsCouncillor:Run("OnEnterPressed")
    assert(shows("Wil Stranger isn't in the guild roster"))
    local sent = #wow.notesSet
    wow.notesBlocked = true
    NoctisLootCouncilOptionsCouncillor:SetText("Seren Vale")
    NoctisLootCouncilOptionsCouncillor:Run("OnEnterPressed")
    eq(#wow.notesSet, sent + 1)
    wow.wait(5)
    assert(shows("Seren Vale's officer note didn't change"))
    assert(printed():find("Seren Vale's officer note didn't change", 1, true), "said in chat too")
    eq(ns.db.councils, nil, "the own list untouched")
end)

test("/nlc tag and /nlc untag do the same from chat", function()
    local ns = start()
    guild()
    wow.type("/nlc tag Seren Vale")
    assert(printed():find("Seren Vale is on the council", 1, true))
    wow.wait(2)
    eq(wow.roster[1].officerNote, "Main healer [LC]")
    wow.type("/nlc untag Seren Vale")
    eq(wow.roster[1].officerNote, "Main healer")
    wow.player.editNotes = false
    clearPrinted()
    wow.type("/nlc tag Bran Holloway")
    assert(printed():find("Your rank can't change officer notes", 1, true))
end)

test("the settings window carries the owl and who made it", function()
    open()
    eq(opts().logo.texture, "Interface\\AddOns\\NoctisLootCouncil\\media\\icon.tga")
    assert(shows("made by Kadmai and Vespera for Noctis"))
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

test("windows: the pop-up, the loot master's window opening by itself, and the size", function()
    local ns = open("windows")
    button("Off"):Click()
    eq(ns.db.popupOff, true)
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
    for _, name in ipairs({ "council", "rolls", "windows", "recording", "milestones" }) do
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
    for _, name in ipairs({ "council", "rolls", "windows", "recording", "milestones" }) do
        eq(opts().tabs[name]:IsShown(), false, name .. " tab")
    end
    assert(shows("Loot pop-up") and shows("Window size") and shows("Combat log in raids"))
    assert(not shows("Who votes on council items") and not shows("Second main spec") and not shows("Disenchanter")
        and not shows("Drops noted from") and not shows("Guild level milestones"))
    -- In a raid as a raider: the same. A tab named in the command doesn't change it.
    wow.raid({ { "Seren", "Vale", class = "PRIEST", leader = true } })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.type("/nlc options council")
    assert(not shows("Who votes on council items"))
    -- Its settings work.
    button("Off"):Click()
    eq(ns.db.popupOff, true)
    find("Button", "On in raids"):Click()
    eq(ns.db.logging, true)
    local offs = 0
    for _, f in ipairs(wow.frames) do
        if f.kind == "Button" and f:IsVisible() and inside(f) and f:GetText() == "Off" then offs = offs + 1; if offs == 2 then f:Click() end end
    end
    eq(ns.db.logging, nil, "Off is the default, off for raiders")
    button("+"):Click()
    eq(ns.db.scale, 1.1)
    -- Made an assistant (or leader, or master looter): everything, as they may run the loot.
    wow.player.assist = true
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(opts().tabs.council:IsShown())
    assert(shows("Who votes on council items"))
    wow.player.assist = nil
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(not opts().tabs.council:IsShown())
end)
