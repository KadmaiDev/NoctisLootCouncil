-- Who needs a repair, for the raid check: what each raider's addon last said of their gear (this one,
-- DBM, or any other that carries LibDurability; the loot addon's Durability.lua speaks its messages).
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end

local pairs = pairs

local ASK_EVERY = 30 -- seconds, while the raid check is open
local OLD = 300      -- seconds after which an answer says nothing about now

local heard = {} -- [name key] = { percent, broken, at }
local askedAt

function ns.DurabilityHeard(m, percent, broken)
    -- "0,0" is what the library says for someone wearing nothing that can break.
    heard[m.key] = not (percent == 0 and broken == 0) and { percent = percent, broken = broken, at = GetTime() } or nil
end

ns.On("GROUP_ROSTER_UPDATE", function()
    for key in pairs(heard) do
        if not ns.GroupMember(key) then heard[key] = nil end
    end
end)

function ns.AskDurability()
    if ns.previewing or not (IsInGroup and IsInGroup()) or askedAt and GetTime() - askedAt < ASK_EVERY then return end
    askedAt = GetTime()
    ns.RequestDurability()
end

-- A raider's percent left and broken items, or nil if we don't know.
function ns.DurabilityOf(m)
    if ns.previewing then return ns.SampleDurability(m) end
    if m.unit and m.key == ns.NameKey(ns.PlayerName()) then return ns.MyDurability() end
    local d = heard[m.key]
    if d and GetTime() - d.at <= OLD then return d.percent, d.broken end
end
