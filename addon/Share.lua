-- The loot log, shared between our addons in the raid. Every award the loot master makes, and
-- every one taken back, goes to everyone in the raid who has the addon and is in the same guild,
-- so any officer's companion app can send the whole night to Discord, and whoever takes over the
-- loot knows who has won tonight. Discord's decisions go the other way: from an officer whose
-- companion app fetched newer ones to whoever runs the loot. (The winner's bid goes with a
-- council award, as it does in Discord's #loot-log; nobody else's bid does.)
--
-- All of it is raid-wide (ns.SendLater, Comms.lua) and nothing that decides loot waits for it:
--   LA  guild, id, link, who, class, at, how, roll, note, inst, boss, nms, nos, tags, by: an award
--   LU  guild, id, who, at: one taken back
--   LH  guild, wants, has, "id:at,id:at...": hello: the decisions we've applied (empty if we've no
--       use for any), the ones our companion app fetched, and tonight's awards we know of
--   LD  guild, at, "18000cWarlock priority", "16866r", "17109n"...: decisions
--
-- A hello is said on entering a raid and after each loading screen. Whoever may run the loot sends
-- what it lacks; they wait a moment first, each a different one, and leave out what somebody else
-- has sent meanwhile. So someone who was disconnected catches up, and a loot master whose game
-- crashed gets their own awards back.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local type, ipairs, pairs, time, date, tonumber, concat, random = type, ipairs, pairs, time, date, tonumber, table.concat, math.random
local Plain = ns.Plain

local TONIGHT = 12 * 3600    -- how far back a hello asks and is answered
local OLDEST = 24 * 3600     -- an award from longer ago isn't taken
local AHEAD = 3600           -- how far another PC's clock may be ahead of ours
local HELLO_EVERY = 60       -- seconds between two of our hellos
local TEXT_MAX = 400         -- bytes of any one field
local HOW = { ms = true, ms2 = true, os = true, council = true, de = true }
local HANDLING = { council = "c", roll = "r", none = "n" }
local UNPACKED = { c = "council", r = "roll", n = "none" }

local heard = {} -- [what] = when it last went over the raid: an award, one taken back, decisions

local function MyGuild()
    if not GetGuildInfo then return nil end
    local guild = GetGuildInfo("player")
    return Plain(guild) and type(guild) == "string" and guild ~= "" and guild or nil
end

-- Sharing is for our own guild's raiders, and never from the preview.
local function Ours(guild)
    return not ns.previewing and ns.db and guild ~= nil and guild == MyGuild()
end

local function Key(id, who, at) return id .. "|" .. (ns.NameKey(who) or "") .. "|" .. at end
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
    ns.SendLater("LA" .. Key(e.id, e.who, e.at), "LA", guild, e.id, e.link, e.who, e.class, e.at, e.how, e.roll,
        e.note, e.inst, e.boss, e.nms, e.nos, e.tags, e.by or ns.PlayerName())
end

local function SendUndo(guild, e)
    ns.SendLater("LU" .. Key(e.id, e.who, e.at), "LU", guild, e.id, e.who, e.at)
end

function ns.ShareAward(e)
    local guild = MyGuild()
    if guild and e.id then SendAward(guild, e) end
end

function ns.ShareUndo(e)
    local guild = MyGuild()
    if not guild then return end
    ns.DropLater("LA" .. Key(e.id, e.who, e.at)) -- nobody needs to hear of it any more
    SendUndo(guild, e)
end

local function Text(s) return s ~= nil and s ~= "" and #s <= TEXT_MAX and s or nil end

