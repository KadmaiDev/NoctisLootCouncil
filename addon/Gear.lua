-- What raiders wear, for the council: what a council item would replace (both rings, both trinkets,
-- both one-handers), their gear score (the average item level of everything they have on), and how
-- many of the pieces they have on are recommended for their spec, by the guides (BestInSlot.lua).
--
-- A raider's own addon sends all of it with their bid from the pop-up, or by itself when they roll for a
-- council item instead (G). For those without the addon, and older ones that don't send a score, the
-- loot master's and each council member's addon looks for itself, as the Inspect menu does, one
-- raider at a time: they have to be near enough. Nobody is inspected but those who want the item.
--
-- The loot master decides whether the council is shown gear scores and recommended counts (Settings,
-- Council, or /nlc gearscore and /nlc reccount): on unless turned off. Off, nobody's is asked for,
-- sent or worked out.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, type, tostring, tonumber, concat, time, pcall = ipairs, type, tostring, tonumber, table.concat, time, pcall
local xpcall = xpcall
local Plain = ns.Plain
local issecretvalue = issecretvalue or function() return false end

local MAIN, OFF, RANGED = 16, 17, 18
local SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 },
    INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 },
    INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
    INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 },
    INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 },
    INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 },
    INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
local ARMOUR = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 } -- no shirt (4) or tabard (19)

-- What a unit wears in a slot: its link (nil while the client is still loading the item), its item ID,
-- and true if the game won't say. Nothing at all for an empty slot.
local function Worn(unit, slot)
    local link = GetInventoryItemLink and GetInventoryItemLink(unit, slot)
    local id = GetInventoryItemID and GetInventoryItemID(unit, slot)
    local hidden = issecretvalue(link) or issecretvalue(id)
    if not Plain(link) or type(link) ~= "string" then link = nil end
    if not Plain(id) or type(id) ~= "number" or id <= 0 then id = nil end
    id = link and ns.ItemID(link) or id
    return link, id, hidden and not id
end

local function EquipLoc(link)
    local _, _, _, loc = C_Item.GetItemInfoInstant(link)
    return Plain(loc) and loc or nil
end

-- The slots an item goes in, or a tier token's piece does; nil for anything that isn't worn.
function ns.ItemSlots(link)
    local slots = SLOTS[EquipLoc(link) or ""]
    local token = not slots and ns.TOKEN_SLOTS[ns.ItemID(link) or 0]
    return slots or token and { token } or nil
end

