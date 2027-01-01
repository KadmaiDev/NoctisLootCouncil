-- Loot discovery: every item seen dropping in a raid goes into a list, with the boss it came
-- from, how often it has dropped, and how the guild handles it (council or roll, plus a note).
-- Forever's raid loot is hidden from data miners at launch, so nobody knows the drops in
-- advance: the list fills in as we raid, and the loot master is told when an item drops for
-- the first time, or what was decided for it last time.
--
-- Drops are seen three ways, each a fallback for the others:
--   * the loot window (LOOT_READY/LOOT_OPENED): exact, with the corpse or chest it came from,
--     but only for whoever opens it (the loot master, under master loot);
--   * "X receives loot: [item]" chat lines (CHAT_MSG_LOOT), seen by the whole raid;
--   * group loot roll windows (START_LOOT_ROLL) and ENCOUNTER_LOOT_RECEIVED.
-- A drop seen several ways counts once: per kill, an item's count is the most copies any one
-- way saw (two copies in the window, then two chat lines, is two drops, not four).
--
-- Which boss: ENCOUNTER_END (or BOSS_KILL) names the kill. The first corpse or chest with
-- loot worth recording that's opened within RECENT seconds of a kill is learned as that
-- boss's (db.bossSources), so later kills are recognised by the corpse alone. Chat lines
-- and roll windows within RECENT of a kill count as that boss's when the item is new or
-- already known to come from that boss; otherwise they're recorded without a source.
-- Nothing is assumed about which NPC is which boss, so obfuscated or new bosses work too.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local GetTime, time, max, min, floor, tonumber, type, pairs, ipairs, next = GetTime, time, math.max, math.min, math.floor, tonumber, type, pairs, ipairs, next
local sort, concat = table.sort, table.concat
local GetInstanceInfo, GetNumLootItems, GetLootSlotType, GetLootSlotLink, GetLootSlotInfo, GetLootSourceInfo =
    GetInstanceInfo, GetNumLootItems, GetLootSlotType, GetLootSlotLink, GetLootSlotInfo, GetLootSourceInfo
local Plain = ns.Plain

local RECENT = 600       -- seconds after a kill in which loot counts as that boss's (council decisions take time)
local DEFAULT_QUALITY = 3 -- rare (blue) and up
local SLOT_ITEM = Enum and Enum.LootSlotType and Enum.LootSlotType.Item or 1

local kill       -- the last boss kill this session: { id, at = GetTime(), key, inst, claimed }
local kills = {} -- per kill (or trash corpse): { [itemID] = { window, chat, roll, counted, guild } }; session only
local told = {}  -- [RowKey(kill key, body, itemID)] = its row in ns.tonight, once the loot master was told about it

-- A body is a kind of creature or chest, "n<npcID>" or "o<objectID>": the part of its GUID that's the
-- same on everyone's PC (the rest isn't what the combat log says, so it's never compared between players).
local Body
-- And any other fight with several: whatever the game showed a boss frame for, this session.
local engaged = {}
local pulled -- the encounter ID of the fight on
local function Engaged()
    if not pulled or not UnitGUID then return end
    for i = 1, 5 do
        local body = Body(UnitGUID("boss" .. i))
        if body then engaged[body] = pulled end
    end
end
ns.On("ENCOUNTER_START", function(id)
    pulled = Plain(id) and type(id) == "number" and id or nil
    Engaged()
end)
ns.On("INSTANCE_ENCOUNTER_ENGAGE_UNIT", Engaged)

function Body(guid)
    if not Plain(guid) or type(guid) ~= "string" then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    return (kind == "Creature" or kind == "Vehicle") and "n" .. id or kind == "GameObject" and "o" .. id or nil
end

-- Fights with several bodies, any of which may have loot: only the first one opened is learned as the
-- boss's, so those are given here. From the guild's own combat logs of Hyjal Summit and The Barrow Deeps.
local BODIES = {}
for boss, npcs in pairs({
    [3339] = { 250080, 250081, 261790 },         -- Time-Lost Battalion: Basaltus, Vaelorian, Astraea
    [3340] = { 250071, 257638 },                 -- Sylvestris and Stormwraith
    [3342] = { 253861, 254160, 254161 },         -- The Restoration of Ala'ro: Elder Minderel, two huntresses
    [3347] = { 250082, 250083, 250084, 250085 }, -- Council of Thorns
    [3485] = { 259905, 259906 },                 -- Torment of the Sayaad: Ravus, Darlissa
    [3489] = { 259902, 271308 },                 -- Khalith the Dreadspinner, Broodweaver Arrax
}) do
    for _, npc in ipairs(npcs) do BODIES["n" .. npc] = boss end
end

-- The raid we're in, from joining a group to leaving it: { id = a number no other raid on this account
-- has, kills = { { id = encounter ID, at = time() }, ... }, who = { [name key] = true } of everyone who has
-- been in it, past = the last few raids before it that killed anything or had loot, each with the time we
-- left it }. Tonight's rows and awards carry the number, so nothing of one raid is taken for the next one's.
-- Kept in the saved file (db.raids, by character), since a /reload doesn't take us out of it.
local this = { id = 0, kills = {}, who = {}, past = {} }
local became = {}    -- [number] = the raid it turned out to be (ns.BackInRaid)
local PAST = 3
local function Mattered()
    if #this.kills > 0 then return true end
    for _, list in ipairs({ ns.tonight, ns.db.log }) do
        for _, e in ipairs(list) do if e.raid == this.id then return true end end
    end
    return false
end
local function NewRaid()
    local db, me = ns.db, ns.NameKey(ns.PlayerName())
    if not db or not me then return end
    local past = this.past
    if Mattered() then
        table.insert(past, 1, { id = this.id, kills = this.kills, who = this.who, left = time() })
        past[PAST + 1] = nil
    end
    db.raidCount = (db.raidCount or 0) + 1
    this = { id = db.raidCount, kills = {}, who = {}, past = past }
    db.raids = db.raids or {}
    db.raids[me] = this
end

-- The others in the group, by name key.
local function Others()
    local out, me = {}, ns.NameKey(ns.PlayerName())
    for _, m in ipairs(ns.GroupMembers()) do
        if m.key and m.key ~= me then out[#out + 1] = m.key end
    end
    return out
end
local function NoteWho()
    if ns.previewing or not ns.db then return end
    for _, key in ipairs(Others()) do this.who[key] = true end
end

-- This raid's drops, to know whose raid a received one dropped in: { { drop = its entry in db.drops,
-- got = copies received }, ... }. Session only, and forgotten on leaving the group, so another
-- character's or another raid's drop is never taken for this one's. So is the last boss kill.
local dropped = {}
local alone = false
local function Alone()
    if not IsInGroup or IsInGroup() then
        alone = false
        return NoteWho()
    end
    if alone then return end
    alone, dropped, kill = true, {}, nil
    NewRaid()
end
ns.On("GROUP_ROSTER_UPDATE", Alone)
ns.On("PLAYER_ENTERING_WORLD", function(login, reload)
    if ns.Plain(login) and login or ns.Plain(reload) and reload then Alone() end
end)

function ns.ThisRaid() return this.id end

-- Whether that's the number of the raid we're in, or was.
function ns.InRaid(id) return (became[id] or id) == this.id end

