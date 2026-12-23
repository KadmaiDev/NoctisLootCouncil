-- The raid check in /nlc preview: the sample raid's buffs, some of them missing, and what its paladin
-- is assigned. "Tell the raid" is shown to the player only, and the sample raiders then see to it.
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end

local ipairs = ipairs

local ANSWER = 4 -- seconds until the sample raiders have done as they're told

-- { name, spell, minutes left, minutes it lasts }
local FORT, INT = { "Prayer of Fortitude", 21564, 41, 60 }, { "Arcane Brilliance", 23028, 38, 60 }
local KINGS, WISDOM = { "Blessing of Kings", 20217, 44, 60 }, { "Blessing of Wisdom", 25290, 44, 60 }
local FED, TITANS = { "Well Fed", 1248420, 22, 30 }, { "Flask of the Titans", 17626, 95, 120 }
local POWER, MONGOOSE = { "Supreme Power", 17628, 80, 120 }, { "Elixir of the Mongoose", 17538, 31, 60 }
local ENDING = { "Elixir of the Mongoose", 17538, 3.5, 60 }

local BUFFS = {
    ["Seren Vale"] = { FORT, INT, WISDOM, FED, POWER },
    ["Doran Pike"] = { FORT, KINGS, FED, TITANS },
    ["Ilsa Marrow"] = { INT, WISDOM, FED },
    ["Corvin Dusk"] = { FORT, FED, ENDING },
    ["Bran Holloway"] = { FORT, INT, KINGS, TITANS },
    ["Mira Thornfield"] = { FORT, WISDOM, FED, MONGOOSE },
    ["Odo Fenwick"] = { FORT, INT, POWER },
}
local AWAY = { ["Tobin Ashgrove"] = "far" }
local MINE = { FORT, INT, KINGS, FED } -- you: no flask
-- What fixes each line, when the raid is told.
local FIXES = { fort = FORT, int = INT, bless1 = WISDOM, bless3 = KINGS, flask = MONGOOSE, food = FED }
-- Percent of durability left and broken items; false: an addon that doesn't say.
local WORN = { ["Doran Pike"] = { 23, 1 }, ["Ilsa Marrow"] = { 41, 0 }, ["Mira Thornfield"] = false }
local PALADIN = "bran holloway"
local MELEE = { WARRIOR = true, ROGUE = true, PALADIN = true, HUNTER = true }

local repaired = {} -- [name key] = true
local given = {} -- [name key] = the buffs they have now

local function Buff(b)
    return { name = b[1], id = b[2], left = b[3] * 60, lasts = b[4] * 60 }
end

function ns.FreshRaidCheckSample()
    repaired = {}
    given = {} -- a new one, so what was told before goes to the old
end

-- A sample raider's buffs, or nil and why they can't be seen.
function ns.SampleBuffs(m)
    if AWAY[m.name] then return nil, AWAY[m.name] end
    local list = given[m.key]
    if not list then
        list = {}
        for i, b in ipairs(BUFFS[m.name] or MINE) do list[i] = Buff(b) end
        given[m.key] = list
    end
    return list
end

function ns.SampleDurability(m)
    local d = WORN[m.name]
    if d == false then return nil end
    if not d or repaired[m.key] then return 96, 0 end
    return d[1], d[2]
end

-- Kings for melee and hunters, Wisdom for the rest: what the sample paladin is assigned.
function ns.SampleBlessing(paladin, raider)
    if paladin.key ~= PALADIN then return nil end
    return MELEE[raider.class] and 3 or 1
end

function ns.SampleTold(line)
    local fix = FIXES[line.key]
    if not fix and line.key ~= "repair" then return end
    local missing, told = line.missing, given
    C_Timer.After(ANSWER, function()
        if told ~= given then return end -- the preview started over, or ended
        for _, m in ipairs(missing) do
            local list = told[m.key]
            if not fix then
                repaired[m.key] = true
            elseif list then list[#list + 1] = Buff(fix) end
        end
    end)
end

-- The preview's raid check view (the loot addon's Preview.lua puts its button on the bar).
function ns.PreviewRaidCheck()
    ns.FreshRaidCheckSample()
    ns.ShowRaidCheck()
end
