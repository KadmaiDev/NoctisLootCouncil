-- Who blesses whom: read from the messages paladins with PallyPower or Oathkeeper already send each
-- other (prefix PLPWR), so the raid check can say whose job a missing blessing is, also for a leader
-- who is no paladin and has neither. We only listen, and ask with the one message (REQ) that makes
-- them say what they have; nobody's assignments are ever changed from here.
--
-- After Oathkeeper's Blessings.lua (ours). Blessings and classes travel as numbers:
--   SELF <ranks>@<9 digits>           the blessing the sender gives each class ("n" or 0: none)
--   ASSIGN <paladin> <class> <b>      one class; MASSIGN <paladin> <b>: all; PASSIGN <paladin>@<9 digits>
--   NASSIGN <paladin> <class> <player> <b>[@...]   one player's own (0 takes it off); spaces as "_"
--   CLEAR [SKIP]                      nobody has anything
--   FREEASSIGN YES|NO | ...           whether anyone may change the sender's
-- A change to a paladin counts from themselves, the leader or an assistant, or if they allow anyone.
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end

local ipairs, pairs, type, pcall, tonumber = ipairs, pairs, type, pcall, tonumber
local Plain = ns.Plain

local PREFIX = "PLPWR"
local ASK_EVERY = 30 -- seconds
ns.BLESSING_NAMES = { "Wisdom", "Might", "Kings", "Salvation", "Light", "Sanctuary", "Sacrifice" }
local CLASSES = { "WARRIOR", "ROGUE", "PRIEST", "DRUID", "PALADIN", "HUNTER", "MAGE", "WARLOCK", "SHAMAN" }
local CLASS_ID = {}
for i, class in ipairs(CLASSES) do CLASS_ID[class] = i end

-- [name key] = { class = { [class number] = blessing }, single = { [player's key] = blessing }, free }
local pallys = {}
local askedAt

local function Pally(key)
    local p = pallys[key]
    if not p then
        p = { class = {}, single = {} }
        pallys[key] = p
    end
    return p
end

local function Number(text, high)
    local n = tonumber(text)
    return n and n >= 0 and n <= high and n % 1 == 0 and n or nil
end

local function Digits(p, digits)
    for i = 1, #CLASSES do p.class[i] = Number(digits:sub(i, i), 7) or 0 end
end

-- The paladin a change is about, if the sender may make it.
local function Changed(name, by)
    local m = ns.GroupMember((name:gsub("_", " ")))
    if not m then return nil end
    local p = pallys[m.key]
    if m.key == by.key or p and p.free
        or UnitIsGroupLeader and UnitIsGroupLeader(by.unit)
        or UnitIsGroupAssistant and UnitIsGroupAssistant(by.unit) then
        return Pally(m.key)
    end
end

local function Receive(by, msg)
    local digits = msg:match("^SELF [0-9a-fn]*@([0-9n]*)")
    if digits then return Digits(Pally(by.key), digits) end
    local name, class, b = msg:match("^ASSIGN (.+) (%d+) (%d+)$")
    if name then
        local p = Changed(name, by)
        class, b = Number(class, #CLASSES), Number(b, 7)
        if p and class and b then p.class[class] = b end
        return
    end
    name, digits = msg:match("^PASSIGN (.+)@([0-9n]*)")
    if name then
        local p = Changed(name, by)
        if p then Digits(p, digits) end
        return
    end
    name, b = msg:match("^MASSIGN (.+) (%d+)$")
    if name then
        local p = Changed(name, by)
        b = Number(b, 7)
        if p and b then
            for i = 1, #CLASSES do p.class[i] = b end
        end
        return
    end
    local list = msg:match("^NASSIGN (.+)")
    if list then
        for giver, player, blessing in list:gmatch("([^@ ]+) %d+ ([^@ ]+) (%d+)") do
            local p, m = Changed(giver, by), ns.GroupMember((player:gsub("_", " ")))
            blessing = Number(blessing, 7)
            if p and m and blessing then p.single[m.key] = blessing > 0 and blessing or nil end
        end
        return
    end
    local free = msg:match("^FREEASSIGN (%u+)")
    if free then
        Pally(by.key).free = free == "YES"
    elseif msg:find("^CLEAR") then
        for key, p in pairs(pallys) do
            local m = ns.GroupMember(key)
            if m and Changed(m.name, by) then p.class, p.single = {}, {} end
        end
    end
end

ns.On("CHAT_MSG_ADDON", function(prefix, msg, _, sender)
    if not Plain(prefix) or prefix ~= PREFIX or ns.previewing then return end
    if not Plain(msg) or type(msg) ~= "string" or not Plain(sender) then return end
    local by = ns.GroupMember(sender)
    if by and by.unit then Receive(by, msg) end
end)

-- Those who left are forgotten, and with the group everyone.
ns.On("GROUP_ROSTER_UPDATE", function()
    if ns.previewing then return end
    if not (IsInGroup and IsInGroup()) then
        pallys, askedAt = {}, nil
        return
    end
    for key in pairs(pallys) do
        if not ns.GroupMember(key) then pallys[key] = nil end
    end
end)

if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX) end

-- Asks the paladins what they give.
function ns.AskBlessings()
    if not (IsInGroup and IsInGroup()) or askedAt and GetTime() - askedAt < ASK_EVERY then return end
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
    if not send then return end
    askedAt = GetTime()
    pcall(send, PREFIX, "REQ", IsInRaid and IsInRaid() and "RAID" or "PARTY")
end

-- PallyPower on this computer doesn't answer its own player's question, but keeps what everyone
-- gives in plain sight: our own is read there.
local function FromPallyPower(key)
    local classes = type(PallyPower_Assignments) == "table" and PallyPower_Assignments
    if not classes then return nil end
    for name, list in pairs(classes) do
        if type(name) == "string" and ns.NameKey(name) == key and type(list) == "table" then
            local p = { class = {}, single = {} }
            for i = 1, #CLASSES do p.class[i] = Number(list[i], 7) or 0 end
            local own = type(PallyPower_NormalAssignments) == "table" and PallyPower_NormalAssignments[name]
            for _, players in pairs(type(own) == "table" and own or {}) do
                for player, b in pairs(type(players) == "table" and players or {}) do
                    local k, n = ns.NameKey(player), Number(b, 7)
                    if k and n and n > 0 then p.single[k] = n end
                end
            end
            return p
        end
    end
end

-- The blessing (its number) this paladin is to give this raider; 0: none; nil: they haven't said.
function ns.BlessingFor(paladin, raider)
    if ns.previewing then return ns.SampleBlessing(paladin, raider) end
    local p = paladin.key == ns.NameKey(ns.PlayerName()) and FromPallyPower(paladin.key) or pallys[paladin.key]
    if not p then return nil end
    return p.single[raider.key] or p.class[CLASS_ID[raider.class] or 0] or 0
end
