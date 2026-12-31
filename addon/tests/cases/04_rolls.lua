-- Rolls: tiers, members before trials, ties, and announcing it all in raid chat.

local CHOKER = wow.link(17109, "Choker of Enlightenment", 4)
local HELM = wow.link(16866, "Helm of Might", 4)

local VESPERA = { "Vespera", "Ashward", rank = "Raider" }
local TARNIA = { "Tarnia", "Moonwhisper", rank = "Core" }
local BRAN = { "Bran", "Holloway", rank = "Social" }
local ODO = { "Odo", "Fenwick", rank = "Trial" }

local function raid(...)
    local ns = start()
    wow.raid({ ... })
    clearPrinted()
    return ns
end

local function lastSaid() return wow.sent[#wow.sent] and wow.sent[#wow.sent][1] end

test("a roll: announced in raid chat, the highest main-spec roll wins after 30 seconds, and it's logged", function()
    local ns = raid(VESPERA, TARNIA)
    wow.type("/nlc start " .. CHOKER)
    eq(wow.sent[1][1], "Roll for " .. CHOKER .. ": /roll for main spec, /roll 99 for off spec. 30 seconds.")
    eq(wow.sent[1][2], "RAID")
    wow.roll("Vespera Ashward", 42)
    wow.roll("Tarnia Moonwhisper", 87)
    wow.wait(19)
    eq(#wow.sent, 1, "nothing before the warning")
    wow.wait(1)
    eq(lastSaid(), "10 seconds left to roll for " .. CHOKER .. ".")
    wow.wait(9)
    eq(#wow.sent, 2, "nothing more before the time is up")
    wow.wait(1)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 87).")
    local e = ns.db.log[1]
    eq(e.who, "Tarnia Moonwhisper")
    eq(e.id, 17109)
    eq(e.how, "ms")
    eq(e.roll, 87)
    eq(ns.CurrentRoll(), nil)
    assert(printed():find("1. Tarnia Moonwhisper 87 · main spec", 1, true), printed())
end)

test("tiers: main spec beats a second main spec, which beats off spec, whatever the rolls", function()
    local ns = raid(VESPERA, TARNIA, BRAN)
    wow.type("/nlc start " .. HELM)
    wow.roll("Tarnia Moonwhisper", 90)
    wow.wait(30) -- Tarnia has a main-spec win tonight now
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Bran Holloway", 99, 99) -- off spec
    wow.roll("Tarnia Moonwhisper", 95) -- second main spec
    wow.roll("Vespera Ashward", 3) -- main spec
    wow.wait(30)
    eq(wow.sent[#wow.sent - 1][1], "Vespera Ashward wins " .. CHOKER .. " (main spec, 3).")
    eq(lastSaid(), "Tarnia Moonwhisper rolled 95 but has already won a main-spec item tonight, so Vespera Ashward goes first.",
        "and why the higher main-spec roll didn't (an off-spec one isn't mentioned)")
    eq(wow.sent[#wow.sent][2], "RAID")
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Bran Holloway", 99, 99)
    wow.roll("Tarnia Moonwhisper", 2)
    wow.wait(30)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (second main spec, 2).")
    eq(ns.db.log[3].how, "ms2")
end)

test("an off-spec win doesn't count as a win tonight; a new night or 12 hours clears wins", function()
    local ns = raid(VESPERA)
    wow.type("/nlc start " .. HELM)
    wow.roll("Vespera Ashward", 50, 99)
    wow.wait(30)
    eq(ns.db.log[1].how, "os")
    eq(ns.WonTonight("vespera ashward"), false)
    wow.type("/nlc start " .. HELM)
    wow.roll("Vespera Ashward", 50)
    wow.wait(30)
    eq(ns.WonTonight("vespera ashward"), true)
    wow.wait(60)
    wow.type("/nlc newnight")
    eq(ns.WonTonight("vespera ashward"), false)
    ns.db.night = nil
    eq(ns.WonTonight("vespera ashward"), true)
    wow.wait(12 * 3600)
    eq(ns.WonTonight("vespera ashward"), false)
end)

test("a trial wins only if no member rolled in that tier", function()
    local ns = raid(VESPERA, ODO, BRAN)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Odo Fenwick", 100)
    wow.roll("Bran Holloway", 1) -- socials are members for rolls
    wow.wait(30)
    eq(lastSaid(), "Bran Holloway wins " .. CHOKER .. " (main spec, 1).")
    wow.type("/nlc newnight")
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Odo Fenwick", 4)
    wow.roll("Vespera Ashward", 99, 99)
    wow.wait(30)
    eq(lastSaid(), "Odo Fenwick wins " .. CHOKER .. " (main spec, trial, 4).", "a trial's main spec beats a member's off spec")
end)

test("trial ranks: by default any rank with \"trial\" in it, or the ranks set; only our guild's", function()
    local ns = raid({ "Odo", "Fenwick", rank = "Trial Raider" }, { "Ula", "Brandt", rank = "Recruit" },
        { "Pell", "Varga", rank = "Trial", guild = "Other Guild" })
    local function trial(name) return ns.IsTrial(ns.GroupMember(name).unit) end
    eq(trial("Odo Fenwick"), true)
    eq(trial("Ula Brandt"), false)
    eq(trial("Pell Varga"), false, "another guild's trial rank doesn't count")
    wow.type("/nlc trials Recruit, Initiate")
    eq(trial("Ula Brandt"), true)
    eq(trial("Odo Fenwick"), false)
    assert(printed():find("Trial ranks: Recruit, Initiate.", 1, true), printed())
    wow.type("/nlc trials default")
    eq(ns.db.trialRanks, nil)
end)

test("a tie is re-rolled by those tied, and ends as soon as they all have", function()
    local ns = raid(VESPERA, TARNIA, BRAN)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 80)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.roll("Bran Holloway", 79)
    wow.wait(30)
    eq(lastSaid(), "Tie for " .. CHOKER .. ": Tarnia Moonwhisper, Vespera Ashward. Roll again, 30 seconds.")
    wow.roll("Bran Holloway", 100) -- not in the tie
    wow.roll("Vespera Ashward", 12)
    wow.roll("Vespera Ashward", 99) -- the first re-roll counts
    eq(ns.CurrentRoll() ~= nil, true)
    wow.roll("Tarnia Moonwhisper", 30)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 30).")
    eq(ns.db.log[1].roll, 30)
end)

test("a tie nobody re-rolls goes to the loot master; one who does re-roll wins", function()
    local ns = raid(VESPERA, TARNIA)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 80)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.wait(60)
    eq(lastSaid(), "Nobody re-rolled for " .. CHOKER .. "; the loot master decides.")
    eq(#ns.db.log, 0)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 80)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.wait(30)
    wow.roll("Vespera Ashward", 5)
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 5).")
end)

test("only the first roll counts; other ranges, strangers and rolls with nothing running don't", function()
    local ns = raid(VESPERA, TARNIA)
    wow.roll("Vespera Ashward", 100)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 10)
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 100, 50)
    assert(printed():find("Ignored Tarnia Moonwhisper's roll of 100 (1-50)", 1, true), printed())
    wow.roll("Tarnia Moonwhisper", 100, 100, 2)
    wow.roll("Somebody Else", 100)
    wow.roll("Tarnia Moonwhisper", 9)
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 10).")
end)

