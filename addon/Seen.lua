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

-- Whether one, of which we don't know when its boss died, was seen before the other's had: they're two drops then,
-- whatever else we don't know. (If we know both deaths, those say more.)
local function Before(a, b)
    if a.killed and b.killed then return false end
    return a.killed and b.at < a.killed - 5 or b.killed and a.at < b.killed - 5 or false
end

-- Whether two sightings are of one drop.
local function Same(a, b)
    if a.id ~= b.id or a.raid ~= b.raid or Before(a, b) then return false end
    -- Someone who has come in after the kill can't tell a boss's body from any other.
    if a.enc ~= b.enc then return not (a.enc and b.enc) and a.body ~= nil and a.body == b.body and Near(a.at, b.at, SAME_TRASH) end
    if a.body ~= b.body and (not a.enc or a.body and b.body) then return false end
    if not a.enc then return Near(a.at, b.at, SAME_TRASH) end
    -- The same boss can die twice in an hour: which kill, or if one of us can't tell, not before the other's.
    if a.killed and b.killed then return Near(a.killed, b.killed, SAME_KILL) end
    return Near(a.at, b.at, SAME_BOSS)
end
ns.SameDrop = Same

-- One the game hasn't said the body of.
local function Unplaced(drop) return not drop.enc and not drop.body end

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

-- The newest row a drop may be where only one of the two could be placed: the same item, about then. Not
-- one from the same player, who knows them for two.
local function Guess(drop)
    local found
    for _, d in ipairs(ns.tonight) do
        if d ~= drop and d.id == drop.id and d.raid == drop.raid and d.by ~= drop.by and Unplaced(d) ~= Unplaced(drop)
            and (d.loose or drop.loose) and Near(d.at, drop.at, SAME_TRASH) and not Before(d, drop) then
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

-- Into tonight's list, which is in the order things dropped. No two of an item have the same time, since an
-- award knows its drop by that.
local function Insert(drop)
    local list = ns.tonight
    for _, d in ipairs(list) do
        if d.id == drop.id and d.at == drop.at then drop.at = drop.at + 1 end
    end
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

-- Whether an award is of this drop, by where its loot master's addon said it's from (award.src: the drop's
-- enc, body, at and killed, by our clock). By the time alone if either body isn't known. If it isn't certain
-- which raid it was in, it's of no drop that came after it.
function ns.IsFrom(e, drop)
    local src = e.src
    if e.id ~= drop.id or not ns.MayBeOf(e, drop.raid) then return false end
    if not (e.raid and e.raid > 0) and drop.at > (e.heard or e.at) then return false end
    if Before(src, drop) then return false end
    if Unplaced(src) or Unplaced(drop) then return Near(src.at, drop.at, SAME_TRASH) end
    return Same(drop, { id = drop.id, raid = drop.raid, enc = src.enc, body = src.body, at = src.at, killed = src.killed })
end

-- What two messages say of where one award is from, together: the later one adds what the earlier couldn't tell
-- (the game may say which body it is only in between), but doesn't change the body or the boss it named.
function ns.BetterSource(old, new)
    if not old or not new then return old or new end
    if old.enc and new.enc and old.enc ~= new.enc or old.body and new.body and old.body ~= new.body then return old end
    if (old.enc or not new.enc) and (old.body or not new.body) and (old.killed or not new.killed) then return old end
    return { enc = old.enc or new.enc, body = old.body or new.body, at = new.at, killed = old.killed or new.killed }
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
    return src.enc or "", src.body or "", max(0, now - src.at), src.killed and max(0, now - src.killed) or ""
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
    local group = Match(drop)
    local total = Copies(group)
    for _, d in ipairs(group) do
        if d.by then
            d.own = max(Own(d), drop.n)
            d.by, d.loose = nil, nil
            d.link, d.guid, d.guild, d.raid = drop.link, drop.guid, drop.guild or d.guild, drop.raid
            Learn(d, drop)
            d.boss, d.body, d.new = d.boss or drop.boss, d.body or drop.body, drop.new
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
    local ours, most = 0, 0 -- ours may hold copies others told of already
    for i = #group, 1, -1 do
        local d = group[i]
        if d.by and d ~= drop then
            most = max(most, d.n)
            drop.told = max(drop.told or 0, d.told or 0)
            Learn(drop, d)
            if d.at < drop.at then drop.at = d.at end
            table.remove(group, i)
            for j, x in ipairs(ns.tonight) do if x == d then table.remove(ns.tonight, j) break end end
        else
            ours = ours + d.n
        end
    end
    Settle(group, max(ours, most))
