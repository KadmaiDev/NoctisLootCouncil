-- Which talent tab a player has most points in, theirs or someone's being inspected: whose spec a
-- best in slot list is for. From the owner's Alts Forever (Talents.lua), checked in game there:
-- Forever's talents run on retail's trait system. Class talents are the trait config of type
-- CamelotCombat (4), one tree for all three tabs. The tabs sit side by side, so a talent's tab comes
-- from its column (posX): columns are 600 apart within a tab and about 2200 apart between tabs.
-- Left to right is Classic's tab order. An inspected player's is the config with the inspect ID.
local ADDON, ns = ...
if ns.disabled then return end

local ipairs, pcall, sort, type = ipairs, pcall, table.sort, type
local Plain = ns.Plain

local CLASS_CONFIG = 4
local TAB_GAP = 1500  -- a jump in posX bigger than this starts the next tab
local MIN_POINTS = 10 -- fewer talent points than this: no spec yet

-- Points per tab from a list of { posX, rank }: tabs are the groups of columns.
local function TabPoints(nodes)
    local xs, seen = {}, {}
    for _, n in ipairs(nodes) do
        if not seen[n[1]] then
            seen[n[1]] = true
            xs[#xs + 1] = n[1]
        end
    end
    sort(xs)
    local tabOf, tab = {}, 1
    for i, x in ipairs(xs) do
        if i > 1 and x - xs[i - 1] > TAB_GAP then tab = tab + 1 end
        tabOf[x] = tab > 3 and 3 or tab -- one hunter talent sits past every other column
    end
    local points = { 0, 0, 0 }
    for _, n in ipairs(nodes) do points[tabOf[n[1]]] = points[tabOf[n[1]]] + n[2] end
    return points
end

-- The tab with the most points, or nil below MIN_POINTS or on a tie for the most.
local function Most(points)
    local best, total, tie = 1, 0, false
    for t = 1, 3 do
        total = total + points[t]
        if t > 1 then
            if points[t] > points[best] then best, tie = t, false
            elseif points[t] == points[best] then tie = true end
        end
    end
    if total < MIN_POINTS or tie then return nil end
    return best
end

local function Read(T, config)
    local info = T.GetConfigInfo(config)
    local tree = type(info) == "table" and type(info.treeIDs) == "table" and info.treeIDs[1]
    if not Plain(tree) or not tree then return nil end
    local nodes = {}
    for _, id in ipairs(T.GetTreeNodes(tree) or {}) do
        local node = T.GetNodeInfo(config, id)
        if type(node) == "table" and Plain(node.posX) and Plain(node.currentRank) then
            local rank = node.currentRank
            local bought = node.ranksPurchased -- whichever of the two is filled in
            if Plain(bought) and type(bought) == "number" and bought > rank then rank = bought end
            nodes[#nodes + 1] = { node.posX, rank }
        end
    end
    if #nodes > 0 then return Most(TabPoints(nodes)) end
end

-- Our talents in use. With dual specs there's a config for each, and the first of GetConfigsByType's list
-- may be the other one: a hunter with Marksmanship active read as their secondary Beast Mastery (seen in
-- game 2026-12-31). So the active group's is asked for, as the game's own talent window does; the first of
-- the list only if the game can't say.
local function Active(T)
    local S = C_SpecializationInfo
    if S and S.GetActiveSpecGroup and S.GetCombatConfigIDForSpecGroup then
        local ok, group = pcall(S.GetActiveSpecGroup)
        if ok and Plain(group) and type(group) == "number" then
            local found, config = pcall(S.GetCombatConfigIDForSpecGroup, group)
            if found and Plain(config) and type(config) == "number" then return config end
        end
    end
    local kind = Enum and Enum.TraitConfigType and Enum.TraitConfigType.CamelotCombat or CLASS_CONFIG
    local list = T.GetConfigsByType and T.GetConfigsByType(kind)
    return type(list) == "table" and list[1]
end

-- This character's talent tab (1 to 3), or with inspected = true that of whoever the game last had
-- inspected; nil if it can't be told.
function ns.TalentTab(inspected)
    local T = C_Traits
    if not (T and T.GetConfigInfo and T.GetTreeNodes and T.GetNodeInfo) then return nil end
    local ok, tab = pcall(function()
        local config
        if inspected then
            if not T.HasValidInspectData or T.HasValidInspectData() ~= true then return nil end
            local consts = Constants and Constants.TraitConsts
            config = consts and consts.INSPECT_TRAIT_CONFIG_ID or -1
        else
            config = Active(T)
        end
        return config and Read(T, config)
    end)
    return ok and tab or nil
end

-- Talents changed, or the other spec made active: whatever is in gold may be another item now. The game
-- fires several of these at once.
local due
local function Changed()
    if due or not ns.db or not (C_Timer and C_Timer.After) then return end
    due = true
    C_Timer.After(0.5, function()
        due = nil
        for _, changed in ipairs({ ns.OptionsChanged, ns.DropsChanged, ns.CouncilChanged }) do changed() end
    end)
end
for _, event in ipairs({ "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED" }) do ns.On(event, Changed) end