-- The item IDs worn in an item's slots, comma-separated (0 for an empty slot): ours, or a unit's
-- being inspected. "" for an item that isn't worn, or if the game won't say what's in one of them.
function ns.WornIDs(link, unit)
    local ids = {}
    for _, slot in ipairs(ns.ItemSlots(link) or {}) do
        local _, id, hidden = Worn(unit or "player", slot)
        if hidden then return "" end
        ids[#ids + 1] = tostring(id or 0)
    end
    return concat(ids, ",")
end

local function ItemLevel(link)
    local level
    if C_Item.GetDetailedItemLevelInfo then level = C_Item.GetDetailedItemLevelInfo(link) end
    if not Plain(level) and C_Item.GetItemInfo then
        local _
        _, _, _, level = C_Item.GetItemInfo(link)
    end
    if Plain(level) and type(level) == "number" and level > 0 then return level end
end

-- The average item level of what's worn, ours or a unit's being inspected: 14 slots and the two
-- hands, an empty one counting as nothing, a two-hander for both hands; and the ranged slot (or
-- relic) if there's anything in it. nil if it can't be told, or not yet.
function ns.GearScore(unit)
    unit = unit or "player"
    local total, slots, waiting = 0, #ARMOUR + 2, false
    local function Level(slot)
        local link, id, hidden = Worn(unit, slot)
        local level = link and ItemLevel(link)
        if hidden or (id and not level) then waiting = true end
        return level or 0, link
    end
    for _, slot in ipairs(ARMOUR) do total = total + Level(slot) end
    local main, mainLink = Level(MAIN)
    local off, offLink = Level(OFF)
    if mainLink and not offLink and EquipLoc(mainLink) == "INVTYPE_2HWEAPON" then off = main end
    local ranged, rangedLink = Level(RANGED)
    if rangedLink then slots = slots + 1 end
    total = total + main + off + ranged
    if waiting or total == 0 then return nil end
    return total / slots
end

-- "62.4"
function ns.ScoreText(score) return ("%.1f"):format(score) end

function ns.GearScoresOn() return not ns.db.gearScoreOff end

ns.Command("gearscore", function(text)
    text = text:lower()
    if text == "off" then ns.db.gearScoreOff = true elseif text == "on" then ns.db.gearScoreOff = nil end
    if ns.OptionsChanged then ns.OptionsChanged() end
    ns.Say(ns.GearScoresOn()
        and L["The council sees each candidate's gear score, the average item level of what they wear, on items you run (from the next one on). /nlc gearscore off hides it."]
        or L["Gear scores are off on items you run (from the next one on). /nlc gearscore on shows them to the council."])
end, L["on|off: whether the council sees each candidate's gear score, on items you run (on by default)"])

-- The pieces a unit wears (us, or whoever is being inspected) that are recommended for their spec:
-- their IDs. nil if their spec can't be told, or the game won't say all they wear, or shows nothing.
-- Their spec is the talent tab given; without one, ours is the spec items are recommended for
-- (BestInSlot.lua), anyone else's the one they're in. By Wowhead's list, unless another guide is given.
function ns.BisWorn(unit, tab, guide)
    if not tab then
        if unit == "player" then tab = ns.MyTab() else tab = ns.TalentTab(true) end
    end
    local _, class
    if UnitClass then _, class = UnitClass(unit) end
    if not tab or not Plain(class) then return nil end
    local ids, unsaid = {}, false
    local function Add(slot)
        local _, id, hidden = Worn(unit, slot)
        ids[#ids + 1] = id
        unsaid = unsaid or hidden
    end
    for _, slot in ipairs(ARMOUR) do Add(slot) end
    for slot = MAIN, RANGED do Add(slot) end
    return #ids > 0 and not unsaid and ns.BisAmong(ids, class, tab, guide) or nil
end

function ns.BisCountsOn() return not ns.db.bisCountOff end

local function RecCount(text)
    text = text:lower()
    if text == "off" then ns.db.bisCountOff = true elseif text == "on" then ns.db.bisCountOff = nil end
    if ns.OptionsChanged then ns.OptionsChanged() end
    ns.Say(ns.BisCountsOn()
        and L["The council sees how many of the pieces each candidate wears are recommended for their spec by the guides, on items you run (from the next one on). /nlc reccount off hides it."]
        or L["Recommended counts are off on items you run (from the next one on). /nlc reccount on shows them to the council."])
end
ns.Command("reccount", RecCount, L["on|off: whether the council sees how many recommended pieces each candidate already has, on items you run (on by default)"])
ns.Command("biscount", RecCount) -- as it was called up to 1.9

---------------------------------------------------------------------------
-- Ours, sent to the council
---------------------------------------------------------------------------
-- What goes with a bid on this item: the worn IDs, our score, our spec's talent tab and how many
-- recommended pieces we wear; "" for what can't be told, or the loot master doesn't want: want = {
-- scores, counts }. Before the count, "" where 1.5 to 1.9 have how many best in slot pieces: their
-- councils look for themselves.
function ns.MyGear(link, want)
    local score = want.scores and ns.GearScore()
    local tab = ns.MyTab(link)
    local have = want.counts and ns.BisWorn("player", tab)
    return ns.WornIDs(link), score and ns.ScoreText(score) or "", tab or "", "", have and #have or ""
end

-- What the loot master wants of it, from the last field of a council's start: "g" gear scores, "c"
-- recommended counts, "gc" both.
function ns.WantedGear(text)
    text = text or ""
    return { scores = text:find("g", 1, true) ~= nil, counts = text:find("c", 1, true) ~= nil }
end

-- The council item taking bids, from its loot master's message: { sid, from = their NameKey, item =
-- link or ID, names = who bids go to, ends, want (ns.WantedGear), sent = true once ours has gone }.
-- Only while it takes bids: a roll after that is for something else, and nobody's business.
local asked

-- Forgets it (the preview starting or ending).
function ns.DropGear() asked = nil end

ns.OnMessage("S", function(m, sid, id, kind, seconds, lm, council, link, _, _, want)
    if not ns.MayRunLoot(m.unit) then return end
    if kind == "roll" then asked = nil return end -- rolls are for that item now
    sid, id = tonumber(sid), tonumber(id)
    if kind ~= "council" or not sid or not id or ns.NameKey(lm) ~= m.key then return end
    local names = { lm }
    for name in (council or ""):gmatch("[^,]+") do names[#names + 1] = name end
    asked = { sid = sid, from = m.key, item = link and link ~= "" and link or "item:" .. id, names = names,
        ends = time() + (tonumber(seconds) or 30), want = ns.WantedGear(want) }
end)

-- Bids closed (P), or it's over (E).
local function Closed(m, sid)
    if asked and tonumber(sid) == asked.sid and m.key == asked.from then asked = nil end
end
ns.OnMessage("P", Closed)
ns.OnMessage("E", Closed)

-- We left the group, or its loot master did.
ns.On("GROUP_ROSTER_UPDATE", function()
    if asked and not (IsInGroup and IsInGroup() and ns.GroupMember(asked.names[1])) then asked = nil end
end)

-- Our bid from the pop-up has gone, with our gear in it.
function ns.GearSent(sid)
    if asked and asked.sid == sid then asked.sent = true end
end

-- We rolled for it instead (the pop-up off, or typed): the roll is the bid, and this goes with it.
ns.On("CHAT_MSG_SYSTEM", function(text)
    local a = asked
    if not a or a.sent or time() > a.ends then return end
    local m, _, low, high = ns.ParseRoll(text)
    if not m or m.key ~= ns.NameKey(ns.PlayerName()) or low ~= 1 or (high ~= 100 and high ~= 99) then return end
    a.sent = true
    ns.SendTo(a.names, "G", a.sid, ns.MyGear(a.item, a.want))
end)

---------------------------------------------------------------------------
-- Someone else's, by inspecting them
---------------------------------------------------------------------------
local GAP = 1.5     -- seconds between two: the game answers only so many
local ANSWER = 3    -- how long to wait for the game's answer
local AGAIN = 5     -- until someone out of reach, or unanswered, is tried again
local TRIES = 12
local LOADING = 0.5 -- until items the client is still loading are read again
local LOADS = 6

local queue = {}    -- { name, item, want, stop = fn, done = fn, tries, after }
local working = false
local asking        -- the one being inspected, with .guid
local lastReady     -- whose data the game has now: the GUID of the last INSPECT_READY

local Work

local function Later(seconds)
    C_Timer.After(seconds, Work)
end

local function Again(q)
    asking = nil
    q.tries, q.after = q.tries + 1, time() + AGAIN
    if q.tries < TRIES then queue[#queue + 1] = q end
    Later(GAP)
end

-- Can the game be asked about this unit now? Not while the player has the inspect window open: it
-- shows whoever was asked about last.
local function CanLook(unit)
    if InspectFrame and InspectFrame.IsShown and InspectFrame:IsShown() then return false end
    if not (NotifyInspect and CanInspect and UnitGUID) then return false end
    local near = true
    if UnitIsVisible then near = UnitIsVisible(unit) end
    if Plain(near) and not near then return false end
    local ok, can = pcall(CanInspect, unit)
    return ok and Plain(can) and can and true or false
end

-- What the game shows of them now: { ids, score, tab, have }, each nil if it can't be told; nil if it
-- isn't theirs it has (another addon may have asked about someone else since). Counted for the spec they
-- said they bid as, if they did: it needn't be the one they're in.
local function Seen(q)
    local m = ns.GroupMember(q.name)
    local unit = m and m.unit
    local guid
    if unit then guid = UnitGUID(unit) end
    if not Plain(guid) or guid ~= q.guid or guid ~= lastReady then return nil end
    local tab = q.tab() or ns.TalentTab(true)
    local have = q.want.counts and tab and ns.BisWorn(unit, tab)
    return { ids = ns.WornIDs(q.item, unit), score = q.want.scores and ns.GearScore(unit) or nil,
        tab = tab, have = have and #have or nil }
end

-- The game has their gear: read again for a moment while it can't give a score, as the client is
-- still loading items. An error is told like any other, and they wait for another turn: whatever
-- happens to one, the rest of the queue goes on.
local function Read(q, loads)
    if asking ~= q then return end
    local ok, seen = xpcall(function() return Seen(q) end, geterrorhandler())
    if not ok or not seen then return Again(q) end
    if q.want.scores and not seen.score and loads < LOADS then
        C_Timer.After(LOADING, function() Read(q, loads + 1) end)
        return
    end
    asking = nil
    Later(GAP)
    q.done(seen.ids, seen.score, seen.tab, seen.have)
end

ns.On("INSPECT_READY", function(guid)
    lastReady = Plain(guid) and guid or nil
    local q = asking
    if q and lastReady and q.guid == lastReady and not q.answered then
        q.answered = true
        C_Timer.After(0, function() Read(q, 0) end) -- the game's own handlers first
    end
end)

Work = function()
    if asking then return end
    local q
    for i, each in ipairs(queue) do
        if (each.after or 0) <= time() then q = table.remove(queue, i) break end
    end
    if not q then
        if #queue > 0 then return Later(1) end
        working = false
        return
    end
    local m = ns.GroupMember(q.name)
    if not m or not m.unit or q.stop() then return Work() end
    if not CanLook(m.unit) then
        q.tries, q.after = q.tries + 1, time() + AGAIN
        if q.tries < TRIES then queue[#queue + 1] = q end
        return Work()
    end
    local guid = UnitGUID(m.unit)
    asking, q.answered, q.guid = q, nil, Plain(guid) and guid or nil
    if not q.guid or not pcall(NotifyInspect, m.unit) then return Again(q) end
    C_Timer.After(ANSWER, function()
        if asking == q and not q.answered then Again(q) end
    end)
end

-- Looks at what a group member wears: done(ids, score, tab, recommended pieces), each nil if it
-- can't be told or isn't wanted ({ scores, counts }), once they're near enough; never if stop() says it's no longer wanted, or they stay out of reach.
-- tab() is the talent tab they've said is theirs, if they have by then.
function ns.LookAt(name, item, want, stop, done, tab)
    if ns.previewing then return ns.PreviewLook(name, done) end
    if not (C_Timer and C_Timer.After) then return end
    queue[#queue + 1] = { name = name, item = item, want = want, stop = stop, done = done, tab = tab, tries = 0 }
    if not working then
        working = true
        Work()
    end
end
