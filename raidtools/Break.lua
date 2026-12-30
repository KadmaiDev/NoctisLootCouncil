-- Breaks, for those whose boss mod doesn't show them: a small timer on the screen, on by itself for
-- whoever has none of the addons below showing breaks (/nlc break on|off, Settings), and /nlc break 10
-- for the raid's leader and assistants.
--
-- A break is told in the messages other addons already use, each its own:
--   DBM      D5               "<anything>\t<version>\tBT\t<seconds>", 0 = called off
--   BigWigs  BigWigs          "P^Break^<seconds>", and DBM's as well, which it also reads
--   Fojji    FojjiTimerAddon  "BREAK:<seconds>:<name>" or "BREAK_CANCEL::<name>", as logged messages;
--                             the "Fojji - Pull & Break Timers" aura shows it
-- DBM and BigWigs don't know of Fojji's, nor Fojji of theirs, so a break is only left to them if it
-- came in a way that the one this player has shows. Ours is sent both ways, and said in raid chat for
-- those with none of them. Only the leader's and assistants' count, as with the others.
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end
local L = ns.L

local type, pcall, pairs, ipairs, tonumber, time, floor = type, pcall, pairs, ipairs, tonumber, time, math.floor
local Plain = ns.Plain

local DBM_PREFIX, BIGWIGS_PREFIX, FOJJI_PREFIX = "D5", "BigWigs", "FojjiTimerAddon"
local MOST = 3600    -- seconds; the others take no longer one either
local SAME = 3       -- seconds within which the same break is told again, in another addon's way
local SETTLED = 10   -- seconds after login until the game surely knows our group
local OVER_FOR = 15  -- seconds "Break's over" stays
local SOUNDS = { "READY_CHECK", "RAID_WARNING" } -- the first the client has

local WIDTH, HEIGHT, PAD = 250, ns.HEADER + 62, 14

-- The break running is ns.db.breakNow, so a /reload doesn't lose it: { ends = time(), seconds,
-- by = "First Last", me = our name key, solo = true|nil (started on our own), mine = true|nil (started here: raid
-- chat hears of its end), dbm, fojji = true|nil (whose message it came in) }
local frame, over
local hidden   -- the break whose timer was closed with its cross
local loggedIn -- GetTime() at login
local tick = 0

for _, prefix in ipairs({ DBM_PREFIX, BIGWIGS_PREFIX, FOJJI_PREFIX }) do
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, prefix) end
end

local function InGroup() return IsInGroup and IsInGroup() or false end
local function InFight() return IsEncounterInProgress and IsEncounterInProgress() and true or false end

local function Leads(unit)
    return UnitIsGroupLeader and UnitIsGroupLeader(unit) or UnitIsGroupAssistant and UnitIsGroupAssistant(unit) or false
end

---------------------------------------------------------------------------
-- What this player's other addons show
---------------------------------------------------------------------------
-- DBM, unless it's off or told not to show these; BigWigs always does.
local function BossModShows()
    if type(BigWigsLoader) == "table" then return true end
    local dbm = DBM
    if type(dbm) ~= "table" then return false end
    if type(dbm.IsEnabled) == "function" then
        local ok, on = pcall(dbm.IsEnabled, dbm)
        if ok and on == false then return false end
    end
    local o = type(dbm.Options) == "table" and dbm.Options or {}
    return not (o.DontShowUserTimers or o.DontShowPT2 and o.DontShowPTText)
end

-- FojjiCore shows a break only through its aura: one that listens for it and isn't set never to load.
local function FojjiShows()
    if type(FojjiCore) ~= "table" then return false end
    local saved = ForeverAurasSaved
    local displays = type(saved) == "table" and saved.displays
    if type(displays) ~= "table" then return false end
    for _, d in pairs(displays) do
        if type(d) == "table" and type(d.triggers) == "table" and not (type(d.load) == "table" and d.load.use_never) then
            for _, t in pairs(d.triggers) do
                for _, v in pairs(type(t) == "table" and type(t.trigger) == "table" and t.trigger or {}) do
                    if type(v) == "string" and (v:find("FOJJI_CORE_BREAK_TIMER", 1, true) or v:find(FOJJI_PREFIX, 1, true)) then return true end
                end
            end
        end
    end
    return false
end

-- Whether breaks show on this player's screen: as they set it, or else if none of those addons is
-- there to do it.
function ns.BreakTimerOn()
    if ns.db.breakTimer ~= nil then return ns.db.breakTimer end
    return not (BossModShows() or FojjiShows())
end

local function ShownElsewhere(b)
    return not b.solo and (b.dbm and BossModShows() or b.fojji and FojjiShows()) or false
end

---------------------------------------------------------------------------
-- The timer
---------------------------------------------------------------------------
local function Ring()
    if type(SOUNDKIT) ~= "table" or not PlaySound then return end
    for _, name in ipairs(SOUNDS) do
        if SOUNDKIT[name] then return PlaySound(SOUNDKIT[name], "SFX") end
    end
end

