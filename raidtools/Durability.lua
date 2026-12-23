-- Who needs a repair, for the raid check: what each raider's addon last said of their gear (this one,
-- DBM, or any other that carries LibDurability; the loot addon's Durability.lua speaks its messages).
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end

local pairs, random = pairs, math.random

-- While the raid check is open everyone is asked again this many seconds after they last were, by us,
-- by another's raid check or by a ready check (which every addon answers unasked), and up to SPREAD
-- more: with it open on many screens, the first to ask does it for all.
local ASK_EVERY, SPREAD = 30, 20
local OLD = 300      -- seconds after which an answer says nothing about now

local heard = {} -- [name key] = { percent, broken, at }
local askedAt -- when we last asked
local due = 0 -- when the open window asks next

local function Later() due = GetTime() + ASK_EVERY + random() * SPREAD end

function ns.DurabilityHeard(m, percent, broken)
    -- "0,0" is what the library says for someone wearing nothing that can break.
    heard[m.key] = not (percent == 0 and broken == 0) and { percent = percent, broken = broken, at = GetTime() } or nil
end

ns.On("GROUP_ROSTER_UPDATE", function()
    for key in pairs(heard) do
        if not ns.GroupMember(key) then heard[key] = nil end
    end
    if IsInGroup and not IsInGroup() then askedAt, due = nil, 0 end -- the next group hasn't been asked
end)

-- Everyone is about to answer, or just did, without us asking: a ready check, or someone asked both
-- the newer libraries and the older ones, as another raid check does (either alone misses the others).
ns.On("READY_CHECK", Later)
ns.DurabilityAsked = Later

-- now = someone opened the raid check by hand: asked at once, unless we just did.
function ns.AskDurability(now)
    if ns.previewing or not (IsInGroup and IsInGroup()) then return end
    if now then
        if askedAt and GetTime() - askedAt < ASK_EVERY then return end
    elseif GetTime() < due then
        return
    end
    askedAt = GetTime()
    Later()
    ns.RequestDurability()
end

-- A raider's percent left and broken items, or nil if we don't know.
function ns.DurabilityOf(m)
    if ns.previewing then return ns.SampleDurability(m) end
    if m.unit and m.key == ns.NameKey(ns.PlayerName()) then return ns.MyDurability() end
    local d = heard[m.key]
    if d and GetTime() - d.at <= OLD then return d.percent, d.broken end
end
