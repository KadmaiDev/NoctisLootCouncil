-- Breaks: heard from DBM's, BigWigs' and Fojji's messages, shown only where nothing else shows them,
-- and started for everyone with /nlc break.

local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local BRAN = { "Bran", "Holloway", rank = "Raider", class = "MAGE" }
local AURA = { triggers = { { trigger = { type = "custom", events = "FOJJI_CORE_BREAK_TIMER" } } }, load = {} }

local function raid(on)
    local ns = start()
    wow.raid({ SEREN, BRAN })
    wow.wait(11) -- the game knows our group by then
    if on ~= false then wow.type("/nlc break on") end
    clearPrinted()
    return ns
end

local function hear(prefix, text, from, channel)
    wow.fire(prefix == "FojjiTimerAddon" and "CHAT_MSG_ADDON_LOGGED" or "CHAT_MSG_ADDON", prefix, text, channel or "RAID", from or "Seren Vale", "", 0, 0, "", 0)
end
local function dbm(seconds, from) hear("D5", "\t1\tBT\t" .. seconds, from) end
local function bigwigs(seconds) hear("BigWigs", "P^Break^" .. seconds) dbm(seconds) end -- it says both
local function fojji(seconds, from) hear("FojjiTimerAddon", "BREAK:" .. seconds .. ":" .. (from or "Seren"), from) end

