-- Addon messages between our addons in the raid: the loot master's tells raiders' addons to
-- show the pop-up, raiders' send their council bids, the council's send votes.
--
-- Everything that decides loot still works without them: rolls are read from chat, and a
-- raider without the addon bids on a council item by rolling. Forever reports outgoing addon
-- messages as restricted (AreOutgoingAddonChatMessagesRestricted, measured in beta; what that
-- blocks was never measured), so every send is checked and a failure is told once.
--
-- A message is a kind and its fields, separated by tabs: "B\t12\tms\tBig upgrade,Sidegrade\tnote".
-- Tabs and line breaks inside a field are escaped. Under 255 bytes, the game's limit.
--
-- Raid-wide (RAID or PARTY): the session start, the vote starting, that it's still going, and the end. Bids and
-- votes go by WHISPER to the loot master and each council member only, so other raiders'
-- addons never see them. They never go raid-wide: if a whisper can't be sent (the name format
-- Forever wants for a whisper isn't known yet), the sender is told, and a bid becomes a roll.
--
-- What isn't urgent (the loot log and Discord's decisions, Share.lua) goes raid-wide through
-- ns.SendLater: a queue under a prefix of its own, since the game limits how many messages each
-- prefix may send, and these mustn't hold up a bid or a vote. One of any length goes in parts,
-- and one the game won't take now (too many at once, or during a fight) is tried again.
--
-- What's on the bodies (Seen.lua) goes at once, under a third prefix, for the same reason.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local type, ipairs, select, concat, tostring, tonumber, time = type, ipairs, select, table.concat, tostring, tonumber, time
local Plain = ns.Plain

local PREFIX = "NoctisLC"
local LATER = "NoctisLS"
local DROPS = "NoctisLD"
local MAX = 255

local handlers = {} -- [kind] = { fn(member, fields...) }
local warned = false

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, LATER)
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, DROPS)
end

local function Escape(s)
    return (tostring(s or ""):gsub("\\", "\\\\"):gsub("\t", "\\t"):gsub("\n", "\\n"))
end

local function Unescape(s)
    return (s:gsub("\\(.)", function(c) return c == "t" and "\t" or c == "n" and "\n" or c end))
end

