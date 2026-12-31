-- What's on the bodies, shared between everyone's addons (Seen.lua), and a boss with several of them.
-- Real ones: the Council of Thorns (3347) left loot on 250085 and 250083, each with its own GUID.
local THORNS, FIRST, SECOND = 3347, 250085, 250083
local DAGGER = wow.link(280001, "Astralthorn Dagger", 4)
local GLOVES = wow.link(280002, "Gloves of Flourishing Grace", 4)
local BOOTS = wow.link(280003, "Footpads of the Sisterhood", 4)
local BLUE = wow.link(280004, "Thorny Stick", 3)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST" }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }

local function window() return NoctisLootCouncilLoot end

-- We're in a raid led by Seren, or its loot master ourselves.
local function raid(master, saved)
    local ns = start(saved)
    SEREN.leader = not master or nil
    wow.leader = master or false
    wow.raid({ SEREN, ILSA })
    wow.fire("GROUP_ROSTER_UPDATE")
    return ns
end

-- A drop as another raider's addon reports it.
local function report(who, link, body, n, age, enc, boss)
    wow.message(who, "RAID", "D", enc or THORNS, body and "n" .. body or "", n or 1, age or 0, link, boss or "Council of Thorns")
end

local function rowOf(id)
    for _, f in ipairs(wow.frames) do
        if f.start and f.state and f.drop and f.drop.id == id and f:IsVisible() then return f end
    end
end

local function drops(ns)
    local out = {}
    for i, d in ipairs(ns.tonight) do out[i] = ("%d x%d%s"):format(d.id, d.n, d.by and " " .. d.by or "") end
    return table.concat(out, ", ")
end