test("a roll line with a first name only counts when one raider has that first name", function()
    local ns = raid(VESPERA, TARNIA, { "Tarnia", "Brook", rank = "Raider" })
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera", 20)
    wow.roll("Tarnia", 90) -- two Tarnias: can't tell which
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 20).")
end)

test("nobody rolls: said so, nothing logged", function()
    local ns = raid(VESPERA)
    wow.type("/nlc start " .. CHOKER)
    wow.wait(30)
    eq(lastSaid(), "Nobody rolled for " .. CHOKER .. ".")
    eq(#ns.db.log, 0)
end)

test("stop ends it early, cancel calls it off, and one roll at a time", function()
    local ns = raid(VESPERA)
    wow.type("/nlc stop")
    assert(printed():find("No roll running.", 1, true), printed())
    wow.type("/nlc start " .. CHOKER)
    wow.type("/nlc start " .. HELM)
    assert(printed():find("Already rolling for " .. CHOKER, 1, true), printed())
    wow.roll("Vespera Ashward", 7)
    wow.type("/nlc stop")
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 7).")
    local n = #wow.sent
    wow.wait(30)
    eq(#wow.sent, n, "the old round's timer does nothing")
    wow.type("/nlc start " .. HELM)
    wow.type("/nlc cancel")
    eq(lastSaid(), "Roll for " .. HELM .. " called off.")
    wow.roll("Vespera Ashward", 7)
    wow.wait(30)
    eq(#ns.db.log, 1)
end)

test("start by a listed item's name; a missing item is refused", function()
    local ns = raid(VESPERA)
    wow.kill(663, "Lucifron")
    wow.open({ { CHOKER, 4, wow.npc(12118) } })
    wow.close()
    wow.type("/nlc start choker of enlightenment")
    eq(lastSaid(), "Roll for " .. CHOKER .. ": /roll for main spec, /roll 99 for off spec. 30 seconds.")
    wow.type("/nlc cancel")
    wow.type("/nlc start Thunderfury")
    assert(printed():find("Roll for what?", 1, true), printed())
end)

test("when the game blocks chat, or solo, the announcements are shown to the loot master", function()
    local ns = raid(VESPERA)
    wow.lockdown = true
    wow.type("/nlc start " .. CHOKER)
    eq(#wow.sent, 0)
    assert(printed():find("please pass it on: Roll for " .. CHOKER, 1, true), printed())
    wow.type("/nlc cancel")
    ns = start()
    clearPrinted()
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Kadmai Moonwhisper", 61)
    wow.wait(30)
    eq(#wow.sent, 0)
    assert(printed():find("Kadmai Moonwhisper wins " .. CHOKER .. " (main spec, 61).", 1, true), printed())
end)

test("a secret chat line is ignored", function()
    local ns = raid(VESPERA)
    wow.type("/nlc start " .. CHOKER)
    wow.fire("CHAT_MSG_SYSTEM", wow.SECRET)
    wow.roll("Vespera Ashward", 5)
    wow.wait(30)
    eq(#ns.db.log, 1)
end)

test("undo removes the last award, and with it the win", function()
    local ns = raid(VESPERA)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 5)
    wow.wait(30)
    wow.type("/nlc wins")
    assert(printed():find("Vespera Ashward · " .. CHOKER, 1, true), printed())
    wow.type("/nlc undo")
    eq(#ns.db.log, 0)
    eq(ns.WonTonight("vespera ashward"), false)
    clearPrinted()
    wow.type("/nlc wins")
    assert(printed():find("No main-spec wins tonight.", 1, true), printed())
end)

test("a damaged log and trial list are repaired at load", function()
    local ns = start({
        log = { { who = "A B", at = 5, how = "ms", roll = "x" }, "junk", { who = "C D" }, [5] = { who = "E F", at = 6, how = "os" } },
        trialRanks = { "Trial", 4, "Recruit" },
        night = "late",
    })
    eq(#ns.db.log, 2)
    eq(ns.db.log[1].who, "A B")
    eq(ns.db.log[1].roll, nil)
    eq(ns.db.log[2].who, "E F")
    eq(#ns.db.trialRanks, 2)
    eq(ns.db.trialRanks[2], "Recruit")
    eq(ns.db.night, nil)
end)

---------------------------------------------------------------------------
-- 0.1.9: the review's points, and the second main spec switch
---------------------------------------------------------------------------
local SEREN = { "Seren", "Vale", rank = "Officer", assist = true, class = "PRIEST" }

-- A shared loot log message from a raid member's addon, as Share.lua sends it (one part).
local function shared(who, kind, ...)
    wow.fire("CHAT_MSG_ADDON", "NoctisLS", "7:1:1:" .. wow.ns.Encode(kind, ...), "RAID", who, "", 0, 0, "", 0)
end
local function sharedWin(who, at)
    shared("Seren Vale", "LA", "Noctis", 16866, HELM, who, "", at, "ms", 90, "", "", "", "", "", "", "Seren Vale")
end

test("second main spec is the guild's rule by default; /nlc secondms off ranks every main-spec roll alike", function()
    local ns = raid(VESPERA, TARNIA)
    eq(ns.SecondMainRule(), true)
    wow.type("/nlc start " .. HELM)
    wow.roll("Tarnia Moonwhisper", 90)
    wow.wait(30)
    wow.type("/nlc secondms off")
    eq(ns.db.secondMainOff, true)
    assert(printed():find("Second main spec is off", 1, true), printed())
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Tarnia Moonwhisper", 95)
    wow.roll("Vespera Ashward", 3)
    wow.wait(30)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 95).")
    eq(ns.db.log[2].how, "ms")
    wow.type("/nlc wins")
    assert(printed():find("second main spec is off", 1, true), printed())
    wow.type("/nlc secondms on")
    eq(ns.db.secondMainOff, nil)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Tarnia Moonwhisper", 95)
    wow.roll("Vespera Ashward", 3)
    wow.wait(30)
    eq(wow.sent[#wow.sent - 1][1], "Vespera Ashward wins " .. CHOKER .. " (main spec, 3).")
end)

test("several higher rolls passed over for a win tonight are named together, and over more lines if it's long", function()
    local ns = raid(VESPERA, TARNIA, BRAN, SEREN)
    sharedWin("Tarnia Moonwhisper", time() - 60)
    sharedWin("Bran Holloway", time() - 50)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Bran Holloway", 80)
    wow.roll("Tarnia Moonwhisper", 95)
    wow.roll("Vespera Ashward", 40)
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward goes first: these higher rolls have already won a main-spec item tonight: Tarnia Moonwhisper (95), Bran Holloway (80)")

    local many, names = { VESPERA, SEREN }, {}
    for i = 1, 14 do
        local last = "Longsurname" .. string.char(96 + i)
        many[#many + 1] = { "Raider", last, rank = "Raider" }
        names[i] = "Raider " .. last
    end
    raid(unpack(many))
    for i, name in ipairs(names) do sharedWin(name, time() - 60 + i) end
    wow.type("/nlc start " .. CHOKER)
    for i, name in ipairs(names) do wow.roll(name, 50 + i) end
    wow.roll("Vespera Ashward", 40)
    wow.wait(30)
    local all = ""
    for _, line in ipairs(wow.sent) do
        assert(#line[1] <= 255, #line[1])
        all = all .. line[1] .. "\n"
    end
    for i, name in ipairs(names) do assert(all:find(name .. " (" .. 50 + i .. ")", 1, true), name) end
end)

test("nothing is explained when the raider who'd won tonight rolled lower, left, or it was a first win each", function()
    raid(VESPERA, TARNIA, SEREN)
    sharedWin("Tarnia Moonwhisper", time() - 60)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Tarnia Moonwhisper", 20)
    wow.roll("Vespera Ashward", 40)
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 40).")

    raid(VESPERA, TARNIA, SEREN)
    sharedWin("Tarnia Moonwhisper", time() - 60)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Tarnia Moonwhisper", 90)
    wow.roll("Vespera Ashward", 40)
    wow.raid({ VESPERA, SEREN })
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 40).")
end)

test("after a re-roll, the first rolls say who was passed over", function()
    raid(VESPERA, TARNIA, BRAN, SEREN)
    sharedWin("Tarnia Moonwhisper", time() - 60)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Tarnia Moonwhisper", 70)
    wow.roll("Vespera Ashward", 40)
    wow.roll("Bran Holloway", 40)
    wow.wait(30)
    wow.roll("Vespera Ashward", 99)
    wow.roll("Bran Holloway", 5)
    eq(wow.sent[#wow.sent - 1][1], "Vespera Ashward wins " .. CHOKER .. " (main spec, 99).")
    eq(lastSaid(), "Tarnia Moonwhisper rolled 70 but has already won a main-spec item tonight, so Vespera Ashward goes first.")
end)

test("a win shared during the roll counts at the end: the earlier roller drops to second main spec", function()
    local ns = raid(VESPERA, TARNIA, SEREN)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 95)
    sharedWin("Vespera Ashward", time() - 60) -- another loot master's award, arriving late
    eq(#ns.db.log, 1)
    wow.roll("Tarnia Moonwhisper", 10)
    wow.wait(30)
    eq(wow.sent[#wow.sent - 1][1], "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 10).")
    eq(lastSaid(), "Vespera Ashward rolled 95 but has already won a main-spec item tonight, so Tarnia Moonwhisper goes first.")
end)

test("a win taken back during the roll counts at the end: back to main spec", function()
    local ns = raid(VESPERA, TARNIA, SEREN)
    local at = time() - 60
    sharedWin("Tarnia Moonwhisper", at)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Tarnia Moonwhisper", 90)
    wow.roll("Vespera Ashward", 20)
    eq(ns.RollStandings()[1].name, "Vespera Ashward")
    shared("Seren Vale", "LU", "Noctis", 16866, "Tarnia Moonwhisper", at)
    eq(#ns.db.log, 0)
    wow.wait(30)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 90).")
end)

test("a tie whose players aren't level any more is decided again from the first rolls", function()
    local ns = raid(VESPERA, TARNIA, SEREN)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 50)
    wow.roll("Tarnia Moonwhisper", 50)
    wow.wait(30)
    assert(lastSaid():find("Tie for", 1, true), lastSaid())
    sharedWin("Vespera Ashward", time() - 60)
    wow.roll("Vespera Ashward", 90) -- would have won the re-roll
    wow.wait(30)
    assert(wow.said():find("The standings for " .. CHOKER .. " changed during the re-roll", 1, true), wow.said())
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 50).")
end)

test("someone who left the group isn't awarded it; a moved raid slot doesn't change the winner's class", function()
    local V = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
    local T = { "Tarnia", "Moonwhisper", rank = "Core", class = "DRUID" }
    local B = { "Bran", "Holloway", rank = "Social", class = "MAGE" }
    local ns = raid(V, T, B)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 95)
    wow.roll("Tarnia Moonwhisper", 60)
    wow.roll("Bran Holloway", 10)
    table.remove(wow.group, 2) -- Vespera leaves; Tarnia is raid2 now, Bran raid3
    wow.group[2], wow.group[3] = wow.group[3], wow.group[2] -- and the raid is reordered
    eq(ns.RollStandings()[3].why, "left the group")
    wow.wait(30)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (main spec, 60).")
    eq(ns.db.log[1].class, "DRUID")
    assert(printed():find("Not counted, no longer in the group: Vespera Ashward.", 1, true), printed())
end)

test("a trial whose rank couldn't be read yet is read again at the end, and flagged if never", function()
    local O = { "Odo", "Fenwick", rank = "Trial" }
    local ns = raid(VESPERA, O)
    O.guild = nil -- not loaded yet
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Odo Fenwick", 100)
    wow.roll("Vespera Ashward", 1)
    O.guild = "Noctis" -- loaded now
    wow.wait(30)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 1).")
    -- Never read: counted as a member, and the loot master is told who it would have gone to.
    O.guild = nil
    wow.wait(1)
    wow.type("/nlc newnight") -- Vespera's win no longer counts: the two roll in one tier
    wow.type("/nlc start " .. HELM)
    wow.roll("Odo Fenwick", 100)
    wow.roll("Vespera Ashward", 1)
    clearPrinted()
    wow.wait(30)
    eq(lastSaid(), "Odo Fenwick wins " .. HELM .. " (main spec, 100).")
    assert(printed():find("Couldn't read Odo Fenwick's guild rank, so they rolled as a member; if they're a trial, Vespera Ashward would win instead.", 1, true), printed())
end)

test("another loot master's item holds off ours until it ends, they leave, or it's long overdue", function()
    local ns = raid(VESPERA, SEREN)
    wow.message("Seren Vale", "RAID", "S", 4242, HELM, "roll", 30)
    clearPrinted()
    wow.type("/nlc start " .. CHOKER)
    eq(ns.CurrentRoll(), nil)
    assert(printed():find("Seren Vale is running " .. HELM, 1, true), printed())
    wow.message("Seren Vale", "RAID", "E", 4242, "")
    wow.type("/nlc start " .. CHOKER)
    assert(ns.CurrentRoll())
    wow.type("/nlc cancel")
    -- With the pop-up off, it still holds; a lost end message holds only so long.
    wow.type("/nlc popup off")
    wow.message("Seren Vale", "RAID", "S", 4243, HELM, "roll", 30)
    wow.type("/nlc start " .. CHOKER)
    eq(ns.CurrentRoll(), nil)
    wow.wait(30 + 180 + 1)
    wow.type("/nlc start " .. CHOKER)
    assert(ns.CurrentRoll())
    wow.type("/nlc cancel")
    -- Gone from the group: free at once.
    wow.message("Seren Vale", "RAID", "S", 4244, HELM, "roll", 30)
    table.remove(wow.group, 3)
    wow.type("/nlc start " .. CHOKER)
    assert(ns.CurrentRoll())
end)

test("a three-way tie narrowed to two in the re-roll goes on between those two", function()
    local ns = raid(VESPERA, TARNIA, BRAN)
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Vespera Ashward", 80)
    wow.roll("Tarnia Moonwhisper", 80)
    wow.roll("Bran Holloway", 80)
    wow.wait(30)
    wow.roll("Vespera Ashward", 70)
    wow.roll("Tarnia Moonwhisper", 70)
    wow.roll("Bran Holloway", 10) -- everyone re-rolled: settles now
    assert(lastSaid():find("Tie for " .. CHOKER .. ": Tarnia Moonwhisper, Vespera Ashward", 1, true)
        or lastSaid():find("Tie for " .. CHOKER .. ": Vespera Ashward, Tarnia Moonwhisper", 1, true), lastSaid())
    wow.roll("Vespera Ashward", 90)
    wow.roll("Tarnia Moonwhisper", 20)
    eq(lastSaid(), "Vespera Ashward wins " .. CHOKER .. " (main spec, 90).")
    assert(not wow.said():find("changed during the re-roll", 1, true), wow.said())
end)

test("with our own guild unreadable, a winner of unknown rank is flagged without naming anyone", function()
    local was = IsInGuild
    local O = { "Odo", "Fenwick", rank = "Trial" }
    local ns = raid(VESPERA, O)
    IsInGuild = function() return true end
    local guild = wow.player.guild
    wow.player.guild = nil -- ours not loaded
    wow.type("/nlc start " .. CHOKER)
    wow.roll("Odo Fenwick", 100)
    wow.roll("Vespera Ashward", 1)
    wow.wait(30)
    IsInGuild, wow.player.guild = was, guild
    eq(lastSaid(), "Odo Fenwick wins " .. CHOKER .. " (main spec, 100).")
    assert(printed():find("Couldn't read the guild ranks, so Odo Fenwick rolled as a member; if they're a trial, someone else may have won instead.", 1, true), printed())
end)

test("two loot masters starting at once: ours is called off, and rolls after it award nothing", function()
    local ns = raid(VESPERA, SEREN)
    wow.type("/nlc start " .. CHOKER)
    local sid = wow.messages("S")[1][2]
    wow.message("Seren Vale", "RAID", "S", 4242, HELM, "roll", 30) -- sent before ours reached them
    eq(ns.CurrentRoll(), nil)
    assert(wow.said():find("Roll for " .. CHOKER .. " called off.", 1, true), wow.said())
    eq(wow.messages("E")[1][2], sid)
    wow.roll("Vespera Ashward", 90)
    wow.wait(40)
    eq(#ns.db.log, 0)
    -- Theirs is over too (their addon does the same): ours can start again.
    wow.message("Seren Vale", "RAID", "E", 4242, "")
    wow.type("/nlc start " .. CHOKER)
    assert(ns.CurrentRoll())
end)

test("a start that says it's from someone who doesn't run the loot calls nothing off", function()
    local ns = raid(VESPERA, SEREN)
    wow.type("/nlc start " .. CHOKER)
    wow.message("Vespera Ashward", "RAID", "S", 4242, HELM, "roll", 30)
    assert(ns.CurrentRoll())
end)

---------------------------------------------------------------------------
-- 1.3.0: open rolls
---------------------------------------------------------------------------
test("an open roll: the highest wins, whatever was won tonight, trials and off spec too; it isn't a main-spec win", function()
    local ns = raid(VESPERA, TARNIA, ODO, BRAN, SEREN)
    sharedWin("Tarnia Moonwhisper", time() - 60)
    wow.type("/nlc start " .. CHOKER .. " open")
    eq(wow.sent[1][1], "Open roll for " .. CHOKER .. ": /roll, the highest wins. Everyone counts the same, and it isn't a main-spec win. 30 seconds.")
    assert(#wow.sent[1][1] <= 255)
    local s = wow.messages("S")
    eq(s[#s][6], "open")
    wow.roll("Vespera Ashward", 60)
    wow.roll("Odo Fenwick", 80) -- a trial
    wow.roll("Tarnia Moonwhisper", 95) -- won a main-spec item tonight
    wow.roll("Bran Holloway", 97, 99) -- the Off spec button of an older addon's pop-up
    wow.roll("Vespera Ashward", 100) -- the first roll counts
    local names = {}
    for i, e in ipairs(ns.RollStandings()) do
        names[i] = e.name
        eq(e.kind, "open roll")
    end
    eq(table.concat(names, ", "), "Bran Holloway, Tarnia Moonwhisper, Odo Fenwick, Vespera Ashward")
    wow.wait(30)
    eq(lastSaid(), "Bran Holloway wins " .. CHOKER .. " (open roll, 97).")
    local e = ns.db.log[#ns.db.log]
    eq(e.how, "open")
    eq(e.nms, nil)
    eq(ns.WonTonight("bran holloway"), false)
    clearPrinted()
    wow.type("/nlc wins")
    assert(not printed():find("Bran Holloway", 1, true), printed())
    assert(select(1, ns.ExportCSV()):find("Open roll", 1, true))
end)

test("an open roll's tie is re-rolled, and it's an open roll even for a council item", function()
    local ns = raid(VESPERA, TARNIA)
    wow.type("/nlc council " .. CHOKER)
    wow.type("/nlc start " .. CHOKER .. " open")
    eq(ns.CurrentRoll().open, true)
    wow.roll("Vespera Ashward", 50)
    wow.roll("Tarnia Moonwhisper", 50)
    wow.wait(30)
    wow.roll("Vespera Ashward", 3)
    wow.roll("Tarnia Moonwhisper", 4)
    eq(lastSaid(), "Tarnia Moonwhisper wins " .. CHOKER .. " (open roll, 4).")
    wow.type("/nlc start " .. HELM)
    eq(ns.CurrentRoll().open, nil, "the next one goes by the rules again")
end)

test("another loot master's open roll is taken into the log, and isn't a win tonight", function()
    local ns = raid(VESPERA, SEREN)
    shared("Seren Vale", "LA", "Noctis", 16866, HELM, "Vespera Ashward", "", time() - 60, "open", 90, "", "", "", "", "", "", "Seren Vale")
    eq(ns.db.log[1].how, "open")
    eq(ns.WonTonight("vespera ashward"), false)
end)

-- 1.5.0: /nlc raidwarning
test("raid warnings are off by default; on, only the line that puts an item up is one", function()
    local ns = raid(VESPERA, TARNIA)
    wow.leader = true
    wow.type("/nlc start " .. HELM)
    eq(wow.sent[1][2], "RAID")
    wow.type("/nlc cancel")
    clearPrinted()
    wow.type("/nlc raidwarning")
    assert(printed():find("Items you start are announced in raid chat", 1, true), printed())
    wow.type("/nlc raidwarning on")
    eq(ns.db.raidWarning, true)
    assert(printed():find("given as a raid warning", 1, true), printed())
    for _, how in ipairs({ "roll", "open", "council" }) do
        wow.sent = {}
        wow.type("/nlc start " .. HELM .. " " .. how)
        eq(#wow.sent, 1, "said once")
        eq(wow.sent[1][2], "RAID_WARNING", how)
        assert(wow.sent[1][1]:find(HELM, 1, true))
        wow.roll("Tarnia Moonwhisper", 90)
        wow.wait(40)
        assert(#wow.sent > 1, how)
        for i = 2, #wow.sent do eq(wow.sent[i][2], "RAID", wow.sent[i][1]) end
    end
    wow.type("/nlc raidwarning off")
    eq(ns.db.raidWarning, nil)
    wow.type("/nlc start " .. HELM .. " roll")
    eq(wow.sent[#wow.sent][2], "RAID")
end)

test("raid warnings take a leader or an assistant; otherwise, or in a party, it's group chat", function()
    raid(VESPERA)
    wow.type("/nlc raidwarning on")
    wow.type("/nlc start " .. HELM)
    eq(wow.sent[1][2], "RAID", "neither")
    wow.type("/nlc cancel")
    wow.player.assist = true
    wow.type("/nlc start " .. HELM)
    eq(wow.sent[#wow.sent][2], "RAID_WARNING", "an assistant")
    wow.type("/nlc cancel")
    wow.player.assist = nil
    wow.leader, wow.inRaid = true, false
    wow.type("/nlc start " .. HELM)
    eq(wow.sent[#wow.sent][2], "PARTY")
end)

test("a raid warning the game doesn't take is said in raid chat instead", function()
    raid(VESPERA)
    wow.leader = true
    wow.type("/nlc raidwarning on")
    wow.type("/nlc start " .. HELM)
    wow.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "UNKNOWN()")
    eq(#wow.sent, 1)
    wow.fire("ADDON_ACTION_BLOCKED", "NoctisLootCouncil", "UNKNOWN()")
    eq(#wow.sent, 2)
    eq(wow.sent[2][2], "RAID")
    eq(wow.sent[2][1], wow.sent[1][1])
    wow.fire("ADDON_ACTION_BLOCKED", "NoctisLootCouncil", "UNKNOWN()")
    eq(#wow.sent, 2, "raid chat blocked too: not again and again")
    -- One long after isn't about it.
    wow.type("/nlc cancel")
    wow.type("/nlc start " .. HELM)
    local n = #wow.sent
    wow.wait(5)
    wow.fire("ADDON_ACTION_BLOCKED", "NoctisLootCouncil", "UNKNOWN()")
    eq(#wow.sent, n)
    -- Nor one that errors.
    wow.type("/nlc cancel")
    local Send = C_ChatInfo.SendChatMessage
    C_ChatInfo.SendChatMessage = function(text, kind)
        if kind == "RAID_WARNING" then error("no") end
        return Send(text, kind)
    end
    wow.type("/nlc start " .. HELM)
    eq(wow.sent[#wow.sent][2], "RAID")
    assert(wow.sent[#wow.sent][1]:find("^Roll for"), wow.sent[#wow.sent][1])
end)

test("raid warnings: the settings' Rolls tab switches it, and the preview only says so", function()
    local ns = start()
    wow.type("/nlc options rolls")
    for _, f in ipairs(wow.frames) do
        if f.kind == "Button" and f:IsVisible() and f:GetText() == "Raid warning" then f:Click() break end
    end
    eq(ns.db.raidWarning, true)
    clearPrinted()
    wow.type("/nlc preview raider")
    wow.wait(8)
    assert(printed():find("Raid warning (preview): Roll for", 1, true), printed())
    eq(#wow.sent, 0)
end)