function ns.Encode(kind, ...)
    local parts = { kind }
    for i = 1, select("#", ...) do parts[#parts + 1] = Escape(select(i, ...)) end
    return concat(parts, "\t")
end

function ns.Decode(text)
    local fields = {}
    for field in (text .. "\t"):gmatch("(.-)\t") do fields[#fields + 1] = Unescape(field) end
    return fields
end

local function GroupChannel()
    if IsInRaid and IsInRaid() then return "RAID" end
    if IsInGroup and IsInGroup() then return "PARTY" end
end

local function Sent(result)
    if result == nil or result == true then return result == true or result == nil end
    local ok = Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.Success or 0
    return result == ok
end

local function Raw(text, channel, target, prefix)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) or #text > MAX then return false end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, prefix or PREFIX, text, channel, target)
    return ok and Sent(result)
end

local function Failed()
    if warned then return end
    warned = true
    ns.Say(L["The game wouldn't send our addon's messages. Rolls still work from chat; council bids need raiders to roll instead."])
end

-- To the whole group. Returns whether it went.
function ns.Broadcast(kind, ...)
    if ns.previewing then return ns.Receive(nil, kind, ...) end -- comes back to us, as in a raid
    local channel = GroupChannel()
    if not channel then return false end
    local ok = Raw(ns.Encode(kind, ...), channel)
    if not ok then Failed() end
    return ok
end

-- The same for what's on a body: a failure isn't told, since it's tried again (Seen.lua).
function ns.BroadcastDrop(kind, ...)
    if ns.previewing then return ns.Receive(nil, kind, ...) end
    local channel = GroupChannel()
    return channel ~= nil and Raw(ns.Encode(kind, ...), channel, nil, DROPS)
end

local function Deliver(m, fields)
    for _, fn in ipairs(handlers[fields[1]] or {}) do
        xpcall(fn, geterrorhandler(), m, unpack(fields, 2))
    end
end

local function Myself()
    return { name = ns.PlayerName(), key = ns.NameKey(ns.PlayerName()), unit = "player" }
end

-- A message as if this group member's addon (ours, if none is given) had sent it, without the
-- network: what a broadcast is in the preview, and how its sample raiders bid and vote. Returns true.
function ns.Receive(m, kind, ...)
    Deliver(m or Myself(), ns.Decode(ns.Encode(kind, ...)))
    return true
end

-- To each of these names ("First Last"), privately, and never raid-wide. Returns the names
-- it couldn't reach, or nil if it reached them all. The first name is the one that counts (the
-- loot master, for a bid or vote): if it can't be reached, it isn't delivered to ourselves
-- either, so our own window never shows a bid or vote the loot master doesn't have.
function ns.SendTo(names, kind, ...)
    local text = ns.Encode(kind, ...)
    local me = ns.NameKey(ns.PlayerName())
    local toMe, done, missed = false, {}, nil
    for _, name in ipairs(names) do
        local key = ns.NameKey(name)
        if not key or done[key] then
            -- a name twice (the loot master on the council): once is enough
        elseif key == me then
            toMe = true -- to ourselves: no need for the network
        elseif ns.previewing then
            -- a sample raider: nothing is sent
        elseif not Raw(text, "WHISPER", name) then
            missed = missed or {}
            missed[#missed + 1] = name
        end
        if key then done[key] = true end
    end
    local first = ns.NameKey(names[1])
    if toMe and not (missed and ns.NameKey(missed[1]) == first) then Deliver(Myself(), ns.Decode(text)) end
    return missed
end

-- Is this group member the group's leader, an assistant, or the master looter? If the game
-- can't tell us, yes.
function ns.RunsLoot(unit)
    if not (UnitIsGroupLeader or UnitIsGroupAssistant) then return true end
    if UnitIsGroupLeader and UnitIsGroupLeader(unit) then return true end
    if UnitIsGroupAssistant and UnitIsGroupAssistant(unit) then return true end
    -- Forever: method, masterLootPartyID (0 = us), masterLooterRaidID.
    local GetMethod = C_PartyInfo and C_PartyInfo.GetLootMethod
    local masterMethod = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter
    if GetMethod and masterMethod then
        local ok, method, partyID, raidID = pcall(GetMethod)
        if ok and Plain(method) and method == masterMethod then
            local master = Plain(raidID) and raidID and "raid" .. raidID
                or Plain(partyID) and partyID and (partyID == 0 and "player" or "party" .. partyID)
            local key = master and ns.NameKey(ns.PlayerName(master))
            if key and key == ns.NameKey(ns.PlayerName(unit)) then return true end
        end
    end
    return false
end

-- Could this group member be running the loot? Session messages (a roll or council starting,
-- moving on, ending) only count from them, so another raider's addon can't open pop-ups or
-- steer the council.
function ns.MayRunLoot(unit)
    if ns.previewing then return true end -- the preview's sample loot master has no unit
    if not unit then return false end
    return unit == "player" or ns.RunsLoot(unit) -- our own messages come back to us
end

---------------------------------------------------------------------------
-- Messages that can wait
---------------------------------------------------------------------------
local EVERY = 1.2     -- seconds between two parts: the game allows about one a second, after a few at once
local AGAIN = 5       -- seconds until a part the game wouldn't take is tried again
local GIVE_UP = 900   -- seconds a message is kept trying for (a long fight and the run back)
local QUEUE_MAX = 200
local PARTS_MAX = 99

local queue, sending, lastID = {}, false, 0

-- The text in parts of "<message>:<part>:<parts>:<text>", never cutting a letter in two.
local function Parts(text)
    local room, out, from = MAX - 12, {}, 1
    while from <= #text do
        local to = from + room - 1
        if to < #text then
            while to > from and (text:byte(to + 1) or 0) >= 128 and text:byte(to + 1) < 192 do to = to - 1 end
        end
        out[#out + 1] = text:sub(from, to)
        from = to + 1
    end
    lastID = lastID % 999 + 1
    for i, part in ipairs(out) do out[i] = ("%d:%d:%d:%s"):format(lastID, i, #out, part) end
    return out
end

local function Work()
    local m = queue[1]
    while m and (time() > m.at + GIVE_UP or not GroupChannel() or m.raid and not ns.InRaid(m.raid)) do
        table.remove(queue, 1)
        m = queue[1]
    end
    if not m then sending = false return end
    if m.next == 1 then m.parts = Parts(m.make and ns.Encode(m.kind, m.make()) or m.text) end
    local wait = AGAIN
    if Raw(m.parts[m.next], GroupChannel(), nil, LATER) then
        wait = EVERY
        m.next = m.next + 1
        if m.next > #m.parts then table.remove(queue, 1) end
    end
    C_Timer.After(wait, Work)
end

-- Sends this to the whole group when its turn comes. key names it: one still waiting under the
-- same key is replaced. Instead of the fields it may be given a function that returns them, which is
-- asked when the message goes: for what's said in seconds ago.
local function Queue(raid, key, kind, ...)
    if ns.previewing or not GroupChannel() or not (C_Timer and C_Timer.After) then return end
    ns.DropLater(key)
    if #queue >= QUEUE_MAX then return end
    local make = type((...)) == "function" and (...) or nil
    queue[#queue + 1] = { key = key, kind = kind, make = make, text = not make and ns.Encode(kind, ...) or nil,
        raid = raid, at = time(), next = 1 }
    if not sending then
        sending = true
        C_Timer.After(0, Work)
    end
end
function ns.SendLater(key, kind, ...) Queue(nil, key, kind, ...) end

-- The same for what's this raid's business alone: forgotten if we're in another one by then.
function ns.SendInRaid(key, kind, ...) Queue(ns.ThisRaid(), key, kind, ...) end

-- Forgets a waiting message (someone else has said it), unless part of it has gone already.
function ns.DropLater(key)
    for i = #queue, 1, -1 do
        if queue[i].key == key and queue[i].next == 1 then table.remove(queue, i) end
    end
end

local arriving = {} -- [NameKey] = { id, n, parts }: the message each member is sending us

local function Arrived(m, text)
    local id, i, n, part = text:match("^(%d+):(%d+):(%d+):(.*)$")
    i, n = tonumber(i), tonumber(n)
    if not n or n > PARTS_MAX then return end
    local a = arriving[m.key]
    if i == 1 then
        a = { id = id, n = n, parts = {} }
        arriving[m.key] = a
    elseif not a or a.id ~= id or a.n ~= n or i ~= #a.parts + 1 then
        arriving[m.key] = nil -- a part is missing: it's asked for again some other time
        return
    end
    a.parts[i] = part
    if i == n then
        arriving[m.key] = nil
        Deliver(m, ns.Decode(concat(a.parts)))
    end
end

function ns.OnMessage(kind, fn)
    handlers[kind] = handlers[kind] or {}
    handlers[kind][#handlers[kind] + 1] = fn
end

ns.On("CHAT_MSG_ADDON", function(prefix, text, _, sender)
    if not Plain(prefix) or (prefix ~= PREFIX and prefix ~= LATER and prefix ~= DROPS) or not Plain(text) or not Plain(sender) or type(text) ~= "string" then return end
    local fields = prefix ~= LATER and ns.Decode(text)
    if fields and not handlers[fields[1]] then return end
    -- Only group members count; ourselves too (raid-wide messages come back to us), as "player".
    local m
    if ns.NameKey(sender) == ns.NameKey(ns.PlayerName()) then m = Myself() else m = ns.GroupMember(sender) end
    if not m then return end
    if fields then Deliver(m, fields) else Arrived(m, text) end
end)