-- The server's clock when a break ends, "21:40", or nil.
local function BackAt(left)
    if not GetGameTime then return nil end
    local ok, hour, minute = pcall(GetGameTime)
    if not ok or not Plain(hour) or not Plain(minute) or type(hour) ~= "number" or type(minute) ~= "number" then return nil end
    local at = (hour * 60 + minute + floor(left / 60 + 0.5)) % 1440
    return ("%d:%02d"):format(floor(at / 60), at % 60)
end

local function CreateTimer()
    local f = ns.Window("NoctisRaidToolsBreak", L["Break"], WIDTH, HEIGHT, true)
    f:SetFrameStrata("MEDIUM")
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    f.CloseButton:SetScript("OnClick", function()
        hidden = ns.db.breakNow
        f:Hide()
    end)
    f.clock = ns.Label(f, "GameFontNormalHuge", ns.C.gold)
    f.clock:SetPoint("LEFT", f, "TOPLEFT", PAD, -ns.HEADER - 26)
    f.back = ns.Label(f, "GameFontHighlightSmall")
    f.back:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -ns.HEADER - 11)
    f.by = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.by:SetPoint("TOPRIGHT", f.back, "BOTTOMRIGHT", 0, -4)
    f.bar = ns.Bar(f, WIDTH - 2 * PAD)
    f.bar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 9)
    return f
end

local function Countdown()
    local b = ns.db.breakNow
    if not b or not frame:IsShown() then return end
    local left = b.ends - time()
    if left < 0 then left = 0 end
    frame.clock:SetText(ns.Clock(left))
    frame.bar:Set(left / b.seconds)
    tick = tick + 1
    local mine = tick
    C_Timer.After(1, function() if tick == mine then Countdown() end end)
end

-- Shows or hides the timer as things are now.
local function Refresh()
    local b = ns.db.breakNow
    local show = b and b ~= hidden and (b.solo or InGroup() and ns.BreakTimerOn()) and not ShownElsewhere(b)
    if not show then
        if frame and not over then frame:Hide() end
        return
    end
    over = nil
    frame = frame or CreateTimer()
    local back = BackAt(b.ends - time())
    frame.back:SetText(back and L["Back at %s server time"]:format(back) or "")
    frame.by:SetText(b.by or "")
    frame:Show()
    Countdown()
end

local function Shown() return frame ~= nil and frame:IsShown() end

---------------------------------------------------------------------------
-- Its course
---------------------------------------------------------------------------
-- Ended before its time: called off, a boss pulled, or we left the group.
local function End()
    ns.db.breakNow, hidden, over = nil, nil, nil
    if frame then frame:Hide() end
end

local function Over(b)
    if ns.db.breakNow ~= b then return end
    local shown = Shown()
    ns.db.breakNow, hidden = nil, nil
    if b.mine then ns.Announce(L["Break's over."]) end
    if not shown then return end
    over = b
    frame.clock:SetText(ns.Clock(0))
    frame.back:SetText(L["Break's over"])
    frame.bar:Set(0)
    Ring()
    C_Timer.After(OVER_FOR, function()
        if over == b then
            over = nil
            frame:Hide()
        end
    end)
end

-- Sets what's to come of the break now running: its last minute and its end.
local function Schedule(b)
    if not (C_Timer and C_Timer.After) then return end
    local left = b.ends - time()
    if left > 60 and b.seconds >= 120 then
        C_Timer.After(left - 60, function()
            if ns.db.breakNow ~= b then return end
            if b.mine then ns.Announce(L["1 minute left of the break."]) end
            if Shown() then Ring() end
        end)
    end
    C_Timer.After(left, function() Over(b) end)
end

local function Begin(b)
    b.ends, b.me = time() + b.seconds, ns.NameKey(ns.PlayerName())
    ns.db.breakNow, hidden = b, nil
    Schedule(b)
    Refresh()
end

