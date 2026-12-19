-- The council, on the loot master's addon and on a council member's.

local SASH = wow.link(18000, "Sash of the Unseen", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local DORAN = { "Doran", "Pike", rank = "Officer", class = "WARRIOR" }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
local ODO = { "Odo", "Fenwick", rank = "Trial", class = "MAGE" }
local BRAN = { "Bran", "Holloway", rank = "Social", class = "MAGE" }

-- The player is the loot master; Seren, Doran and the player are the council.
local function lootMaster()
    local ns = start()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA, ODO, BRAN })
    wow.type("/nlc councillors Seren Vale, Doran Pike, Kadmai Moonwhisper")
    wow.type("/nlc council " .. SASH .. " Warlock priority")
    clearPrinted()
    return ns
end

local function bid(who, resp, tags, note, gain, gear) -- gain: what 0.1.0 sent as the upgrade %
    local s = wow.ns.CouncilSession()
    wow.message(who, "WHISPER", "B", s.sid, resp, tags or "", note or "", gain or "", gear or "")
end

local function vote(who, cand, why)
    wow.message(who, "WHISPER", "V", wow.ns.CouncilSession().sid, cand, why or "")
end

local function lastSaid() return wow.sent[#wow.sent] and wow.sent[#wow.sent][1] end

test("/nlc start on a council item opens bids: announced, and the pop-up's message lists the council", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    eq(wow.sent[1][1], "Council item: " .. SASH .. ". Use the pop-up, or /roll for main spec, /roll 99 for off spec. 30 seconds.")
    local s = wow.messages("S")[1]
    eq(s[3], "18000")
    eq(s[4], "council")
    eq(s[6], "Kadmai Moonwhisper")
    eq(s[7], "Seren Vale,Doran Pike,Kadmai Moonwhisper")
    eq(s[8], SASH)
    eq(ns.CouncilSession().phase, "bids")
    eq(ns.CurrentRoll(), nil, "no roll")
    wow.wait(20)
    eq(lastSaid(), "10 seconds left to bid on " .. SASH .. ".")
end)

test("bids from the pop-up and from rolls; a pass takes a bid back; a clear vote wins it", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms", "BIS", "first upgrade in weeks", "4.5", "16818")
    bid("Vespera Ashward", "ms", "Sidegrade", "", "1.0")
    wow.roll("Odo Fenwick", 70)          -- no addon: rolls main spec
    wow.roll("Bran Holloway", 40, 99)    -- off spec
    bid("Doran Pike", "ms")
    bid("Doran Pike", "pass")            -- changed his mind
    local s = ns.CouncilSession()
    eq(s.bids["ilsa marrow"].note, "first upgrade in weeks")
    eq(s.bids["ilsa marrow"].gain, nil, "an upgrade % from 0.1.0 is ignored")
    eq(s.bids["ilsa marrow"].gear[1], 16818)
    eq(s.bids["odo fenwick"].resp, "ms")
    eq(s.bids["odo fenwick"].roll, 70)
    eq(s.bids["odo fenwick"].trial, true)
    eq(s.bids["bran holloway"].resp, "os")
    eq(s.bids["doran pike"], nil)
    wow.wait(30)
    eq(lastSaid(), "Bids closed for " .. SASH .. ": 3 main spec. The council has 5 minutes.")
    eq(s.phase, "vote")
    bid("Seren Vale", "ms") -- too late
    eq(s.bids["seren vale"], nil)
    vote("Seren Vale", "ilsa marrow", "loot,upgrade")
    vote("Doran Pike", "ilsa marrow", "upgrade")
    eq(s.phase, "vote", "waiting for the loot master's vote")
    ns.SetVoteReason("fit", true)
    ns.Vote("vespera ashward")
    eq(lastSaid(), "Ilsa Marrow wins " .. SASH .. " (council: council vote, 2 of 3: biggest upgrade, less loot so far).")
    local e = ns.db.log[1]
    eq(e.how, "council")
    eq(e.who, "Ilsa Marrow")
    eq(e.class, "WARLOCK")
    eq(e.note, 'council vote, 2 of 3: biggest upgrade, less loot so far; bid: BIS "first upgrade in weeks"')
    eq(e.tags, "BIS")
    eq(e.nms, 3)
    eq(e.nos, 1)
    eq(s.phase, "done")
    eq(wow.messages("E")[1][3], "Ilsa Marrow")
end)

test("a council member who bid main spec sits out the vote on it", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Seren Vale", "ms")
    wow.wait(30)
    local s = ns.CouncilSession()
    eq(ns.CanVote(s, "seren vale"), false)
    vote("Seren Vale", "seren vale")  -- ignored
    eq(s.votes["seren vale"], nil)
    vote("Doran Pike", "ilsa marrow", "fit")
    ns.SetVoteReason("upgrade", true)
    ns.Vote("ilsa marrow")
    eq(lastSaid(), "Ilsa Marrow wins " .. SASH .. " (council: council vote, 2 of 2: class fit, biggest upgrade).")
end)

test("a split vote goes to a roll-off between the tied; only their rolls count", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    bid("Bran Holloway", "ms")
    wow.wait(30)
    vote("Seren Vale", "ilsa marrow", "fit")
    vote("Doran Pike", "vespera ashward", "upgrade")
    ns.SetVoteReason("effort", true)
    ns.Vote("bran holloway")
    assert(wow.said():find("The council is split on " .. SASH, 1, true), wow.said())
    eq(lastSaid(), "Roll-off for " .. SASH .. " between Bran Holloway, Ilsa Marrow, Vespera Ashward: /roll. 30 seconds.")
    wow.roll("Odo Fenwick", 100)      -- not in it
    wow.roll("Ilsa Marrow", 30)
    wow.roll("Vespera Ashward", 80, 99) -- an off-spec range still counts in a roll-off
    wow.roll("Bran Holloway", 55)
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. SASH .. " (council: roll-off after a split vote, 80).")
    eq(ns.db.log[1].how, "council")
    eq(ns.CouncilSession().phase, "done")
end)

