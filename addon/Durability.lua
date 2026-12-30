-- How worn our gear is, told to the raid in the way other addons already do (LibDurability, which
-- DBM and others carry), so a raid leader sees who needs a repair whichever of them they use, and
-- the raid check (raidtools/) can list it. The game tells an addon only its own player's durability.
--
-- The messages, raid-wide: "R" asks everyone, "<percent>,<broken items>" is an answer, and everyone
-- answers a ready check unasked. The library's newer versions say it under LibDRBLT, its older ones
-- under Durability; each is answered where it was asked (raid, party or instance group). If an addon with the library has answered
-- for us by the time we would, we don't say it again.
local ADDON, ns = ...
if ns.disabled then return end

local type, pcall, tonumber, floor, random = type, pcall, tonumber, math.floor, math.random
local Plain = ns.Plain

local NEW, OLD = "LibDRBLT", "Durability"
local WAIT = 1   -- seconds before we answer, and up to one more, so 40 answers don't come at once
local HEARD = 4  -- seconds in which an answer of ours is still the answer
local SLOTS = 18

local INSTANCE = LE_PARTY_CATEGORY_INSTANCE or 2

-- Each by prefix and channel (Where): an answer in one isn't heard in another.
local waiting = {}  -- true while an answer is on its way
local answered = {} -- when our own answer was last seen
local asked = {}    -- { by = name key, at }: who asked last

local function Where(prefix, channel) return prefix .. " " .. channel end

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, NEW)
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, OLD)
end

local function Channel()
    if IsInGroup and IsInGroup(INSTANCE) then return "INSTANCE_CHAT" end -- as the library picks it
    return IsInRaid and IsInRaid() and "RAID" or IsInGroup and IsInGroup() and "PARTY" or nil
end

ns.GroupChat = Channel -- for the raid tools

local function Send(prefix, text, channel)
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
    if send and channel and not ns.previewing then pcall(send, prefix, text, channel) end
end

-- Our own: percent of all worn gear's durability left, and how many items are broken. nil if the
-- game doesn't say, or nothing we wear can break.
function ns.MyDurability()
    if not GetInventoryItemDurability then return nil end
    local left, whole, broken = 0, 0, 0
    for slot = 1, SLOTS do
        local ok, now, most = pcall(GetInventoryItemDurability, slot)
        if ok and Plain(now) and Plain(most) and type(now) == "number" and type(most) == "number" and most > 0 then
            left, whole = left + now, whole + most
            if now == 0 then broken = broken + 1 end
        end
    end
    if whole == 0 then return nil end
    return floor(left / whole * 100), broken
end

local function Answer(prefix, channel)
    local where = Where(prefix, channel)
    if waiting[where] or not (C_Timer and C_Timer.After) then return end
    waiting[where] = true
    C_Timer.After(WAIT + random(), function()
        waiting[where] = nil
        if answered[where] and GetTime() - answered[where] < HEARD then return end
        -- Asked both ways by the same player (as we ask): once is enough.
        local new, old = asked[Where(NEW, channel)], asked[Where(OLD, channel)]
        if prefix == OLD and new and old and new.by == old.by and old.at - new.at < HEARD then return end
        local percent, broken = ns.MyDurability()
        if percent and Channel() then Send(prefix, ("%d,%d"):format(percent, broken), channel) end
    end)
end

-- Asks everyone. The answers go to ns.DurabilityHeard(member, percent, broken), and others'
-- questions to ns.DurabilityAsked(), once both the newer and the older libraries were asked; the raid check has both.
function ns.RequestDurability()
    local channel = Channel()
    Send(NEW, "R", channel)
    Send(OLD, "R", channel)
end

ns.On("READY_CHECK", function()
    local channel = Channel()
    if channel then Answer(NEW, channel) end
end)

ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
    if not Plain(prefix) or prefix ~= NEW and prefix ~= OLD then return end
    if not Plain(text) or type(text) ~= "string" or not Plain(sender) or not Plain(channel) then return end
    if channel ~= "RAID" and channel ~= "PARTY" and channel ~= "INSTANCE_CHAT" then return end
    local key = ns.NameKey(sender)
    local ours = key ~= nil and key == ns.NameKey(ns.PlayerName())
    if text == "R" then
        if key and not ours then
            asked[Where(prefix, channel)] = { by = key, at = GetTime() }
            Answer(prefix, channel)
            local new, old = asked[Where(NEW, channel)], asked[Where(OLD, channel)]
            if ns.DurabilityAsked and channel == Channel() and new and old and math.abs(new.at - old.at) < HEARD then ns.DurabilityAsked() end
        end
        return
    end
    local percent, broken = text:match("^(%d+),(%d+)$")
    percent, broken = tonumber(percent), tonumber(broken)
    if not percent or percent > 100 or broken > SLOTS then return end
    if ours then
        answered[Where(prefix, channel)] = GetTime()
    elseif ns.DurabilityHeard then
        local m = ns.GroupMember(sender)
        if m then ns.DurabilityHeard(m, percent, broken) end
    end
end)