end

-- Two raids have turned out to be one (Discovery.lua): rows only told of in the one that are in the other.
function ns.MergeDrops()
    for i = #ns.tonight, 1, -1 do
        local d = ns.tonight[i]
        local group = d.by and Group(d) or {}
        if #group > 1 then
            table.remove(ns.tonight, i)
            for j, x in ipairs(group) do if x == d then table.remove(group, j) break end end
            group[1].told = max(group[1].told or 0, d.told or 0)
            Settle(group, max((Copies(group)), d.n))
        end
    end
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
    return ns.BroadcastDrop("D", drop.enc, drop.body, n, max(0, now - drop.at), drop.link, name,
        drop.killed and max(0, now - drop.killed) or "")
end

local asked = {} -- [row] = copies: those already on their way

-- That the raid knows of these copies: kept with the row (drop.told), so what never got through is
-- known after a /reload too.
local function Told(drop, n) drop.told = max(drop.told or 0, n) end

-- Says it, unless someone else has meanwhile, or we're in another raid by now.
local function Try(drop, n, tries)
    if InGroup() and drop.raid == ns.ThisRaid() then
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

-- What we've looted and the raid hasn't heard of yet: after each look at a loot window (Discovery.lua), after
-- a /reload, and back in a raid we had left.
function ns.ShareDrops()
    if not InGroup() or not (C_Timer and C_Timer.After) then return end
    for _, drop in ipairs(ns.tonight) do
        if not drop.by and drop.raid == ns.ThisRaid() and time() - drop.at <= SAME_BOSS and (ns.ItemQuality(drop.link) or 0) >= EPIC then
            local group = Group(drop)
            local _, own = Copies(group)
            local told = 0
            for _, d in ipairs(group) do told = max(told, d.told or 0, asked[d] or 0) end
            if Unplaced(drop) and not drop.loose then
                if not held[drop] then
                    held[drop] = true
                    C_Timer.After(HOLD, function() NeverPlaced(drop) end)
                end
            elseif own > told then
                asked[drop] = own
                C_Timer.After(ns.IsLootMaster() and 0 or 0.5 + random() * 2, function() Try(drop, own, 1) end)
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
local made = {} -- [name key] = rows their reports have made

-- An item link as the game writes them, and nothing else.
local function IsLink(link)
    return type(link) == "string" and #link <= LINK_MAX
        and link:match("^|c[^|]+|Hitem:%d+[%d:%-]*|h%[[^|%]]+%]|h|r$") ~= nil
end

-- When the boss it's from died, by our clock, if it's said or we know. By that we may find ourselves back
-- in a raid we had left. from = who says so.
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
    drop.killed = enc and Killed(drop, tonumber(since), m.key) or nil
    drop.loose = Unplaced(drop) or nil
    Hear(drop, n)
    Note({ id = id, raid = drop.raid, enc = enc, body = body, at = drop.at, killed = drop.killed }, n)
    if m.unit == "player" or m.key == ns.NameKey(ns.PlayerName()) then return end
    local group, guessed = Match(drop)
    for _, d in ipairs(group) do
        Learn(d, drop)
        Told(d, n)
    end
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
-- long as there's any of it left to hand out in this raid, and nobody else has said it (since = the last thing
-- said before we were asked).
local again = {} -- [row] = true: waiting to be tried again
local function TellAgain(drop, tries, since)
    again[drop] = nil
    if not InGroup() or not ns.ThisRaids(drop) or ns.CopiesLeft(drop) <= 0 then return end
    local n = Copies(Group(drop))
    if since and SaidSince(drop, n, since) or Send(drop, n) or tries >= TRIES then return end
    again[drop] = true
    C_Timer.After(AGAIN, function() TellAgain(drop, tries + 1, since) end)
end
local function TellAll(since, ours)
    if not InGroup() then return end
    for _, drop in ipairs(ns.tonight) do
        if not again[drop] and drop.at >= time() - CATCH_UP and (ns.ItemQuality(drop.link) or 0) >= EPIC
            and (drop.loose or not Unplaced(drop)) and (ours == nil or ours == (drop.by == nil)) then
            TellAgain(drop, 1, since)
        end
    end
end

-- Whether this member hands out the loot: the master looter, or without one the leader.
local function HandsOut(m)
    local is, name = ns.MasterLooter()
    if is and name then return ns.NameKey(name) == m.key end
    return m.unit ~= nil and UnitIsGroupLeader ~= nil and UnitIsGroupLeader(m.unit) == true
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