test("time up: the most votes wins; with no votes at all, every main-spec bid rolls off", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(30)
    vote("Seren Vale", "vespera ashward", "upgrade")
    wow.wait(299)
    eq(ns.CouncilSession().phase, "vote")
    wow.wait(1)
    eq(lastSaid(), "Vespera Ashward wins " .. SASH .. " (council: council vote, 1 of 1: biggest upgrade).")

    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(330)
    eq(lastSaid(), "Roll-off for " .. SASH .. " between Ilsa Marrow, Vespera Ashward: /roll. 30 seconds.")
end)

test("a vote needs a reason; the winner's reasons are those at least half its voters gave", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(30)
    local s = ns.CouncilSession()
    eq(ns.Vote("ilsa marrow"), false)
    assert(printed():find("Tick at least one reason first", 1, true), printed())
    eq(s.votes["kadmai moonwhisper"], nil)
    ns.SetVoteReason("loot", true)
    eq(ns.Vote("ilsa marrow"), true)
    eq(s.why["kadmai moonwhisper"][1], "loot")
    ns.SetVoteReason("fit", true) -- a vote already cast goes again with its new reasons
    eq(table.concat(s.why["kadmai moonwhisper"], ","), "fit,loot")
    vote("Seren Vale", "vespera ashward", "upgrade")
    vote("Doran Pike", "ilsa marrow", "loot,nonsense,loot,effort") -- unknown and repeated reasons dropped
    eq(table.concat(s.why["doran pike"], ","), "loot,effort")
    -- Ilsa 2 of 3: less loot so far (both), class fit and effort (one each: half counts).
    eq(lastSaid(), "Ilsa Marrow wins " .. SASH .. " (council: council vote, 2 of 3: less loot so far, class fit, effort).")
end)

test("one main-spec bid gets it without a vote", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms", "BIS")
    bid("Bran Holloway", "os")
    wow.wait(30)
    eq(lastSaid(), "Ilsa Marrow wins " .. SASH .. " (council: the only main-spec bid).")
end)

test("only off-spec bids: they roll off, and it's logged as off spec", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Bran Holloway", "os")
    wow.roll("Odo Fenwick", 20, 99)
    wow.wait(30)
    assert(wow.said():find("No main-spec bids for " .. SASH .. "; off spec rolls.", 1, true))
    wow.roll("Bran Holloway", 10)
    wow.roll("Odo Fenwick", 90)
    wow.wait(30)
    eq(lastSaid(), "Odo Fenwick wins " .. SASH .. " (council: off-spec roll, 90).")
    eq(ns.db.log[1].how, "os")
    eq(ns.db.log[1].roll, 90) -- #loot-log shows "off-spec roll, 90"
end)