test("seen: a raider who opens a body tells the raid what's on it, epics only, a moment later", function()
    local ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { DAGGER, 4, corpse }, { BOOTS, 4, corpse }, { BOOTS, 4, corpse }, { BLUE, 3, corpse } })
    eq(#wow.messages("D"), 0, "not at once: someone else may be saying it")
    wow.wait(3)
    local said = wow.messages("D")
    eq(#said, 2)
    table.sort(said, function(a, b) return a[6] < b[6] end)
    eq(table.concat(said[1], "|"), "D|3347|n250085|1|" .. said[1][5] .. "|" .. DAGGER .. "|Council of Thorns|" .. said[1][5])
    eq(said[2][4], "2", "two on one body are said as two")
    eq(said[2].channel, "RAID")
    eq(wow.addon[#wow.addon].prefix, "NoctisLD", "under a name of its own, so bids keep theirs")
    -- Looking again says nothing more.
    wow.open(wow.loot)
    wow.wait(5)
    eq(#wow.messages("D"), 2)
end)

test("seen: the loot master's addon says it at once, and nobody who hears it says it again", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.wait(0)
    eq(#wow.messages("D"), 1)
    ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { DAGGER, 4, corpse }, { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    report("Seren Vale", DAGGER, FIRST)
    report("Seren Vale", BOOTS, FIRST, 1) -- one of the two was gone when they looked
    wow.wait(5)
    local said = wow.messages("D")
    eq(#said, 1, "only the higher count")
    eq(said[1][6] .. said[1][4], BOOTS .. "2")
    eq(#ns.tonight, 2)
    eq(ns.tonight[1].n + ns.tonight[2].n, 3)
end)

test("seen: a drop on a body the loot master hasn't opened is in their window, and can be rolled", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse } })
    wow.close()
    report("Ilsa Marrow", DAGGER, SECOND)
    eq(drops(ns), "280003 x1, 280001 x1 Ilsa Marrow")
    eq(rowOf(280001).state:GetText(), "Council of Thorns · Seen by Ilsa Marrow only · New · first time seen, so it's rolled")
    -- Someone else's sighting isn't ours: nothing for the companion app.
    eq(ns.db.items[280001], nil)
    eq(#ns.db.drops, 1)
    rowOf(280001).start:Click()
    eq(ns.CurrentRoll().id, 280001)
    wow.roll("Ilsa Marrow", 88)
    wow.wait(30)
    eq(ns.db.log[1].who .. " " .. ns.db.log[1].boss, "Ilsa Marrow Council of Thorns")
    eq(rowOf(280001).state:GetText(), "Council of Thorns · Done · Ilsa Marrow, main spec 88")
    -- Opening that body at last makes it ours: one row still, and handed out still.
    wow.open({ { DAGGER, 4, wow.npc(SECOND) } })
    eq(drops(ns), "280003 x1, 280001 x1")
    eq(rowOf(280001).state:GetText(), "Council of Thorns · Done · Ilsa Marrow, main spec 88")
    eq(ns.db.items[280001].seen, 1)
    eq(ns.db.drops[2].src, "e3347")
end)

test("seen: two of an item on one body are two from the first report, however few are left when we look", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    report("Ilsa Marrow", BOOTS, FIRST, 2)
    eq(drops(ns), "280003 x2 Ilsa Marrow")
    wow.type("/nlc start " .. BOOTS)
    wow.roll("Ilsa Marrow", 88)
    wow.wait(30)
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } }) -- the other has gone to its winner
    eq(drops(ns), "280003 x2")
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    -- And seen by a third raider, late: nothing changes. More of them than anyone saw does.
    report("Seren Vale", BOOTS, FIRST, 1, 20)
    eq(drops(ns), "280003 x2")
    report("Seren Vale", BOOTS, FIRST, 3, 20)
    eq(drops(ns), "280003 x3")
end)

test("seen: the same item on both bodies is two drops; on the same one, from two raiders, one", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    report("Ilsa Marrow", BOOTS, FIRST)
    report("Ilsa Marrow", BOOTS, SECOND)
    report("Seren Vale", BOOTS, SECOND)
    eq(drops(ns), "280003 x1, 280003 x1 Ilsa Marrow")
    -- Two bodies of one kind, opened by us, are two as well: trash.
    wow.wait(3600 * 2)
    wow.open({ { GLOVES, 4, wow.npc(12345) } })
    wow.close()
    wow.open({ { GLOVES, 4, wow.npc(12345) } })
    eq(drops(ns), "280003 x1, 280003 x1 Ilsa Marrow, 280002 x1, 280002 x1")
    -- Someone who opened both kinds of body one after the other says two in all, and we have two.
    report("Ilsa Marrow", GLOVES, 12345, 2, 0, "", "")
    eq(drops(ns), "280003 x1, 280003 x1 Ilsa Marrow, 280002 x1, 280002 x1")
    report("Ilsa Marrow", GLOVES, 12345, 3, 0, "", "")
    eq(#ns.tonight, 4)
    eq(ns.tonight[3].n + ns.tonight[4].n, 3)
end)

test("seen: a boss's second body is the boss's, for a known fight and by the boss frames; trash isn't", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    wow.open({ { DAGGER, 4, wow.npc(SECOND) } })
    wow.close()
    wow.open({ { GLOVES, 4, wow.npc(12345) } })
    wow.close()
    eq(ns.tonight[1].boss, "Council of Thorns")
    eq(ns.tonight[2].boss, "Council of Thorns")
    eq(ns.tonight[3].boss, nil)
    eq(ns.db.drops[2].src, "e3347")
    -- A fight we've no list for: whoever had a boss frame in it.
    wow.wait(1200)
    wow.bosses = { wow.npc(777001), wow.npc(777002) }
    wow.fire("ENCOUNTER_START", 9001, "The Twins", 9, 20)
    wow.fire("INSTANCE_ENCOUNTER_ENGAGE_UNIT")
    wow.bosses = {}
    wow.kill(9001, "The Twins")
    wow.open({ { BOOTS, 4, wow.npc(777001) } })
    wow.close()
    wow.open({ { DAGGER, 4, wow.npc(777002) } })
    eq(ns.tonight[4].boss, "The Twins")
    eq(ns.tonight[5].boss, "The Twins")
end)

test("seen: reports are kept over a /reload, and the loot master tells whoever comes in what's left", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    report("Ilsa Marrow", DAGGER, SECOND)
    ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1])
    ns = raid(true, NoctisLootCouncilDB)
    eq(drops(ns), "280003 x1, 280001 x1 Ilsa Marrow")
    wow.wait(20)
    -- The same reports again, and that body opened by us now: still one row each.
    report("Seren Vale", DAGGER, SECOND, 1, 20)
    wow.open({ { DAGGER, 4, wow.npc(SECOND) } })
    wow.close()
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    eq(drops(ns), "280003 x1, 280001 x1")
    wow.wait(5)
    local before = #wow.messages("D")
    wow.message("Ilsa Marrow", "RAID", "LH", "Noctis", "", "", "", "1.9.0")
    wow.wait(4)
    local said = wow.messages("D")
    eq(#said - before, 1, "only what's still to be handed out")
    eq(said[#said][6], DAGGER)
end)

test("seen: the loot master's window opens for a report, but not in a fight", function()
    local ns = raid(true)
    report("Ilsa Marrow", DAGGER, SECOND)
    assert(window():IsShown())
    window():Hide()
    InCombatLockdown = function() return true end
    report("Ilsa Marrow", BOOTS, SECOND)
    assert(not window():IsShown())
    InCombatLockdown = function() return false end
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(window():IsShown())
    -- A raider's addon doesn't open it, nor one told not to.
    ns = raid()
    report("Ilsa Marrow", DAGGER, SECOND)
    assert(not window())
    ns = raid(true)
    wow.type("/nlc autoopen off")
    report("Ilsa Marrow", DAGGER, SECOND)
    assert(not (window() and window():IsShown()))
end)

test("seen: a report the game won't take is tried again, unless someone else has said it by then", function()
    local ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.addonResult = 3 -- too many at once
    local corpse = wow.npc(FIRST)
    wow.open({ { DAGGER, 4, corpse }, { BOOTS, 4, corpse } })
    wow.wait(4)
    eq(#wow.messages("D"), 0)
    report("Seren Vale", BOOTS, FIRST)
    wow.addonResult = nil
    wow.wait(6)
    eq(#wow.messages("D"), 1)
    eq(wow.messages("D")[1][6], DAGGER)
    assert(not printed():find("Couldn't", 1, true), printed())
end)

test("seen: nonsense and what isn't loot worth showing are left out", function()
    local ns = raid(true)
    report("Ilsa Marrow", BLUE, FIRST)
    report("Ilsa Marrow", DAGGER, FIRST, 99)
    report("Ilsa Marrow", DAGGER, FIRST, 1, -5)
    report("Ilsa Marrow", DAGGER, FIRST, 1.5)
    report("Ilsa Marrow", "Astralthorn Dagger", FIRST)
    report("Ilsa Marrow", DAGGER .. " |cffff0000|Hurl:x|h[click]|h|r", FIRST)
    report("Someone Else", DAGGER, FIRST) -- not in the raid
    wow.qualities[280001] = 2 -- the game knows better than the message
    report("Ilsa Marrow", DAGGER, FIRST)
    eq(#ns.tonight, 0)
    -- One raider's addon can't fill the list.
    for i = 1, 60 do report("Ilsa Marrow", wow.link(290000 + i, "Junk", 4), FIRST) end
    eq(#ns.tonight, 40)
    -- And a report starts, awards and says nothing.
    eq(#wow.sent, 0)
    eq(#ns.db.log, 0)
end)

test("seen: a report of the last kill isn't taken for an earlier one of the same boss", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    report("Ilsa Marrow", DAGGER, FIRST)
    wow.wait(1500)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(20)
    report("Ilsa Marrow", DAGGER, FIRST)
    eq(#ns.tonight, 2)
    report("Seren Vale", DAGGER, FIRST, 1, 10)
    eq(#ns.tonight, 2)
end)

test("seen: a damaged save is repaired", function()
    local ns = start({ tonight = { ["kadmai moonwhisper"] = { { id = 280001, link = DAGGER, n = 1, at = 1789999990, enc = "x", body = 5, own = "1", by = {} } } },
        promised = { ["kadmai moonwhisper"] = { { id = 1 }, 5, { id = 280001, who = "Ilsa Marrow", at = 1789999995, key = "k", x = 1 },
            { id = 280001, who = "Ilsa Marrow", at = 1789999995, key = "280001|ilsa marrow|1789999990", raid = "x", gone = true, src = 5 } }, [5] = 5 },
        raids = { ["kadmai moonwhisper"] = { id = 3, kills = 5, who = { 5, x = true }, past = { 5, { id = 2 }, { id = 1, kills = { { id = THORNS, at = 5 } }, who = "x" } } }, x = 5 },
        bisSpecs = { ["kadmai moonwhisper"] = { "survival", 5 }, x = 5 }, raidLootAt = { x = 5 }, raidLootOff = "yes" })
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].by, nil)
    eq(#ns.PromisedAwards(), 1)
    eq(ns.db.promised[5], nil)
    eq(#ns.db.bisSpecs["kadmai moonwhisper"], 1)
    eq(ns.db.bisSpecs.x, nil)
    eq(ns.db.raidLootAt, nil)
    eq(ns.db.raidLootOff, nil)
    eq(ns.PromisedAwards()[1].src, nil)
    -- And what's left does for a hello, and for coming and going.
    wow.raid({ SEREN, ILSA })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(15)
    assert(#wow.messages("LH") > 0 or #wow.addon > 0)
    wow.group, wow.inRaid = {}, false
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.raid({ SEREN, ILSA })
    wow.fire("GROUP_ROSTER_UPDATE")
end)

test("seen: what dropped before a login into another raid isn't told to that one", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.wait(5)
    -- Logged out, back in without a group, and then into someone else's.
    ns = start(NoctisLootCouncilDB)
    wow.group, wow.inRaid = {}, false
    wow.fire("PLAYER_ENTERING_WORLD", true, false)
    wow.leader = true
    wow.raid({ SEREN, ILSA })
    wow.fire("GROUP_ROSTER_UPDATE")
    eq(drops(ns), "280001 x1", "still in our own window")
    wow.wait(5)
    local before = #wow.messages("D")
    wow.message("Ilsa Marrow", "RAID", "LH", "Noctis", "", "", "", "1.9.0")
    wow.wait(4)
    eq(#wow.messages("D"), before)
end)
