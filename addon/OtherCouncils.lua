-- Another loot council switched on in a Noctis raid: EllesmereUI's Simple Loot Council (the
-- standalone Simple Loot Council has the same global). With both on, raiders are asked twice
-- about every drop, both post the winner, and its "funnel" passes raiders' group-loot rolls to
-- its own loot master. So the player is told, once a raid for each case, in their own chat:
--   * it's switched on and they're its loot master: how to switch it off (/slc off);
--   * it's switched on by someone else: say no when it asks whether you'll take part (or, if
--     they said yes already, that it's passing their rolls);
--   * it's only installed, and they're the one it would ask "Use it for this raid?": say no.
-- A raider who merely has it installed hears nothing: it stays asleep until its loot master
-- switches it on. Only in a raid whose leader is in the player's guild, so a raid with another
-- guild that uses it isn't told off. Read from its saved state through its global table, never
-- its code; every read is guarded, so a change on its side only silences this.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local pcall, type, ipairs, rawget = pcall, type, ipairs, rawget

local DELAY = 4 -- seconds: it asks its loot master 3 s after arriving; this comes just after
local told = {} -- [case] = true: said in this raid (forgotten on leaving it)
local inRaid = false

local function SLC()
    local slc = rawget(_G, "SimpleLootCouncil")
    if type(slc) ~= "table" or type(slc.Loot) ~= "table" then return nil end
    return slc
end

-- Its state for us: nil (not loaded), or { on, leads, joined, funnel }.
function ns.OtherCouncil()
    local slc = SLC()
    if not slc then return nil end
    local loot = slc.Loot
    local state = { on = loot.handling == true, funnel = loot.funnelArmed == true }
    if type(slc.PlayerIsMasterLooter) == "function" then
        local ok, leads = pcall(slc.PlayerIsMasterLooter)
        state.leads = ok and leads == true
    end
    if type(loot.GetDecision) == "function" then
        local ok, answer = pcall(loot.GetDecision, loot)
        state.joined = ok and answer == true
    end
    return state
end

-- The raid's leader is in our guild.
local function GuildRaid()
    if not (GetGuildInfo and IsInRaid and IsInRaid()) then return false end
    local mine = GetGuildInfo("player")
    if not (ns.Plain(mine) and mine) then return false end
    if UnitIsGroupLeader and UnitIsGroupLeader("player") then return true end
    for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
        local unit = "raid" .. i
        if UnitIsGroupLeader and UnitIsGroupLeader(unit) then
            local guild = GetGuildInfo(unit)
            return ns.Plain(guild) and guild == mine
        end
    end
    return false
end

local function Tell(case, text)
    if told[case] then return end
    told[case] = true
    ns.Say(text)
end

local function Look()
    if ns.previewing or not GuildRaid() then return end
    local state = ns.OtherCouncil()
    if not state then return end
    if state.on and state.leads then
        Tell("leads", L["Simple Loot Council is switched on for this raid, by you. Your guild hands out loot with Noctis Loot Council, and with both on, raiders are asked twice about every drop. /slc off switches it off for this raid."])
    elseif state.on and state.joined then
        Tell("joined", state.funnel
            and L["Simple Loot Council is switched on in this raid, and you said you'd take part, so it passes your loot rolls to its loot master. Your guild hands out loot with Noctis Loot Council: ask the raid leader to type /slc off, or turn it off in your AddOns list."]
            or L["Simple Loot Council is switched on in this raid, and you said you'd take part. Your guild hands out loot with Noctis Loot Council: ask the raid leader to type /slc off, or turn it off in your AddOns list."])
    elseif state.on then
        Tell("on", L["Simple Loot Council has been switched on in this raid. Your guild hands out loot with Noctis Loot Council: if it asks whether you'll take part, say no."])
    elseif state.leads then
        Tell("asked", L["You have Simple Loot Council turned on in your AddOns. If it asks whether to use it for this raid, say no: your guild hands out loot with Noctis Loot Council."])
    end
end

local waiting
local function Soon()
    if waiting or not (C_Timer and C_Timer.After) then return end
    waiting = true
    C_Timer.After(DELAY, function()
        waiting = nil
        Look()
    end)
end
ns.LookForOtherCouncil = Soon

local function RosterChanged()
    local now = IsInRaid and IsInRaid() or false
    if inRaid and not now then told = {} end
    inRaid = now
    if now then Soon() end
end

ns.On("GROUP_ROSTER_UPDATE", RosterChanged)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PARTY_LEADER_CHANGED", "READY_CHECK" }) do
    ns.On(event, Soon)
end
-- Its own news of being switched on or off, the moment it happens (its callback list is
-- loaded before us: EllesmereUI's folders sort first, and it's asked again at login).
ns.On("PLAYER_LOGIN", function()
    local slc = SLC()
    local callbacks = slc and slc.Callbacks
    if type(callbacks) == "table" and type(callbacks.Register) == "function" then
        pcall(callbacks.Register, callbacks, "HandlingChanged", function() Soon() end)
    end
end)