test("no bids: the loot master disenchants or banks it", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    wow.wait(30)
    eq(lastSaid(), "Nobody wants " .. SASH .. ": the loot master disenchants or banks it.")
    eq(ns.CouncilSession().phase, "done")
    eq(#ns.db.log, 0)
end)

test("/nlc award gives it to a candidate with a reason; /nlc stop and cancel", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.type("/nlc stop") -- closes bids early
    eq(ns.CouncilSession().phase, "vote")
    wow.type("/nlc award Vespera Ashward, Warlock priority; Ilsa won the last one")
    eq(lastSaid(), "Vespera Ashward wins " .. SASH .. " (council: Warlock priority; Ilsa won the last one).")
    wow.type("/nlc start " .. SASH)
    wow.type("/nlc cancel")
    eq(lastSaid(), "Council for " .. SASH .. " called off.")
end)

test("/nlc start <item> roll rolls a council item instead", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH .. " roll")
    eq(wow.sent[1][1], "Roll for " .. SASH .. ": /roll for main spec, /roll 99 for off spec. 30 seconds.")
    eq(ns.CouncilSession(), nil)
end)

test("no council set: the loot master decides alone, and is told so", function()
    local ns = start()
    wow.raid({ ILSA, VESPERA })
    wow.type("/nlc council " .. SASH)
    wow.type("/nlc start " .. SASH)
    assert(printed():find("Nobody in the raid has [LC] in their officer note, so you decide alone.", 1, true))
    eq(ns.CouncilSession().council[1], "Kadmai Moonwhisper")
end)

test("a council member's addon follows the loot master's session and sends its vote", function()
    local ns = start()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA })
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    local s = ns.CouncilSession()
    eq(s.sid, 301)
    eq(s.mine, nil)
    eq(s.link, SASH)
    eq(s.phase, "bids")
    wow.message("Ilsa Marrow", "WHISPER", "B", 301, "ms", "BIS", "", "2.0", "")
    eq(s.bids["ilsa marrow"].resp, "ms")
    wow.message("Seren Vale", "WHISPER", "P", 301, "vote", 300)
    eq(s.phase, "vote")
    ns.SetVoteReason("upgrade", true)
    ns.Vote("ilsa marrow")
    local v = wow.messages("V")
    eq(#v, 1, "to Seren (the player is the other council member)")
    eq(v[1].target, "Seren Vale")
    eq(v[1][3], "ilsa marrow")
    eq(v[1][4], "upgrade")
    eq(s.votes["kadmai moonwhisper"], "ilsa marrow")
    wow.message("Seren Vale", "RAID", "E", 301, "Ilsa Marrow")
    eq(s.phase, "done")
    eq(s.winner, "Ilsa Marrow")
end)

test("a raider who isn't on the council keeps no session", function()
    local ns = start()
    wow.raid({ SEREN, ILSA })
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 30, "Seren Vale", "Seren Vale", SASH)
    eq(ns.CouncilSession(), nil)
end)

test("no roll can start while a council item is open: its rolls would be taken as bids", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    wow.type("/nlc start " .. wow.link(16818, "Netherwind Belt", 4) .. " roll")
    assert(printed():find("The council is still on " .. SASH, 1, true), printed())
    eq(ns.CurrentRoll(), nil)
    wow.roll("Ilsa Marrow", 50)
    eq(ns.CouncilSession().bids["ilsa marrow"].resp, "ms", "the roll is a bid on the council item")
end)

-- A council at its roll-off: two main-spec bids, one vote each.
local function rollOff()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(30)
    vote("Seren Vale", "ilsa marrow", "fit")
    vote("Doran Pike", "vespera ashward", "loot")
    wow.wait(300)
    eq(ns.CouncilSession().phase, "rolloff")
    return ns
end

test("a council roll-off called off goes back to the vote, and the loot master can award it", function()
    local ns = rollOff()
    clearPrinted()
    wow.type("/nlc cancel")
    eq(ns.CouncilSession().phase, "vote")
    assert(printed():find("The roll-off for " .. SASH .. " is off", 1, true), printed())
    wow.type("/nlc award Vespera Ashward, Ilsa won the last one")
    eq(ns.db.log[1].who, "Vespera Ashward")
    eq(ns.CouncilSession().phase, "done")
end)

