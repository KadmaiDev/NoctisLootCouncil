-- What's on the bodies, from everyone who opens one. A boss can have loot on more than one body, and
-- the loot master may have opened only the first: whoever opens another, their addon tells the raid,
-- and it's in the loot master's window and the raiders' (RaidLoot.lua) before the loot master gets there.
--
--   D  encounter ID ("" for trash), body ("n<npcID>"|"o<objectID>", "" = in all, see below), copies, seconds since it was seen,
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
-- The game may not say at first, or at all, which body a slot of the loot window is from. Such copies are
-- held back a little; if it's never said, they're told without a body, and as how many there are of the item in
-- all, those on the bodies we know of included: they may be any of those, and only what's beyond them is more.
local ADDON, ns = ...
if ns.disabled then return end

local ipairs, type, tonumber, time, max, min, random = ipairs, type, tonumber, time, math.max, math.min, math.random

local SAME_BOSS = 3600 -- seconds within which sightings are of one kill of a boss
local SAME_TRASH = 900 -- and of the same trash
local EPIC = 4
local SAME_KILL = 60   -- two of us have a boss's death this far apart at most
local AGAIN = 5        -- seconds until a report the game wouldn't take is tried again
local TRIES = 60
local HOLD = 10        -- and until one whose body the game hasn't named is told without
local COPIES_MAX = 10
local ROWS_MAX, ROWS_IN = 40, 600 -- rows one player's reports may make in as many seconds
local LINK_MAX, NAME_MAX = 220, 40
local CATCH_UP = 1800  -- how old a drop may be to be told to someone who has just come in
local NIGHT = 12 * 3600
ns.CATCH_UP = CATCH_UP

---------------------------------------------------------------------------
-- One list of our own drops and others'
---------------------------------------------------------------------------
local function Own(drop) return drop.own or (drop.by and 0 or drop.n) end

local function Near(a, b, within) return a - b <= within and b - a <= within end

