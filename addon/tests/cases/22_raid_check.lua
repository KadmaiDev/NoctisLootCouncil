-- The raid check: who is missing a raid buff someone could give, a flask or elixir, or food.

local FORT = { "Power Word: Fortitude", 10938, 1500, 1800 }
local MARK = { "Gift of the Wild", 21850, 3000, 3600 }
local INT = { "Arcane Intellect", 10157, 1500, 1800 }
local TITANS = { "Flask of the Titans", 17626, 5000, 7200 }
local MONGOOSE = { "Elixir of the Mongoose", 17538, 3000, 3600 }
local FED = { "Well Fed", 1248420, 800, 900 }
local KINGS = { "Blessing of Kings", 20217, 200, 300 }
local MIGHT = { "Greater Blessing of Might", 25782, 800, 900 }

local function who(class, first, buffs, more)
    local m = more or {}
    m[1], m[2], m.class, m.buffs = first, "Test", class, buffs
    return m
end
local function raid(mine, members)
    local ns = start()
    wow.player.buffs = mine
    wow.raid(members)
    return ns
end
local function line(check, key)
    for _, l in ipairs(check.lines) do if l.key == key then return l end end
end
local function names(l)
    local out = {}
    for i, m in ipairs(l.missing) do out[i] = m.name end
    return table.concat(out, ",")
end
local function window() return NoctisLootCouncilRaidCheck end
local function row(label)
    for _, f in ipairs(wow.frames) do
        if f.label and f.tell and f:IsVisible() and f.label:GetText() == label then return f end
    end
end

test("with a priest in the raid, whoever is without Fortitude is named; without a druid, Mark isn't asked for", function()
    local ns = raid({ FORT }, { who("PRIEST", "Pia", { FORT }), who("ROGUE", "Rolf", {}), who("WARRIOR", "Wim", { { "Prayer of Fortitude", 21564 } }) })
    local c = ns.RaidCheck()
    eq(names(line(c, "fort")), "Rolf Test")
    eq(line(c, "fort").have, 3)
    eq(line(c, "fort").want, 4)
    eq(line(c, "mark"), nil)
    eq(line(c, "bless"), nil)
    eq(line(c, "spirit"), nil, "nobody has it: perhaps no priest here can give it")
end)

test("Intellect is for mana users only, Spirit once someone has it", function()
    local ns = raid({ INT }, { who("MAGE", "Mia", { INT }), who("ROGUE", "Rolf", {}), who("PRIEST", "Pia", { { "Divine Spirit", 27841 } }) })
    local c = ns.RaidCheck()
    eq(names(line(c, "int")), "Pia Test")
    eq(line(c, "int").want, 3)
    eq(names(line(c, "spirit")), "Kadmai Moonwhisper,Mia Test")
end)

