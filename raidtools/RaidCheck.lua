-- Raid tools, the first of them: who is missing a raid buff, a flask or elixir, or food, or needs a repair.
--
-- A buff is only asked for when someone in the group can give it: Fortitude with a priest, Mark of
-- the Wild with a druid. Blessings go by what the paladins have been assigned in PallyPower or
-- Oathkeeper (Blessings.lua), or else as many as there are paladins. Everything is read from the
-- buffs on each raider, which the game only lets an addon do outside a fight; and someone offline,
-- dead or too far away for their buffs to be seen is left out and named, never called missing.
--
-- The lists of names are the Discord bot's (bot/raidcheck.py, bot/combatlog.py), from real logs.
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end
local L = ns.L

local ipairs, pairs, type, pcall, floor = ipairs, pairs, type, pcall, math.floor
local Plain = ns.Plain

local MOST = 60          -- buffs looked at on one raider
local LONG = 600         -- seconds: only buffs lasting longer than this are ever "running out" ...
local SOON = 300         -- ... which is with less than this left
local MOST_BLESSINGS = 3 -- however many paladins

local function Set(...)
    local out = {}
    for _, v in ipairs({ ... }) do out[v] = true end
    return out
end

local MANA = Set("DRUID", "HUNTER", "MAGE", "PALADIN", "PRIEST", "SHAMAN", "WARLOCK")

-- `seen`: only checked once someone has it, with someone here to give it (not every priest can give Spirit, and Shadow
-- Protection is for some bosses only).
local BUFFS = {
    { key = "fort", label = L["Fortitude"], from = "PRIEST", names = Set("Power Word: Fortitude", "Prayer of Fortitude") },
    { key = "mark", label = L["Mark of the Wild"], from = "DRUID", names = Set("Mark of the Wild", "Gift of the Wild") },
    { key = "int", label = L["Arcane Intellect"], from = "MAGE", to = MANA, names = Set("Arcane Intellect", "Arcane Brilliance") },
    { key = "spirit", label = L["Divine Spirit"], from = "PRIEST", to = MANA, seen = true, names = Set("Divine Spirit", "Prayer of Spirit") },
    { key = "shadow", label = L["Shadow Protection"], from = "PRIEST", seen = true, names = Set("Shadow Protection", "Prayer of Shadow Protection") },
}
-- Not Salvation: on Forever it goes on top of another blessing, so it's nobody's one blessing.
local BLESSINGS = Set("Kings", "Might", "Wisdom", "Light", "Sanctuary")

local FLASKS = Set("Distilled Wisdom", "Supreme Power", "Chromatic Resistance", "Petrification",
    "Shadow Power", "Fire Power", "Greater Fire Power", "Frost Power", "Winterfall Firewater", "Greater Strength",
    "Greater Agility", "Greater Armor", "Greater Intellect", "Health II", "Regeneration")
-- Those whose buff's name says nothing, or is a scroll's too: by number.
local FLASK_IDS = Set(11328, 3160, 3164, 3220, 7844, 11334, 11348, 11390, 11405, 11474, 17038, 17538, 17539, 17626,
    17627, 17628, 1250920, 1250926, 1250931, 1250940, 1250944, 1250948, 1293740, 1293741, 1293742)
local FOODS = Set("Well Fed", "Increased Stamina", "Increased Intellect", "Increased Agility", "Increased Strength",
    "Increased Spirit", "Mana Regeneration", "Blessed Sunfruit", "Blessed Sunfruit Juice")

local function IsFlask(a)
    if FLASKS[a.name] or a.id and FLASK_IDS[a.id] then return true end
    return (a.name:find("Flask", 1, true) or a.name:find("Elixir", 1, true)) and not a.name:find("Noggenfogger", 1, true) and true or false
end

-- Whether the game is hiding buffs from addons now (in a fight).
function ns.BuffsHidden()
    if ns.previewing then return false end -- the sample raid's are ours
    local secret = C_Secrets and C_Secrets.ShouldAurasBeSecret
    if secret then
        local ok, hidden = pcall(secret)
        if ok and hidden == true then return true end
    end
    return InCombatLockdown and InCombatLockdown() and true or false