ns.OnMessage("LA", function(m, guild, id, link, who, class, at, how, roll, note, inst, boss, nms, nos, tags, by)
    if not Ours(guild) or not ns.MayRunLoot(m.unit) then return end
    id, at, who = tonumber(id), tonumber(at), Text(who)
    if not id or not who or not HOW[how] or not InTime(at, OLDEST) then return end
    local key = Key(id, who, at)
    heard["LA" .. key] = time()
    if m.unit ~= "player" then ns.DropLater("LA" .. key) end
    local log = ns.db.log
    if Find(log, key) or Find(ns.db.undone, key) then return end
    by = Text(by) or m.name
    if ns.NameKey(by) == ns.NameKey(ns.PlayerName()) then by = nil end -- our own, lost in a crash
    local n = #log
    while n > 0 and log[n].at > at do n = n - 1 end -- the log is in time order
    table.insert(log, n + 1, { id = id, link = Text(link), who = who, class = Text(class), at = at, how = how,
        roll = tonumber(roll), note = Text(note), inst = Text(inst), boss = Text(boss), nms = tonumber(nms),
        nos = tonumber(nos), tags = Text(tags), by = by })
    Refresh()
end)

ns.OnMessage("LU", function(m, guild, id, who, at)
    if not Ours(guild) or not ns.MayRunLoot(m.unit) then return end
    id, at, who = tonumber(id), tonumber(at), Text(who)
    if not id or not who or not InTime(at, OLDEST) then return end
    local key = Key(id, who, at)
    heard["LU" .. key] = time()
    if m.unit ~= "player" then ns.DropLater("LU" .. key) end
    ns.DropLater("LA" .. key)
    local undone, i = ns.db.undone, Find(ns.db.log, key)
    if i then table.remove(ns.db.log, i) end
    if not Find(undone, key) then undone[#undone + 1] = { id = id, who = who, at = at } end
    if i then Refresh() end
end)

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
    if not Ours(guild) or not at or at > time() + AHEAD or m.unit == "player" or not MayDecide(m.unit) then return end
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

local function Hello()
    helloDue = nil
    local guild = MyGuild()
    if ns.previewing or not ns.db or not guild or not (IsInRaid and IsInRaid()) then return end
    helloAt = time()
    saidWanting = WantsDecisions()
    local known, fetched = {}, Fetched()
    for i = #ns.db.log, 1, -1 do
        local e = ns.db.log[i]
        if e.at < helloAt - TONIGHT then break end
        if e.id then known[#known + 1] = e.id .. ":" .. e.at end
    end
    ns.SendLater("LH", "LH", guild, saidWanting and (ns.db.decisionsAt or 0) or "", fetched and fetched.at or "", concat(known, ","))
end

-- Says hello in a few seconds (not everyone at once), and no sooner than HELLO_EVERY after the last.
local function HelloSoon(least, most)
    if helloDue or not (C_Timer and C_Timer.After) then return end
    helloDue = true
    local wait = least + random() * (most - least)
    if helloAt and helloAt + HELLO_EVERY - time() > wait then wait = helloAt + HELLO_EVERY - time() end
    C_Timer.After(wait, Hello)
end

-- Sends what's asked for after a moment, unless it has gone over the raid since.
local function Answer(what, send)
    local asked = time()
    C_Timer.After(1 + random() * 4, function()
        if ns.previewing or (heard[what] or 0) > asked then return end
        send()
    end)
end

ns.OnMessage("LH", function(m, guild, wants, has, known)
    if not Ours(guild) or m.unit == "player" or not (C_Timer and C_Timer.After) then return end
    local theirs = {} -- by item and time: names aren't sent
    for id, at in (known or ""):gmatch("(%d+):(%d+)") do theirs[id .. ":" .. at] = true end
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

local inRaid
local function RosterChanged()
    local now = IsInRaid and IsInRaid() and true or false
    if now and (not inRaid or not saidWanting and helloAt and WantsDecisions()) then HelloSoon(3, 8) end
    inRaid = now
end
ns.On("GROUP_ROSTER_UPDATE", RosterChanged)
ns.On("PARTY_LEADER_CHANGED", RosterChanged)

ns.On("PLAYER_ENTERING_WORLD", function()
    inRaid = IsInRaid and IsInRaid() and true or false
    if inRaid then HelloSoon(5, 12) end
end)
