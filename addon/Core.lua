-- Noctis Loot Council: loot rolls and loot council for raiding guilds on WoW: Forever.
-- This file: the one-copy guard, events, saved data and the /nlc command.
local ADDON, ns = ...
local L = ns.L

-- Only one copy may run (e.g. a released copy and a dev copy both enabled): both would use
-- the same saved data and the same /nlc command. A copy that finds another already running
-- stays off and says so at login.
if NoctisLootCouncilRunning then
    ns.disabled = true
    local running = NoctisLootCouncilRunning
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_LOGIN")
    f:SetScript("OnEvent", function()
        print("|cffffd100Noctis Loot Council|r " .. L["two copies are enabled (%s and %s). Only %s is running; disable one of them in the AddOns list."]
            :format(running, ADDON, running))
    end)
    return
end
NoctisLootCouncilRunning = ADDON
NoctisLootCouncilNS = ns -- for our own add-ons to this one (raidtools/), which can be turned off on their own

local pcall, xpcall, type, pairs, ipairs, next, tostring = pcall, xpcall, type, pairs, ipairs, next, tostring
local issecretvalue = issecretvalue or function() return false end

ns.GOLD, ns.GREY, ns.WHITE, ns.GREEN = "|cffffd100", "|cff9d9d9d", "|cffffffff", "|cff40c040"

function ns.Say(text)
    print(ns.GOLD .. "Noctis Loot Council|r " .. text)
end

-- True for a value addon code may look at: not a secret (testing a secret, even with `if x`,
-- throws, and one written into saved data breaks the whole save) and not nil.
function ns.Plain(x)
    return not issecretvalue(x) and x ~= nil
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local frame = CreateFrame("Frame")
local handlers = {}

-- Registering an event this client doesn't know throws on Forever, so guard it. Several
-- handlers may listen to one event.
function ns.On(event, fn)
    if not pcall(frame.RegisterEvent, frame, event) then return false end
    handlers[event] = handlers[event] or {}
    handlers[event][#handlers[event] + 1] = fn
    return true
end

-- Runs an event's handlers, as when the game sends it (the preview's sample raiders roll this way).
function ns.Fire(event, ...)
    for _, fn in ipairs(handlers[event] or {}) do xpcall(fn, geterrorhandler(), ...) end
end

