-- The loot log, shared between our addons in the raid. Every award the loot master makes, and
-- every one taken back, goes to everyone in the raid who has the addon and is in the same guild,
-- so any officer's companion app can send the whole night to Discord, and whoever takes over the
-- loot knows who has won tonight. Discord's decisions go the other way: from an officer whose
-- companion app fetched newer ones to whoever runs the loot. (The winner's bid goes with a
-- council award, as it does in Discord's #loot-log; nobody else's bid does.)
--
-- All of it is raid-wide (ns.SendLater, Comms.lua) and nothing that decides loot waits for it:
--   LA  guild, id, link, who, class, at, how, roll, note, inst, boss, nms, nos, tags, by, and from 1.9 on
--       the drop it's of (enc, body, seconds since it was seen, seconds since the boss died: ns.SourceFields,
--       Seen.lua) and whether it's of the raid it's sent in (1), of another one (0: it's for the log, and says
--       nothing about this raid's drops) or the sender can't say (""): an award
--   LU  guild, id, who, at: one taken back
--   LH  guild, wants, has, "id:at,id:at...", version, "id:at,id:at...": hello: the decisions we've
--       applied (empty if we've no use for any), the ones our companion app fetched, tonight's awards we
--       know of, our version (1.0 on; guild is empty outside one), and the awards we've only been told
--       of in an E, which may have been taken back while we were gone (1.9 on)
--   LW  who is there? Everyone answers with a hello (1.0 on)
--   LD  guild, at, "18000cWarlock priority", "16866r", "17109n"...: decisions
--
-- Raiders from other guilds have no part in the log, but their windows show who has what (RaidLoot.lua):
-- they go by the E at the end of each roll or council, which names the award and (1.9 on) the drop it's
-- of (sid, who, id, at, and the drop's four fields as in LA; sid 0 for one without a roll), and by
--   U   id, who, at: that award was taken back (1.9 on). At once, and to everyone.
-- After a hello from one of them, the E of each award they lack is said again.
--
-- A hello is said on entering a raid and after each loading screen. Whoever may run the loot sends
-- what it lacks; they wait a moment first, each a different one, and leave out what somebody else
-- has sent meanwhile. So someone who was disconnected catches up, and a loot master whose game
-- crashed gets their own awards back.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local type, ipairs, pairs, time, date, tonumber, concat = type, ipairs, pairs, time, date, tonumber, table.concat
local random, abs = math.random, math.abs
local Plain = ns.Plain

local TONIGHT = 12 * 3600    -- how far back a hello asks and is answered
local OLDEST = 24 * 3600     -- an award from longer ago isn't taken
local AHEAD = 3600           -- how far another PC's clock may be ahead of ours
local NAMED = 3600           -- how far an award's time may be from when we were told its winner's name (NamedWinner)
local HELLO_EVERY = 60       -- seconds between two of our hellos
local TEXT_MAX = 400         -- bytes of any one field
local HOW = { ms = true, ms2 = true, os = true, council = true, de = true, open = true }
local HANDLING = { council = "c", roll = "r", none = "n" }
local UNPACKED = { c = "council", r = "roll", n = "none" }

local heard = {} -- [what] = when it last went over the raid: an award, one taken back, decisions

local function MyGuild()
    if not GetGuildInfo then return nil end
    local guild = GetGuildInfo("player")
    return Plain(guild) and type(guild) == "string" and guild ~= "" and guild or nil
end

-- Sharing is for our own guild's raiders, and never from the preview: the message names our
-- guild, and the game says its sender is in it (a leader or assistant from another guild could
-- write our guild's name in a message).
local function Ours(guild, m)
    if ns.previewing or not ns.db or guild == nil or guild ~= MyGuild() then return false end
    if not m or m.unit == "player" then return true end
    if not m.unit or not GetGuildInfo then return false end
    local theirs = GetGuildInfo(m.unit)
    return Plain(theirs) and theirs == guild
end

local function Key(id, who, at) return id .. "|" .. (ns.NameKey(who) or "") .. "|" .. at end
-- The same of an award in the loot log or one of ns.PromisedAwards(): the first it had, if its winner's name came
-- before its time did (first = [its own] = that one).
local first = {}
function ns.AwardKey(e)
    local key = e.key or Key(e.id, e.who, e.at)
    return first[key] or key
end
local function InTime(at, oldest)
    local now = time()
    return at and at >= now - oldest and at <= now + AHEAD
end

local function Find(list, key)
    for i = #list, 1, -1 do
        local e = list[i]
        if e.id and Key(e.id, e.who, e.at) == key then return i end
    end
end

local function Refresh()
    if ns.DropsChanged then ns.DropsChanged() end
end

---------------------------------------------------------------------------
-- Awards
---------------------------------------------------------------------------
local function SendAward(guild, e)
    ns.SendLater("LA" .. Key(e.id, e.who, e.at), "LA", function()
        local enc, body, age, since = ns.SourceFields(ns.AwardSource(e))
        return guild, e.id, e.link, e.who, e.class, e.at, e.how, e.roll, e.note, e.inst, e.boss, e.nms, e.nos, e.tags,
            e.by or ns.PlayerName(), enc, body, age, since, ns.RaidMark(e)
    end)
end

-- That this is awarded, at once and to everyone, at the end of its roll or council (sid) or without one (0):
-- the award itself is queued, and until it has come that copy is taken. One of an earlier raid's isn't this
-- raid's business, but a roll or council has to end.
function ns.SayAward(sid, e)
    if sid == 0 and not ns.MayBeOf(e, ns.ThisRaid()) then return end
    ns.Broadcast("E", sid, e.who, e.id, e.at, ns.SourceFields(ns.AwardSource(e)))
end

local function SendUndo(guild, e)
    ns.SendLater("LU" .. Key(e.id, e.who, e.at), "LU", guild, e.id, e.who, e.at)
end

function ns.ShareAward(e)
    local guild = MyGuild()
    if guild and e.id then SendAward(guild, e) end
end

-- That an award was taken back, for those who only have its E.
local function SendTakenBack(e)
    ns.SendInRaid("U" .. Key(e.id, e.who, e.at), "U", e.id, e.who, e.at)
end

-- The entry of db.undone for an award: what the bot takes it back by, and for the raiders' window (RaidLoot.lua)
-- its raid, and since and until when, by our clock, the winner may have received it.
function ns.Undone(e)
    local src = ns.AwardSource(e)
    return { id = e.id, who = e.who, at = e.at, raid = e.raid, since = src and src.at or e.heard or e.at, gone = time() }
end

function ns.ShareUndo(e)
    local key = Key(e.id, e.who, e.at)
    ns.DropLater("E" .. key) -- nobody needs to hear of it any more
    if ns.MayBeOf(e, ns.ThisRaid()) and not ns.Broadcast("U", e.id, e.who, e.at) then SendTakenBack(e) end
    local guild = MyGuild()
    if not guild then return end
    ns.DropLater("LA" .. key)
    SendUndo(guild, e)
end

-- What another loot master's addon has said it awarded (in its E, Rolls.lua and Council.lua) and the
-- award itself hasn't come for yet: { id, who, at = when we heard, key, raid, src, gone }. The award is queued
-- behind other messages and may take minutes, and that copy isn't anyone else's to hand out meanwhile. It
-- goes when the award comes. In another guild's raid that never does, so they're kept over a /reload, for
-- the night. One taken back is kept as well (gone = when), or an E that was late would bring it back.
-- Until 1.0.1 a council's end gave its winner's name alone: named = true, and it has a key no award has
-- (NamedWinner), until something comes that says which award that was.
local promised = {}
ns.On("PLAYER_LOGIN", function()
    local me = ns.NameKey(ns.PlayerName())
    if not me then return end
    local since = ns.NightStart()
    ns.db.promised = ns.db.promised or {}
    for _, p in ipairs(ns.db.promised[me] or {}) do
        if p.at >= since then promised[#promised + 1] = p end
    end
    ns.db.promised[me] = promised
end)
function ns.PromisedAwards()
    local out = {}
    for _, p in ipairs(ns.previewing and {} or promised) do
        if not p.gone then out[#out + 1] = p end
    end
    return out
end

-- This raid's awards that were taken back, by everything we've been told, each once: { id, who, since, till },
-- the times it stood by our clock.
function ns.TakenBack()
    local out, seen = {}, {}
    local function Add(u, key, since)
        if not (u.raid and ns.InRaid(u.raid) and u.gone and since) or seen[key] then return end
        seen[key] = true
        out[#out + 1] = { id = u.id, who = u.who, since = since, till = u.gone }
    end
    for _, p in ipairs(ns.previewing and {} or promised) do Add(p, p.key, p.src and p.src.at or p.at) end
    for _, u in ipairs(ns.db.undone) do Add(u, Key(u.id, u.who, u.at), u.since) end
    return out
end

-- The time an award has by its loot master's clock (nil: we only have its winner's name).
function ns.MadeAt(e)
    if not e.key then return e.at end
    return not e.named and tonumber(e.key:match("(%d+)$")) or nil
end

-- When the award of this ns.AwardKey was taken back, by our clock (nil: it wasn't, or we weren't told); its own time
-- (ns.MadeAt); and true if we only know from a message that was queued: what came in its place may have been told
-- of before.
function ns.TakenBackAt(key)
    for _, p in ipairs(ns.previewing and {} or promised) do
        if p.gone and ns.AwardKey(p) == key then return p.gone, ns.MadeAt(p) end
    end
    for _, u in ipairs(ns.db.undone) do
        if u.id and u.gone and ns.AwardKey(u) == key then return u.gone, u.at, u.queued end
    end
end

-- Whether one of those is this very award: its item, winner and time (by its loot master's clock).
function ns.AwardPromised(id, who, at)
    if not id then return false end
    local key = Key(id, who, at)
    for _, p in ipairs(ns.previewing and {} or promised) do -- one taken back had that time too
        if p.key == key then return true end
    end
    return false
end

-- What we'd heard of an award, if we had: by its key, or else by its winner's name alone, if that isn't of an
-- award we have already. The nearest in time, as the same raider may win two; and from now on it's this one's.
-- One of this raid's, unless the award is said to be of another (elsewhere): then not one of this raid's.
local function Promise(key, id, who, at, elsewhere)
    for _, p in ipairs(promised) do if p.key == key then return p end end
    if Find(ns.db.log, key) or Find(ns.db.undone, key) then return end
    local best
    for _, p in ipairs(promised) do
        if p.named and not p.gone and p.id == id and ns.NameKey(p.who) == ns.NameKey(who) and abs(p.at - at) <= NAMED
            and (not p.raid or ns.InRaid(p.raid)) == not elsewhere and (not best or abs(p.at - at) < abs(best.at - at)) then
            best = p
        end
    end
    if best then first[key], best.key, best.named = best.key, key, nil end
    return best
end

-- The same, and it's no longer waited for. The windows are only to look again (Refresh) once what comes in its
-- place is there: in between, nobody would have that copy.
local function Settled(key, id, who, at, elsewhere)
    local p = Promise(key, id, who, at, elsewhere)
    if not p or p.gone then return end
    for i, other in ipairs(promised) do
        if other == p then table.remove(promised, i) break end
    end
    return p
end

local function Text(s) return s ~= nil and s ~= "" and #s <= TEXT_MAX and s or nil end

ns.OnMessage("LA", function(m, guild, id, link, who, class, at, how, roll, note, inst, boss, nms, nos, tags, by, enc, body, age, since, here)
    if not Ours(guild, m) or not ns.MayRunLoot(m.unit) then return end
    id, at, who = tonumber(id), tonumber(at), Text(who)
    if not id or not who or not HOW[how] or not InTime(at, OLDEST) then return end
    local key = Key(id, who, at)
    heard["LA" .. key] = time()
    local p, raid = Settled(key, id, who, at, here == "0"), ns.ThisRaid()
    if m.unit ~= "player" then ns.DropLater("LA" .. key) end
    local log, src = ns.db.log, ns.SourceOf(enc, body, age, since)
    local i = Find(log, key)
    if i or Find(ns.db.undone, key) then
        local e = i and log[i]
        local better = e and e.by and ns.BetterSource(e.src, src)
        if better and better ~= e.src then e.src = better elseif not p then return end
        Refresh()
        return
    end
    p = p or {}
    by = Text(by) or m.name
    if ns.NameKey(by) == ns.NameKey(ns.PlayerName()) then by = nil end -- our own, lost in a crash
    local n = #log
    while n > 0 and log[n].at > at do n = n - 1 end -- the log is in time order
    table.insert(log, n + 1, { id = id, link = Text(link), who = who, class = Text(class), at = at, how = how,
        roll = tonumber(roll), note = Text(note), inst = Text(inst), boss = Text(boss), nms = tonumber(nms),
        nos = tonumber(nos), tags = Text(tags), by = by, heard = by and p.at, raid = p.raid or here == "1" and raid or here == "0" and -raid or nil,
        src = ns.BetterSource(p.src, src) })
    Refresh()
end)

-- Takes an award out of our log, or keeps it from getting there. queued = we've only been told in the message's
-- turn, so what has come in its place may have been told of before.
local function TakeOut(key, id, who, at, queued)
    local p = Settled(key, id, who, at)
    ns.DropLater("LA" .. key)
    local undone, i = ns.db.undone, Find(ns.db.log, key)
    local e = i and table.remove(ns.db.log, i) or { id = id, who = who, at = at, raid = p and p.raid, heard = p and p.at, src = p and p.src }
    if not Find(undone, key) then
        local u = ns.Undone(e)
        u.queued = queued
        undone[#undone + 1] = u
    end
    if i or p then Refresh() end -- now that it's known to be undone, loot chat about it doesn't count either
end

ns.OnMessage("LU", function(m, guild, id, who, at)
    if not Ours(guild, m) or not ns.MayRunLoot(m.unit) then return end
    id, at, who = tonumber(id), tonumber(at), Text(who)
    if not id or not who or not InTime(at, OLDEST) then return end
    local key = Key(id, who, at)
    heard["LU" .. key] = time()
    if m.unit ~= "player" then ns.DropLater("LU" .. key) end
    TakeOut(key, id, who, at, heard["U" .. key] == nil or nil)
end)

ns.OnMessage("U", function(m, id, who, at)
    id, at, who = tonumber(id), tonumber(at), Text(who)
    if ns.previewing or not ns.db or not id or not who or not InTime(at, OLDEST) or not ns.MayRunLoot(m.unit) then return end
    local key = Key(id, who, at)
    heard["U" .. key] = time()
    if m.unit == "player" or m.key == ns.NameKey(ns.PlayerName()) then return end
    ns.DropLater("U" .. key)
    ns.DropLater("E" .. key)
    -- From one of our guild it's as good as the LU still on its way: until that comes, nobody has this copy.
    if Ours(MyGuild(), m) then return TakeOut(key, id, who, at) end
    local p = Promise(key, id, who, at)
    if not p then
        promised[#promised + 1] = { id = id, who = who, at = time(), key = key, gone = time() }
    elseif not p.gone then
        p.gone = time()
        Refresh()
    end
end)

-- We've been told of an award that's here already: when, that it's of this raid, and perhaps which drop's.
local function Heard(e, src)
    if not e.heard then e.heard, e.raid = time(), e.raid and e.raid > 0 and e.raid or ns.ThisRaid() end
    e.src = ns.BetterSource(e.src, src)
    Refresh()
end

ns.OnMessage("E", function(m, sid, winner, id, at, enc, body, age, since)
    winner, id, at = Text(winner), tonumber(id), tonumber(at)
    if ns.previewing or not ns.db or not winner or not id or not at or not ns.MayRunLoot(m.unit) then return end -- called off, or an older addon
    local key = Key(id, winner, at)
    heard["E" .. key] = time()
    if m.unit == "player" or m.key == ns.NameKey(ns.PlayerName()) then return end
    local i, src = Find(ns.db.log, key), ns.SourceOf(enc, body, age, since)
    if i then -- the award was here first
        local e = ns.db.log[i]
        if e.by and (not e.heard or ns.BetterSource(e.src, src) ~= e.src) then Heard(e, src) end
        return
    end
    if Find(ns.db.undone, key) then return end
    local p
    for _, q in ipairs(promised) do if q.key == key then p = q end end
    -- Said again without its roll or council (0), it may be one we only had the winner's name of.
    p = p or tonumber(sid) == 0 and Promise(key, id, winner, at)
    if p then
        local better = ns.BetterSource(p.src, src)
        if better == p.src then return end
        p.src = better
    else
        promised[#promised + 1] = { id = id, who = winner, at = time(), key = key, raid = ns.ThisRaid(), src = src }
    end
    Refresh()
end)

-- A council's end that only gave its winner's name (RaidLoot.lua knows what it was for, and since when): it's the
-- award that came just before it, or one still to come. Returns its ns.AwardKey.
function ns.NamedWinner(id, who, since)
    local now, name = time(), ns.NameKey(who)
    local key = Key(id, "?" .. who, now)
    if ns.previewing or not ns.db then return key end
    for i = #ns.db.log, 1, -1 do
        local e = ns.db.log[i]
        if e.at < now - NAMED then break end
        if e.id == id and e.by and not e.heard and ns.NameKey(e.who) == name and ns.MayBeOf(e, ns.ThisRaid())
            and (heard["LA" .. Key(id, e.who, e.at)] or 0) >= since then
            Heard(e)
            return ns.AwardKey(e)
        end
    end
    promised[#promised + 1] = { id = id, who = who, at = now, key = key, named = true, raid = ns.ThisRaid() }
    Refresh()
    return key
end

---------------------------------------------------------------------------
-- Decisions
---------------------------------------------------------------------------
-- What our own companion app wrote, if it did.
local function Fetched()
    local d = NoctisLootDecisions
    if type(d) == "table" and type(d.at) == "number" and type(d.items) == "table" then return d end
end

-- Whoever starts the rolls and votes on them has a use for the decisions; raiders' lists stay as
-- they are.
local function WantsDecisions()
    return ns.RunsLoot("player") or ns.IsGuildOfficer()
end

-- Decisions count from whoever may run the loot, and from the guild's officers: its guild master,
-- or a rank with "officer" in its name.
local function MayDecide(unit)
    if ns.RunsLoot(unit) then return true end
    local guild, rank, index = GetGuildInfo(unit)
    if not Plain(guild) or guild ~= MyGuild() then return false end
    return Plain(index) and index == 0 or Plain(rank) and type(rank) == "string" and rank:lower():find("officer", 1, true) ~= nil
end

local function SendDecisions(guild, d)
    local items = {}
    for id, dec in pairs(d.items) do
        local how = type(id) == "number" and type(dec) == "table" and HANDLING[dec.h]
        if how then items[#items + 1] = id .. how .. (how ~= "n" and type(dec.note) == "string" and dec.note or "") end
    end
    table.sort(items)
    ns.SendLater("LD" .. d.at, "LD", guild, d.at, unpack(items))
end

ns.OnMessage("LD", function(m, guild, at, ...)
    at = tonumber(at)
    if not Ours(guild, m) or not at or at > time() + AHEAD or m.unit == "player" or not MayDecide(m.unit) then return end
    heard["LD" .. at] = time()
    ns.DropLater("LD" .. at)
    if not WantsDecisions() then return end
    local items = {}
    for _, field in ipairs({ ... }) do
        local id, how, note = field:match("^(%d+)([crn])(.*)$")
        if id then items[tonumber(id)] = { h = UNPACKED[how], note = Text(note) } end
    end
    local council, roll = ns.ApplyDecisions({ at = at, items = items })
    if not council then return end
    ns.Say(L["Decisions from %s, sent by %s: %d council, %d roll."]:format(date("%d %b, %H:%M", at), m.name, council, roll))
    Refresh()
end)

---------------------------------------------------------------------------
-- Hello
---------------------------------------------------------------------------
local helloAt, helloDue, saidWanting

---------------------------------------------------------------------------
-- Who has the addon (/nlc who, the loot master's window)
---------------------------------------------------------------------------
local present = {}   -- [name key] = version ("" from 0.1.8, which sends none), heard in this raid
local askedAt, answeredAt
local ASK_EVERY = 10 -- seconds between two of our questions
local ANSWER_EVERY = 15

-- Our version, from the .toc.
function ns.AddonVersion()
    local get = C_AddOns and C_AddOns.GetAddOnMetadata
    if not get then return "?" end
    local ok, v = pcall(get, ADDON, "Version")
    return ok and ns.Typed(v, "string") or "?"
end

local function Heard(m, version)
    if ns.previewing or not m.key then return end
    version = Plain(version) and type(version) == "string" and version:sub(1, 20) or ""
    if present[m.key] ~= version then
        present[m.key] = version
        Refresh()
    end
end

-- Everyone in the group: { name, version } with version nil where no hello was heard
-- (no addon, or one older than 0.1.8), "" from 0.1.8. Sorted by name; ourselves included.
function ns.WhoHasIt()
    local out, me = {}, ns.NameKey(ns.PlayerName())
    for _, m in ipairs(ns.GroupMembers()) do
        local v = present[m.key]
        if m.key == me then v = ns.AddonVersion() end -- in a raid we're a raidN unit too
        out[#out + 1] = { name = m.name, version = v }
    end
    return out
end

-- Asks everyone's addon to say hello. Returns false if it asked within the last few seconds, or
-- there's nobody to ask.
function ns.AskWho()
    if ns.previewing or not (IsInRaid and IsInRaid()) then return false end
    local now = time()
    if askedAt and now - askedAt < ASK_EVERY then return false end
    askedAt = now
    ns.SendLater("LW", "LW")
    return true
end

-- Asked once a raid by itself, when the loot master's window first shows the count.
function ns.AskedWho() return askedAt ~= nil end

local function Hello()
    helloDue = nil
    local guild = MyGuild()
    if ns.previewing or not ns.db or not (IsInRaid and IsInRaid()) then return end
    helloAt = time()
    local waiting = {}
    for _, p in ipairs(ns.PromisedAwards()) do -- in this raid
        if not p.named and (p.raid == nil or p.raid == ns.ThisRaid()) then waiting[#waiting + 1] = p.id .. ":" .. p.key:match("(%d+)$") end
    end
    waiting = concat(waiting, ",")
    if not guild then -- nothing to share: only who we are, and what we've been told
        ns.SendLater("LH", "LH", "", "", "", "", ns.AddonVersion(), waiting)
        return
    end
    saidWanting = WantsDecisions()
    local known, fetched = {}, Fetched()
    for i = #ns.db.log, 1, -1 do
        local e = ns.db.log[i]
        if e.at < helloAt - TONIGHT then break end
        if e.id then known[#known + 1] = e.id .. ":" .. e.at end
    end
    ns.SendLater("LH", "LH", guild, saidWanting and (ns.db.decisionsAt or 0) or "", fetched and fetched.at or "", concat(known, ","),
        ns.AddonVersion(), waiting)
end

-- Says hello in a few seconds (not everyone at once), and no sooner than HELLO_EVERY after the last.
local function HelloSoon(least, most)
    if helloDue or not (C_Timer and C_Timer.After) then return end
    helloDue = true
    local wait = least + random() * (most - least)
    if helloAt and helloAt + HELLO_EVERY - time() > wait then wait = helloAt + HELLO_EVERY - time() end
    C_Timer.After(wait, Hello)
end

-- Sends what's asked for after a moment, unless it has gone over the raid since, or we've left that raid.
local function Answer(what, send)
    local asked, raid = time(), ns.ThisRaid()
    C_Timer.After(1 + random() * 4, function()
        if ns.previewing or (heard[what] or 0) > asked or not ns.InRaid(raid) then return end
        send()
    end)
end

-- "id:at,id:at..." -> { ["id:at"] = true }: by item and time, names aren't sent.
local function Listed(text)
    local out = {}
    for id, at in (text or ""):gmatch("(%d+):(%d+)") do out[id .. ":" .. at] = true end
    return out
end

-- What a raider only knows from an E: whoever runs the loot says which of those were taken back, and to
-- one from another guild, who gets no awards, the E of each award they lack.
local function AnswerWaiting(waiting, guest)
    for _, u in ipairs(ns.db.undone) do
        if waiting[u.id .. ":" .. u.at] then
            Answer("U" .. Key(u.id, u.who, u.at), function() SendTakenBack(u) end)
        end
    end
    if not guest then return end
    local handed, since = ns.HandedOut(), time() - ns.CATCH_UP
    for _, drop in ipairs(ns.tonight) do
        for _, e in ipairs(ns.ThisRaids(drop) and drop.at >= since and handed[drop] or {}) do
            if e.how and not waiting[e.id .. ":" .. e.at] then -- not one we've only been told of ourselves
                local key = Key(e.id, e.who, e.at)
                Answer("E" .. key, function()
                    if not Find(ns.db.log, key) then return end
                    -- (Where we were told it's from: the row it's on may only be the likeliest.)
                    ns.SendInRaid("E" .. key, "E", function() return 0, e.who, e.id, e.at, ns.SourceFields(ns.AwardSource(e)) end)
                end)
            end
        end
    end
end

ns.OnMessage("LH", function(m, guild, wants, has, known, version, waiting)
    Heard(m, version)
    if ns.previewing or not ns.db or m.unit == "player" or not (C_Timer and C_Timer.After) then return end
    if waiting and ns.RunsLoot("player") then AnswerWaiting(Listed(waiting), not Ours(guild, m)) end
    if not Ours(guild, m) then return end
    local theirs = Listed(known)
    local since, mine = time() - TONIGHT, {}
    local runs = ns.RunsLoot("player")
    for _, e in ipairs(ns.db.log) do
        if e.id and e.at >= since then
            mine[e.id .. ":" .. e.at] = true
            if runs and not theirs[e.id .. ":" .. e.at] then
                local key = Key(e.id, e.who, e.at)
                Answer("LA" .. key, function()
                    if Find(ns.db.log, key) then SendAward(guild, e) end
                end)
            end
        end
    end
    for _, u in ipairs(ns.db.undone) do
        local short = u.id .. ":" .. u.at
        mine[short] = true
        if runs and theirs[short] then
            Answer("LU" .. Key(u.id, u.who, u.at), function() SendUndo(guild, u) end)
        end
    end
    local d = Fetched()
    wants, has = tonumber(wants), tonumber(has)
    if d and wants and d.at > wants then
        Answer("LD" .. d.at, function() SendDecisions(guild, d) end)
    end
    -- They know of something we don't: our own hello asks for it.
    local lacking = has and has <= time() + AHEAD and has > (ns.db.decisionsAt or 0) and WantsDecisions() and MayDecide(m.unit)
    for short in pairs(theirs) do lacking = lacking or not mine[short] end
    if lacking then HelloSoon(6, 15) end
end)

-- Someone asks who is there: a hello in a moment, not everyone at once, and at most one an
-- ANSWER_EVERY however often they ask.
ns.OnMessage("LW", function(m)
    if ns.previewing or m.unit == "player" or helloDue or not (C_Timer and C_Timer.After) then return end
    if answeredAt and time() - answeredAt < ANSWER_EVERY then return end
    answeredAt, helloDue = time(), true
    C_Timer.After(1 + random() * 4, Hello)
end)

local inRaid
local function RosterChanged()
    local now = IsInRaid and IsInRaid() and true or false
    if now and (not inRaid or not saidWanting and helloAt and WantsDecisions()) then HelloSoon(3, 8) end
    if not now and inRaid then -- out of the raid: the next one starts afresh
        present, askedAt = {}, nil
        Refresh()
    end
    inRaid = now
end
ns.On("GROUP_ROSTER_UPDATE", RosterChanged)
ns.On("PARTY_LEADER_CHANGED", RosterChanged)

ns.On("PLAYER_ENTERING_WORLD", function()
    inRaid = IsInRaid and IsInRaid() and true or false
    if inRaid then HelloSoon(5, 12) end
end)

---------------------------------------------------------------------------
-- /nlc who
---------------------------------------------------------------------------
-- "0.1.10" after "0.1.9": by each number in turn.
local function Newer(a, b)
    local x, y = {}, {}
    for n in a:gmatch("%d+") do x[#x + 1] = tonumber(n) end
    for n in b:gmatch("%d+") do y[#y + 1] = tonumber(n) end
    for i = 1, math.max(#x, #y) do
        if (x[i] or -1) ~= (y[i] or -1) then return (x[i] or -1) > (y[i] or -1) end
    end
    return a > b
end

-- How many in the group have the addon, of how many.
function ns.AddonCount()
    local have, all = 0, ns.WhoHasIt()
    for _, w in ipairs(all) do if w.version then have = have + 1 end end
    return have, #all
end

local function SayWho()
    local all = ns.WhoHasIt()
    local by, versions, missing = {}, {}, {}
    for _, w in ipairs(all) do
        if w.version == nil then
            missing[#missing + 1] = w.name
        else
            local v = w.version ~= "" and w.version or "0.1.8"
            if not by[v] then by[v], versions[#versions + 1] = {}, v end
            by[v][#by[v] + 1] = w.name
        end
    end
    table.sort(versions, Newer)
    ns.Say(L["Noctis Loot Council in your raid: %d of %d."]:format(#all - #missing, #all))
    for _, v in ipairs(versions) do ns.Say(("%s: %s"):format(v, concat(by[v], ", "))) end
    if #missing > 0 then
        ns.Say(L["Not heard from (no addon, or older than 0.1.8): %s"]:format(concat(missing, ", ")))
    end
end

ns.Command("who", function()
    if not (IsInRaid and IsInRaid()) then
        ns.Say(L["/nlc who works in a raid."])
        return
    end
    if ns.AskWho() and C_Timer and C_Timer.After then
        ns.Say(L["Asking everyone's addon..."])
        C_Timer.After(8, SayWho)
    else
        SayWho()
    end
end, L["who in your raid has the addon, and which version"])