-- What an addon message says of a break: "dbm" or "fojji" (whose way it is; BigWigs' is shown by the
-- same boss mods as DBM's), and its seconds, 0 if it's called off.
local function Read(prefix, text)
    if prefix == DBM_PREFIX then return "dbm", tonumber(text:match("^[^\t]*\t%d+\tBT\t(%d+)")) end
    if prefix == BIGWIGS_PREFIX then return "dbm", tonumber(text:match("^P%^Break%^(%d+)")) end
    if text:find("^BREAK_CANCEL") then return "fojji", 0 end
    return "fojji", tonumber(text:match("^BREAK:(%d+)"))
end

local function Heard(prefix, text, channel, sender)
    if not Plain(prefix) or prefix ~= DBM_PREFIX and prefix ~= BIGWIGS_PREFIX and prefix ~= FOJJI_PREFIX then return end
    if ns.previewing or not Plain(text) or type(text) ~= "string" or not Plain(sender) or not Plain(channel) then return end
    if channel ~= "RAID" and channel ~= "PARTY" and channel ~= "INSTANCE_CHAT" then return end
    local way, seconds = Read(prefix, text)
    if not seconds or seconds > MOST or InFight() then return end
    local m = ns.GroupMember(sender)
    if not (m and m.unit and Leads(m.unit)) then return end
    if seconds == 0 then return End() end
    local b = ns.db.breakNow
    if b and b.seconds == seconds and ns.NameKey(b.by) == m.key and time() - (b.ends - b.seconds) <= SAME then
        b[way] = true -- the same one, told another way
        return Refresh()
    end
    Begin({ seconds = seconds, by = m.name, [way] = true })
end
ns.On("CHAT_MSG_ADDON", Heard)
ns.On("CHAT_MSG_ADDON_LOGGED", Heard)

ns.On("ENCOUNTER_START", function() if ns.db.breakNow then End() end end)

local function CheckGroup()
    local b = ns.db.breakNow
    if not b then return end
    if not b.solo and not InGroup() and GetTime() - (loggedIn or 0) >= SETTLED then return End() end
    Refresh()
end
ns.On("GROUP_ROSTER_UPDATE", CheckGroup)

ns.On("PLAYER_LOGIN", function()
    loggedIn = GetTime()
    local b = ns.db and ns.db.breakNow
    if not b then return end
    local left = b.ends - time()
    if left <= 0 or left > b.seconds or b.me ~= ns.NameKey(ns.PlayerName()) then
        ns.db.breakNow = nil
        return
    end
    Schedule(b)
    Refresh()
    C_Timer.After(SETTLED, CheckGroup)
end)

---------------------------------------------------------------------------
-- /nlc break
---------------------------------------------------------------------------
local function Sent(way, prefix, text)
    local send = C_ChatInfo and C_ChatInfo[way]
    local channel = ns.GroupChat()
    if not send or not channel then return false end
    local ok, result = pcall(send, prefix, text, channel)
    local success = Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.Success or 0
    return ok and (result == nil or result == true or result == success)
end

-- Tells every addon in the group. Returns whether DBM's and BigWigs' way, and Fojji's, went.
local function Tell(seconds)
    local me = UnitName("player")
    return Sent("SendAddonMessage", DBM_PREFIX, ("\t1\tBT\t%d"):format(seconds)) or nil,
        Sent("SendAddonMessageLogged", FOJJI_PREFIX, seconds > 0 and ("BREAK:%d:%s"):format(seconds, me) or "BREAK_CANCEL::" .. me) or nil
end

local function MayStart()
    if InFight() then
        ns.Say(L["Not during a boss fight."])
        return false
    end
    if InGroup() and not Leads("player") then
        ns.Say(L["Only the group's leader or an assistant can start or end a break."])
        return false
    end
    return true
end

local function StartBreak(minutes)
    if not MayStart() then return end
    local seconds, solo = minutes * 60, ns.previewing or not InGroup()
    local dbm, fojji
    if not solo then dbm, fojji = Tell(seconds) end
    Begin({ seconds = seconds, by = ns.PlayerName(), solo = solo or nil, mine = true, dbm = dbm, fojji = fojji })
    local back = BackAt(seconds)
    ns.Announce(back and L["Break: %s, back at %s server time."]:format(ns.Span(seconds), back) or L["Break: %s."]:format(ns.Span(seconds)))
end

local function StopBreak()
    if not MayStart() then return end
    local running = ns.db.breakNow ~= nil
    End()
    if InGroup() and not ns.previewing then Tell(0) end
    if running then ns.Announce(L["The break is called off."]) else ns.Say(L["No break is running."]) end
end

ns.Command("break", function(text)
    text = (text or ""):lower():match("^%s*(.-)%s*$")
    local minutes = tonumber(text:match("^(%d+)%s*m?i?n?u?t?e?s?$"))
    if text == "stop" or text == "cancel" or minutes == 0 then return StopBreak() end
    if minutes then
        if minutes > MOST / 60 then return ns.Say(L["A break can be from 1 to 60 minutes."]) end
        return StartBreak(minutes)
    end
    if text == "on" or text == "off" then
        ns.db.breakTimer = text == "on"
        Refresh()
    elseif text == "auto" then
        ns.db.breakTimer = nil
        Refresh()
    end
    local b = ns.db.breakNow
    if text == "" and b then ns.Say(L["Break: %s left (%s)."]:format(ns.Clock(b.ends - time()), b.by or "?")) end
    ns.Say(ns.BreakTimerOn() and L["Breaks show on your screen, unless your own DBM, BigWigs or Fojji timer shows them. /nlc break off turns this off."]
        or ns.db.breakTimer == nil and L["Breaks are left to your own DBM, BigWigs or Fojji timer. /nlc break on shows those it doesn't hear of too."]
        or L["Breaks don't show on your screen. /nlc break on shows them, whichever addon they're started with, unless your own DBM, BigWigs or Fojji timer does."])
end, L["<minutes>|stop|on|off|auto: start a break for the whole raid (leader or assistant), or end it; on|off: whether breaks show on your own screen (auto, the default: if you have no DBM, BigWigs or Fojji timer)"])