end

-- A raider's buffs: { { name, id, left = seconds or nil, lasts = seconds or nil }, ... }, or nil if the
-- game won't say.
function ns.Buffs(unit)
    local get = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
    if not get then return nil end
    local out = {}
    for i = 1, MOST do
        local ok, aura = pcall(get, unit, i, "HELPFUL")
        if not ok then return nil end
        if aura == nil then break end
        if not Plain(aura) then return nil end
        local name, id, ends, lasts = aura.name, aura.spellId, aura.expirationTime, aura.duration
        if not Plain(name) or type(name) ~= "string" then return nil end
        local a = { name = name, id = Plain(id) and type(id) == "number" and id or nil }
        if Plain(ends) and type(ends) == "number" and ends > 0 and Plain(lasts) and type(lasts) == "number" and lasts > 0 then
            a.left, a.lasts = ends - GetTime(), lasts
        end
        out[#out + 1] = a
    end
    return out
end

-- Why a raider's buffs can't be seen, or nil.
local function Away(unit)
    local function Says(fn, wanted)
        if not fn then return false end
        local ok, v = pcall(fn, unit)
        return ok and Plain(v) and (v and true or false) == wanted
    end
    if Says(UnitIsConnected, false) then return "offline" end
    if Says(UnitIsDeadOrGhost, true) then return "dead" end
    if Says(UnitIsVisible, false) then return "far" end
end

-- The check: nil if the game is hiding buffs, else { at = time(), checked = n, lines = { line, ... },
-- away = { member, ... } }. A line: { key, label, have, want, missing = { member, ... },
-- soon = { { member, minutes }, ... }, each = blessings a raider should have, from = { member, ... } (who can
-- give it, or for an assigned blessing whose job it is), jobs = for those { { by = member, missing }, ... } }.
-- Flasks: using[member] = "Elixir of the Mongoose, Greater Armor", has = { member, ... }: those with one that isn't
-- running out.
-- The last line, durability: missing = who needs a repair (something broken), most broken first, detail[member] = "23% (1 broken)",
-- unknown = { member, ... }: whose addon hasn't said, fine = the rest, with their detail.
-- And silent = { member, ... }: paladins whose assignments we don't know, when we know others'.
function ns.RaidCheck()
    if ns.BuffsHidden() then return nil end
    local people, away, givers, seen = {}, {}, {}, {}
    local list = ns.GroupMembers()
    if ns.previewing then -- the sample raid, and us
        local _, class = UnitClass("player")
        local me = ns.PlayerName()
        list[#list + 1] = { name = me, key = ns.NameKey(me), class = Plain(class) and class or nil }
        for _, m in ipairs(list) do m.buffs, m.why = ns.SampleBuffs(m) end
        table.sort(list, function(a, b) return a.name < b.name end)
    end
    for _, m in ipairs(list) do
        if m.unit or ns.previewing then
            if m.unit then
                local _, class = UnitClass(m.unit)
                m.class = Plain(class) and class or nil
                m.why = Away(m.unit)
            end
            if m.class and m.why ~= "offline" then
                givers[m.class] = givers[m.class] or {}
                table.insert(givers[m.class], m)
            end
            if not m.why and not m.buffs then
                m.buffs = ns.Buffs(m.unit)
                if not m.buffs then
                    if ns.BuffsHidden() then return nil end -- a fight began while we were reading
                    m.why = "hidden"
                end
            end
            if m.why then
                away[#away + 1] = m
            else
                people[#people + 1] = m
                for _, a in ipairs(m.buffs) do seen[a.name] = true end
            end
        end
    end
    local lines = {}
    -- finds(member) -> how many of what's wanted they have, and the seconds left of the longest.
    local function Line(key, label, wanted, each, finds)
        local line = { key = key, label = label, have = 0, want = 0, each = each, missing = {}, soon = {} }
        for _, m in ipairs(people) do
            if not wanted or not m.class or wanted[m.class] then
                line.want = line.want + 1
                local n, left = finds(m)
                if n < each then
                    line.missing[#line.missing + 1] = m
                else
                    line.have = line.have + 1
                    if left and left < SOON then line.soon[#line.soon + 1] = { m, floor(left / 60) } end
                end
            end
        end
        if line.want > 0 then lines[#lines + 1] = line end
        return line
    end
    local function Any(fits)
        return function(m)
            local n, left = 0, nil
            for _, a in ipairs(m.buffs) do
                if fits(a) then
                    n = 1
                    -- One without an end, or that never lasts long, isn't running out.
                    local l = a.left and a.lasts > LONG and a.left or math.huge
                    if not left or l > left then left = l end
                end
            end
            return n, left
        end
    end
    for _, b in ipairs(BUFFS) do
        local up = not b.seen
        for name in pairs(b.names) do up = up or seen[name] end
        if up and givers[b.from] then Line(b.key, b.label, b.to, 1, Any(function(a) return b.names[a.name] end)).from = givers[b.from] end
    end
    -- Blessings, by whose job they are: a line for each blessing somebody is assigned to give.
    local silent, assigned = {}, false
    for b, name in ipairs(ns.BLESSING_NAMES) do
        local due, from, jobs = {}, {}, {}
        for _, p in ipairs(givers.PALADIN or {}) do
            local job
            for _, m in ipairs(people) do
                if not due[m.key] and ns.BlessingFor(p, m) == b then
                    if not job then
                        job = { by = p, missing = {} }
                        jobs[#jobs + 1], from[#from + 1] = job, p
                    end
                    due[m.key] = job
                end
            end
        end
        if #jobs > 0 then
            assigned = true
            local has = Any(function(a) return a.name == "Blessing of " .. name or a.name == "Greater Blessing of " .. name end)
            local everyone = people
            people = {}
            for _, m in ipairs(everyone) do if due[m.key] then people[#people + 1] = m end end
            local line = Line("bless" .. b, L["Blessing of %s"]:format(name), nil, 1, has)
            people = everyone
            line.from, line.jobs = from, jobs
            for _, m in ipairs(line.missing) do table.insert(due[m.key].missing, m) end
        end
    end
    for _, p in ipairs(assigned and givers.PALADIN or {}) do
        if ns.BlessingFor(p, p) == nil then silent[#silent + 1] = p end
    end
    -- Nothing assigned that we know of: as many as there are paladins.
    if givers.PALADIN and not assigned then
        local each = math.min(#givers.PALADIN, MOST_BLESSINGS)
        Line("bless", L["Blessings"], nil, each, function(m)
            local has, n = {}, 0
            for _, a in ipairs(m.buffs) do
                local which = a.name:match("Blessing of (%a+)$")
                if which and BLESSINGS[which] and not has[which] then has[which], n = true, n + 1 end
            end
            return n
        end).from = givers.PALADIN
    end
    local flasks = Line("flask", L["Flask or elixir"], nil, 1, Any(IsFlask))
    flasks.has, flasks.using = {}, {}
    local ending = {}
    for _, s in ipairs(flasks.soon) do ending[s[1]] = true end
    for _, m in ipairs(people) do
        local names = {}
        for _, a in ipairs(m.buffs) do
            if IsFlask(a) then names[#names + 1] = a.name end
        end
        if #names > 0 then
            flasks.using[m] = table.concat(names, ", ")
            if not ending[m] then flasks.has[#flasks.has + 1] = m end
        end
    end
    Line("food", L["Food"], nil, 1, Any(function(a) return FOODS[a.name] end))
    -- Durability comes from the raiders' own addons, so also from those dead or too far away.
    local worn = { key = "repair", label = L["Durability"], have = 0, want = 0, each = 1, missing = {}, soon = {}, detail = {}, unknown = {}, fine = {} }
    local left, gone = {}, {}
    for _, m in ipairs(list) do
        if (m.unit or ns.previewing) and m.why ~= "offline" then
            local percent, broken = ns.DurabilityOf(m)
            if not percent then
                worn.unknown[#worn.unknown + 1] = m
            else
                worn.want = worn.want + 1
                left[m], gone[m] = percent, broken
                worn.detail[m] = broken > 0 and L["%d%% (%d broken)"]:format(percent, broken) or L["%d%%"]:format(percent)
                if broken > 0 then
                    worn.missing[#worn.missing + 1] = m
                else
                    worn.have = worn.have + 1
                    worn.fine[#worn.fine + 1] = m
                end
            end
        end
    end
    local function MostWorn(a, b)
        if gone[a] ~= gone[b] then return gone[a] > gone[b] end
        if left[a] ~= left[b] then return left[a] < left[b] end
        return a.name < b.name
    end
    table.sort(worn.missing, MostWorn)
    table.sort(worn.fine, MostWorn)
    lines[#lines + 1] = worn
    return { at = time(), checked = #people, lines = lines, away = away, silent = silent }
end

-- A line for the raid's chat, in as many messages as the names need.
local MESSAGE = 240
function ns.RaidCheckText(line)
    local head = line.key == "flask" and L["No flask or elixir"] or line.key == "food" and L["No food buff"]
        or line.key == "repair" and L["Needs a repair"]
        or line.key == "bless" and line.each > 1 and L["Fewer than %d blessings"]:format(line.each)
        or L["Missing %s"]:format(line.key == "bless" and L["a blessing"] or line.label)
    local out = {}
    local function Add(start, members)
        local text
        for _, m in ipairs(members) do
            local name = line.detail and m.name .. " " .. line.detail[m] or m.name
            if text and #text + #name + 2 > MESSAGE then
                out[#out + 1] = text
                text = nil
            end
            text = text and text .. ", " .. name or start .. ": " .. name
        end
        out[#out + 1] = text
    end
    if line.jobs then -- a message for each paladin whose job it is
        for _, job in ipairs(line.jobs) do Add(L["%s, %s is missing on"]:format(job.by.name, line.label), job.missing) end
    else
        Add(head, line.missing)
    end
    return out
end

function ns.TellRaidCheck(line)
    for _, text in ipairs(ns.RaidCheckText(line)) do
        if not ns.Announce(text) then return end
    end
    if ns.previewing then ns.SampleTold(line) end
end

ns.Command("raidcheck", function(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    local word, rest = text:lower():match("^(%S*)%s*(.-)$")
    if word == "ready" and (rest == "on" or rest == "any" or rest == "off" or rest == "") then
        if rest ~= "" then
            ns.db.raidCheckOff = rest == "off" or nil
            ns.db.raidCheckAny = rest == "any" or nil
        end
        ns.Say(ns.db.raidCheckOff and L["The raid check won't open by itself."] or ns.db.raidCheckAny and L["The raid check opens on any ready check, whoever starts it."]
            or L["The raid check opens when you start a ready check."])
    elseif text == "" then
        ns.ShowRaidCheck()
    else -- one raider's buffs, with their numbers: for one the check doesn't know
        local m = ns.GroupMember(text)
        if not m or not m.unit and not ns.previewing then return ns.Say(L["%s isn't in your group."]:format(text)) end
        local buffs = not ns.BuffsHidden() and (ns.previewing and (ns.SampleBuffs(m) or {}) or ns.Buffs(m.unit))
        if not buffs then return ns.Say(L["Buffs can't be read during a fight."]) end
        local names = {}
        for i, a in ipairs(buffs) do names[i] = a.id and ("%s (%d)"):format(a.name, a.id) or a.name end
        ns.Say(L["%s has: %s"]:format(m.name, #names > 0 and table.concat(names, ", ") or L["no buffs"]))
    end
end, L["[First Last|ready on|any|off]: who is missing raid buffs, a flask or food, or needs a repair (or one raider's buffs; or open on your ready checks, or anyone's)"])
