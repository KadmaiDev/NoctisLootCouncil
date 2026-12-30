-- How long rolls, a council's bids and its vote take, and the reminder before time is up: the loot
-- master's to set (Settings, Timers, or /nlc timers), for the items they run. Raiders' and council
-- members' addons are told each item's own times with it, so theirs needn't be set the same.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, next, tonumber, floor, max, min, concat = ipairs, next, tonumber, math.floor, math.max, math.min, table.concat

-- What can be set, in seconds: from, to and by how much a click in the settings changes it. Rolls
-- stop at two minutes: older addons on the council give up on a roll-off after three.
ns.TIMERS = {
    { key = "roll", default = 30, from = 10, to = 120, step = 5, label = L["Rolls"] },
    { key = "bids", default = 30, from = 10, to = 180, step = 5, label = L["Council bids"] },
    { key = "vote", default = 300, from = 30, to = 900, step = 30, label = L["Council vote"] },
    { key = "warning", default = 10, from = 0, to = 30, step = 5, label = L["Reminder"] },
}
local BY_KEY = {}
for _, t in ipairs(ns.TIMERS) do BY_KEY[t.key] = t end

local function Within(t, seconds) return max(t.from, min(t.to, floor(seconds + 0.5))) end

-- What a time is set to, in seconds; a saved one out of bounds is brought back within them.
function ns.TimerSet(key)
    local t = BY_KEY[key]
    local set = ns.db.timers and ns.db.timers[key]
    return set and Within(t, set) or t.default
end

-- How long something takes now. The preview's sample raiders keep to the default times.
function ns.Timer(key)
    return ns.previewing and BY_KEY[key].default or ns.TimerSet(key)
end

-- Sets one (nil, or its default: back to the default).
function ns.SetTimer(key, seconds)
    local t = BY_KEY[key]
    if not t then return end
    seconds = seconds and Within(t, seconds)
    if seconds == t.default then seconds = nil end
    ns.db.timers = ns.db.timers or {}
    ns.db.timers[key] = seconds
    if next(ns.db.timers) == nil then ns.db.timers = nil end
end

-- When the reminder comes in something lasting this long: seconds from its start, and how many are
-- left then (as set now, unless given). nil if it's off, or there'd be hardly any time before it.
function ns.Reminder(seconds, left)
    left = left or ns.Timer("warning")
    if left <= 0 or seconds - left < 5 then return nil end
    return seconds - left, left
end

-- "30 seconds", "5 minutes", "2:30 minutes"
function ns.Span(seconds)
    if seconds < 120 and seconds ~= 60 then return L["%d seconds"]:format(seconds) end
    if seconds == 60 then return L["1 minute"] end
    if seconds % 60 == 0 then return L["%d minutes"]:format(seconds / 60) end
    return L["%d:%02d minutes"]:format(floor(seconds / 60), seconds % 60)
end

local function Line(t)
    local v = ns.TimerSet(t.key)
    return ("%s: %s%s"):format(t.label, v == 0 and L["off"] or ns.Span(v), v ~= t.default and "" or " " .. L["(the default)"])
end

ns.Command("timers", function(text)
    local key, value = text:lower():match("^(%a*)%s*(.-)%s*$")
    local t = BY_KEY[key]
    if key == "default" then
        ns.db.timers = nil
    elseif t then
        -- "90", "90s", "5m", "2:30", "off" (the reminder), "default"
        local m, s = value:match("^(%d+):(%d%d)$")
        local seconds = m and tonumber(m) * 60 + tonumber(s) or tonumber(value:match("^(%d+)%s*s?e?c?o?n?d?s?$"))
            or value:match("^%d+%s*m") and tonumber(value:match("^%d+")) * 60 or value == "off" and 0
        if value == "default" then
            ns.SetTimer(key)
        elseif seconds then
            ns.SetTimer(key, seconds)
            if ns.TimerSet(key) ~= seconds then
                ns.Say(L["%s can be from %s to %s."]:format(t.label, t.from == 0 and L["off"] or ns.Span(t.from), ns.Span(t.to)))
            end
        elseif value ~= "" then
            ns.Say(L["That isn't a time: type seconds, or minutes as 5m or 2:30."])
        end
        if ns.OptionsChanged then ns.OptionsChanged() end
        ns.Say(Line(t))
        return
    end
    if ns.OptionsChanged then ns.OptionsChanged() end
    local lines = {}
    for i, each in ipairs(ns.TIMERS) do lines[i] = Line(each) end
    ns.Say(L["Times for the items you run. %s."]:format(concat(lines, "; ")))
end, L["[roll|bids|vote|warning] [seconds, 5m, off or default]: how long rolls, council bids and votes take, on items you run"])
