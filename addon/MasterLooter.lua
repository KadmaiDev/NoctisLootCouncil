-- Master Looter: Forever has the loot method, but nowhere in its own interface to set it, so the
-- raid's leader would have to type a script. Here it's a button in the loot master's window (for the
-- group's leader: who, or back to group loot) and /nlc masterlooter.
--
-- C_PartyInfo.SetLootMethod is restricted: only ever called from a click or a typed command, never
-- by itself or from a timer. A refusal may be silent, so a moment later we look at what the loot
-- method is, and say so if it isn't what was asked, with the script to type.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local type, pcall = type, pcall
local Plain = ns.Plain

local LOOK = 2 -- seconds for the server to change it

local asked = 0 -- the last change asked for: only its outcome is told

local function Methods() return Enum and Enum.LootMethod or {} end

-- Whether loot goes to a master looter, and who (nil if the game doesn't say, or they've left).
function ns.MasterLooter()
    local get = C_PartyInfo and C_PartyInfo.GetLootMethod
    local master = Methods().Masterlooter
    if not get or not master or not (IsInGroup and IsInGroup()) then return false end
    local ok, method, party, raid = pcall(get)
    if not ok or not Plain(method) or method ~= master then return false end
    local unit
    if IsInRaid and IsInRaid() then
        unit = Plain(raid) and type(raid) == "number" and "raid" .. raid
    elseif Plain(party) and type(party) == "number" then
        unit = party == 0 and "player" or "party" .. party
    end
    return true, unit and ns.PlayerName(unit) or nil
end

-- The loot method is the group's leader's to set.
function ns.MaySetLoot()
    return not ns.previewing and IsInGroup and IsInGroup() and UnitIsGroupLeader and UnitIsGroupLeader("player") and true or false
end

-- The name as the game wants it.
local function GameName(m)
    local name = GetUnitName and GetUnitName(m.unit, true)
    return Plain(name) and type(name) == "string" and name ~= "" and name or m.name
end

local function Look(want, m, script)
    local on, who = ns.MasterLooter()
    if ns.DropsChanged then ns.DropsChanged() end
    if want == "group" and not on then
        ns.Say(L["Back to group loot."])
    elseif m and on and who and ns.NameKey(who) == m.key then
        ns.Say(L["Master looter: %s."]:format(m.name))
    else
        ns.Say(L["The game didn't change the loot method. Try it in chat: %s"]:format(script))
    end
end

-- Makes this member of the group master looter, or with nil goes back to group loot. Only from a
-- click or a typed command. Returns true if the game was asked.
function ns.SetMasterLooter(name)
    if not ns.MaySetLoot() then
        ns.Say(L["Only the group's leader can set the master looter."])
        return false
    end
    local m = name and ns.GroupMember(name)
    if name and not m then
        ns.Say(L["%s isn't in your group."]:format(name))
        return false
    end
    local set = C_PartyInfo and C_PartyInfo.SetLootMethod
    local method = m and Methods().Masterlooter or not m and Methods().Group
    if not set or not method then
        ns.Say(L["This version of the game doesn't let addons set the loot method."])
        return false
    end
    local player = m and GameName(m)
    local script = m and ('/run C_PartyInfo.SetLootMethod(Enum.LootMethod.Masterlooter, "%s")'):format(player)
        or "/run C_PartyInfo.SetLootMethod(Enum.LootMethod.Group)"
    asked = asked + 1
    local mine = asked
    if m then pcall(set, method, player) else pcall(set, method) end
    if C_Timer and C_Timer.After then
        C_Timer.After(LOOK, function()
            if mine == asked then Look(m and "master" or "group", m, script) end
        end)
    end
    return true
end

ns.Command("masterlooter", function(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" then
        local on, who = ns.MasterLooter()
        ns.Say(on and L["Master looter: %s."]:format(who or "?") or L["Loot isn't set to a master looter."])
    elseif text:lower() == "me" then
        ns.SetMasterLooter(ns.PlayerName())
    elseif text:lower() == "off" then
        ns.SetMasterLooter(nil)
    else
        ns.SetMasterLooter(text)
    end
end, L["[me|First Last|off]: make someone master looter, as the group's leader (off: group loot)"])

-- The window's button follows the loot method and who leads.
for _, event in ipairs({ "PARTY_LOOT_METHOD_CHANGED", "PARTY_LEADER_CHANGED", "GROUP_ROSTER_UPDATE" }) do
    ns.On(event, function()
        if ns.DropsChanged then ns.DropsChanged() end
    end)
end