frame:SetScript("OnEvent", function(_, event, ...) ns.Fire(event, ...) end)

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
-- NoctisLootCouncilDB = {
--   v = 1,
--   items = { [itemID] = item },        -- every drop seen (Discovery.lua)
--   encounters = { [encounterID] = { name, inst = instanceID, src = "n<npcID>"|"o<objectID>" } },
--   bossSources = { ["n<npcID>"|"o<objectID>"] = encounterID }, -- corpses and chests learned to be a boss's
--   instances = { [instanceID] = name },
--   minQuality = number|nil,            -- lowest quality recorded (nil = 3, rare)
--   dungeons = true|nil,                -- record dungeon drops too (for trying it out)
--   log = { award }, oldest first (Rolls.lua, Council.lua): { id = itemID, link, who = "First Last",
--         class = "WARLOCK"|nil, at = time(), how = "ms"|"ms2"|"os"|"council"|"de" (disenchant), roll|nil,
--         note = council reason or the winner's bid|nil, inst = raid name|nil, boss = boss name|nil,
--         nms, nos = how many wanted it main spec / off spec|nil,
--         by = "First Last"|nil: whose addon awarded it, if not ours (Share.lua),
--         heard = time()|nil: when we heard of one that isn't ours, by our own clock (at is by theirs),
--         guild = "Noctis"|nil: whose raid it was, for our own awards (ns.RaidGuild; also in drops and got),
--         raid = its number|nil, or one it isn't of, with a minus (Discovery.lua),
--         src = { enc, body, at, killed }|nil: the drop another addon gave it from (ns.IsFrom, Seen.lua) }
--   undone = { { id = itemID, who, at, raid, since, gone, queued } }, -- awards taken back with /nlc undo, so the bot removes them too
--         (raid, and since and until when it stood, by our clock: 1.9 on, for RaidLoot.lua)
--   drops = { { id = itemID, at = time(), src|nil, inst|nil, n = copies } }, -- each sighting that added to an item's count, for the bot to merge officers' uploads
--   got = { { id = itemID, who = "First Last", class|nil, at = time(), inst = instanceID } }, -- who loot chat said received a raid drop, oldest first
--   night = time()|nil,                 -- /nlc newnight: wins before this don't count as tonight's
--   trialRanks = { "rank name", ... }|nil, -- guild ranks that are trials (nil = any rank with "trial" in its name)
--   me = "First Last",                  -- who last logged in with this file (for the companion app's uploads)
--   decisionsAt = time()|nil,           -- the newest decisions from Discord applied (Sync.lua)
--   scale = 0.5-3|nil,                  -- our windows' size (nil = EllesmereUI's Window Scale, else 1) (UI.lua)
--   council = { "First Last", ... }|nil, -- the account-wide /nlc councillors list of the 1.0 betas, moved into councils at login
--   councils = { [character's name key] = { "First Last", ... } }|nil, -- /nlc councillors, each character's own
--   raidWarning = true|nil,             -- /nlc raidwarning on: an item put up is a raid warning
--   rollCopies = true|nil,              -- /nlc copies on: several of an item are rolled for at once, the best rolls win one each
--   secondMainOff = true|nil,           -- /nlc secondms off: a main-spec win tonight doesn't put later rolls second
--   multiVote = true|nil,               -- /nlc multivote on: the council may vote for several candidates (Council.lua)
--   councilAll = { [character's name key] = true }|nil, -- /nlc councilall on: items nobody has decided go to the council, each character's own (Council.lua)
--   gearScoreOff = true|nil,            -- /nlc gearscore off: the council isn't shown gear scores on our items (Gear.lua)
--   bisCountOff = true|nil,             -- /nlc reccount off: nor how many recommended pieces each candidate has
--   timers = { roll, bids, vote, warning = seconds }|nil, -- /nlc timers, those changed from the default (Timers.lua)
--   bisOff = true|nil,                  -- /nlc recommended none: no recommended items on tooltips or in our windows (BestInSlot.lua)
--   bisGuide = "wowhead"|"icy"|nil,     -- /nlc recommended: whose guides' are shown; nil = both's (BestInSlot.lua)
--   breakTimer = true|false|nil,        -- /nlc break on|off: whether breaks show on our screen (nil: if no other addon does it) (raidtools/Break.lua)
--   breakNow = { ends, seconds, by, ... }|nil, -- the break running, kept over a /reload
--   tonight = { [character's name key] = { { id, link, boss, n, at, ... } } }|nil, -- the loot windows' drops, kept over a /reload (Discovery.lua, Seen.lua)
--   nameless = { [character's name key] = { the same, ... } }|nil, -- those looted or told of without saying from which body, that are on none of those rows (Seen.lua)
--   promised = { [character's name key] = { { id, who, at, key, named, raid, src, gone } } }|nil, -- awards another loot master has told of, not come yet (Share.lua)
--   raidCount, raids = { [character's name key] = { id, kills, who, past } }|nil, -- the raid each character is in, and the last few before it (Discovery.lua)
--   raidLootOff = true|nil,             -- /nlc drops off: the raider's loot window doesn't open by itself (RaidLoot.lua)
--   raidLootAt = { x, y }|nil,          -- where that window was dragged to: its top left corner, on the screen
--   bisSpecs = { [character's name key] = { "holy", ... } }|nil, -- /nlc spec: the specs items are recommended for (nil = by the talents) (BestInSlot.lua)
--   popupOff = true|nil,                -- no Main spec / Off spec / Pass pop-up (Popup.lua)
--   autoOpenOff = true|nil,             -- the loot master's window doesn't open by itself (LootWindow.lua)
--   disenchanter = "First Last"|nil,    -- who items nobody wants go to (Rolls.lua)
--   autoInvite = { [character's name key] = true }|nil, -- /nlc autoinvite on, each character's own (Invite.lua)
--   inviteWords = { "inv", "invite", ... }|nil, -- what a whisper must hold to be invited (nil = those two)
--   inviteGuildOnly = true|nil,         -- auto-invite guild members only
--   inviteAdvert = "text"|nil,          -- the guild chat line /nlc autoinvite advertise posts (nil = "Raid invites: whisper me <word>")
--   milestones = nil | {                -- only once an officer has typed /nlc milestones on (Milestones.lua)
--     on = true|nil, tell = true|nil, levels = { 10, 20, ... }|nil,
--     guilds = { ["Guild|Realm"] = {     -- each guild a character on this account is in, apart
--       name, realm, scanned = time()|nil,
--       members = { ["first last"] = { name = "First Last", class = "DRUID", level, rank, seen = time() } },
--       levels = { { name, class, from, to, at = time(), since = time() } }, -- level-ups, oldest first
--     } },
--   },
-- }
-- The companion app reads this file; its format is in the repository's docs/sync-format.md.
-- Each field's type, so a damaged save is repaired at load instead of breaking things.
local DB_FIELDS = { v = "number", items = "table", encounters = "table", bossSources = "table",
    instances = "table", minQuality = "number", dungeons = "boolean", log = "table", night = "number",
    trialRanks = "table", drops = "table", me = "string", decisionsAt = "number", scale = "number",
    council = "table", popupOff = "boolean", autoOpenOff = "boolean", undone = "table", disenchanter = "string",
    milestones = "table", logging = "boolean", loggingOurs = "boolean", got = "table", secondMainOff = "boolean", raidWarning = "boolean", rollCopies = "boolean", multiVote = "boolean",
    gearScoreOff = "boolean", bisCountOff = "boolean", timers = "table", bisOff = "boolean", bisGuide = "string",
    councils = "table", councilAll = "table", dePrompted = "number", autoInvite = "table", inviteWords = "table",
    inviteGuildOnly = "boolean", inviteAdvert = "string",
    raidCheckOff = "boolean", raidCheckAny = "boolean", breakTimer = "boolean", breakNow = "table", tonight = "table", nameless = "table",
    raidLootOff = "boolean", raidLootAt = "table", bisSpecs = "table", promised = "table",
    raids = "table", raidCount = "number" }
ns.ITEM_FIELDS = { link = "string", q = "number", first = "number", last = "number", seen = "number",
    from = "table", inst = "number", handling = "string", note = "string",
    slot = "string", sub = "string" }
local ENCOUNTER_FIELDS = { name = "string", inst = "number", src = "string" }
local LOG_FIELDS = { id = "number", link = "string", who = "string", class = "string", at = "number",
    how = "string", roll = "number", note = "string", inst = "string", boss = "string", nms = "number", nos = "number",
    tags = "string", by = "string", drop = "number", was = "number", heard = "number", guild = "string", raid = "number", src = "table" }
ns.LOG_FIELDS = LOG_FIELDS
local DROP_FIELDS = { id = "number", at = "number", src = "string", inst = "number", n = "number", guild = "string" }
local GOT_FIELDS = { id = "number", who = "string", class = "string", at = "number", inst = "number", guild = "string" }
local BREAK_FIELDS = { ends = "number", seconds = "number", by = "string", me = "string", solo = "boolean", mine = "boolean",
    dbm = "boolean", fojji = "boolean" }
local TONIGHT_FIELDS = { id = "number", link = "string", boss = "string", n = "number", at = "number", new = "boolean",
    guild = "string", guid = "string", enc = "number", body = "string", own = "number", by = "string",
    raid = "number", killed = "number", told = "number", rest = "number", also = "string",
    login = "number", first = "number", unnamed = "table", seen = "number", noted = "number", keys = "table" }
local UNNAMED_FIELDS = { n = "number", at = "number", key = "number", login = "number", by = "number", seen = "number" }
local SRC_FIELDS = { enc = "number", body = "string", at = "number", killed = "number" }
local PROMISED_FIELDS = { id = "number", who = "string", at = "number", key = "string", named = "boolean", raid = "number", gone = "number",
    src = "table" }
local KILL_FIELDS = { id = "number", at = "number" }
local UNDONE_FIELDS = { id = "number", who = "string", at = "number", raid = "number", since = "number", gone = "number", queued = "boolean" }
local MS_FIELDS = { on = "boolean", tell = "boolean", sound = "boolean", levels = "table", guilds = "table" }
local MS_GUILD_FIELDS = { name = "string", realm = "string", scanned = "number", members = "table", levels = "table" }
local MS_MEMBER_FIELDS = { name = "string", class = "string", level = "number", rank = "string", seen = "number" }
local MS_LEVEL_FIELDS = { name = "string", class = "string", from = "number", to = "number", at = "number", since = "number" }

local function KeepTyped(t, fields)
    for k, v in pairs(t) do
        if fields[k] ~= type(v) then t[k] = nil end
    end
end

-- Keeps only entries whose key and value have the given types (a table value is checked
-- with `fields` when given).
local function KeepMap(t, keyType, valueType, fields)
    for k, v in pairs(t) do
        if type(k) ~= keyType or type(v) ~= valueType then
            t[k] = nil
        elseif fields then
            KeepTyped(v, fields)
        end
    end
end

-- A list with only the entries `keep` accepts, in order and without gaps.
local function Compact(list, keep)
    local out, n = {}, 0
    for i = 1, table.maxn(list) do
        if list[i] ~= nil and keep(list[i]) then
            n = n + 1
            out[n] = list[i]
        end
    end
    return out
end

-- Where an award's drop was, or nil if that can't be read.
local function RepairSource(e)
    if not e.src then return end
    KeepTyped(e.src, SRC_FIELDS)
    if not e.src.at then e.src = nil end
end

-- One raid of db.raids: its number, the bosses it killed and who was in it. Returns whether it has a number.
local function RepairRaid(r)
    if type(r) ~= "table" or type(r.id) ~= "number" then return false end
    r.kills = Compact(type(r.kills) == "table" and r.kills or {}, function(k)
        if type(k) ~= "table" then return false end
        KeepTyped(k, KILL_FIELDS)
        return k.id ~= nil and k.at ~= nil
    end)
    if type(r.left) ~= "number" then r.left = nil end
    if type(r.who) ~= "table" then r.who = {} end
    KeepMap(r.who, "string", "boolean")
    return true
end

local function RepairMilestones(ms)
    KeepTyped(ms, MS_FIELDS)
    if ms.levels then
        ms.levels = Compact(ms.levels, function(n) return type(n) == "number" and n >= 2 and n <= 200 end)
        if #ms.levels == 0 then ms.levels = nil else table.sort(ms.levels) end
    end
    ms.guilds = ms.guilds or {}
    for key, g in pairs(ms.guilds) do
        if type(key) ~= "string" or type(g) ~= "table" then
            ms.guilds[key] = nil
        else
            KeepTyped(g, MS_GUILD_FIELDS)
            if not g.name then
                ms.guilds[key] = nil
            else
                g.realm = g.realm or ""
                g.members = g.members or {}
                KeepMap(g.members, "string", "table", MS_MEMBER_FIELDS)
                for k, m in pairs(g.members) do
                    if not (m.name and m.level and m.seen) then g.members[k] = nil end
                end
                g.levels = Compact(g.levels or {}, function(e)
                    if type(e) ~= "table" then return false end
                    KeepTyped(e, MS_LEVEL_FIELDS)
                    return e.name ~= nil and e.from ~= nil and e.to ~= nil and e.at ~= nil
                end)
            end
        end
    end
end

function ns.Repair(db)
    KeepTyped(db, DB_FIELDS)
    db.v = 1
    if db.timers then KeepMap(db.timers, "string", "number") end
    if db.breakNow then
        KeepTyped(db.breakNow, BREAK_FIELDS)
        if not (db.breakNow.ends and db.breakNow.seconds and db.breakNow.seconds > 0) then db.breakNow = nil end
    end
    db.items = db.items or {}
    db.encounters = db.encounters or {}
    db.bossSources = db.bossSources or {}
    db.instances = db.instances or {}
    KeepMap(db.items, "number", "table", ns.ITEM_FIELDS)
    for _, item in pairs(db.items) do
        if item.from then KeepMap(item.from, "string", "number") end
    end
    KeepMap(db.encounters, "number", "table", ENCOUNTER_FIELDS)
    KeepMap(db.bossSources, "string", "number")
    KeepMap(db.instances, "number", "string")
    db.log = Compact(db.log or {}, function(e)
        if type(e) ~= "table" then return false end
        KeepTyped(e, LOG_FIELDS)
        RepairSource(e)
        return e.who ~= nil and e.at ~= nil and e.how ~= nil
    end)
    db.drops = Compact(db.drops or {}, function(d)
        if type(d) ~= "table" then return false end
        KeepTyped(d, DROP_FIELDS)
        return d.id ~= nil and d.at ~= nil and d.n ~= nil
    end)
    for _, field in ipairs({ "tonight", "nameless" }) do
        local lists = db[field] or {}
        KeepMap(lists, "string", "table")
        for key, list in pairs(lists) do
            lists[key] = Compact(list, function(d)
                if type(d) ~= "table" then return false end
                KeepTyped(d, TONIGHT_FIELDS)
                d.unnamed = d.unnamed and Compact(d.unnamed, function(u)
                    if type(u) ~= "table" then return false end
                    KeepTyped(u, UNNAMED_FIELDS)
                    return u.n ~= nil and u.at ~= nil and u.key ~= nil and u.login ~= nil and u.by ~= nil and u.seen ~= nil
                end)
                d.keys = d.keys and Compact(d.keys, function(at) return type(at) == "number" end)
                if not d.own then d.raid = nil end -- (1.8.0's, which counted raids anew each session)
                return d.id ~= nil and d.link ~= nil and d.n ~= nil and d.at ~= nil
            end)
        end
    end
    db.undone = Compact(db.undone or {}, function(u)
        if type(u) ~= "table" then return false end
        KeepTyped(u, UNDONE_FIELDS)
        return u.id ~= nil and u.who ~= nil and u.at ~= nil
    end)
    db.got = Compact(db.got or {}, function(g)
        if type(g) ~= "table" then return false end
        KeepTyped(g, GOT_FIELDS)
        return g.id ~= nil and g.who ~= nil and g.at ~= nil
    end)
    if db.trialRanks then
        db.trialRanks = Compact(db.trialRanks, function(r) return type(r) == "string" end)
    end
    if db.council then
        db.council = Compact(db.council, function(r) return type(r) == "string" end)
    end
    if db.bisGuide ~= "wowhead" and db.bisGuide ~= "icy" then db.bisGuide = nil end
    for _, field in ipairs({ "councils", "bisSpecs" }) do
        for key, list in pairs(db[field] or {}) do
            if type(key) ~= "string" or type(list) ~= "table" then
                db[field][key] = nil
            else
                db[field][key] = Compact(list, function(r) return type(r) == "string" end)
            end
        end
    end
    for key, list in pairs(db.promised or {}) do
        if type(key) ~= "string" or type(list) ~= "table" then
            db.promised[key] = nil
        else
            db.promised[key] = Compact(list, function(p)
                if type(p) ~= "table" then return false end
                KeepTyped(p, PROMISED_FIELDS)
                RepairSource(p)
                return p.id ~= nil and p.who ~= nil and p.at ~= nil and p.key ~= nil and p.key:find("^%d+|.*|%d+$") ~= nil
            end)
        end
    end
    for key, r in pairs(db.raids or {}) do
        if type(key) ~= "string" or not RepairRaid(r) then
            db.raids[key] = nil
        else
            r.past = Compact(type(r.past) == "table" and r.past or {}, RepairRaid)
        end
    end
    if db.raidLootAt and not (type(db.raidLootAt.x) == "number" and type(db.raidLootAt.y) == "number") then db.raidLootAt = nil end
    for _, field in ipairs({ "autoInvite", "councilAll" }) do
        for key, on in pairs(db[field] or {}) do
            if type(key) ~= "string" or on ~= true then db[field][key] = nil end
        end
    end
    if db.inviteWords then
        db.inviteWords = Compact(db.inviteWords, function(w) return type(w) == "string" and w ~= "" end)
    end
    if db.milestones then RepairMilestones(db.milestones) end
    return db
end

ns.On("ADDON_LOADED", function(name)
    if name ~= ADDON then return end
    if type(NoctisLootCouncilDB) ~= "table" then NoctisLootCouncilDB = {} end
    ns.db = ns.Repair(NoctisLootCouncilDB)
end)

ns.On("PLAYER_LOGIN", function()
    if ns.db then ns.db.me = ns.PlayerName() or ns.db.me end
end)

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------
-- Forever characters have a first name and a surname, unique together. UnitName returns
-- them as two values ("Vespera", "Ashward"); the second is not a realm. Chat shows "First
-- Last". Every name the addon compares goes through ns.NameKey, which accepts either form
-- (and drops a "-Realm" ending, should one ever appear), so the format a given API uses
-- can be settled in game without touching the rest.
function ns.PlayerName(unit)
    local first, last = UnitName(unit or "player")
    if not ns.Plain(first) then return nil end
    if ns.Plain(last) and last ~= "" then return first .. " " .. last end
    return first
end

function ns.NameKey(name)
    if not ns.Plain(name) or type(name) ~= "string" then return nil end
    name = name:gsub("%-.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return nil end
    return name:lower()
end

---------------------------------------------------------------------------
-- The group
---------------------------------------------------------------------------
-- The group's units: raid1..raidN in a raid, else the player and party1..4.
local function Units()
    local units = {}
    local n = GetNumGroupMembers and GetNumGroupMembers()
    if not ns.Plain(n) or type(n) ~= "number" then n = 0 end
    if IsInRaid and IsInRaid() then
        for i = 1, n do units[#units + 1] = "raid" .. i end
    else
        units[1] = "player"
        if IsInGroup and IsInGroup() then
            for i = 1, n - 1 do units[#units + 1] = "party" .. i end
        end
    end
    return units
end

-- The group member a name means: { name = "First Last", key, unit }, or nil if nobody in the
-- group has it. A first name alone (should some API give only that) matches when exactly one
-- member has that first name.
function ns.GroupMember(name)
    local key = ns.NameKey(name)
    if not key then return nil end
    -- The preview's sample raiders (Preview.lua): no unit, their class and trial rank on the table.
    local sample = ns.previewing and ns.PreviewMember(key)
    if sample then return sample end
    local firstOnly = not key:find(" ", 1, true)
    local byFirst, firsts = nil, 0
    for _, unit in ipairs(Units()) do
        local full = ns.PlayerName(unit)
        local k = ns.NameKey(full)
        if k == key then return { name = full, key = k, unit = unit } end
        if k and firstOnly and k:match("^%S+") == key then
            byFirst, firsts = { name = full, key = k, unit = unit }, firsts + 1
        end
    end
    if firsts == 1 then return byFirst end
end

-- Everyone in the group, by name: { name = "First Last", key, unit } (the preview's sample
-- raiders have their class instead of a unit).
function ns.GroupMembers()
    local out = {}
    if ns.previewing then
        out = ns.PreviewMembers()
    else
        for _, unit in ipairs(Units()) do
            local name = ns.PlayerName(unit)
            if name then out[#out + 1] = { name = name, key = ns.NameKey(name), unit = unit } end
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- Whose raid this is, by guild name: the guild more than half the group is in (so a guest may lead,
-- and we may be the guest), else its leader's. nil if the game doesn't say, or on our own. It's
-- noted with what drops and who gets it, so a raid with another guild isn't taken for ours.
function ns.RaidGuild()
    if not (GetGuildInfo and IsInGroup and IsInGroup()) then return nil end
    local count, units, leads = {}, Units(), nil
    for _, unit in ipairs(units) do
        local guild = GetGuildInfo(unit)
        if ns.Plain(guild) and type(guild) == "string" and guild ~= "" then
            count[guild] = (count[guild] or 0) + 1
            if UnitIsGroupLeader and UnitIsGroupLeader(unit) then leads = guild end
        end
    end
    for guild, n in pairs(count) do
        if n * 2 > #units then return guild end
    end
    return leads
end

-- Posts a line in raid (or party) chat. Solo, or when the game won't let addons send chat,
-- it's shown to the player instead, so they can pass it on. item = true for the line that puts an
-- item up (a roll, a council's bids): a raid warning with /nlc raidwarning on, for those who may give
-- one, which are the raid's leader and assistants. The rest stays in raid chat: most of it is said
-- from a timer, where the game may not take a warning.
local warning -- the last raid warning given: { text, at }

local function MayWarn()
    return (UnitIsGroupLeader and UnitIsGroupLeader("player")) or (UnitIsGroupAssistant and UnitIsGroupAssistant("player")) or false
end

function ns.Announce(text, item)
    local warn = item and ns.db.raidWarning or false
    if ns.previewing then -- nothing leaves the preview: the line is shown to the player only
        ns.Say((warn and L["Raid warning (preview): %s"] or L["Raid chat (preview): %s"]):format(text))
        return true
    end
    local chatType = (IsInRaid and IsInRaid() and "RAID") or (IsInGroup and IsInGroup() and "PARTY") or nil
    if not chatType then
        ns.Say(text)
        return true
    end
    local locked = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()
    local send = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage
    if not locked and send then
        if warn and chatType == "RAID" and MayWarn() then
            warning = { text = text, at = time() }
            if pcall(send, text, "RAID_WARNING") then return true end
            warning = nil
        end
        if pcall(send, text, chatType) then return true end
    end
    ns.Say(L["Couldn't post this in group chat; please pass it on: %s"]:format(text))
    return false
end

-- A block is silent to the sender (the call returns fine), so it's caught here: said in raid chat
-- instead, or raiders without the addon wouldn't hear of the item.
ns.On("ADDON_ACTION_BLOCKED", function(blocked)
    local w = warning
    if not w or blocked ~= ADDON then return end
    warning = nil
    if time() <= w.at + 1 then ns.Announce(w.text) end
end)

---------------------------------------------------------------------------
-- /nlc
---------------------------------------------------------------------------
-- Each file adds its own subcommands: ns.Command("loot", fn, L["help text"]). The help
-- lists them in the order they were added.
local commands, order = {}, {}

function ns.Command(name, fn, help)
    if not commands[name] then order[#order + 1] = name end
    commands[name] = { fn = fn, help = help }
end

local function Help()
    ns.Say(L["commands:"])
    for _, name in ipairs(order) do
        local c = commands[name]
        if c.help then print("  " .. ns.WHITE .. "/nlc " .. name .. "|r " .. c.help) end
    end
end

-- Runs a command as the settings window's clicks do: what it would say in chat isn't said
-- (the window shows it).
function ns.RunQuietly(name, rest)
    local c = commands[name]
    if not c then return end
    local say = ns.Say
    ns.Say = function() end
    local ok, err = pcall(c.fn, rest or "")
    ns.Say = say
    if not ok and geterrorhandler then geterrorhandler()(err) end
end

SLASH_NOCTISLOOTCOUNCIL1 = "/nlc"
SLASH_NOCTISLOOTCOUNCIL2 = "/noctisloot"
SlashCmdList.NOCTISLOOTCOUNCIL = function(msg)
    if not ns.db then return end
    local word, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
    word = word:lower()
    -- /nlc alone opens the settings window; /nlc help lists the commands.
    if word == "" and ns.ShowOptions then
        ns.ShowOptions()
        ns.Say(L["/nlc help lists the commands."])
        return
    end
    local c = commands[word]
    if c then c.fn(rest) else Help() end
end