-- When a row (or what's told of one) was really seen. Its `at` is what awards know it by, which is its own (Insert).
local function SeenAt(d) return d.seen or d.at end
ns.SeenAt = SeenAt

-- Whether one, of which we don't know when its boss died, was seen before the other's had: they're two drops then,
-- whatever else we don't know. (If we know both deaths, those say more.)
local function Before(a, b)
    if a.killed and b.killed then return false end
    return a.killed and SeenAt(b) < a.killed - 5 or b.killed and SeenAt(a) < b.killed - 5 or false
end

-- One the game hasn't said the body of.
local function Unplaced(drop) return not drop.enc and not drop.body end

-- Whether two sightings, one of them at least without a body, were made about the same time and before the next boss
-- died: nobody goes back for what an earlier one left. Where we know when the boss one of them is from died, it's from
-- that on; or else from the first of the two.
local function OneTime(a, b, raid)
    if not Near(SeenAt(a), SeenAt(b), SAME_TRASH) then return false end
    if Unplaced(a) or not a.killed then a, b = b, a end
    if a.killed and not Unplaced(a) then return not ns.KilledBetween(raid, a.killed + SAME_KILL, SeenAt(b)) end
    return not ns.KilledBetween(raid, min(SeenAt(a), SeenAt(b)) + 5, max(SeenAt(a), SeenAt(b)))
end

-- Whether two sightings are of one drop.
local function Same(a, b)
    if a.id ~= b.id or a.raid ~= b.raid or Before(a, b) then return false end
    -- Someone who has come in after the kill can't tell a boss's body from any other.
    if a.enc ~= b.enc then return not (a.enc and b.enc) and a.body ~= nil and a.body == b.body and Near(SeenAt(a), SeenAt(b), SAME_TRASH) end
    if a.body ~= b.body and (not a.enc or a.body and b.body) then return false end
    if not a.enc then return Near(SeenAt(a), SeenAt(b), SAME_TRASH) and (a.body ~= nil or OneTime(a, b, a.raid)) end
    -- The same boss can die twice in an hour: which kill, or if one of us can't tell, not before the other's.
    if a.killed and b.killed then return Near(a.killed, b.killed, SAME_KILL) end
    return Near(SeenAt(a), SeenAt(b), SAME_BOSS)
end
ns.SameDrop = Same

-- Whether copies without a body (u) may be some of those on this one (d): the same item, about then, not before its
-- boss died, nor after the next one has.
local function MayBe(u, d)
    return d.id == u.id and d.raid == u.raid and not Unplaced(d) and not Before(d, u) and OneTime(d, u, u.raid)
end
ns.MayBeOn = MayBe

-- What one sighting of a drop says that another couldn't: whose body it is, and when that boss died.
local function Learn(d, drop)
    if not d.enc and drop.enc then d.enc, d.boss = drop.enc, drop.boss end
    d.killed = d.killed or drop.killed
end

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

-- Into tonight's list, which is in the order things dropped.
local function List(drop)
    local list = ns.tonight
    local i = #list
    while i > 0 and list[i].at > drop.at do i = i - 1 end
    table.insert(list, i + 1, drop)
end

-- The same for a new one. An award knows its drop by its time (award.drop), so that never changes from here on, and no
-- two of an item have, or had, the same.
local function Taken(id, at)
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, d in ipairs(list) do
            if d.id == id then
                if d.at == at then return true end
                for _, g in ipairs(d.unnamed or {}) do if g.key == at then return true end end
                for _, key in ipairs(d.keys or {}) do if key == at then return true end end
            end
        end
    end
    for _, e in ipairs(ns.db.log) do if e.id == id and (e.drop == at or e.was == at) then return true end end
    return false
end
local function New(drop)
    local at = drop.at
    while Taken(drop.id, drop.at) do drop.at = drop.at + 1 end
    if drop.at ~= at then drop.seen = drop.seen or at end
end
local function Insert(drop)
    New(drop)
    List(drop)
end

-- Each row has the copies we've seen ourselves, and the oldest of them what others have seen beyond that.
local function Settle(group, total)
    local _, own = Copies(group)
    for i, d in ipairs(group) do
        d.own = Own(d)
        d.n = d.own + (i == 1 and max(0, total - own) or 0)
    end
end

---------------------------------------------------------------------------
-- Copies without a body
---------------------------------------------------------------------------
-- All we know of them is how many we've looted ourselves (own), and how many there are in all by what others have told
-- (rest; also = who). How many there are beyond those on the bodies we know of is worked out from that each time either
-- changes, or a boss turns out to have died between two sightings, so it doesn't matter in which order we hear of them.
-- Those with none beyond aren't on the list, but here: saved as it is (db.nameless), since what we've looted
-- ourselves is known by them when that body is opened again after a /reload (Discovery.lua).
ns.nameless = {}

local function Listed(drop)
    for i, d in ipairs(ns.tonight) do if d == drop then return i end end
end

-- All of these rows' item that are the same as this one, on the list or not, oldest first.
local function Nameless(drop)
    local out = {}
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, d in ipairs(list) do
            if d == drop or Unplaced(d) and Same(d, drop) then out[#out + 1] = d end
        end
    end
    table.sort(out, function(a, b) return a.at < b.at end)
    return out
end

-- How many there are in all: those on bodies, and beyond them; and of the first how many we've looted ourselves.
local function InAll(group)
    local named, ours, own, rest, also = 0, 0, 0, 0, nil
    for _, d in ipairs(ns.tonight) do
        local may = false
        for _, u in ipairs(group) do may = may or MayBe(u, d) end
        if may then named, ours = named + d.n, ours + Own(d) end
    end
    for _, u in ipairs(group) do
        own = own + Own(u)
        if (u.rest or 0) > rest then rest, also = u.rest, u.also end
    end
    -- What we've looted off a body with a name isn't what we've looted off one without: that may only be others'.
    local total = max(named, own + ours, rest)
    return total, total - named, also
end

-- Which copy each of our awards of an item is of. An award is made from a row, which may turn out to have no more copies
-- left: they're on the bodies we've found them to be from. Worked out anew from that row (award.was, if it's on
-- another now) each time something changes, so it doesn't matter what we took it for before. to = the row whose copies have
-- changed.
function ns.Rehome(id, to)
    local raid, rows, awards = ns.ThisRaid(), {}, {}
    for _, e in ipairs(ns.db.log) do if e.id == id and e.drop and e.raid == raid then awards[#awards + 1] = e end end
    if not awards[1] then return end
    local from, on = {}, {} -- [a row's time] = the row, or what we know of one that's gone; [row] = awards
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, d in ipairs(list) do
            if d.id == id and d.raid == raid then
                from[d.at] = d
                for _, g in ipairs(d.unnamed or {}) do from[g.key] = from[g.key] or { id = id, raid = raid, at = g.key, seen = g.at } end
                for _, key in ipairs(d.keys or {}) do from[key] = from[key] or { id = id, raid = raid, at = key } end
                if list == ns.tonight then rows[#rows + 1], on[d] = d, 0 end
            end
        end
    end
    local function Give(e, d)
        if not on[d] or on[d] >= d.n then return false end
        local key = e.was or e.drop
        on[d], e.drop, e.was = on[d] + 1, d.at, d.at ~= key and key or nil
        return true
    end
    local function Has(d, key)
        for _, g in ipairs(d.unnamed or {}) do if g.key == key then return true end end
        for _, k in ipairs(d.keys or {}) do if k == key then return true end end
        return false
    end
    local over = {}
    for _, e in ipairs(awards) do
        local d = from[e.was or e.drop]
        if not (d and Give(e, d)) then over[#over + 1] = e end
    end
    for _, e in ipairs(over) do
        local key = e.was or e.drop
        local u, now, best, rank = from[key], from[e.drop], nil, nil
        for i, d in ipairs(rows) do
            local may = u and d ~= u and (MayBe(u, d) or Same(u, d))
            local r = on[d] < d.n and (Has(d, key) and 1 or d == now and (may or not u) and 2 or may and (d == to and 3 or 3 + i)) or nil
            if r and (not rank or r < rank) then best, rank = d, r end
        end
        if not (best and Give(e, best)) and u then e.drop, e.was = key, nil end
    end
end

-- Since when a drop was there, as far as anyone has told: one without a body seen before it may have been this one.
function ns.ThereSince(drop)
    local at = min(drop.at, SeenAt(drop))
    for _, g in ipairs(drop.unnamed or {}) do at = min(at, g.at) end
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, u in ipairs(list) do
            if u ~= drop and u.id == drop.id and Unplaced(u) and SeenAt(u) < at and (MayBe(u, drop) or Unplaced(drop) and Same(u, drop)) then
                at = SeenAt(u)
            end
        end
    end
    return at
end

local became = setmetatable({}, { __mode = "k" }) -- [a row] = { those that copies of it are on now, ... }
function ns.RowMoved(from, to)
    local list = became[from] or {}
    became[from] = list
    for _, d in ipairs(list) do if d == to then return end end
    list[#list + 1] = to
end

-- The game has named the body some of a row's copies are on (to): awards made from that row are of those, for as long as it
-- has none left itself. Unlike a guess (row.unnamed) that stays so. key = the row's time.
local function AddKey(to, key)
    for _, k in ipairs(to.keys or {}) do if k == key then return end end
    to.keys = to.keys or {}
    to.keys[#to.keys + 1] = key
end

-- When we noted our own copies on a row, which is the time they have in what goes to the bot (db.drops): others may have
-- seen it before.
function ns.NotedAt(d) return d.noted or SeenAt(d) end

-- The same for a row that's of one drop with another: it leaves the list, and its awards are the other's.
function ns.RowGone(from, to)
    table.remove(ns.tonight, Listed(from))
    if SeenAt(from) < SeenAt(to) then to.noted, to.seen = Own(to) > 0 and ns.NotedAt(to) or nil, SeenAt(from) end
    for _, key in ipairs(from.keys or {}) do AddKey(to, key) end
    for _, e in ipairs(ns.db.log) do
        if e.id == from.id then
            if e.drop == from.at then e.drop = to.at end
            if e.was == from.at then e.was = to.at end
            if e.was == e.drop then e.was = nil end
        end
    end
    ns.RowMoved(from, to)
end

-- The row a copy of this drop is on now: what was started from a row for two of them may turn out to be of two bodies,
-- and is of each as long as it has a copy left.
function ns.RowNow(drop)
    local first, all, known = nil, { drop }, { [drop] = true }
    local i = 1
    while all[i] do
        local d = all[i]
        if Listed(d) then
            if ns.CopiesLeft(d) > 0 then return d end
            first = first or d
        end
        for _, to in ipairs(became[d] or {}) do
            if not known[to] then known[to], all[#all + 1] = true, to end
        end
        i = i + 1
    end
    -- Or on one we hadn't heard of when it changed, or only in what we took for another raid.
    for _, d in ipairs(ns.tonight) do
        for _, u in ipairs(d.id == drop.id and not known[d] and all or {}) do
            if Unplaced(u) and (MayBe(u, d) or Unplaced(d) and Same(u, d)) and ns.CopiesLeft(d) > 0 then return d end
        end
    end
    return first or drop
end

-- Works out how many of an item there are without a body in this raid, and which rows show them. to = the row whose
-- copies have changed; if it's a new one without a body, it's the one to show what others have told of beyond what we've
-- looted.
local function Level(id, to, new)
    local rows, done, raid = {}, {}, ns.ThisRaid()
    local less, grown = {}, {} -- the rows that show fewer copies now, and those that show more
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, d in ipairs(list) do if d.id == id and d.raid == raid and Unplaced(d) then rows[#rows + 1] = d end end
    end
    table.sort(rows, function(a, b) return a.at < b.at end)
    for _, row in ipairs(rows) do
        local group, had, top = {}, {}, nil
        for _, u in ipairs(done[row] and {} or Nameless(row)) do
            if not done[u] then
                group[#group + 1], done[u], had[u] = u, true, Listed(u) and u.n or 0
                if had[u] > 0 then top = top or u end
            end
        end
        local _, more, also = InAll(group)
        for _, u in ipairs(group) do
            u.own = Own(u)
            u.n = min(u.own, more)
            more = more - u.n
        end
        for _, u in ipairs(group) do if new and u == to then top = u end end
        top = top or group[1] -- others' are shown by one that is on the list already
        if top then top.n = top.n + more end
        for _, u in ipairs(group) do
            local i = Listed(u)
            if u.own == 0 then u.by = also or u.by else u.by = nil end
            for j, d in ipairs(ns.nameless) do if d == u then table.remove(ns.nameless, j) break end end
            if u.n < had[u] then
                if to and MayBe(u, to) then ns.RowMoved(u, to) end
                for _, d in ipairs(group) do if d.n > had[d] then ns.RowMoved(u, d) end end
                less[#less + 1] = u
            elseif u.n > had[u] then
                grown[#grown + 1] = u
            end
            if u.n == 0 then
                if i then table.remove(ns.tonight, i) end
                if i and to and u ~= to and MayBe(u, to) then to.new = to.new or u.new end
                if u.own > 0 or u.rest then ns.nameless[#ns.nameless + 1] = u end
            elseif not i then
                List(u)
            end
        end
    end
    for _, u in ipairs(less) do -- (of two that were taken for one until now)
        for _, d in ipairs(grown) do ns.RowMoved(u, d) end
    end
    ns.Rehome(id, to)
end

-- The same for every item, when it's the raid or its kills we know more of.
function ns.LevelAll()
    local ids = {}
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, d in ipairs(list) do if Unplaced(d) then ids[d.id] = true end end
    end
    for id in pairs(ids) do Level(id) end
end

-- Who has seen a drop if we haven't, nor one without a body that may be of it.
function ns.SeenBy(drop)
    if not drop.by or Unplaced(drop) then return drop.by end
    local ours, rows = 0, {}
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, u in ipairs(list) do
            if Unplaced(u) and Own(u) > u.n and MayBe(u, drop) then rows[#rows + 1], ours = u, ours + Own(u) - u.n end
        end
    end
    for _, d in ipairs(rows[1] and ns.tonight or {}) do -- the oldest it may be of, if it may be of several
        if d == drop then break end
        local may = false
        for _, u in ipairs(rows) do may = may or MayBe(u, d) end
        if may then ours = ours - (d.n - Own(d)) end
    end
    return ours <= 0 and drop.by or nil
end

-- A row's own copies have changed.
function ns.SettleDrops(drop)
    if not Unplaced(drop) then
        local group = Group(drop)
        Settle(group, (Copies(group)))
    end
    Level(drop.id, not Unplaced(drop) and drop or nil)
end

-- Whether an award is of this drop, by where its loot master's addon said it's from (award.src: the drop's
-- enc, body, at and killed, by our clock). By the time alone if either body isn't known. If it isn't certain
-- which raid it was in, it's of no drop that came after it.
function ns.IsFrom(e, drop)
    local src = e.src
    if e.id ~= drop.id or not ns.MayBeOf(e, drop.raid) then return false end
    if not (e.raid and e.raid > 0) and ns.ThereSince(drop) > (e.heard or e.at) then return false end
    if Before(src, drop) then return false end
    if Unplaced(src) or Unplaced(drop) then return OneTime(src, drop, drop.raid) end
    return Same(drop, { id = drop.id, raid = drop.raid, enc = src.enc, body = src.body, at = src.at, killed = src.killed })
end

-- How well that fits a drop it may be from: 1 = the body, or the boss, it names (or neither of the two has one), 2 = it
-- isn't known of one of them.
function ns.SourceFit(src, drop)
    if Unplaced(src) or Unplaced(drop) then return Unplaced(src) == Unplaced(drop) and 1 or 2 end
    return (src.body and src.body == drop.body or not src.body and src.enc == drop.enc) and 1 or 2
end

-- What two messages say of where one award is from, together: the later one adds what the earlier couldn't tell
-- (the game may say which body it is only in between), but doesn't change the body or the boss it named.
function ns.BetterSource(old, new)
    if not old or not new then return old or new end
    if old.enc and new.enc and old.enc ~= new.enc or old.body and new.body and old.body ~= new.body then return old end
    if (old.enc or not new.enc) and (old.body or not new.body) and (old.killed or not new.killed) then return old end
    return { enc = old.enc or new.enc, body = old.body or new.body, at = SeenAt(new), killed = old.killed or new.killed }
end

-- Where an award's drop is from: its row for one of our own, else what we were told. nil if it isn't known.
function ns.AwardSource(e)
    for _, drop in ipairs(e.drop and ns.tonight or {}) do
        if drop.id == e.id and drop.at == e.drop then return drop end
    end
    return e.src
end

-- As four fields of a message (times as seconds ago, since no two clocks are the same), and back.
function ns.SourceFields(src)
    if not src then return "", "", "", "" end
    local now = time()
    return src.enc or "", src.body or "", max(0, now - SeenAt(src)), src.killed and max(0, now - src.killed) or ""
end
function ns.SourceOf(enc, body, age, since)
    age, since = tonumber(age), tonumber(since)
    if not age or age < 0 or age > NIGHT then return nil end
    local now = time()
    return { enc = tonumber(enc), body = type(body) == "string" and body:match("^[no]%d+$") or nil, at = now - age,
        killed = since and since >= 0 and since <= NIGHT and now - since or nil }
end

-- A drop we've just looted: its row in tonight's list. If someone had reported it, theirs becomes
-- ours, with the time it had, by which an award may already know it.
function ns.AddOwnDrop(drop)
    local nameless = Unplaced(drop)
    local group = nameless and Nameless(drop) or Group(drop)
    local total = Copies(group)
    if nameless then -- (one on the list before one that shows nothing)
        table.sort(group, function(a, b)
            local x, y = Listed(a) ~= nil, Listed(b) ~= nil
            if x ~= y then return x end
            return a.at < b.at
        end)
    end
    for _, d in ipairs(group) do
        -- (Without a body, only what was seen just now: a boss may turn out to have died since an earlier one.)
        if nameless and Own(d) == 0 and Near(SeenAt(d), SeenAt(drop), SAME_KILL) or d.by and not nameless then
            d.own = max(Own(d), drop.n)
            d.by, d.loose = nil, nil
            d.link, d.guid, d.guild, d.raid = drop.link, drop.guid, drop.guild or d.guild, drop.raid
            d.login, d.first, d.unnamed = drop.login, nil, nil
            d.noted = ns.NotedAt(drop)
            for _, key in ipairs(drop.keys or {}) do AddKey(d, key) end
            Learn(d, drop)
            d.boss, d.body, d.new = d.boss or drop.boss, d.body or drop.body, drop.new
            if not nameless then Settle(group, max(total, d.own)) end
            Level(d.id, not nameless and d or nil)
            return d
        end
    end
    if nameless then
        New(drop)
        ns.nameless[#ns.nameless + 1] = drop
        Level(drop.id, drop, true)
        return drop
    end
    local _, own = Copies(group)
    if total > own then drop.seen, drop.at = SeenAt(drop), group[1].at end -- others had seen this one too
    Insert(drop)
    Settle(Group(drop), max(total, own + drop.n))
    Level(drop.id, drop)
    return drop
end

-- The game has said which body n of our copies without one are from: they're on that one's row now (to; nil if it
-- hasn't one yet). sure = not a guess: it's the same look at the loot window.
function ns.BodyNamed(u, n, to, sure)
    u.own = max(Own(u) - n, 0)
    if to then
        if sure then AddKey(to, u.at) end
        to.own = max(Own(to), n)
        to.n = max(to.n, to.own)
        ns.SettleDrops(to)
    end
end

-- Two raids have turned out to be one (Discovery.lua): rows only told of in the one that are in the other.
function ns.MergeDrops()
    for i = #ns.tonight, 1, -1 do
        local d = ns.tonight[i]
        local group = d.by and not Unplaced(d) and Group(d) or {}
        if #group > 1 then
            for j, x in ipairs(group) do if x == d then table.remove(group, j) break end end
            group[1].told = max(group[1].told or 0, d.told or 0)
            Settle(group, max((Copies(group)), d.n))
            ns.RowGone(d, group[1])
        end
    end
end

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
    heard[What(drop)] = { id = drop.id, raid = drop.raid, enc = drop.enc, body = drop.body, at = SeenAt(drop), killed = drop.killed, n = n }
end

-- What there is to say of a row: our own copies on its body, or if it has none, how many there are in all. And how many
-- of them the raid knows of.
local function ToTell(drop)
    local group = Unplaced(drop) and Nameless(drop) or Group(drop)
    local told, all, own = 0, Copies(group)
    for _, d in ipairs(group) do told = max(told, d.told or 0) end
    return Unplaced(drop) and min((InAll(group)), COPIES_MAX) or own, told, all
end

local lately = {} -- { { drop, n, at = when, nr }, ... }: what has gone over the raid in the last LATELY seconds
local LATELY = 60
local count = 0   -- how many that have been, ever: the last one's nr
local function Note(drop, n)
    local now = time()
    while lately[1] and lately[1].at < now - LATELY do table.remove(lately, 1) end
    count = count + 1
    lately[#lately + 1] = { drop = drop, n = n, at = now, nr = count }
end
local function SaidSince(drop, n, since)
    for _, l in ipairs(lately) do
        if l.nr > since and l.n >= n and Same(l.drop, drop) then return true end
    end
    return false
end

local function InGroup() return IsInGroup and IsInGroup() and not ns.previewing end

local function Send(drop, n)
    local now = time()
    local name = drop.boss and #drop.boss <= NAME_MAX and #drop.boss + #drop.link <= LINK_MAX and drop.boss or ""
    return ns.BroadcastDrop("D", drop.enc, drop.body, n, max(0, now - SeenAt(drop)), drop.link, name,
        drop.killed and max(0, now - drop.killed) or "")
end

local asked = {} -- [row] = copies: those already on their way

-- That the raid knows of these copies: kept with the row (drop.told), so what never got through is
-- known after a /reload too.
local function Told(drop, n) drop.told = max(drop.told or 0, n) end

-- Says it, unless someone else has meanwhile, or we're in another raid by now, or it's turned out to be on a body
-- that's been told of.
local function Try(drop, n, tries)
    if InGroup() and drop.raid == ns.ThisRaid() and Listed(drop) then
        if Said(drop, n) or Send(drop, n) then
            Hear(drop, n)
            Told(drop, n)
        elseif tries < TRIES then
            C_Timer.After(AGAIN, function() Try(drop, n, tries + 1) end)
            return
        end
    end
    if asked[drop] == n then asked[drop] = nil end
end

local held = {}  -- [row] = true: held back until the game says where it's from

-- The game hasn't named this drop's body in all this time.
local function NeverPlaced(drop)
    drop.loose = true
    ns.ShareDrops()
end

-- What we've looted and the raid hasn't heard of yet: after each look at a loot window (Discovery.lua), after
-- a /reload, and back in a raid we had left.
function ns.ShareDrops()
    if not InGroup() or not (C_Timer and C_Timer.After) then return end
    for _, drop in ipairs(ns.tonight) do
        if not drop.by and drop.raid == ns.ThisRaid() and time() - drop.at <= SAME_BOSS and (ns.ItemQuality(drop.link) or 0) >= EPIC then
            local n, told = ToTell(drop)
            if Unplaced(drop) and not drop.loose then
                if not held[drop] then
                    held[drop] = true
                    C_Timer.After(HOLD, function() NeverPlaced(drop) end)
                end
            elseif n > max(told, asked[drop] or 0) then
                asked[drop] = n
                C_Timer.After(ns.IsLootMaster() and 0 or 0.5 + random() * 2, function() Try(drop, n, 1) end)
            end
        end
    end
end
ns.On("PLAYER_ENTERING_WORLD", function()
    if C_Timer and C_Timer.After then C_Timer.After(5, function() ns.ShareDrops() end) end
end)

---------------------------------------------------------------------------
-- Hearing of one
---------------------------------------------------------------------------
local made = {} -- [name key] = when their last reports that made a row came, oldest first

-- Whether one player's reports have made as many rows lately as they may.
local function Floods(key)
    local list, now = made[key] or {}, time()
    made[key] = list
    while list[1] and list[1] <= now - ROWS_IN do table.remove(list, 1) end
    return #list >= ROWS_MAX
end

-- An item link as the game writes them, and nothing else.
local function IsLink(link)
    return type(link) == "string" and #link <= LINK_MAX
        and link:match("^|c[^|]+|Hitem:%d+[%d:%-]*|h%[[^|%]]+%]|h|r$") ~= nil
end

-- When the boss it's from died, by our clock, if it's said or we know; and true if we didn't know of that kill. By that
-- we may find ourselves back in a raid we had left. from = who says so.
local function Killed(drop, since, from)
    local now = time()
    if not since or since < now - drop.at - 5 or since > NIGHT then return ns.KillOf(drop.enc, drop.at) end
    if ns.BackInRaid(drop.enc, now - since, from) then
        drop.raid = ns.ThisRaid()
        ns.ShareDrops()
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
    local drop = { id = id, link = link, enc = enc, body = body, n = n, own = 0, at = time() - age, by = m.name, raid = ns.ThisRaid(), told = n,
        boss = enc and (ns.EncounterName(enc) or boss) or nil }
    local had, learned = 0, false
    for _, d in ipairs(ns.tonight) do had = had + d.n end
    if enc then drop.killed, learned = Killed(drop, tonumber(since), m.key) end
    if learned then ns.LookAgain({}) end
    local nameless, ours = Unplaced(drop), m.unit == "player" or m.key == ns.NameKey(ns.PlayerName())
    local group = nameless and Nameless(drop) or Group(drop)
    local u -- the sighting it is, if it's one without a body we know of already: a boss may turn out to have died between two
    for _, d in ipairs(nameless and group or {}) do
        local off = math.abs(SeenAt(d) - drop.at)
        if off <= SAME_KILL and (not u or off < math.abs(SeenAt(u) - drop.at)) then u = d end
    end
    local another = #group == 0 or nameless and not u
    if another and not ours and Floods(m.key) then return end -- (as if it hadn't been said: somebody else may)
    Hear(drop, n)
    Note({ id = id, raid = drop.raid, enc = enc, body = body, at = drop.at, killed = drop.killed }, n)
    if ours then return end
    for _, d in ipairs(group) do
        if not nameless then Learn(d, drop) end
        Told(d, n)
    end
    if another then
        table.insert(made[m.key], time())
        local item = ns.db.items[id]
        drop.new = (not item or item.seen == 0) or nil
        drop.guild = ns.RaidGuild()
        if nameless then
            New(drop)
            ns.nameless[#ns.nameless + 1] = drop
        else
            Insert(drop)
        end
    end
    if nameless then
        u = u or drop
        if n > (u.rest or 0) then u.rest, u.also = n, m.name end
        Level(id)
    else
        if n > Copies(group) and group[1] then Settle(group, n) end
        Level(id, group[1] or drop)
    end
    local now = 0
    for _, d in ipairs(ns.tonight) do now = now + d.n end
    if ns.DropsChanged then ns.DropsChanged() end
    if now > had then ns.DropReported() end
    -- (Nothing new, unless we've come in, or reloaded, since.)
    if ns.DropShown then ns.DropShown() end
end)

-- Tells the raid of a drop again, for whoever wasn't here. Tried again when the game won't take it, for as
-- long as there's any of it left to hand out in this raid, and nobody else has said it (since = the last thing
-- said before we were asked).
local again = {} -- [row] = true: waiting to be tried again
local function TellAgain(drop, tries, since)
    again[drop] = nil
    if not InGroup() or not ns.ThisRaids(drop) or ns.CopiesLeft(drop) <= 0 then return end
    local own, _, all = ToTell(drop)
    local n = Unplaced(drop) and own or all
    if since and SaidSince(drop, n, since) or Send(drop, n) or tries >= TRIES then return end
    again[drop] = true
    C_Timer.After(AGAIN, function() TellAgain(drop, tries + 1, since) end)
end
local function TellAll(since, ours)
    if not InGroup() then return end
    for _, drop in ipairs(ns.tonight) do
        if not again[drop] and drop.at >= time() - CATCH_UP and (ns.ItemQuality(drop.link) or 0) >= EPIC
            and (drop.loose or drop.rest or not Unplaced(drop)) and (ours == nil or ours == (drop.by == nil)) then
            TellAgain(drop, 1, since)
        end
    end
end

-- Whether this member hands out the loot: the master looter, or without one the leader.
local function HandsOut(m)
    local is, name = ns.MasterLooter()
    if is and name then return ns.NameKey(name) == m.key end
    local leads = m.unit ~= nil and UnitIsGroupLeader and UnitIsGroupLeader(m.unit)
    return ns.Plain(leads) and leads == true
end

-- Someone's addon has just loaded (its hello, Share.lua): the loot master's tells them what's still to be
-- handed out, once for all who come in together. To the loot master it's the raiders' that do, as somebody may
-- have opened a body meanwhile: each after a moment of its own, what we have seen ourselves before what we've
-- only been told, and leaving out what somebody else has said by then.
local telling
ns.OnMessage("LH", function(m)
    if telling or m.unit == "player" or ns.previewing or not (C_Timer and C_Timer.After) then return end
    if ns.IsLootMaster() then
        telling = true
        C_Timer.After(3, function()
            telling = nil
            TellAll()
        end)
    elseif HandsOut(m) then
        local since = count
        telling = true
        C_Timer.After(1 + random() * 3, function() TellAll(since, true) end)
        C_Timer.After(5 + random() * 3, function()
            telling = nil
            TellAll(since, false)
        end)
    end
end)