test("flasks, elixirs and food; one about to run out is said, a short blessing never is", function()
    local ns = raid({ TITANS, FED }, { who("WARRIOR", "Wim", { { "Elixir of the Mongoose", 17538, 130, 3600 }, FED }),
        who("ROGUE", "Rolf", { { "Agility", 8115 }, { "Noggenfogger Elixir", 16591 } }), who("PALADIN", "Pal", { { "Agility", 11328 }, KINGS }) })
    local c = ns.RaidCheck()
    eq(names(line(c, "flask")), "Rolf Test", "a scroll and Noggenfogger aren't elixirs, Elixir of Agility is")
    eq(line(c, "flask").soon[1][1].name, "Wim Test")
    eq(line(c, "flask").soon[1][2], 2)
    eq(names(line(c, "food")), "Pal Test,Rolf Test")
    eq(#line(c, "bless").soon, 0)
end)

test("as many blessings as there are paladins", function()
    local ns = raid({ KINGS, MIGHT }, { who("PALADIN", "Pal", { KINGS, { "Greater Blessing of Kings", 25898 } }),
        who("PALADIN", "Pam", { KINGS, MIGHT, { "Blessing of Freedom", 1044 } }) })
    local l = line(ns.RaidCheck(), "bless")
    eq(l.each, 2)
    eq(names(l), "Pal Test", "the same blessing twice counts once")
    eq(#l.from, 2)
    eq(ns.RaidCheckText(l)[1], "Fewer than 2 blessings: Pal Test")
end)

test("someone offline, dead or too far away is left out and named, not called missing", function()
    local ns = raid({ FORT, TITANS, FED }, { who("PRIEST", "Pia", {}, { offline = true }), who("ROGUE", "Rolf", {}, { dead = true }),
        who("DRUID", "Dru", {}, { far = true }) })
    local c = ns.RaidCheck()
    eq(#c.away, 3)
    eq(c.checked, 1)
    eq(line(c, "fort"), nil, "the only priest is offline")
    eq(#line(c, "flask").missing, 0)
    wow.type("/nlc raidcheck")
    eq(window().away:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""),
        "Not checked: Dru Test (too far away), Pia Test (offline), Rolf Test (dead)")
end)

test("the window follows the raid, keeps what it saw during a fight, and tells the raid on a click", function()
    raid({ FORT, TITANS, FED }, { who("PRIEST", "Pia", { FORT, TITANS, FED }), who("ROGUE", "Rolf", { TITANS, FED }) })
    wow.type("/nlc raidcheck")
    eq(row("Fortitude").count:GetText(), "2/3")
    eq(#wow.sent, 0, "nothing said without a click")
    row("Fortitude").tell:Click()
    eq(wow.sent[1][1], "Missing Fortitude: Rolf Test")
    eq(wow.sent[1][2], "RAID")
    wow.combat = true
    wow.group[3].buffs = {}
    wow.wait(4)
    eq(row("Fortitude").count:GetText(), "2/3")
    assert(window().state:GetText():find("In a fight", 1, true))
    wow.combat = nil
    wow.group[3].buffs = { FORT, TITANS, FED }
    wow.wait(2)
    eq(row("Fortitude").count:GetText(), "3/3")
    eq(row("Fortitude").names:GetText(), "Everyone has it")
    assert(not row("Fortitude").tell:IsShown())
end)

test("opened in a fight it says why it's empty", function()
    raid({}, { who("PRIEST", "Pia", {}) })
    wow.combat = true
    wow.type("/nlc raidcheck")
    eq(row("Fortitude"), nil)
    assert(window().state:GetText():find("can't be read during a fight", 1, true))
end)

test("our own ready check opens it, someone else's doesn't, and it can be turned off", function()
    local ns = raid({}, { who("PRIEST", "Pia", {}) })
    wow.fire("READY_CHECK", "Pia Test", 30)
    assert(not (window() and window():IsShown()))
    wow.type("/nlc raidcheck ready off")
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    assert(not (window() and window():IsShown()))
    wow.type("/nlc raidcheck ready on")
    eq(ns.db.raidCheckOff, nil)
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    assert(window():IsShown())
end)

test("a long list of names goes out in several messages, none too long", function()
    local many = { who("PRIEST", "Pia", { FORT }) }
    for i = 1, 38 do many[#many + 1] = who("ROGUE", "Longishname" .. string.char(65 + i % 26) .. i, {}) end
    local ns = raid({ FORT }, many)
    local texts = ns.RaidCheckText(line(ns.RaidCheck(), "fort"))
    assert(#texts > 1)
    local n = 0
    for _, t in ipairs(texts) do
        assert(#t <= 255 and t:find("Missing Fortitude: ", 1, true) == 1, t)
        for _ in t:gmatch("Longishname") do n = n + 1 end
    end
    eq(n, 38)
end)

test("one raider's buffs with their numbers, and values the game hides", function()
    local ns = raid({ FORT }, { who("PRIEST", "Pia", { MONGOOSE }), who("ROGUE", "Rolf", { { wow.SECRET, 1 } }) })
    wow.type("/nlc raidcheck Pia Test")
    assert(printed():find("Pia Test has: Elixir of the Mongoose (17538)", 1, true), printed())
    eq(ns.RaidCheck().away[1].why, "hidden")
end)

-- PallyPower's messages, as another paladin's PallyPower or Oathkeeper sends them.
local function pp(from, text) wow.fire("CHAT_MSG_ADDON", "PLPWR", text, "RAID", from) end

test("blessings by who is assigned them in PallyPower, also for a leader without it", function()
    local ns = raid({ KINGS }, { who("PALADIN", "Pal", { KINGS }), who("PALADIN", "Pam", { KINGS }), who("WARRIOR", "Wim", { MIGHT }),
        who("MAGE", "Mia", { KINGS }) })
    wow.type("/nlc raidcheck")
    local asked = 0
    for _, m in ipairs(wow.addon) do if m.prefix == "PLPWR" then asked = asked + 1 eq(m.text, "REQ") end end
    eq(asked, 1)
    assert(row("Blessings (2 each)"), "nobody has answered yet")
    pp("Pal Test", "SELF 6nnn10nnnnnn@333333333")
    local c = ns.RaidCheck()
    eq(names(line(c, "bless3")), "Wim Test")
    eq(line(c, "bless3").from[1].name, "Pal Test")
    eq(line(c, "bless"), nil)
    eq(c.silent[1].name, "Pam Test")
    -- Pam: Might for warriors, Wisdom for mages; and Kings for Wim himself instead of Might.
    pp("Pam Test", "SELF nn@2nnnnn1nn")
    c = ns.RaidCheck()
    eq(#c.silent, 0)
    eq(#line(c, "bless2").missing, 0)
    eq(names(line(c, "bless1")), "Mia Test")
    eq(line(c, "bless1").want, 1)
    eq(ns.RaidCheckText(line(c, "bless1"))[1], "Pam Test, Blessing of Wisdom is missing on: Mia Test")
    pp("Pam Test", "NASSIGN Pam_Test 1 Wim_Test 5")
    c = ns.RaidCheck()
    eq(line(c, "bless2"), nil)
    eq(names(line(c, "bless5")), "Wim Test")
    wow.wait(2)
    eq(row("Blessing of Wisdom").from:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), "Pam")
end)

test("only the paladin, the leader or an assistant changes an assignment, unless anyone may", function()
    local ns = raid({}, { who("PALADIN", "Pal", {}), who("PALADIN", "Pam", {}), who("ROGUE", "Rolf", {}) })
    pp("Pal Test", "SELF nn@333333333")
    pp("Pam Test", "MASSIGN Pal Test 2")
    assert(line(ns.RaidCheck(), "bless3"))
    pp("Pal Test", "FREEASSIGN YES | SYMCOUNT 0 | COOLDOWNS:n:n:n:n")
    pp("Pam Test", "MASSIGN Pal Test 2")
    assert(line(ns.RaidCheck(), "bless2") and not line(ns.RaidCheck(), "bless3"))
    pp("Pal Test", "PASSIGN Pal Test@nnnnnnnnn")
    pp("Stranger Danger", "SELF nn@333333333")
    assert(line(ns.RaidCheck(), "bless"), "nothing assigned any more: as many as there are paladins")
    pp("Pal Test", "SELF garbage")
    pp("Pal Test", "ASSIGN Pal Test 99 3")
    assert(line(ns.RaidCheck(), "bless"))
end)

test("our own assignments are read from PallyPower on this computer", function()
    local ns = raid({}, { who("ROGUE", "Rolf", {}) })
    wow.player.class = "PALADIN"
    PallyPower_Assignments = { ["Kadmai Moonwhisper"] = { 2, 2, 1, 1, 1, 2, 1, 1, 1 } }
    PallyPower_NormalAssignments = { ["Kadmai Moonwhisper"] = { [2] = { ["Rolf Test"] = 3 } } }
    local c = ns.RaidCheck()
    PallyPower_Assignments, PallyPower_NormalAssignments = nil, nil
    wow.player.class = "HUNTER"
    eq(names(line(c, "bless3")), "Rolf Test")
    eq(names(line(c, "bless1")), "Kadmai Moonwhisper")
end)

test("on any ready check, when that's chosen, from the settings too", function()
    local ns = raid({}, { who("PRIEST", "Pia", {}) })
    wow.type("/nlc raidcheck ready any")
    assert(printed():find("opens on any ready check, whoever starts it.", 1, true), printed())
    wow.fire("READY_CHECK", "Pia Test", 30)
    assert(window():IsShown())
    window():Hide()
    ns.ShowOptions("windows")
    for _, f in ipairs(wow.frames) do
        if f.kind == "Button" and f:IsVisible() and f:GetText() == "Mine" then
            assert(f.parent:GetWidth() <= 230, "the choices run past the window's edge")
            f:Click()
            break
        end
    end
    eq(ns.db.raidCheckAny, nil)
    wow.fire("READY_CHECK", "Pia Test", 30)
    assert(not window():IsShown())
end)

test("the raid tools turned off in the AddOns list: no button, setting, command or window; the loot addon as ever", function()
    wow.noRaidTools = true
    local ok, err = pcall(function()
        local ns = raid({}, { who("PRIEST", "Pia", {}) })
        eq(ns.ShowRaidCheck, nil)
        wow.leader = true
        ns.ShowLootWindow("drops")
        eq(NoctisLootCouncilLoot.raidCheck, nil)
        ns.ShowOptions("windows")
        for _, f in ipairs(wow.frames) do assert(not (f:IsVisible() and f:GetText() == "Raid check")) end
        wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
        wow.type("/nlc raidcheck")
        eq(window(), nil)
    end)
    wow.noRaidTools = nil
    assert(ok, err)
end)

test("in the preview: the sample raid's buffs, told only to you, and put right a moment later", function()
    local ns = start()
    wow.type("/nlc preview raidcheck")
    assert(window():IsShown())
    eq(row("Fortitude").count:GetText(), "7/8")
    assert(row("Blessing of Kings").names:GetText():find("Corvin Dusk", 1, true))
    eq(row("Blessing of Kings").from:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), "Bran")
    assert(row("Flask or elixir").names:GetText():find("Running out: ", 1, true))
    assert(window().away:GetText():find("too far away", 1, true))
    clearPrinted()
    row("Fortitude").tell:Click()
    assert(printed():find("Raid chat (preview): Missing Fortitude: Ilsa Marrow", 1, true), printed())
    wow.wait(6)
    eq(row("Fortitude").count:GetText(), "8/8")
    eq(#wow.sent, 0)
    eq(#wow.addon, 0)
    -- Another view puts it away; the loot master's window has its button; ending the preview closes it.
    wow.type("/nlc preview master")
    assert(not window():IsShown())
    NoctisLootCouncilLoot.raidCheck:Click()
    assert(window():IsShown())
    wow.type("/nlc preview raidcheck")
    eq(row("Fortitude").count:GetText(), "7/8", "it starts over")
    wow.type("/nlc preview off")
    assert(not window():IsShown())
    eq(ns.previewing, nil)
end)

test("in the preview with the raid tools turned off: no button, and it says why", function()
    wow.noRaidTools = true
    local ok, err = pcall(function()
        start()
        wow.type("/nlc preview raidcheck")
        assert(printed():find("turned off in your AddOns list", 1, true), printed())
        for _, f in ipairs(wow.frames) do assert(not (f.kind == "Button" and f:IsVisible() and f:GetText() == "Raid check")) end
        eq(NoctisLootCouncilPreview.width, 560)
    end)
    wow.noRaidTools = nil
    assert(ok, err)
end)

test("Spirit isn't asked for once the only priest has gone, though someone still has it", function()
    local SPIRIT = { "Divine Spirit", 27841 }
    local ns = raid({}, { who("MAGE", "Mia", { SPIRIT }), who("PRIEST", "Pia", { SPIRIT }) })
    eq(names(line(ns.RaidCheck(), "spirit")), "Kadmai Moonwhisper")
    for _, m in ipairs(wow.group) do if m[1] == "Pia" then m.offline = true end end
    eq(line(ns.RaidCheck(), "spirit"), nil)
    wow.raid({ who("MAGE", "Mia", { SPIRIT }) })
    eq(line(ns.RaidCheck(), "spirit"), nil)
end)

test("buffs aren't even asked for while the game hides them", function()
    raid({ FORT }, { who("PRIEST", "Pia", {}) })
    wow.type("/nlc raidcheck")
    wow.combat = true
    wow.wait(10) -- the open window's refreshes
    window():Hide()
    wow.type("/nlc raidcheck")
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    wow.type("/nlc raidcheck Pia Test")
    assert(printed():find("can't be read during a fight", 1, true), printed())
    eq(wow.hiddenReads, 0)
end)

test("in the preview: what was told before it started over doesn't put the new sample right", function()
    start()
    wow.type("/nlc preview raidcheck")
    row("Fortitude").tell:Click()
    wow.wait(2)
    wow.type("/nlc preview raidcheck")
    wow.wait(6)
    eq(row("Fortitude").count:GetText(), "7/8")
end)

test("a whole raid of 40 without anything still fits the screen; telling the raid names everyone", function()
    local members = { who("PRIEST", "Pia", {}), who("DRUID", "Dru", {}), who("MAGE", "Mia", {}), who("PALADIN", "Pal", {}), who("PALADIN", "Pam", {}) }
    for i = 6, 39 do members[i] = who("WARRIOR", "W" .. string.char(64 + i % 26 + 1) .. string.char(97 + math.floor(i / 26)), {}) end
    raid({}, members)
    wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@300000000", "RAID", "Pal Test")
    wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@033333333", "RAID", "Pam Test")
    wow.type("/nlc raidcheck")
    for _, m in ipairs(members) do wow.fire("CHAT_MSG_ADDON", "LibDRBLT", "12,3", "RAID", m[1] .. " Test") end
    wow.wait(2)
    eq(row("Fortitude").count:GetText(), "0/40")
    assert(row("Fortitude").names:GetText():find("and 34 more", 1, true), row("Fortitude").names:GetText())
    assert(row("Blessing of Kings").names:GetText():find("; ", 1, true))
    assert(window():GetHeight() < 768, "as tall as " .. window():GetHeight())
    row("Fortitude").tell:Click()
    local said = {}
    for _, m in ipairs(wow.sent) do said[#said + 1] = m[1] end
    said = table.concat(said, "\n")
    for _, m in ipairs(members) do assert(said:find(m[1] .. " Test", 1, true), m[1]) end
end)

test("the raid check fits the screen at any mix of missing and running out, long names and a bigger window", function()
    local function long(i, class, buffs) return { "Bartholomew" .. string.char(64 + i % 26 + 1) .. string.char(97 + math.floor(i / 26)), "Test", class = class, buffs = buffs } end
    local SOON = { { "Power Word: Fortitude", 1, 60, 1800 }, { "Mark of the Wild", 2, 60, 1800 }, { "Arcane Intellect", 5, 60, 1800 },
        { "Elixir of the Mongoose", 17538, 60, 3600 }, { "Well Fed", 3, 60, 900 } }
    local members = {}
    for i = 1, 39 do
        members[i] = long(i, i == 1 and "PRIEST" or i == 2 and "DRUID" or i <= 5 and "PALADIN" or "MAGE", i <= 31 and SOON or {})
    end
    local ns = raid({}, members)
    for i = 3, 5 do wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@" .. ("333333333"):gsub("3", tostring(i - 3)), "RAID", members[i][1] .. " Test") end
    wow.type("/nlc raidcheck")
    for _, m in ipairs(members) do wow.fire("CHAT_MSG_ADDON", "LibDRBLT", "12,3", "RAID", m[1] .. " Test") end
    for _, case in ipairs({ { 1, 768 }, { 1.4, 768 }, { 1, 600 }, { 1, 1400 } }) do
        UIParent.height = case[2]
        ns.db.scale = case[1]
        window():SetScale(case[1])
        wow.wait(2)
        assert(window():GetHeight() * case[1] <= case[2], ("%d at %s on %d"):format(window():GetHeight(), case[1], case[2]))
        assert(#row("Fortitude").names:GetText() > 0)
    end
    assert(row("Fortitude").names:GetText():find("Running out: Bartholomew", 1, true), "with room, names again")
    UIParent.height = 600
    wow.wait(2)
    row("Fortitude"):Run("OnEnter")
    assert(#GameTooltip.tipLines > 40, "everyone is under the mouse")
    UIParent.height = nil
end)

test("the notes at the bottom: whoever is left out for room is under the mouse, with why, also when there's only room for counts", function()
    local members = { who("PRIEST", "Pia", {}), who("PALADIN", "Pal", {}) }
    for i = 1, 9 do members[#members + 1] = who("PALADIN", "Quiet" .. string.char(96 + i), {}) end
    for i = 1, 10 do members[#members + 1] = who("MAGE", "Off" .. string.char(96 + i), {}, { offline = true }) end
    members[#members + 1] = who("ROGUE", "Zoe", {}, { dead = true })
    raid({}, members)
    wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@333333333", "RAID", "Pal Test")
    wow.type("/nlc raidcheck")
    local text = window().away:GetText()
    assert(text:find("Not checked: ", 1, true) and text:find("and 5 more", 1, true) and text:find("and 3 more", 1, true), text)
    window().notes:Run("OnEnter")
    local function everyone()
        local out = {}
        for _, l in ipairs(GameTooltip.tipLines) do out[#out + 1] = l[1] .. (l[2] and " | " .. l[2] or "") end
        out = table.concat(out, "\n"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        for i = 1, 10 do assert(out:find("Off" .. string.char(96 + i) .. " Test | offline", 1, true), out) end
        for i = 1, 9 do assert(out:find("Quiet" .. string.char(96 + i) .. " Test", 1, true), out) end
        assert(out:find("^Not checked %(11%)") and out:find("Zoe Test | dead", 1, true) and out:find("No assignments known (9)", 1, true), out)
    end
    everyone()
    UIParent.height = 300
    wow.wait(2)
    eq(window().away:GetText(), "11 not checked, no assignments known from 9")
    assert(GameTooltip:IsShown())
    everyone()
    UIParent.height = nil
    wow.raid({ who("MAGE", "Mia", {}) })
    wow.wait(2)
    assert(not window().notes:IsShown() and not GameTooltip:IsShown())
end)
