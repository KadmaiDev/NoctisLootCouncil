-- Keeps the game's combat log running in raids, for the raid check in Discord: officers post the
-- file (or the Warcraft Logs report made from it) and the bot says what was kept up.
--
-- On by itself for officers of their guild; `/nlc logging on` does it for anyone, `off` for nobody.
-- The game writes the log to its Logs folder; the addon reads and sends nothing of it.
-- Advanced Combat Logging goes on with it: without it the log leaves out what everyone has on at a pull.
--
-- The log isn't stopped between pulls or on a run back from the graveyard (each start may begin
-- a new file): only once we've been out of the raid for a while, and only if we started it.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local pcall, ipairs = pcall, ipairs

local SETTLE = 3         -- seconds after a loading screen before the game knows where we are
local LATER = 15         -- and before it surely knows our guild rank
local LEFT_AFTER = 600   -- out of the raid this long: the raid is over
local away = 0           -- counts comings and goings, so an old timer knows it's out of date
local told               -- said that it can't be turned on; once is enough

-- Whether the log is running, and with the advanced part: true, false, or nil if the game can't say.
local function State()
    local ask = C_ChatInfo and C_ChatInfo.IsLoggingCombat
    if not ask then return nil end
    local ok, on, advanced = pcall(ask)
    if not ok then return nil end
    return ns.Typed(on, "boolean"), ns.Typed(advanced, "boolean")
end

local function InRaid()
    local _, kind = GetInstanceInfo()
    return ns.Plain(kind) and kind == "raid"
end

local function Wanted()
    local choice = ns.db.logging
    if choice ~= nil then return choice end
    return ns.IsGuildOfficer()
end

local function Start()
    local on, advanced = State()
    if on and advanced ~= false then return end
    if SetCVar and not advanced then pcall(SetCVar, "advancedCombatLogging", "1") end
    if not on and LoggingCombat then
        local was = on
        pcall(LoggingCombat, true)
        on = State()
        -- Ours to stop again only if it was certainly off before and is certainly on now.
        if on and was == false then
            ns.db.loggingOurs = true
            ns.Say(L["Combat logging is on for this raid. /nlc logging off if you don't want it."])
        end
    end
    on, advanced = State()
    if (not on or advanced == false) and not told then
        told = true
        ns.Say(on == nil and L["Can't tell whether combat logging is on. /combatlog switches it and says which it is now."]
            or on == false and L["Couldn't turn combat logging on: type /combatlog."]
            or L["Advanced Combat Logging is off and couldn't be turned on: tick it under Options, Network. Without it the raid check can't see flasks and food."])
    end
end

local function Stop()
    if not ns.db.loggingOurs then return end
    ns.db.loggingOurs = nil
    if State() ~= false and LoggingCombat then
        pcall(LoggingCombat, false)
        ns.Say(L["Combat logging is off again."])
    end
end

local function Check()
    if not ns.db then return end
    if InRaid() then
        away = away + 1
        if Wanted() then Start() end
    elseif ns.db.loggingOurs then
        away = away + 1
        local mine = away
        C_Timer.After(LEFT_AFTER, function()
            if away == mine and not InRaid() then Stop() end
        end)
    end
end

local function Arrived()
    C_Timer.After(SETTLE, Check)
    C_Timer.After(LATER, function() if InRaid() then Check() end end)
end

ns.On("PLAYER_LOGIN", function()
    -- The game stops logging when it closes: then what we started is over.
    if State() == false then ns.db.loggingOurs = nil end
end)
ns.On("PLAYER_ENTERING_WORLD", Arrived)
ns.On("ZONE_CHANGED_NEW_AREA", Arrived)
-- Someone or another addon may have stopped it since: looked at again around each pull.
for _, event in ipairs({ "READY_CHECK", "ENCOUNTER_START", "ENCOUNTER_END" }) do
    ns.On(event, function() if InRaid() then Check() end end)
end

ns.Command("logging", function(text)
    text = text:lower()
    if text == "on" then
        ns.db.logging, told = true, nil
        Check()
    elseif text == "off" then
        ns.db.logging = false
        Stop()
    elseif text == "auto" then
        ns.db.logging, told = nil, nil
        if InRaid() and not Wanted() then Stop() else Check() end
    end
    local choice = ns.db.logging
    ns.Say(choice == true and L["Combat logging: turned on in every raid."]
        or choice == false and L["Combat logging: left to you."]
        or ns.IsGuildOfficer() and L["Combat logging: turned on in every raid, as you're an officer."]
        or L["Combat logging: left to you; /nlc logging on turns it on in every raid."])
    local on, advanced = State()
    if on ~= nil then
        ns.Say(not on and L["Right now it's off."] or advanced == false and L["Right now it's on, without Advanced Combat Logging."]
            or L["Right now it's on."])
    end
end, L["on|off|auto: keep the game's combat log running in raids, for the raid check (auto: if you're an officer)"])
