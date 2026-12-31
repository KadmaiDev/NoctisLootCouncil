-- What's on the bodies, from everyone who opens one. A boss can have loot on more than one body, and
-- the loot master may have opened only the first: whoever opens another, their addon tells the raid,
-- and it's in the loot master's window and the raiders' (RaidLoot.lua) before the loot master gets there.
--
--   D  encounter ID ("" for trash), body ("n<npcID>"|"o<objectID>"), copies, seconds since it was seen,
--      link, the boss's name, seconds since the boss died ("" if not known): one item on a body. Epics
--      and better only.
--
-- One of us says it, not all twenty: the loot master at once, the others after a moment, each a
-- different one, and only what nobody has said by then. It's tried again when the game won't take it.
--
-- Anyone in the group may report, whatever their guild. A report puts a row on the lists and does
-- nothing else: rolls, councils and awards start from the loot master's buttons as ever. It isn't
-- written down as our own sighting either (db.items, db.drops), which is what goes to Discord.
--
-- The game scrambles corpses' GUIDs, so two players can't compare them. A drop is the same one if it's
-- the same item, from the same kind of creature or chest, of the same kill, in the same raid. The copies
-- are the most any one of us has seen of it, never added up between players: two on one body are two from
-- the first report on, and someone who opens it with one already handed out doesn't take that back.
--
-- The game may not say at first, or at all, which body a slot of the loot window is from. Such a drop is
-- held back a little; if it's never said, it's told without a body, and is the same as one of that item
-- that somebody could place.
local ADDON, ns = ...
if ns.disabled then return end

local ipairs, type, tonumber, time, max, random = ipairs, type, tonumber, time, math.max, math.random

local SAME_BOSS = 3600 -- seconds within which sightings are of one kill of a boss
local SAME_TRASH = 900 -- and of the same trash
local EPIC = 4
local SAME_KILL = 60   -- two of us have a boss's death this far apart at most
local AGAIN = 5        -- seconds until a report the game wouldn't take is tried again
local TRIES = 60
local HOLD = 10        -- and until one whose body the game hasn't named is told without
local COPIES_MAX = 10
local ROWS_MAX = 40    -- rows one player's reports may make in a session
local LINK_MAX, NAME_MAX = 220, 40
local CATCH_UP = 1800  -- how old a drop may be to be told to someone who has just come in
local NIGHT = 12 * 3600
ns.CATCH_UP = CATCH_UP

---------------------------------------------------------------------------
-- One list of our own drops and others'
---------------------------------------------------------------------------
local function Own(drop) return drop.own or (drop.by and 0 or drop.n) end

local function Near(a, b, within) return a - b <= within and b - a <= within end

-- Whether two sightings are of one drop.
local function Same(a, b)
    if a.id ~= b.id or a.raid ~= b.raid or a.enc ~= b.enc then return false end
    if a.body ~= b.body and (not a.enc or a.body and b.body) then return false end
    if not a.enc then return Near(a.at, b.at, SAME_TRASH) end
    -- The same boss can die twice in an hour: which kill, or if one of us can't tell, not before the other's.
    if a.killed and b.killed then return Near(a.killed, b.killed, SAME_KILL) end
    if (a.killed or b.killed) and (a.killed and b.at or a.at) < (a.killed or b.killed) - 5 then return false end
    return Near(a.at, b.at, SAME_BOSS)
end
ns.SameDrop = Same

-- One the game hasn't said the body of.
local function Unplaced(drop) return not drop.enc and not drop.body end