local function shown() return NoctisRaidToolsBreak ~= nil and NoctisRaidToolsBreak:IsShown() == true end
local function sent(prefix)
    local out = {}
    for _, m in ipairs(wow.addon) do if m.prefix == prefix then out[#out + 1] = m.channel .. " " .. m.text .. (m.logged and " logged" or "") end end
    return table.concat(out, ", ")
end

test("break: on by itself for those with no other timer, whichever addon it's started with", function()
    local ns = raid(false)
    eq(ns.db.breakTimer, nil)
    eq(ns.BreakTimerOn(), true)
    dbm(600)
    assert(shown())
    local f = NoctisRaidToolsBreak
    eq(f.clock:GetText(), "10:00")
    eq(f.back:GetText(), "Back at 21:40 server time")
    eq(f.by:GetText(), "Seren Vale")
    wow.wait(61)
    eq(f.clock:GetText(), "8:59")
    wow.type("/nlc break off")
    eq(ns.db.breakTimer, false)
    assert(not shown())
    wow.type("/nlc break on")
    assert(shown(), "the one running shows at once")
    wow.type("/nlc break auto")
    eq(ns.db.breakTimer, nil)
    for _, start in ipairs({ dbm, bigwigs, fojji }) do
        raid(false)
        start(300)
        assert(shown())
        eq(NoctisRaidToolsBreak.clock:GetText(), "5:00")
    end
end)

test("break: off by itself for those with DBM, BigWigs or Fojji's aura on, until they turn it on", function()
    for name, set in pairs({
        dbm = function() DBM = { Options = {} } end,
        bigwigs = function() BigWigsLoader = {} end,
        fojji = function() FojjiCore, ForeverAurasSaved = {}, { displays = { ["Break"] = AURA } } end,
    }) do
        local ns = raid(false)
        set()
        eq(ns.BreakTimerOn(), false, name)
        dbm(600)
        assert(not shown())
        wow.wait(5)
        fojji(300)
        assert(not shown(), "nor one theirs doesn't hear of")
        clearPrinted()
        wow.type("/nlc break")
        assert(printed():find("left to your own DBM, BigWigs or Fojji timer", 1, true), printed())
        wow.type("/nlc break on")
        eq(shown(), name ~= "fojji", "but asked for, that one shows")
    end
    -- DBM told not to show breaks, or Fojji's addon without its aura: nothing shows them, so ours does.
    local ns = raid(false)
    DBM, FojjiCore = { Options = { DontShowUserTimers = true } }, {}
    eq(ns.BreakTimerOn(), true)
end)

test("break: a sound at one minute and at the end, which is said for a while", function()
    raid()
    dbm(300)
    wow.wait(239)
    eq(#wow.sounds, 0)
    wow.wait(1)
    eq(#wow.sounds, 1)
    wow.wait(60)
    eq(#wow.sounds, 2)
    eq(NoctisRaidToolsBreak.back:GetText(), "Break's over")
    eq(NoctisRaidToolsBreak.clock:GetText(), "0:00")
    wow.wait(14)
    assert(shown())
    wow.wait(1)
    assert(not shown())
    eq(#wow.sent, 0, "raid chat hears nothing of a break that isn't ours")
end)

test("break: only the leader's and assistants' count, and nonsense doesn't", function()
    local ns = raid()
    dbm(600, "Bran Holloway")
    dbm(600, "Some Stranger")
    dbm(7200)
    hear("D5", "\t1\tV\t600")
    hear("BigWigs", "P^Pull^10")
    hear("FojjiTimerAddon", "PULL:10")
    hear("D5", wow.SECRET)
    hear("D5", "\t1\tBT\t600", "Seren Vale", "GUILD")
    wow.encounter = true
    dbm(600)
    eq(ns.db.breakNow, nil)
    eq(#wow.errors, 0)
end)

test("break: called off, a boss pulled, or the group left ends it; a new one replaces it", function()
    local ns = raid()
    for _, off in ipairs({ function() dbm(0) end, function() hear("BigWigs", "P^Break^0") end,
        function() hear("FojjiTimerAddon", "BREAK_CANCEL::Seren") end,
        function() wow.fire("ENCOUNTER_START", 663, "Lucifron", 9, 40) end }) do
        dbm(600)
        assert(shown())
        off()
        assert(not shown())
        eq(ns.db.breakNow, nil)
        wow.wait(5)
    end
    dbm(600)
    wow.wait(30)
    dbm(300)
    eq(NoctisRaidToolsBreak.clock:GetText(), "5:00")
    wow.wait(290)
    assert(NoctisRaidToolsBreak.clock:GetText() == "0:10")
    wow.group = {}
    wow.inRaid = false
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(not shown())
    wow.wait(600)
    eq(#wow.sounds, 1, "the one-minute one only")
end)

test("break: left to DBM or BigWigs if they show it, but not one they don't hear of", function()
    raid()
    DBM = { Options = {}, IsEnabled = function() return true end }
    dbm(600)
    assert(not shown(), "DBM has it")
    fojji(300)
    assert(shown(), "DBM doesn't know Fojji's")
    for _, off in ipairs({ { Options = { DontShowUserTimers = true } }, { Options = { DontShowPT2 = true, DontShowPTText = true } },
        { Options = {}, IsEnabled = function() return false end } }) do
        raid()
        DBM = off
        dbm(600)
        assert(shown(), "DBM is off, or told not to show breaks")
    end
    raid()
    DBM = { Options = { DontShowPT2 = true } }
    dbm(600)
    assert(not shown(), "its text still tells")
    raid()
    BigWigsLoader = {}
    bigwigs(600)
    assert(not shown())
end)

test("break: left to Fojji's aura if it's on, not to its addon alone", function()
    raid()
    FojjiCore = {}
    fojji(600)
    assert(shown(), "no aura: it only says so in chat")
    for aura, there in pairs({ [AURA] = false, [{ triggers = AURA.triggers, load = { use_never = true } }] = true, [{ triggers = {}, load = {} }] = true }) do
        raid()
        FojjiCore, ForeverAurasSaved = {}, { displays = { ["Break"] = aura, ["Group"] = { controlledChildren = {} } } }
        fojji(600)
        eq(shown(), there)
    end
    raid()
    FojjiCore, ForeverAurasSaved = {}, { displays = { ["Break"] = AURA } }
    dbm(600)
    assert(shown(), "the aura doesn't hear DBM's")
end)

test("break: the cross closes it for this break only", function()
    raid()
    dbm(600)
    NoctisRaidToolsBreak.CloseButton:Click()
    assert(not shown())
    wow.fire("GROUP_ROSTER_UPDATE")
    assert(not shown())
    wow.wait(5)
    dbm(300)
    assert(shown())
    for _, name in ipairs(UISpecialFrames or {}) do assert(name ~= "NoctisRaidToolsBreak", "Escape leaves it") end
end)

test("/nlc break 10 tells every addon and raid chat, and says when it's nearly over", function()
    local ns = raid()
    wow.leader = true
    wow.type("/nlc break 10")
    eq(sent("D5"), "RAID \t1\tBT\t600")
    eq(sent("FojjiTimerAddon"), "RAID BREAK:600:" .. wow.player[1] .. " logged")
    eq(wow.sent[1][1], "Break: 10 minutes, back at 21:40 server time.")
    eq(wow.sent[1][2], "RAID")
    assert(shown())
    eq(NoctisRaidToolsBreak.clock:GetText(), "10:00")
    wow.wait(539)
    eq(#wow.sent, 1)
    wow.wait(1)
    eq(wow.sent[2][1], "1 minute left of the break.")
    wow.wait(60)
    eq(wow.sent[3][1], "Break's over.")
    eq(#wow.sent, 3)
    -- Our own DBM shows ours too.
    DBM = { Options = {} }
    wow.wait(20)
    wow.type("/nlc break 5")
    assert(not shown())
    wow.type("/nlc break stop")
    eq(wow.sent[#wow.sent][1], "The break is called off.")
    assert(sent("D5"):find("BT\t0", 1, true) and sent("FojjiTimerAddon"):find("BREAK_CANCEL::", 1, true))
    local n = #wow.sent
    wow.wait(400)
    eq(#wow.sent, n, "nothing more of it")
    eq(ns.db.breakNow, nil)
end)

test("/nlc break: not for a raider, in a boss fight, or over an hour; on your own it's just yours", function()
    local ns = raid()
    wow.type("/nlc break 10")
    assert(printed():find("Only the group's leader or an assistant", 1, true), printed())
    wow.leader = true
    wow.encounter = true
    wow.type("/nlc break 10")
    assert(printed():find("Not during a boss fight", 1, true))
    wow.encounter = false
    wow.type("/nlc break 61")
    assert(printed():find("from 1 to 60 minutes", 1, true))
    eq(#wow.addon + #wow.sent, 0)
    eq(ns.db.breakNow, nil)
    ns = start() -- on our own, with it off: to see what it looks like
    DBM = { Options = {} }
    wow.type("/nlc break 1")
    assert(shown())
    eq(#wow.addon + #wow.sent, 0)
    clearPrinted()
    wow.type("/nlc break")
    assert(printed():find("Break: 1:00 left", 1, true), printed())
    wow.wait(60)
    eq(NoctisRaidToolsBreak.back:GetText(), "Break's over")
end)

test("break: a /reload keeps it, with its raid chat lines; another character's or an old one goes", function()
    raid()
    wow.leader = true
    wow.type("/nlc break 10")
    local running = wow.ns.db.breakNow
    -- Back in the game with `left` seconds of it to go; the game knows our group a little later.
    local function reload(left, change)
        local copy = {}
        for k, v in pairs(running) do copy[k] = v end
        copy.ends = 1790000000 + left -- the fake client's clock at login
        for k, v in pairs(change or {}) do copy[k] = v end
        local ns = start({ breakTimer = true, breakNow = copy })
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.leader = true
        wow.raid({ SEREN, BRAN })
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.sent = {}
        return ns
    end
    reload(500)
    assert(shown())
    eq(NoctisRaidToolsBreak.clock:GetText(), "8:20")
    wow.wait(500)
    eq(wow.said(), "1 minute left of the break.\nBreak's over.")
    for _, bad in ipairs({ { me = "someone else" }, { seconds = "x" }, { ends = 5 }, { ends = 1790009999 } }) do
        eq(reload(500, bad).db.breakNow, nil)
        assert(not shown())
    end
    -- Logged back in after the raid broke up.
    local ns = start({ breakTimer = true, breakNow = { ends = 1790000500, seconds = 600, me = "kadmai moonwhisper", mine = true } })
    wow.wait(10)
    eq(ns.db.breakNow, nil)
    wow.wait(600)
    eq(#wow.sent, 0)
end)