test("a council roll-off tie nobody re-rolls goes back to the vote too", function()
    local ns = rollOff()
    wow.roll("Ilsa Marrow", 50)
    wow.roll("Vespera Ashward", 50)
    wow.wait(30)
    assert(wow.said():find("Tie for " .. SASH, 1, true), wow.said())
    wow.wait(30)
    eq(ns.CouncilSession().phase, "vote")
    wow.type("/nlc cancel")
    eq(ns.CouncilSession().phase, "done", "and it can be called off")
end)

test("a roll-off between many fits raid chat: the names go on lines of their own", function()
    local ns = start()
    local members = { SEREN, DORAN }
    for i = 1, 25 do members[#members + 1] = { "Raidmember" .. i, "Longsurname" .. i, rank = "Raider" } end
    wow.raid(members)
    wow.type("/nlc councillors Seren Vale, Doran Pike, Kadmai Moonwhisper")
    wow.type("/nlc start " .. SASH .. " council")
    for i = 1, 25 do bid("Raidmember" .. i .. " Longsurname" .. i, "ms") end
    wow.wait(30)
    wow.wait(300) -- nobody votes: every main-spec bid rolls off
    eq(ns.CouncilSession().phase, "rolloff")
    local lines = {}
    for _, s in ipairs(wow.sent) do
        if s[2] == "RAID" then lines[#lines + 1] = s[1] end
    end
    local all = table.concat(lines, "\n")
    assert(all:find("Roll-off for " .. SASH .. ": /roll if you're named below, 30 seconds:", 1, true), all)
    for i = 1, 25 do assert(all:find("Raidmember" .. i .. " Longsurname" .. i, 1, true), "missing " .. i) end
    assert(not printed():find("Couldn't post this", 1, true), printed())
end)

test("a vote with no reason from the rules doesn't count", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    bid("Ilsa Marrow", "ms")
    bid("Vespera Ashward", "ms")
    wow.wait(30)
    clearPrinted()
    vote("Seren Vale", "ilsa marrow")
    vote("Doran Pike", "ilsa marrow", "made-up,also-made-up")
    eq(ns.CouncilSession().votes["seren vale"], nil)
    eq(ns.CouncilSession().votes["doran pike"], nil)
    assert(printed():find("Seren Vale's vote has no reason, so it doesn't count", 1, true), printed())
    vote("Seren Vale", "ilsa marrow", "effort")
    eq(ns.CouncilSession().votes["seren vale"], "ilsa marrow", "with a reason it counts")
    vote("Seren Vale", "")
    eq(ns.CouncilSession().votes["seren vale"], nil, "and taking a vote back needs none")
end)

test("session messages only count from the loot master they name, who must be running the loot", function()
    local ns = start()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA })
    -- Ilsa is in the group but neither leads nor assists.
    wow.message("Ilsa Marrow", "RAID", "S", 401, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    eq(ns.CouncilSession(), nil, "naming someone else as loot master")
    wow.message("Ilsa Marrow", "RAID", "S", 401, 18000, "council", 30, "Ilsa Marrow", "Ilsa Marrow,Kadmai Moonwhisper", SASH)
    eq(ns.CouncilSession(), nil, "naming herself, without running the loot")
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    local s = ns.CouncilSession()
    eq(s.sid, 301)
    wow.message("Ilsa Marrow", "RAID", "P", 301, "vote", 300)
    eq(s.phase, "bids", "Ilsa can't move it on")
    wow.message("Ilsa Marrow", "RAID", "E", 301, "Ilsa Marrow")
    eq(s.phase, "bids", "or end it")
    wow.message("Doran Pike", "RAID", "S", 302, 18000, "council", 30, "Doran Pike", "Doran Pike,Kadmai Moonwhisper", SASH)
    eq(ns.CouncilSession().sid, 301, "another loot master can't replace an open session")
    wow.message("Seren Vale", "RAID", "S", 303, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    eq(ns.CouncilSession().sid, 303, "its own loot master moving on to the next item can")
end)

test("another council's start doesn't replace the loot master's own open council", function()
    local ns = lootMaster()
    wow.type("/nlc start " .. SASH)
    local sid = ns.CouncilSession().sid
    wow.message("Seren Vale", "RAID", "S", 999, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    eq(ns.CouncilSession().sid, sid)
    eq(ns.CouncilSession().mine, true)
end)

test("a vote never goes raid-wide: if the whisper fails, the council member is told", function()
    local ns = start()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA })
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 30, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH)
    wow.message("Ilsa Marrow", "WHISPER", "B", 301, "ms", "", "", "", "")
    wow.message("Seren Vale", "RAID", "P", 301, "vote", 300)
    wow.whisperFails = true
    ns.SetVoteReason("upgrade", true)
    ns.Vote("ilsa marrow")
    for _, v in ipairs(wow.messages("V")) do
        assert(v.channel == "WHISPER", "a vote went " .. tostring(v.channel))
    end
    assert(printed():find("Couldn't send your vote privately to Seren Vale", 1, true), printed())
end)

