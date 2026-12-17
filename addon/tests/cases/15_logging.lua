-- The combat log in raids (Logging.lua).

local OUTSIDE = { "Azeroth", "none", 0, "", 0, 0, false, 0 }
local RAID = { "Hyjal Summit", "raid", 1, "20 Player", 20, 0, false, 2981 }

local function start(saved, player, place)
    wow.saved = saved
    local ns = wow.load(FILES)
    if player then wow.player = player end
    wow.instance = place or OUTSIDE
    wow.login()
    return ns
end

local RAIDER = { "Ilsa", "Marrow", guild = "Noctis", rank = "Raider", class = "WARLOCK" }

local function go(place)
    wow.instance = place
    wow.fire("PLAYER_ENTERING_WORLD", false, false)
    wow.wait(20)
end

local function said(text)
    local n = 0
    for _, line in ipairs(wow.printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

test("an officer entering a raid gets the combat log, with its advanced part, and is told once", function()
    start()
    wow.wait(30)
    eq(wow.logging, false)
    go(RAID)
    eq(wow.logging, true)
    eq(wow.cvars.advancedCombatLogging, "1")
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    wow.fire("ENCOUNTER_START", 3337, "Bandalar", 1, 20)
    eq(wow.logSwitched, 1)
    eq(said("Combat logging is on for this raid"), 1)
end)

test("a raider's log is left alone, unless they ask", function()
    start(nil, RAIDER)
    go(RAID)
    eq(wow.logging, false)
    eq(wow.cvars.advancedCombatLogging, "0")
    wow.type("/nlc logging on")
    eq(wow.logging, true)
end)

test("a dungeon isn't a raid", function()
    start()
    go({ "Zul'Farrak", "party", 1, "Normal", 5, 0, false, 209 })
    eq(wow.logging, false)
end)

test("a run back from the graveyard doesn't stop it; leaving for good does", function()
    local ns = start()
    go(RAID)
    go(OUTSIDE)
    wow.wait(300)
    go(RAID)
    wow.wait(900)
    eq(wow.logSwitched, 1)
    go(OUTSIDE)
    wow.wait(500)
    eq(wow.logging, true)
    wow.wait(120)
    eq(wow.logging, false)
    eq(ns.db.loggingOurs, nil)
end)

test("a log the player started is never stopped, only made advanced", function()
    start()
    wow.logging = true
    go(RAID)
    eq(wow.cvars.advancedCombatLogging, "1")
    eq(said("Combat logging is on for this raid"), 0)
    go(OUTSIDE)
    wow.wait(900)
    eq(wow.logging, true)
end)

test("stopped in the middle of a raid, it's back at the next pull", function()
    start()
    go(RAID)
    wow.logging = false
    wow.fire("ENCOUNTER_START", 3337, "Bandalar", 1, 20)
    eq(wow.logging, true)
end)

test("/nlc logging off stops it and keeps it off", function()
    start()
    go(RAID)
    wow.type("/nlc logging off")
    eq(wow.logging, false)
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    go(RAID)
    eq(wow.logging, false)
    wow.type("/nlc logging auto")
    eq(wow.logging, true)
end)

test("a game that refuses is said once, not at every pull", function()
    start()
    wow.loggingBlocked = true
    go(RAID)
    wow.fire("ENCOUNTER_START", 3337, "Bandalar", 1, 20)
    eq(said("type /combatlog"), 1)
    eq(said("Combat logging is on for this raid"), 0)
end)

test("after a /reload in the raid it still knows the log is ours; after a restart it isn't", function()
    local ns = start({ loggingOurs = true }, nil, RAID)
    eq(ns.db.loggingOurs, nil) -- the game had been closed: no log running
    wow.saved = { loggingOurs = true }
    ns = wow.load(FILES)
    wow.logging, wow.cvars.advancedCombatLogging = true, "1"
    wow.instance = RAID
    wow.login()
    go(RAID)
    go(OUTSIDE)
    wow.wait(700)
    eq(wow.logging, false)
end)

test("without the game's functions nothing breaks", function()
    start()
    local ask, log, set = C_ChatInfo.IsLoggingCombat, LoggingCombat, SetCVar
    C_ChatInfo.IsLoggingCombat, LoggingCombat, SetCVar = nil, nil, nil
    go(RAID)
    wow.type("/nlc logging")
    C_ChatInfo.IsLoggingCombat, LoggingCombat, SetCVar = ask, log, set
end)

test("a log it can't check on is asked for, but never taken for its own", function()
    for _, mine in ipairs({ false, true }) do -- the player had one running, or not
        local ns = start()
        local ask = C_ChatInfo.IsLoggingCombat
        wow.logging = mine
        C_ChatInfo.IsLoggingCombat = function() error("not here") end
        go(RAID)
        wow.fire("ENCOUNTER_START", 3337, "Bandalar", 1, 20)
        eq(wow.logging, true)
        eq(ns.db.loggingOurs, nil)
        eq(said("Can't tell whether combat logging is on"), 1)
        eq(said("Combat logging is on for this raid"), 0)
        go(OUTSIDE)
        wow.wait(900)
        eq(wow.logging, true)
        C_ChatInfo.IsLoggingCombat = ask
    end
end)

test("a setter that fails is no log of ours", function()
    local ns = start()
    local log = LoggingCombat
    LoggingCombat = function() error("not now") end
    go(RAID)
    eq(ns.db.loggingOurs, nil)
    eq(said("type /combatlog"), 1)
    LoggingCombat = log
end)