-- Was more than half of the group we're in now in that raid as well?
local function MostlyThere(r)
    local others, there = Others(), 0
    for _, key in ipairs(others) do if r.who[key] then there = there + 1 end end
    return there * 2 > #others
end

-- An award's raid may be one we know, or only one it isn't: another addon has said it's of some other raid
-- than the one we were in then, kept as that one's number with a minus. Whether it may be of this raid
-- (nil: we don't know, so it may).
function ns.MayBeOf(e, raid)
    if not e.raid or not raid then return true end
    if e.raid < 0 then return (became[-e.raid] or -e.raid) ~= (became[raid] or raid) end
    return (became[e.raid] or e.raid) == (became[raid] or raid)
end

-- What we tell others about it: 1 = of the raid we're in, 0 = of another one, "" = we can't say. That's so for
-- a raid we've left if most of it is here: it may be that one, which we've come back to.
function ns.RaidMark(e)
    if not e.raid then return "" end
    if e.raid < 0 then return ns.InRaid(-e.raid) and 0 or "" end
    if ns.InRaid(e.raid) then return 1 end
    for _, r in ipairs(this.past) do
        if r.id == (became[e.raid] or e.raid) and MostlyThere(r) then return "" end
    end
    return 0
end

-- Whether a row of ns.tonight is from the raid we're in now.
function ns.ThisRaids(drop) return drop.raid == nil or drop.raid == this.id end

-- When a boss was killed in this raid, as we saw it or were told: the last time in the hour before `at`. The
-- same boss can die twice in that, and what dropped is told apart by this (Seen.lua).
local SAME_KILL = 60 -- seconds: two of us, or two of the game's events, have one kill a little apart
local HOUR = 3600
function ns.KillOf(id, at)
    local best
    for _, k in ipairs(this.kills) do
        if k.id == id and k.at <= at + 5 and k.at >= at - HOUR and (not best or k.at > best) then best = k.at end
    end
    return best
end

-- Whether a boss has died after the one time and by the other, in this raid (its number) or one of the last few.
function ns.KilledBetween(raid, from, to)
    raid = became[raid] or raid
    for i = 0, #this.past do
        local r = this.past[i] or this
        for _, k in ipairs(r.id == raid and r.kills or {}) do if k.at > from and k.at <= to then return true end end
    end
    return false
end

-- Notes a kill and returns its time, the one it has already if we know of it, and true if we didn't.
function ns.NoteKill(id, at)
    for _, k in ipairs(this.kills) do
        if k.id == id and k.at - at <= SAME_KILL and at - k.at <= SAME_KILL then return k.at end
    end
    this.kills[#this.kills + 1] = { id = id, at = at }
    return at, true
end

-- Are we back in a raid we'd left, not in another one? Two groups can kill the same boss at the same
-- moment, so it takes more than word of a kill that raid saw: it's from somebody who was in it with us, and
-- so were more than half of those we're with now. What has been noted since is that raid's too then, also from a
-- time in between, if we left once more: when more than half of those we were with had been in it.
function ns.BackInRaid(id, at, from)
    local found
    for i, r in ipairs(this.past) do
        local kill = false
        for _, k in ipairs(r.kills) do kill = kill or k.id == id and k.at - at <= 5 and at - k.at <= 5 end
        if kill and r.who[from] and MostlyThere(r) then found = i break end
    end
    if not found then return false end
    local r, parts = table.remove(this.past, found), {}
    for i = found - 1, 1, -1 do
        local all, there = 0, 0
        for key in pairs(this.past[i].who) do all, there = all + 1, there + (r.who[key] and 1 or 0) end
        if there * 2 > all then parts[#parts + 1] = table.remove(this.past, i) end
    end
    parts[#parts + 1] = { id = this.id, kills = {}, who = {} }
    this.id = r.id
    for _, part in ipairs(parts) do
        became[part.id] = r.id
        for old, new in pairs(became) do if new == part.id then became[old] = r.id end end
    end
    table.insert(parts, 1, r)
    for _, part in ipairs(parts) do
        for key in pairs(part.who) do this.who[key] = true end
        for _, k in ipairs(part.kills) do ns.NoteKill(k.id, k.at) end
    end
    table.remove(parts, 1)
    for _, part in ipairs(parts) do -- (the oldest first: each is compared with all that was before it)
        local was, back = part.id, {}
        for _, list in ipairs({ ns.tonight, ns.nameless, ns.db.log, ns.db.undone, ns.db.promised and ns.db.promised[ns.NameKey(ns.PlayerName())] or {} }) do
            for _, e in ipairs(list) do
                if e.raid == was then e.raid, back[e] = r.id, true elseif e.raid == -was then e.raid = -r.id end
            end
        end
        -- What we've looted since didn't know of those kills: the same boss may have died twice.
        for _, d in ipairs(ns.tonight) do
            if d.raid == this.id and d.enc then d.killed = d.killed or ns.KillOf(d.enc, ns.SeenAt(d)) end
        end
        ns.LookAgain(back)
    end
    return true
end

function ns.MinQuality() return ns.db.minQuality or DEFAULT_QUALITY end

-- The instance ID if drops here are recorded: raids, and dungeons too with /nlc dungeons on.
local function Here()
    local name, instanceType, _, _, _, _, _, instanceID = GetInstanceInfo()
    if not Plain(instanceType) or not Plain(instanceID) or type(instanceID) ~= "number" then return nil end
    if instanceType ~= "raid" and not (ns.db.dungeons and instanceType == "party") then return nil end
    if Plain(name) and type(name) == "string" then ns.db.instances[instanceID] = name end
    return instanceID
end
ns.Here = Here

function ns.ItemID(link)
    if not Plain(link) or type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

function ns.ItemName(item)
    return item and item.link and item.link:match("%[(.-)%]") or "?"
end

-- Quality from what the caller knows, else the item cache, else the link's colour (the item
-- may not be cached yet, which is likely for loot nobody has seen before).
local COLOURS = { ["9d9d9d"] = 0, ffffff = 1, ["1eff00"] = 2, ["0070dd"] = 3, a335ee = 4, ff8000 = 5, e6cc80 = 6 }
local function Quality(itemID, link, known)
    if Plain(known) and type(known) == "number" and known >= 0 then return known end
    local q = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
    if Plain(q) and type(q) == "number" then return q end
    local iq = link:match("|cnIQ(%d+):")
    if iq then return tonumber(iq) end
    local hex = link:match("|c%x%x(%x%x%x%x%x%x)")
    return hex and COLOURS[hex:lower()]
end

-- The item's slot ("INVTYPE_HEAD") and armour or weapon type ("Plate"), for the companion's
-- posts. The client answers these for any item ID, loaded or not.
local function Kind(item, itemID)
    if not (C_Item and C_Item.GetItemInfoInstant) then return end
    local _, _, sub, loc = C_Item.GetItemInfoInstant(itemID)
    if Plain(loc) and type(loc) == "string" and loc ~= "" then item.slot = loc end
    if Plain(sub) and type(sub) == "string" and sub ~= "" then item.sub = sub end
end

-- Enchanting materials (a Nexus Crystal, a shard) are what disenchanting a drop gives, and loot
-- chat announces them like a drop: they're never recorded.
local TRADE_GOODS = Enum and Enum.ItemClass and Enum.ItemClass.Tradegoods or 7
local ENCHANTING = 12 -- the subclass, among trade goods
local function Material(itemID)
    if not (C_Item and C_Item.GetItemInfoInstant) then return false end
    local _, _, _, _, _, class, sub = C_Item.GetItemInfoInstant(itemID)
    return Plain(class) and Plain(sub) and class == TRADE_GOODS and sub == ENCHANTING
end

-- Those noted before they were left out are forgotten, unless someone decided how to hand them out.
ns.On("PLAYER_LOGIN", function()
    local db = ns.db
    if not db then return end
    local gone
    for itemID, item in pairs(db.items) do
        if not item.handling and Material(itemID) then
            db.items[itemID] = nil
            gone = gone or {}
            gone[itemID] = true
        end
    end
    if not gone then return end
    local kept = {}
    for _, drop in ipairs(db.drops) do
        if not gone[drop.id] then kept[#kept + 1] = drop end
    end
    db.drops = kept
end)

local function OnBodies(c)
    local all = 0
    for _, n in pairs(c.bodies) do all = all + n end
    return all
end

-- That n copies of an item came from there.
local function CameFrom(item, src, n)
    if not src or n <= 0 then return end
    item.from = item.from or {}
    item.from[src] = (item.from[src] or 0) + n
end

-- Adds a sighting to the list. kind is "window" (n = copies in the window at once), "chat",
-- "roll" or "encounter" (one copy each). body is which one a window's were on: a boss may have several,
-- each with a copy. Returns the item, whether it was new, and the entry added to db.drops if it added one.
local function Record(itemID, link, q, inst, src, killKey, kind, n, body)
    local db = ns.db
    local item = db.items[itemID]
    local new = not item or item.seen == 0 -- an item added unseen (/nlc council <link>) is new to our raids
    if not item then
        item = { first = time(), seen = 0 }
        db.items[itemID] = item
    end
    item.link = link -- the newest link: a name missing at first fills in once the item loads
    item.q = q or item.q
    if not item.slot then Kind(item, itemID) end
    item.last = time()
    item.inst = inst or item.inst
    local added
    if killKey then
        local k = kills[killKey] or {}
        kills[killKey] = k
        local c = k[itemID] or { counted = 0 }
        k[itemID] = c
        if kind == "window" then
            c.bodies = c.bodies or {}
            c.bodies[body or ""] = max(c.bodies[body or ""] or 0, n)
            c.window = OnBodies(c)
        else
            c[kind] = (c[kind] or 0) + 1
        end
        local most = max(c.window or 0, c.chat or 0, c.roll or 0, c.encounter or 0)
        if most > c.counted then
            local add = most - c.counted
            c.counted = most
            item.seen = item.seen + add
            c.guild = c.guild or ns.RaidGuild() -- as the raid was at the drop, whoever leaves after
            added = { id = itemID, at = time(), src = src, inst = inst, n = add, guild = c.guild }
            c.added = c.added or {}
            c.added[#c.added + 1] = added
            db.drops[#db.drops + 1] = added
            dropped[#dropped + 1] = { drop = added, got = 0 }
            CameFrom(item, src, add)
        end
    end
    return item, new, added
end

local function BossName(src)
    local id = src and tonumber(src:match("^e(%d+)$"))
    local e = id and ns.db.encounters[id]
    return e and e.name
end

-- What a boss is called, by its encounter ID.
function ns.EncounterName(id)
    local e = id and ns.db.encounters[id]
    return e and e.name
end

-- Tonight's drops, for the loot windows: those this character has looted, and those others in the raid
-- have seen on bodies we haven't opened (Seen.lua, which also keeps the two together):
-- { id, link, boss, n = copies, at = time(), new = true if first seen, guild = whose raid it was,
-- guid = the corpse, enc = the boss's encounter ID, killed = when that boss died (nil if we can't tell),
-- body = "n<npcID>"|"o<objectID>", own = the copies we've seen ourselves, by = who saw it if we haven't,
-- raid = which raid (ns.ThisRaid), told = the copies the raid has been told of, loose = true if the game
-- never said where it's from, rest = how many others have told of without saying where (also = who): all five Seen.lua,
-- login = which login we last opened it in (a number, going up), first = and the first time (nil: the same),
-- unnamed = { { n, at, key, login, by, seen }, ... }: n of our copies are ones looted without a body, at that time and in
-- that login, that we took to be on this one when we had it open (by = that login, seen = then; key = their row's `at`), seen = when it was really seen, if that isn't `at`, by which awards know it,
-- noted = when we noted our own copies, if somebody else had seen it before, keys = { at, ... }: those of the rows some of
-- its copies were on until the game named its body }.
-- From login on it's this character's list in the saved file (db.tonight), so a /reload in the
-- middle of a raid doesn't empty the window.
ns.tonight = {}

-- A body may have another GUID after each login or /reload (the game scrambles them anew), so what we open may be one
-- from before it, opened again. Within a login, another GUID is another body: a is older than b if we haven't had
-- it open in any login that we've had b open in.
local login = 1
local function Older(a, b) return (a.login or 0) < (b.first or b.login or 0) end
local function OpenAgain(row, now) row.first, row.login = row.first or row.login or 0, now end
local function Own(drop) return drop.own or (drop.by and 0 or drop.n) end

local function RowKey(killKey, body, itemID) return killKey .. ":" .. (body or "") .. ":" .. itemID end

-- The encounter ID a source stands for, and the boss a body or (from 1.8.0's saves, which have no more) a
-- boss's name does.
local function Encounter(src) return src and tonumber(src:match("^e(%d+)$")) or nil end
local function BossOf(body, name)
    local db = ns.db
    if body and (db.bossSources[body] or BODIES[body]) then return db.bossSources[body] or BODIES[body] end
    for id, e in pairs(db.encounters) do
        if name and e.name == name then return id end
    end
end

ns.On("PLAYER_LOGIN", function()
    local db, me = ns.db, ns.NameKey(ns.PlayerName())
    if not db or not me then return end
    local since = ns.NightStart()
    for _, field in ipairs({ "tonight", "nameless" }) do
        local saved = {}
        for key, list in pairs(db[field] or {}) do
            local kept = {}
            for _, drop in ipairs(list) do
                if drop.at >= since then kept[#kept + 1] = drop end
            end
            if #kept > 0 then saved[key] = kept end
        end
        saved[me] = saved[me] or {}
        db[field], ns[field] = saved, saved[me]
    end
    if db.raids and db.raids[me] then
        this = db.raids[me]
        for i = #this.past, 0, -1 do
            local r = this.past[i] or this
            for j = #r.kills, 1, -1 do
                if r.kills[j].at < since then table.remove(r.kills, j) end
            end
            if i > 0 and #r.kills == 0 and (r.left or 0) < since then table.remove(this.past, i) end
        end
    else
        NewRaid()
    end
    -- A corpse opened again is the same drops: neither listed nor counted twice.
    for _, drop in ipairs(ns.nameless) do
        drop.raid, login = drop.raid or this.id, max(login, (drop.login or 0) + 1)
    end
    for _, drop in ipairs(ns.tonight) do
        drop.raid, login = drop.raid or this.id, max(login, (drop.login or 0) + 1)
        drop.own = Own(drop)
        local body = Body(drop.guid)
        drop.body = drop.body or body
        if not drop.enc then -- from 1.8.0, or trash
            drop.enc = BossOf(drop.body, drop.boss)
            drop.boss = drop.boss or ns.EncounterName(drop.enc)
        end
        drop.loose = not drop.enc and not drop.body or nil
        if drop.loose and drop.by and not drop.rest then drop.rest, drop.also = drop.n, drop.by end
        if drop.guid then
            local n = drop.own
            kills[drop.guid] = kills[drop.guid] or {}
            kills[drop.guid][drop.id] = { window = n, bodies = { [body or ""] = n }, counted = n, guild = drop.guild }
            told[RowKey(drop.guid, body, drop.id)] = drop
        end
    end
end)

-- The row of a body we'd opened before this login, if this one (a row or the like) is that body opened again. What
-- we'd seen on it is in the list and in what goes to the bot already, so it counts from there; the copies only
-- others saw don't. Not one of these (but = { [row] = true }).
local function Opened(body, but)
    for _, d in ipairs(ns.tonight) do
        if Own(d) > 0 and not d.by and Older(d, body) and not (but and but[d]) and (d.enc or d.body) and ns.SameDrop(d, body) then return d end
    end
end

-- And those we'd looted without knowing their body: as many of the n copies on this one as may be some of them are, as
-- { { their row, copies }, ... }. (Their entries in db.drops go on saying nothing of where they're from: the bot has
-- them already, and would take the same with a source for others.)
local function Unnamed(body, n)
    local found = {}
    for _, list in ipairs({ ns.tonight, ns.nameless }) do
        for _, u in ipairs(list) do
            local k = not u.enc and not u.body and Older(u, body) and min(Own(u), n) or 0
            if k > 0 and ns.MayBeOn(u, body) then found[#found + 1], n = { u, k }, n - k end
        end
    end
    return found
end
local origin = setmetatable({}, { __mode = "k" }) -- [one of row.unnamed] = the row they were on, in this session
local function Took(row, u, k, by, seen)
    local g = { n = k, at = ns.SeenAt(u), key = u.at, login = u.login or 0, by = by, seen = seen }
    row.unnamed = row.unnamed or {}
    row.unnamed[#row.unnamed + 1], origin[g] = g, u
end

-- They're on its row now: to, if there is one. Each(row, copies) is called for those of each row they were on, and
-- returns the one they're on now.
local function Hidden(body, n, to, Each)
    for _, f in ipairs(Unnamed(body, n)) do
        local u, k = f[1], f[2]
        ns.BodyNamed(u, k, to)
        to = Each(u, k)
        Took(to, u, k, login, time())
    end
    if to then ns.Rehome(to.id, to) end -- (what was given out from those rows)
end

-- n = how many this body shows.
local function SeenBefore(guid, killKey, itemID, src, body, n)
    local key, enc = RowKey(killKey, body, itemID), Encounter(src)
    local row, now = told[key], time()
    if row then OpenAgain(row, login) end
    if not body then return end -- not to be told
    local drop = { id = itemID, raid = this.id, enc = enc, body = body, at = now, killed = enc and ns.KillOf(enc, now), login = login }
    kills[killKey] = kills[killKey] or {}
    local c, again = kills[killKey][itemID], nil
    if not row and killKey == guid then again = Opened(drop) end -- (or else it's of a kill since then)
    if again then
        local had = Own(again)
        row, told[key] = again, again
        OpenAgain(again, login)
        c = { window = had, bodies = { [body] = had }, counted = had, guild = again.guild }
        kills[killKey][itemID] = c
    end
    Hidden(drop, n - (c and c.bodies and c.bodies[body] or 0), row, function(u, k)
        c = c or { counted = 0, guild = u.guild }
        kills[killKey][itemID] = c
        c.bodies = c.bodies or {}
        c.bodies[body], c.counted = (c.bodies[body] or 0) + k, c.counted + k
        c.window = OnBodies(c)
        CameFrom(ns.db.items[itemID] or {}, src, k)
        told[key] = told[key] or ns.AddOwnDrop({ id = itemID, link = u.link, boss = ns.EncounterName(enc), n = k, own = k, at = now,
            new = u.new, guild = u.guild, raid = u.raid, enc = enc, killed = drop.killed, body = body, guid = guid, login = login })
        return told[key]
    end)
end

-- Takes n copies back out of what goes to the bot, from the newest of these entries of db.drops.
local function TakeOff(entries, n)
    for i = #entries, 1, -1 do
        local d = entries[i]
        local off = math.min(n, d.n)
        d.n, n = d.n - off, n - off
        if d.n == 0 then
            table.remove(entries, i)
            for j = #ns.db.drops, 1, -1 do
                if ns.db.drops[j] == d then table.remove(ns.db.drops, j) break end
            end
        end
    end
end

-- We know more than when we had those bodies open: that a boss had died in between (Seen.lua), or that we're back in a
-- raid we'd left (ns.BackInRaid; back = { [row] = true } of what was noted since). A body opened again before we knew
-- that was taken for another raid's: it's the one it was before, as SeenBefore would have said, and counts once. And
-- which copies looted without a name are on which body is worked out anew, for all of them, in the order we opened
-- those: none is taken twice, however often we look, and none that it can't have been. What goes to the bot follows, and
-- which copy each award is of (ns.Rehome).
function ns.LookAgain(back)
    local function Ours(d) return d.raid == this.id and Own(d) > 0 and not d.by end
    local function Nameless(d) return not d.enc and not d.body end
    local lists = { ns.tonight, ns.nameless }

    -- What there's more or less of in db.drops: n copies on this row, seen at that time. Nearest to that, since the same
    -- boss may have died again, or another character had the same.
    local changes = {}
    local function Counts(row, seen, n) if n ~= 0 then changes[#changes + 1] = { row = row, seen = seen, n = n } end end
    local function From(row, n)
        local item = ns.db.items[row.id]
        local from = item and item.from or {}
        local src = row.enc and from["e" .. row.enc] and "e" .. row.enc or row.body
        if from[src] then from[src] = max(from[src] - n, 0) end
    end

    -- Every guess undone: those without a name are without one again.
    local parts = {} -- parts[row] = { { n of its copies, by = the login we first saw those in, seen = when, counted }, ... }
    for _, d in ipairs({ unpack(ns.tonight) }) do
        if Ours(d) and d.body then
            local rest, guesses = Own(d), d.unnamed or {}
            parts[d] = {}
            for _, g in ipairs(guesses) do
                local u = origin[g]
                local there = false
                for _, list in ipairs(lists) do
                    for _, x in ipairs(list) do
                        if x == u or not u and x.id == d.id and x.raid == d.raid and Nameless(x) and ns.SeenAt(x) == g.at and (x.login or 0) == g.login then
                            u, there = x, true
                        end
                    end
                end
                u = u or { id = d.id, link = d.link, n = 0, own = 0, at = g.key, seen = g.key ~= g.at and g.at or nil, login = g.login,
                    raid = d.raid, guild = d.guild }
                if not there then u.n, u.raid, ns.nameless[#ns.nameless + 1] = 0, d.raid, u end
                u.own, rest = Own(u) + g.n, rest - g.n
                parts[d][#parts[d] + 1] = { n = g.n, by = g.by, seen = g.seen, counted = 0 }
            end
            parts[d][#parts[d] + 1] = { n = rest, by = d.first or d.login or 0, seen = ns.NotedAt(d), counted = rest }
            d.unnamed = nil
        end
    end

    -- The bodies opened again.
    for _, row in ipairs({ unpack(ns.tonight) }) do
        local d = back[row] and parts[row] and Opened(row, back)
        if d then
            local most, more = max(Own(d), Own(row)), Own(row) - Own(d)
            table.sort(parts[row], function(x, y) return x.by > y.by end)
            for _, p in ipairs(parts[row]) do
                local n = max(min(p.n, more), 0) -- what it had more of than before; the others we had already
                if n > 0 then parts[d][#parts[d] + 1] = { n = n, by = p.by, seen = p.seen, counted = min(p.counted, n) } end
                more = more - n
                Counts(row, p.seen, min(p.counted, n) - p.counted)
                From(row, p.n - n)
            end
            local c = row.guid and kills[row.guid] and kills[row.guid][row.id]
            if c then c.counted, c.window, c.bodies = most, most, { [row.body] = most } end
            d.own, d.n, d.guid, d.told = most, max(d.n, row.n, most), row.guid, max(d.told or 0, row.told or 0)
            OpenAgain(d, row.login)
            if row.guid then told[RowKey(row.guid, row.body, row.id)] = d end
            ns.RowGone(row, d)
            parts[row] = nil
        end
    end
    ns.MergeDrops()

    -- And the guesses anew.
    local all = {}
    for d, list in pairs(parts) do
        for _, p in ipairs(list) do p.row, all[#all + 1] = d, p end
    end
    table.sort(all, function(x, y)
        if x.by ~= y.by then return x.by < y.by end
        if x.seen ~= y.seen then return x.seen < y.seen end
        if x.row.at ~= y.row.at then return x.row.at < y.row.at end
        return x.row.id < y.row.id
    end)
    for _, p in ipairs(all) do
        local d, n = p.row, p.n
        local body = { id = d.id, raid = d.raid, enc = d.enc, body = d.body, killed = d.killed, at = p.seen, login = p.by }
        for _, f in ipairs(Unnamed(body, p.n)) do
            local u = f[1]
            u.own, n = Own(u) - f[2], n - f[2]
            Took(d, u, f[2], p.by, p.seen)
            ns.RowMoved(u, d)
        end
        Counts(d, p.seen, n - p.counted)
    end
    ns.LevelAll()

    local given = {}
    for _, e in ipairs(ns.db.log) do if e.id and e.drop and e.raid == this.id then given[e.id] = true end end
    for id in pairs(given) do ns.Rehome(id) end

    table.sort(changes, function(x, y) return x.n < y.n end) -- (what's less first)
    for _, c in ipairs(changes) do
        local row, item = c.row, ns.db.items[c.row.id]
        if c.n < 0 then
            local entries, off = {}, {}
            for i, e in ipairs(ns.db.drops) do
                if e.id == row.id and e.src and (e.src == row.body or row.enc and e.src == "e" .. row.enc) then
                    entries[#entries + 1], off[e] = e, { math.abs(e.at - c.seen), i }
                end
            end
            table.sort(entries, function(x, y)
                if off[x][1] ~= off[y][1] then return off[x][1] > off[y][1] end
                return off[x][2] < off[y][2]
            end)
            TakeOff(entries, -c.n)
        elseif item then
            local e = { id = row.id, at = c.seen, src = row.enc and "e" .. row.enc or row.body, inst = item.inst, n = c.n, guild = row.guild }
            ns.db.drops[#ns.db.drops + 1] = e
            dropped[#dropped + 1] = { drop = e, got = 0 }
        end
        if item then item.seen = max(item.seen + c.n, 0) end
    end
end

-- Tells the loot master about a drop, once per kill: how it's handled if that's decided
-- (perhaps before it ever dropped for us), else that it's new to our raids. A later read of
-- the same loot showing more copies (one slot's link wasn't readable at first) adds them to
-- the row, without telling again.
ns.looted = 0 -- how many drops we've looted: the loot master's window opens when it grows
local function Tell(killKey, body, itemID, item, new, src, n, guid)
    local key = RowKey(killKey, body, itemID)
    n = n or 1
    local drop = told[key]
    if drop then
        if n > (drop.own or drop.n) then
            drop.own = n
            ns.SettleDrops(drop)
            if ns.DropsChanged then ns.DropsChanged() end
        end
        return
    end
    local c, enc = kills[killKey] and kills[killKey][itemID], Encounter(src)
    told[key] = ns.AddOwnDrop({ id = itemID, link = item.link, boss = BossName(src), n = n, own = n, at = time(), new = new or nil,
        guild = c and c.guild or ns.RaidGuild(), raid = this.id, enc = enc, killed = enc and ns.KillOf(enc, time()), body = body, guid = guid,
        login = login })
    ns.looted = ns.looted + 1
    if ns.DropsChanged then ns.DropsChanged() end
    if item.handling then
        local how = item.handling == "council" and L["council item"] or L["roll item"]
        if item.note then how = how .. " · " .. item.note end
        ns.Say(("%s: %s"):format(item.link, how))
    elseif new then
        local from = BossName(src) or L["trash"]
        ns.Say((ns.CouncilAll() and L["First time seen: %s from %s. It goes to the council, as every item does (/nlc councilall)."]
            or L["First time seen: %s from %s. New items are rolled; /nlc council makes it a council item from its next drop."]):format(item.link, from))
    end
end

---------------------------------------------------------------------------
-- Kills
---------------------------------------------------------------------------
local function Killed(id, name)
    if not Plain(id) or type(id) ~= "number" then return end
    if kill and kill.id == id and GetTime() - kill.at < 60 then return end -- ENCOUNTER_END and BOSS_KILL both fired
    local inst = Here()
    if not inst then return end
    local e = ns.db.encounters[id] or {}
    ns.db.encounters[id] = e
    if Plain(name) and type(name) == "string" and name ~= "" then e.name = name end
    e.inst = inst
    kill = { id = id, at = GetTime(), key = "k" .. id .. "@" .. floor(GetTime()), inst = inst }
    ns.NoteKill(id, time())
end

ns.On("ENCOUNTER_END", function(id, name, _, _, success)
    if Plain(success) and success == 1 then Killed(id, name) end
end)
ns.On("BOSS_KILL", Killed)

-- The boss killed in the last RECENT seconds, unless we're in another instance by now, recorded
-- or not. Outside any (loot handed out in the city) it's still the last one.
local function RecentKill()
    if not kill or GetTime() - kill.at >= RECENT then return nil end
    local _, instanceType, _, _, _, _, _, inst = GetInstanceInfo()
    if not Plain(instanceType) or not Plain(inst) or instanceType == "none" or inst == kill.inst then return kill end
end

-- The name of the boss killed in the last RECENT seconds, for the loot log.
function ns.RecentBoss()
    local k = RecentKill()
    local e = k and ns.db.encounters[k.id]
    return e and e.name
end

---------------------------------------------------------------------------
-- The loot window
---------------------------------------------------------------------------
-- The source key and kill key for a corpse or chest GUID, and which body it is.
local opened = {} -- [guid] = { src, kill key }: a boss's body opened again long after its kill is still that kill's
local function Source(guid)
    if not Plain(guid) or type(guid) ~= "string" then return nil, nil end
    local src = Body(guid)
    if not src then return nil, guid end
    local body, was = src, opened[guid]
    if was then return was[1], was[2], body end
    local db = ns.db
    local boss = db.bossSources[src] or BODIES[src] or engaged[src]
    local k = RecentKill()
    if not boss and k and not k.claimed then
        local e = db.encounters[k.id]
        if e and not e.src then
            boss, e.src, db.bossSources[src] = k.id, src, k.id
        end
    end
    if not boss then return src, guid, body end
    if k and k.id == boss then
        k.claimed = true
        opened[guid] = { "e" .. boss, k.key }
        return "e" .. boss, k.key, body
    end
    return "e" .. boss, guid, body -- a boss opened long after its kill: the corpse is the kill
end

-- The open loot window: { key, at, inst, provisional = { [itemID] = { n = copies, drops = { db.drops entries }, row } },
-- items = { [itemID] = { on = { [guid] = the most copies a look showed on it }, all = the most in one look } } }.
-- Slots whose source the game doesn't give are kept under one key while the window is open (LOOT_READY and
-- LOOT_OPENED may come on different frames); as many as a later look gives the source of are moved to it. How many
-- are still without one is what's left of all the slots there were, so a look that loses a source again shows
-- nothing new. A new window: LOOT_CLOSED, or should that not come, a read more than WINDOW_SAME seconds after
-- the last or in another instance.
local WINDOW_SAME = 10
local window
local function Window(inst)
    if not window or window.inst ~= inst or GetTime() - window.at > WINDOW_SAME then
        window = { key = "window" .. inst .. "@" .. GetTime(), inst = inst, provisional = {}, items = {} }
    end
    window.at = GetTime()
    return window
end
ns.On("LOOT_CLOSED", function() window = nil end)
ns.On("GROUP_ROSTER_UPDATE", function()
    if IsInGroup and not IsInGroup() then window = nil end
end)

-- An item noted without a source in this window, whose source is known now: its drops, its
-- boss's count and its row move to that source and kill. If that kill had it already (from loot
-- chat, or the corpse opened before), it's the same drop: what was counted twice is taken back.
local function Resolve(w, itemID, src, killKey, body, guid)
    local p = w.provisional[itemID]
    w.provisional[itemID] = nil
    local db = ns.db
    local item = db.items[itemID]
    kills[killKey] = kills[killKey] or {}
    local had, here = kills[killKey][itemID], (kills[w.key] or {})[itemID]
    if here and here.bodies then here.bodies = { [body or ""] = here.bodies[""] } end
    if had and here then
        local most = 0
        for on, n in pairs(here.bodies or {}) do
            had.bodies = had.bodies or {}
            had.bodies[on] = max(had.bodies[on] or 0, n)
        end
        if had.bodies then had.window, here.window = OnBodies(had), nil end
        most = had.window or 0
        for _, kind in ipairs({ "chat", "roll", "encounter" }) do
            local n = max(had[kind] or 0, here[kind] or 0)
            had[kind] = n > 0 and n or nil
            most = max(most, n)
        end
        local twice = had.counted + here.counted - most
        had.counted = most
        item.seen = max(item.seen - twice, 0)
        TakeOff(p.drops, twice)
        had.guild = had.guild or here.guild
        had.added = had.added or {}
        for _, d in ipairs(p.drops) do had.added[#had.added + 1] = d end
    else
        kills[killKey][itemID] = had or here
    end
    local whose = kills[killKey][itemID] and kills[killKey][itemID].guild
    for _, d in ipairs(p.drops) do
        d.guild = whose or d.guild
        if src and not d.src then
            d.src = src
            CameFrom(item, src, d.n)
        end
    end
    if p.row then -- the copies are on that body's row now
        local key, row, enc = RowKey(killKey, body, itemID), nil, Encounter(src)
        ns.BodyNamed(p.row, p.n, told[key], true)
        told[key] = told[key] or ns.AddOwnDrop({ keys = { p.row.at }, noted = p.row.noted, id = itemID, link = p.row.link, boss = BossName(src), n = p.n, own = p.n,
            at = ns.SeenAt(p.row), new = p.row.new, guild = p.row.guild, raid = p.row.raid, enc = enc, killed = enc and ns.KillOf(enc, time()), body = body, guid = guid,
            login = login })
        row = told[key]
        row.guild = whose or row.guild
        ns.RowMoved(p.row, row)
        if ns.DropsChanged then ns.DropsChanged() end
    end
    if kills[w.key] then kills[w.key][itemID] = nil end
    told[RowKey(w.key, nil, itemID)] = nil
end

-- The same for n of its copies, when a body has only so many of them: the others are still without a source.
local function ResolveSome(w, itemID, src, killKey, body, guid, n)
    local p, c = w.provisional[itemID], kills[w.key][itemID]
    local rest = p.n - n
    if rest <= 0 then return Resolve(w, itemID, src, killKey, body, guid) end
    local left = { n = rest, drops = {}, row = p.row }
    local off = rest
    for i = #p.drops, 1, -1 do
        local d = p.drops[i]
        if off >= d.n then
            table.remove(p.drops, i)
            left.drops[#left.drops + 1], off = d, off - d.n
        elseif off > 0 then
            local other = {}
            for k, v in pairs(d) do other[k] = v end
            d.n, other.n, off = d.n - off, off, 0
            ns.db.drops[#ns.db.drops + 1] = other
            dropped[#dropped + 1] = { drop = other, got = 0 }
            left.drops[#left.drops + 1] = other
        end
    end
    p.n, c.window, c.bodies, c.counted, c.added = n, n, { [""] = n }, n, p.drops
    Resolve(w, itemID, src, killKey, body, guid)
    w.provisional[itemID], told[RowKey(w.key, nil, itemID)] = left, p.row
    kills[w.key][itemID] = { window = rest, bodies = { [""] = rest }, counted = rest, guild = c.guild, added = { unpack(left.drops) } }
end

local function ReadLootWindow()
    if not ns.db then return end
    local inst = Here()
    if not inst then return end
    local n = GetNumLootItems()
    if not Plain(n) or type(n) ~= "number" then return end
    local minQ = ns.MinQuality()
    local found = {} -- [guid] = { [itemID] = { link, q, n } }
    for slot = 1, n do
        if GetLootSlotType(slot) == SLOT_ITEM then
            local link = GetLootSlotLink(slot)
            local itemID = ns.ItemID(link)
            local _, _, _, _, quality = GetLootSlotInfo(slot)
            local q = itemID and Quality(itemID, link, quality)
            if q and q >= minQ and not Material(itemID) then
                local guid = GetLootSourceInfo(slot)
                if not Plain(guid) or type(guid) ~= "string" then guid = "?" end
                local list = found[guid] or {}
                found[guid] = list
                local seen = list[itemID] or { link = link, q = q, n = 0 }
                list[itemID] = seen
                seen.n = seen.n + 1
            end
        end
    end
    local w = Window(inst)
    local more, gone = {}, {} -- [guid] = { [itemID] = copies this look is the first to show on it }; [itemID] = without a source before, but not now
    local all = {}
    for guid, list in pairs(found) do
        more[guid] = {}
        for itemID, seen in pairs(list) do
            local slots = w.items[itemID] or { on = {}, all = 0 }
            w.items[itemID], all[itemID] = slots, (all[itemID] or 0) + seen.n
            if guid ~= "?" then
                more[guid][itemID] = max(seen.n - (slots.on[guid] or 0), 0)
                slots.on[guid] = max(slots.on[guid] or 0, seen.n)
            end
        end
    end
    for itemID, n in pairs(all) do
        local slots, p = w.items[itemID], w.provisional[itemID]
        slots.all, slots.left = max(slots.all, n), 0
        for _, on in pairs(slots.on) do slots.left = slots.left + on end
        slots.left = max(slots.all - slots.left, 0)
        gone[itemID] = p and max(p.n - slots.left, 0) or 0
    end
    local function Note(guid, itemID, seen, src, killKey, body, n)
        local item, new, added = Record(itemID, seen.link, seen.q, inst, src, killKey, "window", n, body)
        Tell(killKey, body, itemID, item, new, src, n, guid)
        return added, told[RowKey(killKey, body, itemID)]
    end
    for guid, list in pairs(found) do
        local src, killKey, body
        if guid ~= "?" then src, killKey, body = Source(guid) end
        for itemID, seen in pairs(killKey and list or {}) do
            SeenBefore(guid, killKey, itemID, src, body, seen.n)
            local moved = math.min(more[guid][itemID], gone[itemID])
            if moved > 0 then
                gone[itemID] = gone[itemID] - moved
                ResolveSome(w, itemID, src, killKey, body, guid, moved)
            end
            local _, row = Note(guid, itemID, seen, src, killKey, body, seen.n)
            if row then row.guid, row.body, row.enc = guid, body, row.enc or Encounter(src) end
        end
    end
    for itemID, slots in pairs(w.items) do
        local seen, p = found["?"] and found["?"][itemID], w.provisional[itemID]
        -- (One whose slot doesn't show any more still has a row, when the row it had went to a body with another copy.)
        if slots.left > 0 and (seen or p and not p.row) then
            local added, row = Note(nil, itemID, seen or ns.db.items[itemID], nil, w.key, nil, slots.left)
            p = p or { drops = {} }
            w.provisional[itemID] = p
            if added then p.drops[#p.drops + 1] = added end
            p.n, p.row = slots.left, row
        end
    end
    ns.ShareDrops() -- with the rest of the raid
end
ns.On("LOOT_READY", ReadLootWindow)
ns.On("LOOT_OPENED", ReadLootWindow)

---------------------------------------------------------------------------
-- Chat, roll windows and encounter loot
---------------------------------------------------------------------------
-- "%s receives loot: %s." and friends, as Lua patterns, from the client's own text so any
-- language works. Only receipts count: group loot also prints a line per roll and choice.
local function Pattern(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("%%%d%$", "%%")                    -- "%1$s" -> "%s"
    text = text:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1") -- escape magic characters ("%" stays)
    text = text:gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
    return "^" .. text .. "$"
end
local RECEIPTS
local function Receipts()
    if not RECEIPTS then
        RECEIPTS = {}
        for _, name in ipairs({ "LOOT_ITEM", "LOOT_ITEM_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_SELF_MULTIPLE" }) do
            RECEIPTS[#RECEIPTS + 1] = Pattern(_G[name])
        end
    end
    return RECEIPTS
end
ns.ChatPattern = Pattern

-- A drop seen without its corpse: the recent kill's, if the item is new (or added unseen,
-- like a decision from Discord before it ever dropped) or known to come from that boss;
-- otherwise just noted.
local function Sighting(link, kind, knownQuality, encounterID)
    if not ns.db then return end
    local inst = Here()
    local itemID = ns.ItemID(link)
    if not inst or not itemID then return end
    local q = Quality(itemID, link, knownQuality)
    if not q or q < ns.MinQuality() or Material(itemID) then return end
    local k = RecentKill()
    local src, killKey
    if encounterID then
        src = "e" .. encounterID
        killKey = (k and k.id == encounterID) and k.key or ("k" .. encounterID .. "@late" .. this.id .. "@" .. inst)
    elseif k then
        local item = ns.db.items[itemID]
        if not item or item.seen == 0 or (item.from and item.from["e" .. k.id]) then src, killKey = "e" .. k.id, k.key end
    end
    Record(itemID, link, q, inst, src, killKey, kind)
    return itemID, inst
end

-- Whose raid a received item dropped in: that of the oldest copy seen in this raid that nobody has
-- received yet (people may have left since), else the raid's now.
local function DropGuild(itemID, inst)
    for _, e in ipairs(dropped) do
        local d = e.drop
        if d.id == itemID and d.inst == inst and e.got < d.n then
            e.got = e.got + 1
            return d.guild or ns.RaidGuild()
        end
    end
    return ns.RaidGuild()
end

-- Who received a drop, for the bot's loot history: under master loot, whoever it was handed to.
-- who is the line's name, nil for our own ("You receive loot").
local function Got(itemID, inst, who)
    local m = not who and { name = ns.PlayerName(), unit = "player" } or ns.GroupMember(who) or { name = who }
    if not m.name then return end
    local class
    if m.unit and UnitClass then
        local _, c = UnitClass(m.unit)
        class = Plain(c) and type(c) == "string" and c or nil
    end
    local got = ns.db.got
    got[#got + 1] = { id = itemID, who = m.name, class = class, at = time(), inst = inst, guild = DropGuild(itemID, inst) }
    if ns.DropsChanged then ns.DropsChanged() end
end

ns.On("CHAT_MSG_LOOT", function(text)
    if not Plain(text) or type(text) ~= "string" then return end
    for _, p in ipairs(Receipts()) do
        local a, b = text:match(p)
        if a then
            local itemID, inst = Sighting(text:match("|c.-|H.-|h.-|h|r") or text, "chat")
            if itemID then
                -- The name and the item, in either order (a language may put the item first).
                local who
                if not ns.ItemID(a) then who = a elseif b and not tonumber(b) and not ns.ItemID(b) then who = b end
                Got(itemID, inst, who)
            end
            return
        end
    end
end)

ns.On("START_LOOT_ROLL", function(rollID)
    if not Plain(rollID) or not GetLootRollItemLink then return end
    local link = GetLootRollItemLink(rollID)
    local _, _, _, quality = GetLootRollItemInfo(rollID)
    if Plain(link) then Sighting(link, "roll", quality) end
end)

ns.On("ENCOUNTER_LOOT_RECEIVED", function(encounterID, _, link)
    if Plain(encounterID) and type(encounterID) == "number" and Plain(link) then
        Sighting(link, "encounter", nil, encounterID)
    end
end)

---------------------------------------------------------------------------
-- The list, and deciding how items are handled
---------------------------------------------------------------------------
-- Finds a listed item from a command's text: a shift-clicked link, an item ID, or the start
-- of an item's name (the longest listed name the text starts with). Returns the item ID,
-- the item and the rest of the text.
function ns.FindItem(text)
    local items = ns.db.items
    local id, rest = text:match("^|c.-|Hitem:(%d+).-|h|r%s*(.*)$")
    if not id then id, rest = text:match("^(%d+)%s*(.*)$") end
    if id then
        id = tonumber(id)
        return id, items[id], rest
    end
    local lower, best, bestLen = text:lower(), nil, 0
    for itemID, item in pairs(items) do
        local name = ns.ItemName(item):lower()
        local after = lower:sub(#name + 1, #name + 1)
        if #name > bestLen and lower:sub(1, #name) == name and (after == "" or after == " ") then
            best, bestLen = itemID, #name
        end
    end
    if best then return best, items[best], (text:sub(bestLen + 1):gsub("^%s+", "")) end
end

-- Most loot will be known from other guilds' kills and the community's lists before it drops
-- for us, so it can be decided in advance: a link or an item ID adds an item we haven't seen
-- (seen = 0). Given an ID the game hasn't loaded yet, the link fills in when it arrives.
local waiting = {} -- [itemID] = true while the game loads an added item

-- Placeholder links ("item:18000", or "item:18000 [Name]" when the name is known from
-- Discord) have no "|H"; the real link replaces them once the game has the item.
local function LoadLink(id)
    local item = ns.db.items[id]
    if not item or item.link:find("|H", 1, true) then return true end
    local GetInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
    if not GetInfo then return true end
    local _, link, q = GetInfo(id)
    if not Plain(link) or type(link) ~= "string" then return false end
    item.link = link
    if Plain(q) and type(q) == "number" then item.q = q end
    return true
end

ns.On("GET_ITEM_INFO_RECEIVED", function(id)
    if Plain(id) and waiting[id] and ns.db and LoadLink(id) then waiting[id] = nil end
end)

-- Adds an item we haven't seen drop (seen = 0) and returns it. name, if known, shows until
-- the game loads the item.
function ns.AddUnseen(id, link, name)
    local item = { first = time(), seen = 0, link = link or ("item:" .. id .. (name and " [" .. name .. "]" or "")) }
    if link then item.q = Quality(id, link) end
    Kind(item, id)
    ns.db.items[id] = item
    if not link and not LoadLink(id) then
        waiting[id] = true
        if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    end
    return item
end

-- Like ns.FindItem, but a link or an item ID not in the list is added to it.
local function FindOrAdd(text)
    local id, item, rest = ns.FindItem(text)
    if item or not id then return id, item, rest end
    item = ns.AddUnseen(id, text:match("^|c.-|h|r"))
    ns.Say(L["Added %s to the list (not seen in our raids yet)."]:format(item.link))
    return id, item, rest
end

local function Decide(handling)
    return function(text)
        local id, item, rest = FindOrAdd(text)
        if not item then
            ns.Say(L["Not in the list: %s. Shift-click the item, or use its ID or name."]:format(text))
            return
        end
        item.handling = handling
        if rest ~= "" then item.note = rest end
        if handling == "council" then
            ns.Say(L["%s is a council item."]:format(item.link))
        elseif handling == "roll" then
            ns.Say(L["%s is a roll item."]:format(item.link))
        else
            ns.Say(L["%s: not decided."]:format(item.link))
        end
    end
end

-- The list as lines, grouped by where items come from: bosses by instance and name, then
-- items with no known boss, then items decided before we've seen them drop. filter keeps
-- items whose name contains it.
function ns.LootLines(filter)
    local db = ns.db
    filter = filter and filter ~= "" and filter:lower() or nil
    local groups, order = {}, {}
    for itemID, item in pairs(db.items) do
        if not filter or ns.ItemName(item):lower():find(filter, 1, true) then
            local best, bestN = nil, 0
            for src, n in pairs(item.from or {}) do
                if src:find("^e") and n > bestN then best, bestN = src, n end
            end
            local key = best or (item.seen == 0 and "unseen") or "trash"
            if not groups[key] then
                groups[key] = {}
                order[#order + 1] = key
            end
            local g = groups[key]
            g[#g + 1] = item
        end
    end
    local function Label(key)
        if key == "trash" then return L["No known boss"] end
        if key == "unseen" then return L["Not seen in our raids yet"] end
        local e = db.encounters[tonumber(key:sub(2))] or {}
        local inst = e.inst and db.instances[e.inst]
        return (inst and inst .. " · " or "") .. (e.name or key)
    end
    local LAST = { trash = 1, unseen = 2 } -- bosses first, by name
    sort(order, function(a, b)
        if LAST[a] or LAST[b] then return (LAST[a] or 0) < (LAST[b] or 0) end
        return Label(a) < Label(b)
    end)
    local lines = {}
    for _, key in ipairs(order) do
        lines[#lines + 1] = ns.GOLD .. Label(key) .. "|r"
        local g = groups[key]
        sort(g, function(a, b)
            if (a.q or 0) ~= (b.q or 0) then return (a.q or 0) > (b.q or 0) end
            return ns.ItemName(a) < ns.ItemName(b)
        end)
        for _, item in ipairs(g) do
            local parts = { "  " .. item.link, "×" .. item.seen }
            if item.handling == "council" then parts[#parts + 1] = L["council"]
            elseif item.handling == "roll" then parts[#parts + 1] = L["roll"] end
            if item.note then parts[#parts + 1] = item.note end
            lines[#lines + 1] = concat(parts, " · ")
        end
    end
    return lines
end

ns.Command("loot", function(filter)
    local lines = ns.LootLines(filter)
    if #lines == 0 then
        ns.Say(filter ~= "" and L["No listed item matches \"%s\"."]:format(filter) or L["No raid drops seen yet."])
        return
    end
    ns.Say(L["raid drops seen:"])
    for _, line in ipairs(lines) do print(line) end
end, L["[text]: list every raid drop seen, by boss"])

ns.Command("council", Decide("council"), L["<item> [note]: make it a council item"])
ns.Command("roll", Decide("roll"), L["<item> [note]: make it a roll item"])
ns.Command("undecided", Decide(nil), L["<item>: neither"])

ns.Command("note", function(text)
    local _, item, rest = FindOrAdd(text)
    if not item then
        ns.Say(L["Not in the list: %s. Shift-click the item, or use its ID or name."]:format(text))
        return
    end
    item.note = rest ~= "" and rest or nil
    ns.Say(item.note and L["Note for %s: %s"]:format(item.link, item.note) or L["Note for %s removed."]:format(item.link))
end, L["<item> [text]: a note shown when it drops, e.g. Hunter priority"])

ns.Command("forget", function(text)
    local id, item = ns.FindItem(text)
    if not item then
        ns.Say(L["Not in the list: %s. Shift-click the item, or use its ID or name."]:format(text))
        return
    end
    ns.db.items[id] = nil
    ns.Say(L["Removed %s from the list."]:format(item.link))
end, L["<item>: remove it from the list"])

ns.Command("quality", function(text)
    local q = tonumber(text)
    if q and q >= 0 and q <= 5 and q == floor(q) then
        ns.db.minQuality = q ~= DEFAULT_QUALITY and q or nil
    end
    local name = _G["ITEM_QUALITY" .. ns.MinQuality() .. "_DESC"] or tostring(ns.MinQuality())
    ns.Say(L["Recording drops of quality %d (%s) and up."]:format(ns.MinQuality(), name))
end, L["[0-5]: lowest quality recorded (3 = rare, 4 = epic)"])

ns.Command("dungeons", function(text)
    text = text:lower()
    if text == "on" then ns.db.dungeons = true elseif text == "off" then ns.db.dungeons = nil end
    ns.Say(ns.db.dungeons and L["Recording drops in raids and dungeons."] or L["Recording drops in raids only."])
end, L["on|off: record dungeon drops too (for trying it out)"])