-- The guild roster with officer notes: Seren and Ilsa are tagged ("[lc]" counts too), Doran
-- has another note, Bran is tagged but not in the raid.
local function tagged()
    wow.roster = {
        { name = "Seren Vale", level = 60, class = "PRIEST", rank = "Officer", officerNote = "Main [LC]" },
        { name = "Doran Pike", level = 60, class = "WARRIOR", rank = "Officer", officerNote = "Tank" },
        { name = "Ilsa Marrow-Forever", level = 60, class = "WARLOCK", rank = "Raider", officerNote = "[lc] rotating" },
        { name = "Bran Holloway", level = 60, class = "MAGE", rank = "Social", officerNote = "[LC]" },
        { name = "Vespera Ashward", level = 60, class = "WARLOCK", rank = "Raider" },
    }
end

test("the council is everyone in the raid with [LC] in their officer note", function()
    local ns = start()
    tagged()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA })
    wow.type("/nlc council " .. SASH)
    clearPrinted()
    wow.type("/nlc start " .. SASH)
    eq(table.concat(ns.CouncilSession().council, ","), "Ilsa Marrow,Seren Vale")
    eq(wow.messages("S")[1][7], "Ilsa Marrow,Seren Vale", "sent with the item")
    assert(not printed():find("alone", 1, true), printed())
    clearPrinted()
    wow.type("/nlc councillors")
    assert(printed():find("Council, from officer notes with [LC]: Ilsa Marrow, Seren Vale.", 1, true), printed())
end)

test("/nlc councillors stands in for the officer notes until none", function()
    local ns = start()
    tagged()
    wow.raid({ SEREN, DORAN, ILSA, VESPERA })
    wow.type("/nlc councillors Doran Pike, Kadmai Moonwhisper")
    assert(printed():find("Council: Doran Pike, Kadmai Moonwhisper. (Set here; /nlc councillors none goes back to the officer notes.)", 1, true), printed())
    wow.type("/nlc council " .. SASH)
    wow.type("/nlc start " .. SASH)
    eq(table.concat(ns.CouncilSession().council, ","), "Doran Pike,Kadmai Moonwhisper")
    wow.type("/nlc cancel")
    wow.type("/nlc councillors none")
    eq(ns.db.council, nil)
    eq(table.concat(ns.Council(), ","), "Ilsa Marrow,Seren Vale")
end)

test("a loot master who can't read officer notes decides alone, and is told why", function()
    local ns = start()
    tagged()
    wow.player.officer = false
    wow.raid({ SEREN, ILSA })
    wow.type("/nlc council " .. SASH)
    clearPrinted()
    wow.type("/nlc start " .. SASH)
    assert(printed():find("only officers can read the officer notes, so you decide alone", 1, true), printed())
    eq(table.concat(ns.CouncilSession().council, ","), "Kadmai Moonwhisper")
end)

test("joining a raid as an officer asks for the roster; outside a group the notes' list is the whole guild's", function()
    start()
    tagged()
    wow.type("/nlc councillors")
    assert(printed():find("[LC] in officer notes: Bran Holloway, Ilsa Marrow, Seren Vale. Those in the raid are the council.", 1, true), printed())
    local asked = wow.rosterRequests
    wow.raid({ SEREN })
    wow.fire("GROUP_ROSTER_UPDATE")
    eq(wow.rosterRequests, asked + 1)
    wow.fire("GROUP_ROSTER_UPDATE")
    eq(wow.rosterRequests, asked + 1, "once, on joining")
end)

