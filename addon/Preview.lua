-- /nlc preview: the addon's windows on a sample raid, to see what raiders, the loot master and
-- the council get without being in a raid.
--
-- It isn't a mock-up: the real rolls, council and windows run, on a sandbox.
--  * The saved data is swapped for sample data (the item list, the loot log, tonight's drops, the
--    council), so nothing of the preview is saved, and so nothing reaches the companion app or
--    Discord. Everything else (window size, milestones) stays the real thing.
--  * Nothing is sent: raid chat lines are shown to the player only, a broadcast comes straight
--    back as it would in a raid, whispers to the sample raiders go nowhere (ns.previewing in
--    Core.lua and Comms.lua), and the pop-up's roll is made here instead of by the game.
--  * The raid is eight sample raiders who roll, bid and vote by themselves, through the same
--    handlers the game's chat lines and addon messages arrive at.
-- Only on your own: it won't start in a group, and joining one, a loading screen or a boss pull
-- ends it. Closing its bar (or Escape) ends it too.
--
-- Three views, each a button on the bar:
--   raider   the raid's loot window as two raiders open a boss's bodies, then the pop-up for a roll item
--            and the one for a council item
--   master   the loot master's window with a night's drops, one on a body only a raider has opened, and a
--            roll running; its buttons work
--            (roll, council with the loot master's controls, disenchant)
--   council  a council member's window while another loot master runs a council item
-- And with the raid tools on (an addon of their own):
--   raidcheck  who in the sample raid is missing buffs, a flask or food (raidtools/Preview.lua)
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local time, ipairs, pairs, random, tostring, type, sort = time, ipairs, pairs, math.random, tostring, type, table.sort

local VOTIVE, GLOOM, BREAST, SHAWL, MACE, SHIELD, BELT = 278519, 278426, 279486, 279484, 278555, 278658, 279517
local NAMES = { [VOTIVE] = "Votive Ring", [GLOOM] = "Gloomrunner's Ring", [BREAST] = "Dynastic Breastplate",
    [SHAWL] = "Shawl of the Seventh Vision", [MACE] = "Deepscar Knucklebreaker", [SHIELD] = "Crystalline Rampart",
    [BELT] = "Frost Giant Belt" }
-- What the sample raiders wear in a council item's slot (items the client may have to load).
local WORN = { 12618, 14624, 11926, 22302, 18727, 10041, 15855, 10795, 13098, 19325 }

-- Name, class, gear score, the talent tab most of their points are in, recommended pieces worn.
local RAID = {
    { "Seren Vale", "PRIEST", 60.7, 2, 6 }, { "Doran Pike", "WARRIOR", 62.3, 3, 9 }, { "Ilsa Marrow", "WARLOCK", 61.2, 1, 7 },
    { "Corvin Dusk", "ROGUE", 61.9, 1, 8 }, { "Bran Holloway", "PALADIN", 58.4, 2, 4 }, { "Mira Thornfield", "SHAMAN", 57.8, 3, 3 },
    { "Odo Fenwick", "MAGE", 59.1, 2, 5 }, { "Tobin Ashgrove", "WARRIOR", 52.6, 3, 1, trial = true },
}
local LEADER = "Seren Vale" -- the loot master where it isn't you

-- A council item's bids: { seconds in, who, "ms"|"os", tag number or nil, note, what they wear },
-- or roll = n for a raider without the addon (looks = what our addon sees them wearing). Doran and Seren are on the council: bidding main
-- spec, they sit the vote out.
local BIDS = {
    [BREAST] = {
        { 3, "Doran Pike", "ms", 1, "Main tank, and the last piece I'm missing", 12618 },
        { 5, "Bran Holloway", "ms", 2, nil, 14624 },
        { 7, "Tobin Ashgrove", roll = 63, looks = "14624" },
        { 9, "Mira Thornfield", "os", 4, "For my off-spec set", 11926 },
    },
    [SHAWL] = {
        { 3, "Seren Vale", "ms", 1, nil, 22302 },
        { 5, "Ilsa Marrow", "ms", 2, "Replaces a level 52 blue", 10041 },
        { 7, "Odo Fenwick", "ms", 3, nil, 18727 },
        { 9, "Mira Thornfield", "os" },
    },
}
local OTHER_BIDS = {
    { 3, "Corvin Dusk", "ms", 2 }, { 5, "Bran Holloway", "ms", 1, "I'd wear this for months" },
    { 7, "Tobin Ashgrove", roll = 63 }, { 9, "Mira Thornfield", "os", 4 },
}
-- The council member's view: a ring, so both of what everyone wears.
local RING_BIDS = {
    { 3, "Bran Holloway", "ms", 2, nil, "15855,10795" }, { 5, "Corvin Dusk", "ms", 3, "Would use it for threat fights", "13098,19325" },
    { 7, "Tobin Ashgrove", roll = 63, looks = "15855,13098" }, { 9, "Mira Thornfield", "os", 4, nil, "10795,13098" },
}
-- The roll the loot master's view opens with: one of each kind, and one that doesn't count.
local FIRST_ROLL = {
    { 3, "Corvin Dusk", 91 }, { 5, "Bran Holloway", 97 }, { 7, "Mira Thornfield", 88, 99 },
    { 9, "Tobin Ashgrove", 99 }, { 11, "Odo Fenwick", 42 }, { 13, "Ilsa Marrow", 37, 50 },
}

local run = 0     -- each view's number: timers set by an earlier one do nothing
local real        -- { db, tonight, nameless } while previewing: put back when it ends
local members = {}
local frame
local view
local ending

local function Link(id)
    return ("|cnIQ4:|Hitem:%d::::::::60::::::::::|h[%s]|h|r"):format(id, NAMES[id])
end

local function Me() return ns.PlayerName() or "You" end

-- A sample raider as a group member (Core.lua's ns.GroupMember asks while previewing).
function ns.PreviewMember(key)
    local m = members[key]
    return m and { name = m.name, key = m.key, class = m.class, trial = m.trial }
end

function ns.PreviewMembers()
    local out = {}
    for key in pairs(members) do out[#out + 1] = ns.PreviewMember(key) end
    return out
end

---------------------------------------------------------------------------
-- The sandbox
---------------------------------------------------------------------------
-- Saved fields the preview has its own copy of; any other reads and writes the real data.
local OWN = { items = true, log = true, drops = true, undone = true, got = true, councils = true, night = true,
    decisionsAt = true, disenchanter = true, trialRanks = true, popupOff = true,
    encounters = true, bossSources = true, instances = true }

local function Sandbox(db, own)
    return setmetatable({}, {
        __index = function(_, k)
            if OWN[k] then return own[k] end
            return db[k]
        end,
        __newindex = function(_, k, v)
            if OWN[k] then own[k] = v else db[k] = v end
        end,
    })
end

-- A raid night so far: what's on the list, what dropped tonight and who has had what.
local function Sample()
    local now, day = time(), 86400
    local items = {}
    for id in pairs(NAMES) do items[id] = { link = Link(id), q = 4, seen = 1, first = now - 7 * day, last = now } end
    items[VOTIVE].handling, items[GLOOM].handling, items[MACE].handling = "roll", "roll", "roll"
    items[BREAST].handling, items[BREAST].note = "council", L["Tanks first, then plate damage dealers"]
    items[SHAWL].handling, items[SHAWL].note = "council", L["Healers first"]
    local function Won(id, who, class, ago, how, roll, note)
        return { id = id, link = Link(id), who = who, class = class, at = now - ago, how = how, roll = roll, note = note }
    end
    local log = {
        Won(SHAWL, "Ilsa Marrow", "WARLOCK", 11 * day, "council", nil, L["council vote, %d of %d"]:format(2, 3)),
        Won(BELT, "Doran Pike", "WARRIOR", 7 * day, "ms", 77),
        Won(GLOOM, "Ilsa Marrow", "WARLOCK", 4 * day, "ms", 58),
        Won(MACE, "Corvin Dusk", "ROGUE", 4 * day, "ms2", 93),
        Won(VOTIVE, "Bran Holloway", "PALADIN", 2400, "ms", 84),
        Won(GLOOM, "Mira Thornfield", "SHAMAN", 1500, "os", 61),
    }
    local function Drop(id, boss, ago, n, new)
        return { id = id, link = Link(id), boss = boss, n = n or 1, at = now - ago, new = new }
    end
    local tonight = {
        Drop(VOTIVE, "Bandalar, Summit Guardian", 2700), Drop(GLOOM, "Old Gloomlurker", 1800, 2),
        Drop(BREAST, "Ancient of Decay", 900), Drop(SHAWL, "Ancient of Decay", 900),
        Drop(MACE, "Chillhowl", 300), Drop(SHIELD, "Amethrax", 60, 1, true), Drop(BELT, nil, 30, 2),
    }
    local own = { items = items, log = log, drops = {}, undone = {}, got = {}, councils = { [ns.NameKey(Me())] = { Me(), "Seren Vale", "Doran Pike" } },
        disenchanter = "Odo Fenwick", decisionsAt = now - 3 * 3600, encounters = {}, bossSources = {}, instances = {} }
    return own, tonight
end

-- Everything running is forgotten and the sample night starts over.
local function Fresh()
    run = run + 1
    ns.DropRaidLoot()
    ns.PopupClose()
    ns.DropRoll()
    ns.DropCouncil()
    ns.DropGear()
    local own, tonight = Sample()
    ns.db, ns.tonight, ns.nameless = Sandbox(real.db, own), tonight, {}
    if ns.DropsChanged then ns.DropsChanged() end
end

local function After(seconds, fn)
    local mine = run
    if not (C_Timer and C_Timer.After) then return end
    C_Timer.After(seconds, function()
        if ns.previewing and run == mine then fn() end
    end)
end

local function Hide(name)
    local w = _G[name]
    if w and w.IsShown and w:IsShown() then w:Hide() end
end

local function End()
    if not ns.previewing or ending then return end
    ending = true
    run = run + 1
    ns.DropRaidLoot()
    ns.PopupClose()
    ns.DropRoll()
    ns.DropCouncil()
    ns.DropGear()
    Hide("NoctisLootCouncilLoot")
    Hide("NoctisLootCouncilCouncil")
    Hide("NoctisLootCouncilRaidCheck")
    if ns.FreshRaidCheckSample then ns.FreshRaidCheckSample() end
    ns.previewing = nil
    ns.db, ns.tonight, ns.nameless = real.db, real.tonight, real.nameless
    real, view = nil, nil
    wipe(members)
    if frame and frame:IsShown() then frame:Hide() end
    ending = nil
    ns.Say(L["The preview is over: you're back on your own loot list and log."])
end

local function Begin()
    if ns.previewing then return true end
    if IsInGroup and IsInGroup() then
        ns.Say(L["The preview is for when you're on your own: leave the group first."])
        return false
    end
    local s = ns.CouncilSession()
    if ns.CurrentRoll() or (s and s.phase ~= "done") then
        ns.Say(L["A roll or a council item is running: finish it before the preview."])
        return false
    end
    for _, r in ipairs(RAID) do
        local key = ns.NameKey(r[1])
        members[key] = { name = r[1], key = key, class = r[2], trial = r.trial, score = r[3], tab = r[4], have = r[5] }
    end
    real = { db = ns.db, tonight = ns.tonight, nameless = ns.nameless }
    ns.previewing = true
    Fresh()
    if C_Item and C_Item.RequestLoadItemDataByID then
        for _, id in ipairs(WORN) do pcall(C_Item.RequestLoadItemDataByID, id) end
        for id in pairs(NAMES) do pcall(C_Item.RequestLoadItemDataByID, id) end
    end
    return true
end

---------------------------------------------------------------------------
-- The sample raiders
---------------------------------------------------------------------------
-- A roll, as the line everyone in the group sees in chat.
local function Rolls(name, roll, high)
    if type(RANDOM_ROLL_RESULT) ~= "string" then return end
    ns.Fire("CHAT_MSG_SYSTEM", RANDOM_ROLL_RESULT:format(name, roll, 1, high or 100))
end

-- Your own roll from the pop-up (Popup.lua): made here and shown to you, since a real /roll
-- would go to the server.
function ns.PreviewRoll(high)
    if type(RANDOM_ROLL_RESULT) ~= "string" then return end
    local roll = random(1, high)
    ns.Say(L["Your roll (preview): %s"]:format(RANDOM_ROLL_RESULT:format(Me(), roll, 1, high)))
    Rolls(Me(), roll, high)
end

-- A bid or a vote, as the message their addon would whisper us.
local function Sends(name, kind, ...)
    local m = ns.PreviewMember(ns.NameKey(name))
    if m then ns.Receive(m, kind, ...) end
end

local function Bid(s, b)
    if ns.CouncilSession() ~= s or s.phase ~= "bids" then return end
    local m = members[ns.NameKey(b[2])]
    m.looks = b.looks
    if b.roll then return Rolls(b[2], b.roll) end
    Sends(b[2], "B", s.sid, b[3], b[4] and ns.BID_TAGS[b[4]] or "", b[5] or "", "", b[6] and tostring(b[6]) or "",
        ns.ScoreText(m.score), m.tab, "", m.have)
end

-- What the council is shown of the candidates' gear, by our own settings.
local function Shown() return (ns.GearScoresOn() and "g" or "") .. (ns.BisCountsOn() and "c" or "") end

-- What our addon would see on a sample raider without the addon, a moment later (Gear.lua).
function ns.PreviewLook(name, done)
    local m = members[ns.NameKey(name)]
    if m then After(1, function() done(m.looks, m.score, m.tab, m.have) end) end
end

-- The candidate a sample council member votes for: the nth main-spec bidder who isn't on the
-- council (their own loot aside, they'd look at the raiders first).
local function Choice(s, n)
    local outside, all = {}, {}
    for _, b in ipairs(ns.Candidates(s)) do
        if b.resp == "ms" then
            all[#all + 1] = b.key
            if not s.voters[b.key] then outside[#outside + 1] = b.key end
        end
    end
    local list = #outside > 0 and outside or all
    return list[(n - 1) % #list + 1]
end

-- The sample council members vote: each a few seconds after the last. `split` has them disagree.
local function CouncilVotes(s, split)
    local n = 0
    for _, name in ipairs(s.council) do
        local key = ns.NameKey(name)
        if members[key] then
            n = n + 1
            local mine = n
            After(1 + 3 * n, function()
                if ns.CouncilSession() ~= s or s.phase ~= "vote" or not ns.CanVote(s, key) then return end
                local cand = Choice(s, split and mine or 1)
                if cand then Sends(name, "V", s.sid, cand, mine % 2 == 1 and "upgrade,loot" or "fit,upgrade") end
            end)
        end
    end
end

-- A roll started (by the loot master's buttons, or a council's roll-off): the raiders roll.
local firstRoll
local seenRoll, seenRound
local function WatchRoll()
    local r = ns.CurrentRoll()
    if not r then
        seenRoll = nil
        return
    end
    if r == seenRoll and r.round == seenRound then return end
    local new = r ~= seenRoll
    seenRoll, seenRound = r, r.round
    local function Later(seconds, name, roll, high)
        After(seconds, function()
            if ns.CurrentRoll() == r then Rolls(name, roll, high) end
        end)
    end
    if r.tied then -- a tie for first: those tied roll again
        for key in pairs(r.tied) do
            if members[key] then Later(random(2, 5), members[key].name, random(1, 100)) end
        end
    elseif r.only then -- a roll-off
        for key in pairs(r.only) do
            if members[key] then Later(random(2, 6), members[key].name, random(1, 100)) end
        end
    elseif new and not firstRoll and r.id == MACE then
        firstRoll = true
        for _, e in ipairs(FIRST_ROLL) do Later(e[1], e[2], e[3], e[4]) end
    elseif new then
        local keys = {}
        for key in pairs(members) do keys[#keys + 1] = key end
        sort(keys)
        local from = random(1, #keys)
        for i = 1, 4 do
            local m = members[keys[(from + i * 3) % #keys + 1]]
            Later(1 + i * 2, m.name, random(1, i == 3 and 99 or 100), i == 3 and 99 or 100)
        end
    end
end

-- A council item you started as loot master: the raiders bid, then the council's others vote.
local seenSession, seenPhase
local function WatchCouncil()
    local s = ns.CouncilSession()
    if not s or (s == seenSession and s.phase == seenPhase) then return end
    seenSession, seenPhase = s, s.phase
    if not s.mine then return end -- another loot master's: the council view plays that itself
    if s.phase == "bids" then
        for _, b in ipairs(BIDS[s.id] or OTHER_BIDS) do
            After(b[1], function() Bid(s, b) end)
        end
    elseif s.phase == "vote" then
        CouncilVotes(s)
    end
end

-- The windows' own refreshes, then the raiders' turn. Nothing is done at once: only timers set.
local rollChanged, councilChanged = ns.RollChanged, ns.CouncilChanged
ns.RollChanged = function()
    if rollChanged then rollChanged() end
    if ns.previewing then WatchRoll() end
end
ns.CouncilChanged = function()
    if councilChanged then councilChanged() end
    if ns.previewing then WatchCouncil() end
end

---------------------------------------------------------------------------
-- The views
---------------------------------------------------------------------------
local function Told(text)
    ns.Say(L["Preview: %s"]:format(text))
end

-- Calls fn once the pop-up has gone (a choice, or its time running out).
local function WhenPopupCloses(fn)
    After(1, function()
        if ns.PopupOpen() then return WhenPopupCloses(fn) end
        fn()
    end)
end

-- In the raider's view the mace and the ring are recommended for the player's spec, whatever they are: one's
-- rolled and one goes to the council.
function ns.PreviewBis(item)
    local id = type(item) == "number" and item or ns.ItemID(item)
    return view == "raider" and (id == MACE or id == GLOOM)
end

-- A drop on one of a boss's bodies, as the message of whoever opened it. The Council of Thorns has two.
local BOSS, FIRST, SECOND = 3347, "n250085", "n250083"
local function Reports(name, id, body, n)
    Sends(name, "D", BOSS, body, n or 1, 0, Link(id), "Council of Thorns")
end

-- The loot master's addon ends an item: its award, and the end of its roll or council.
local function Wins(sid, id, who, class, how, roll)
    local at = time()
    ns.db.log[#ns.db.log + 1] = { id = id, link = Link(id), who = who, class = class, how = how, roll = roll, at = at }
    Sends(LEADER, "E", sid, who, id, at)
    ns.DropsChanged()
end

-- One council item as a raider sees it, then fn.
local function CouncilItem(id, who, class, fn)
    local lm, sid = ns.PreviewMember(ns.NameKey(LEADER)), ns.NewSession()
    ns.Announce(L["Council item: %s. Use the pop-up, or /roll for main spec, /roll 99 for off spec. %s."]:format(Link(id), ns.Span(30)), true)
    ns.Receive(lm, "S", sid, id, "council", 30, LEADER, "Seren Vale,Doran Pike", Link(id), "", "", Shown())
    WhenPopupCloses(function()
        After(2, function()
            ns.Announce(L["%s wins %s (council: %s)."]:format(who, Link(id),
                L["council vote, %d of %d"]:format(2, 2) .. ": " .. ns.VOTE_REASONS[2].text))
            Wins(sid, id, who, class, "council")
            fn()
        end)
    end)
end

local function RollItem(fn)
    local lm, sid = ns.PreviewMember(ns.NameKey(LEADER)), ns.NewSession()
    Told(L["the loot master starts a roll item: Main spec rolls 1-100 for you, Off spec 1-99, and the roll in chat is what counts."])
    ns.Announce(L["Roll for %s: /roll for main spec, /roll 99 for off spec. %s."]:format(Link(MACE), ns.Span(30)), true)
    ns.Receive(lm, "S", sid, Link(MACE), "roll", 30, ns.SecondMainRule() and "2" or "")
    WhenPopupCloses(function()
        After(2, function()
            Wins(sid, MACE, "Corvin Dusk", "ROGUE", "ms", 91)
            fn()
        end)
    end)
end

local function Raider()
    ns.tonight = {}
    -- Nothing's in gold with recommended items hidden.
    Told(L["a raider's view. The loot master opens one of the boss's bodies, and a moment later a raider the other: the loot window shows what's on both."]
        .. (ns.BisWanted(MACE) == "want" and " " .. L["The mace and the ring are in gold, as what's recommended for your spec is when you don't have it."] or ""))
    ns.db.items[BREAST].seen, ns.db.items[SHAWL].seen = 1, 1
    Reports(LEADER, BREAST, FIRST)
    Reports(LEADER, BELT, FIRST, 2)
    After(3, function()
        Reports("Bran Holloway", MACE, SECOND)
        Reports("Bran Holloway", GLOOM, SECOND)
    end)
    After(7, function()
        RollItem(function()
            Told((ns.BisWanted(GLOOM) == "want" and L["now a council item, and recommended for your spec again."] or L["now a council item."])
                .. " " .. L["Tick what fits, add a note if you like, then Main spec or Off spec. Only the loot master and the council see it."])
            CouncilItem(GLOOM, "Corvin Dusk", "ROGUE", function()
                After(2, function()
                    -- This one is as it would be in a raid: it's recommended for two specs.
                    Told(ns.BisWanted(BREAST) == "want" and L["and another, recommended for your spec as well."]
                        or ns.BisOn() and L["and a council item that isn't recommended for your spec: no gold."] or L["and another council item."])
                    CouncilItem(BREAST, "Bran Holloway", "PALADIN", function()
                        Told(L["that's all a raider sees: the loot window, the pop-up, and the result in raid chat."])
                    end)
                end)
            end)
        end)
    end)
end

local function Master()
    Told(L["the loot master's view. A night's drops on the left, the last on a body Bran Holloway opened and you haven't; a roll for the mace starts by itself. Every button works: try Council on the breastplate (you're on its council), or Disenchant."])
    ns.ShowLootWindow("drops")
    Reports("Bran Holloway", GLOOM, SECOND)
    After(1, function() ns.StartItem(MACE, Link(MACE), "roll") end)
end

-- Another loot master's council item, seen from the council: the session's messages as their
-- addon sends them, the raiders' bids, the other council members' votes, and the end.
local function Council()
    local lm = ns.PreviewMember(ns.NameKey(LEADER))
    local sid, me = ns.NewSession(), Me()
    Told(L["a council member's view. %s is loot master; bids come in for 15 seconds, then you vote: tick why, then Vote on a row. The other two will disagree, so yours decides."]:format(LEADER))
    ns.Announce(L["Council item: %s. Use the pop-up, or /roll for main spec, /roll 99 for off spec. %s."]:format(Link(GLOOM), ns.Span(15)), true)
    ns.Receive(lm, "S", sid, GLOOM, "council", 15, LEADER, "Seren Vale,Doran Pike," .. me, Link(GLOOM), "", ns.db.multiVote and "m" or "", Shown())
    local s = ns.CouncilSession()
    if not s or s.sid ~= sid then return end
    for _, b in ipairs(RING_BIDS) do
        After(b[1], function() Bid(s, b) end)
    end
    -- The loot master's addon ends it: the candidate with the most votes, or a roll-off's winner.
    local function Finish()
        if ns.CouncilSession() ~= s or s.phase ~= "vote" then return end
        local counts, n = ns.Tally(s)
        local best, top = 0, {}
        for key, c in pairs(counts) do
            if c > best then best, top = c, { key } elseif c == best then top[#top + 1] = key end
        end
        if best == 0 then top = { Choice(s, 1) } end
        sort(top)
        local winner = s.bids[top[#top > 1 and random(1, #top) or 1]]
        if not winner then return end
        local why = #top > 1 and L["roll-off after a split vote, %d"]:format(random(40, 100))
            or L["council vote, %d of %d"]:format(best, n)
        if #top > 1 then ns.Announce(L["The council is split on %s."]:format(s.link)) end
        ns.Announce(L["%s wins %s (council: %s)."]:format(winner.name, s.link, why))
        Sends(LEADER, "E", s.sid, winner.name)
    end
    local function WaitForYou(left)
        After(1, function()
            if ns.CouncilSession() ~= s or s.phase ~= "vote" then return end
            local waiting = s.settles and time() < s.settles -- several votes each: time to add or change one
            if not waiting and (s.votes[ns.NameKey(me)] or not ns.CanVote(s, ns.NameKey(me)) or left <= 0) then return After(3, Finish) end
            WaitForYou(left - 1)
        end)
    end
    After(15, function()
        if ns.CouncilSession() ~= s or s.phase ~= "bids" then return end
        local ms = 0
        for _, b in pairs(s.bids) do
            if b.resp == "ms" then ms = ms + 1 end
        end
        ns.Announce(L["Bids closed for %s: %d main spec. The council has %s."]:format(s.link, ms, ns.Span(300)))
        Sends(LEADER, "P", s.sid, "vote", 300)
        CouncilVotes(s, true)
        After(8, function() WaitForYou(90) end)
    end)
end

local function RaidCheck()
    if not ns.PreviewRaidCheck then
        return ns.Say(L["The raid check is part of Noctis Raid Tools, which is turned off in your AddOns list."])
    end
    Told(L["the raid check, as it opens on your ready check. Who is missing what, and under each buff who gives it. Tell the raid only shows you the line here, and the sample raiders see to it a few seconds later."])
    ns.PreviewRaidCheck()
end

local VIEWS = { raider = Raider, master = Master, council = Council, raidcheck = RaidCheck }

local function Show(which)
    if not Begin() then return end
    if not frame then
        frame = ns.Window("NoctisLootCouncilPreview", L["Noctis Loot Council: preview"], ns.PreviewRaidCheck and 676 or 560, 104)
        frame:ClearAllPoints()
        frame:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 24) -- under the other windows
        frame.text = ns.Label(frame, "GameFontHighlightSmall", ns.C.dim)
        frame.text:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -ns.HEADER - 12)
        frame.text:SetWidth(528)
        frame.text:SetText(L["A sample raid on sample data. Nothing is sent to anyone or saved. Closing this ends it."])
        local buttons = { { "raider", L["Raider"], 130 }, { "master", L["Loot master"], 120 },
            { "council", L["Council member"], 130 } }
        if ns.PreviewRaidCheck then buttons[4] = { "raidcheck", L["Raid check"], 110 } end
        local x = 14
        for _, b in ipairs(buttons) do
            local button = ns.Button(frame, b[2], b[3], function() Show(b[1]) end)
            button:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", x, 14)
            x = x + b[3] + 6
        end
        local stop = ns.Button(frame, L["End preview"], 110, End, "ghost")
        stop:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 14)
        frame:HookScript("OnHide", End)
    end
    if not frame:IsShown() then frame:Show() end
    if not which then return end
    Hide("NoctisLootCouncilLoot")
    Hide("NoctisLootCouncilCouncil")
    Hide("NoctisLootCouncilRaidCheck")
    Fresh()
    firstRoll = nil
    view = which
    VIEWS[which]()
end

function ns.PreviewView() return ns.previewing and (view or "") or nil end

-- Anything that means real loot could be near ends it.
ns.On("GROUP_ROSTER_UPDATE", function()
    if ns.previewing and IsInGroup and IsInGroup() then End() end
end)
ns.On("PLAYER_ENTERING_WORLD", function() End() end)
ns.On("ENCOUNTER_START", function() End() end)

ns.Command("preview", function(text)
    text = text:lower()
    if text == "off" or text == "end" then
        if ns.previewing then End() else ns.Say(L["No preview running."]) end
    elseif VIEWS[text] then
        Show(text)
    else
        Show()
        if ns.previewing then
            ns.Say(L["Preview: pick a view on the bar, or /nlc preview raider, master, council or raidcheck. /nlc preview off ends it."])
        end
    end
end, L["[raider|master|council|raidcheck|off]: see the windows on a sample raid; nothing is sent or saved"])