-- Tonight's rows that are the same drop as this one, oldest first.
local function Group(drop)
    local out = {}
    for _, d in ipairs(ns.tonight) do
        if d == drop or Same(d, drop) then out[#out + 1] = d end
    end
    return out
end

local function Copies(group)
    local all, own = 0, 0
    for _, d in ipairs(group) do all, own = all + d.n, own + Own(d) end
    return all, own
end

-- The newest row a drop may be where only one of the two could be placed: the same item, about then. Not
-- one from the same player, who knows them for two.
local function Guess(drop)
    local found
    for _, d in ipairs(ns.tonight) do
        if d ~= drop and d.id == drop.id and d.raid == drop.raid and d.by ~= drop.by and Unplaced(d) ~= Unplaced(drop)
            and (d.loose or drop.loose) and Near(d.at, drop.at, SAME_TRASH) then
            found = d
        end
    end
    return found
end

-- And that one is where the other is.
local function PutWith(row, drop)
    row.enc, row.body, row.killed, row.boss, row.loose = drop.enc, drop.body, drop.killed, drop.boss, nil
end

-- The rows that are this drop, or may be: Group, but for a guess when there's no other.
local function Match(drop)
    local group = Group(drop)
    for _, d in ipairs(group) do if d ~= drop then return group, false end end
    local other = Guess(drop)
    if not other then return group, false end
    if Unplaced(other) then PutWith(other, drop) end
    return Group(other), true
end

-- Into tonight's list, which is in the order things dropped.
local function Insert(drop)
    local list = ns.tonight
    local i = #list
    while i > 0 and list[i].at > drop.at do i = i - 1 end
    table.insert(list, i + 1, drop)
end

-- Each row has the copies we've seen ourselves, and the oldest of them what others have seen beyond that.
local function Settle(group, total)
    local _, own = Copies(group)
    for i, d in ipairs(group) do
        d.own = Own(d)
        d.n = d.own + (i == 1 and max(0, total - own) or 0)
    end
end

-- A row's own copies have changed.
function ns.SettleDrops(drop)
    local group = Group(drop)
    Settle(group, max((Copies(group))))
end

-- A drop we've just looted: its row in tonight's list. If someone had reported it, theirs becomes
-- ours, with the time it had, by which an award may already know it.
function ns.AddOwnDrop(drop)
    local group = Match(drop)
    local total = Copies(group)
    for _, d in ipairs(group) do
        if d.by then
            d.own = max(Own(d), drop.n)
            d.by, d.loose = nil, nil
            d.link, d.guid, d.guild, d.raid = drop.link, drop.guid, drop.guild or d.guild, drop.raid
            d.boss, d.body, d.killed, d.new = d.boss or drop.boss, d.body or drop.body, d.killed or drop.killed, drop.new
            Settle(group, max(total, d.own))
            return d
        end
    end
    local _, own = Copies(group)
    if total > own then drop.at = group[1].at end -- others had seen this one too
    Insert(drop)
    group = Group(drop)
    Settle(group, max(total, own + drop.n))
    return drop
end

-- A row of ours that was made before the game said which body it's from: what others had reported of it
-- goes into it.
function ns.JoinDrop(drop)
    local group = Match(drop)
    local _, own = Copies(group)
    local total = own
    for i = #group, 1, -1 do
        local d = group[i]
        if d.by and d ~= drop then
            total = max(total, d.n)
            if d.at < drop.at then drop.at = d.at end
            table.remove(group, i)
            for j, x in ipairs(ns.tonight) do if x == d then table.remove(ns.tonight, j) break end end
        end
    end
    Settle(group, total)
end

-- What's been handed out by its own addon's word goes by the row's time (award.drop), so a row's time
-- never changes once it's in the list, but for the two cases above.

---------------------------------------------------------------------------
-- Telling the raid
---------------------------------------------------------------------------
local heard = {} -- [what] = the drop as it was said: the most copies anyone has, ourselves included, in this raid

local function What(drop) return drop.raid .. "|" .. drop.id .. "|" .. (drop.enc or "") .. "|" .. (drop.body or "") end

local function Said(drop, n)
    local h = heard[What(drop)]
    return h ~= nil and h.n >= n and Same(h, drop)
end

local function Hear(drop, n)
    if Said(drop, n) then return end
    heard[What(drop)] = { id = drop.id, raid = drop.raid, enc = drop.enc, body = drop.body, at = drop.at, killed = drop.killed, n = n }
end

local function InGroup() return IsInGroup and IsInGroup() and not ns.previewing end

local function Send(drop, n)
    local now = time()
    local name = drop.boss and #drop.boss <= NAME_MAX and #drop.boss + #drop.link <= LINK_MAX and drop.boss or ""
    return ns.BroadcastDrop("D", drop.enc, drop.body, n, max(0, now - drop.at), drop.link, name,
        drop.killed and max(0, now - drop.killed) or "")
end

-- Says it, unless someone else has meanwhile, or we're in another raid by now.
local function Try(drop, n, tries)
    if not InGroup() or drop.raid ~= ns.ThisRaid() or Said(drop, n) then return end
    if Send(drop, n) then return Hear(drop, n) end
    if tries < TRIES then C_Timer.After(AGAIN, function() Try(drop, n, tries + 1) end) end
end

local asked = {} -- [row] = copies: those already on their way
local held = {}  -- [row] = true: held back until the game says where it's from

-- The game hasn't named this drop's body in all this time.
local function NeverPlaced(drop)
    if not Unplaced(drop) then return end
    drop.loose = true
    local other = Guess(drop)
    if other and other.by then -- somebody has seen it, and where
        PutWith(drop, other)
        ns.JoinDrop(drop)
    end
    if ns.DropsChanged then ns.DropsChanged() end
    ns.ShareDrops()
end

-- What we've looted and the raid hasn't heard of yet (Discovery.lua, after each look at a loot window).
function ns.ShareDrops()
    if not InGroup() or not (C_Timer and C_Timer.After) then return end
    for _, drop in ipairs(ns.tonight) do
        if not drop.by and drop.raid == ns.ThisRaid() and (ns.ItemQuality(drop.link) or 0) >= EPIC then
            local group = Group(drop)
            local _, own = Copies(group)
            local told = asked[drop]
            if not told then -- before a /reload, if there was one
                told = 0
                for _, d in ipairs(group) do told = told + ns.FromBefore(d) end
            end
            if Unplaced(drop) and not drop.loose then
                if not held[drop] then
                    held[drop] = true
                    C_Timer.After(HOLD, function() NeverPlaced(drop) end)
                end
            elseif own > told then
                asked[drop] = own
                if not Said(drop, own) then
                    C_Timer.After(ns.IsLootMaster() and 0 or 0.5 + random() * 2, function() Try(drop, own, 1) end)
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Hearing of one
---------------------------------------------------------------------------
local made = {} -- [name key] = rows their reports have made

-- An item link as the game writes them, and nothing else.
local function IsLink(link)
    return type(link) == "string" and #link <= LINK_MAX
        and link:match("^|c[^|]+|Hitem:%d+[%d:%-]*|h%[[^|%]]+%]|h|r$") ~= nil
end

-- When the boss it's from died, by our clock, if it's said or we know. A kill we saw in a raid we had left
-- means we're back in that one.
local function Killed(drop, since)
    local now = time()
    if not since or since < now - drop.at - 5 or since > NIGHT then return ns.KillOf(drop.enc, drop.at) end
    for _, d in ipairs(ns.tonight) do
        if d.raid ~= drop.raid and d.enc == drop.enc and d.killed and Near(d.killed, now - since, 5) then
            ns.BackInRaid(d.raid)
            drop.raid = d.raid
            break
        end
    end
    return ns.NoteKill(drop.enc, now - since)
end

ns.OnMessage("D", function(m, enc, body, n, age, link, boss, since)
    if not ns.db or not IsLink(link) then return end
    n, age, enc = tonumber(n), tonumber(age), tonumber(enc)
    if not n or n < 1 or n > COPIES_MAX or n % 1 ~= 0 or not age or age < 0 or age > SAME_BOSS then return end
    body = type(body) == "string" and body:match("^[no]%d+$") or nil
    local id = ns.ItemID(link)
    -- Its quality by the game's own word where it has one, not the message's.
    local known = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
    local q = ns.Plain(known) and type(known) == "number" and known or ns.ItemQuality(link)
    if not q or q < EPIC then return end
    boss = type(boss) == "string" and #boss <= 60 and not boss:find("|", 1, true) and boss ~= "" and boss or nil
    local drop = { id = id, link = link, enc = enc, body = body, n = n, own = 0, at = time() - age, by = m.name, raid = ns.ThisRaid(),
        boss = enc and (ns.EncounterName(enc) or boss) or nil }
    drop.killed = enc and Killed(drop, tonumber(since)) or nil
    drop.loose = Unplaced(drop) or nil
    Hear(drop, n)
    if m.unit == "player" or m.key == ns.NameKey(ns.PlayerName()) then return end
    local group, guessed = Match(drop)
    for _, d in ipairs(group) do d.killed = d.killed or drop.killed end
    local have = Copies(group)
    if n <= have then -- nothing new, unless we've come in, or reloaded, since
        if guessed and ns.DropsChanged then ns.DropsChanged() end
        if ns.DropShown then ns.DropShown(group[1]) end
        return
    end
    if #group > 0 then
        Settle(group, n)
        drop = group[1]
    else
        made[m.key] = (made[m.key] or 0) + 1
        if made[m.key] > ROWS_MAX then return end
        local item = ns.db.items[id]
        drop.new = (not item or item.seen == 0) or nil
        drop.guild = ns.RaidGuild()
        Insert(drop)
    end
    if ns.DropsChanged then ns.DropsChanged() end
    ns.DropReported()
    if ns.DropShown then ns.DropShown(drop) end
end)

-- Tells the raid of a drop again, for whoever wasn't here. Tried again when the game won't take it, for as
-- long as there's any of it left to hand out in this raid.
local again = {} -- [row] = true: waiting to be tried again
local function TellAgain(drop, tries)
    again[drop] = nil
    if not InGroup() or not ns.ThisRaids(drop) or ns.CopiesLeft(drop) <= 0 then return end
    if Send(drop, (Copies(Group(drop)))) or tries >= TRIES then return end
    again[drop] = true
    C_Timer.After(AGAIN, function() TellAgain(drop, tries + 1) end)
end

-- Someone's addon has just loaded (its hello, Share.lua): the loot master's tells them what's still to be
-- handed out, once for all who come in together.
local telling
ns.OnMessage("LH", function(m)
    if telling or m.unit == "player" or ns.previewing or not ns.IsLootMaster() or not (C_Timer and C_Timer.After) then return end
    telling = true
    C_Timer.After(3, function()
        telling = nil
        if not InGroup() then return end
        for _, drop in ipairs(ns.tonight) do
            if not again[drop] and drop.at >= time() - CATCH_UP and (ns.ItemQuality(drop.link) or 0) >= EPIC
                and (drop.loose or not Unplaced(drop)) then
                TellAgain(drop, 1)
            end
        end
    end)
end)
