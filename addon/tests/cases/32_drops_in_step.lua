-- Keeping everyone's list of drops the same through what a raid night does to it: another raid, the same
-- boss again, a /reload, a loot window that says where a drop is from a moment late, winners changed and
-- taken back, raiders from another guild. Seen.lua, Discovery.lua, Share.lua and RaidLoot.lua together.
local THORNS, FIRST, SECOND, OTHER = 3347, 250085, 250083, 663
local ME = "kadmai moonwhisper"
local DAGGER = wow.link(280001, "Astralthorn Dagger", 4)
local GLOVES = wow.link(280002, "Gloves of Flourishing Grace", 4)
local BOOTS = wow.link(280003, "Footpads of the Sisterhood", 4)
local BLUE = wow.link(280004, "Thorny Stick", 3)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST" }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }

local function join(master)
    SEREN.leader = not master or nil
    wow.leader = master or false
    wow.raid({ SEREN, ILSA })
    wow.fire("GROUP_ROSTER_UPDATE")
end
local function leave()
    wow.group, wow.inRaid = {}, false
    wow.fire("GROUP_ROSTER_UPDATE")
end
-- As the loot master (master = true) or a raider, of our guild or (guild) of another.
local function raid(master, saved, guild)
    local now = saved and time()
    wow.saved = saved
    local ns = wow.load(FILES)
    wow.clock = now or wow.clock
    wow.login()
    wow.player.rank = master and "Officer" or "Raider"
    if guild then wow.player.guild = guild end
    join(master)
    return ns
end
local function reload(master, guild) return raid(master, NoctisLootCouncilDB, guild) end

-- A drop as another raider's addon reports it: age is how long ago it was seen, killed the boss's death.
local function report(who, link, body, n, age, killed, enc)
    enc = enc or THORNS
    wow.message(who, "RAID", "D", enc, body and "n" .. body or "", n or 1, age or 0, link, enc ~= "" and "Council of Thorns" or "", killed or "")
end
local function hello(who, guild, known, waiting)
    wow.message(who, "RAID", "LH", guild or "Noctis", "", "", known or "", "1.9.0", waiting or "")
end
local function award(who, link, winner, at, how)
    wow.message(who, "RAID", "LA", "Noctis", link:match("item:(%d+)"), link, winner, "WARLOCK", at, how or "ms", 88, "", "", "", "", "", "", who)
end

-- Everything our addon has said of this kind, at once or in its turn (put together again), decoded.
local function said(kind)
    local out, parts = {}, {}
    for _, m in ipairs(wow.addon) do
        local text = m.text
        if m.prefix == "NoctisLS" then
            local i, n, part = text:match("^%d+:(%d+):(%d+):(.*)$")
            if i == "1" then parts = {} end
            parts[#parts + 1] = part
            text = i == n and table.concat(parts) or ""
        end
        local fields = wow.ns.Decode(text)
        if fields[1] == kind then out[#out + 1] = fields end
    end
    return out
end

local function drops(ns)
    local out = {}
    for i, d in ipairs(ns.tonight) do out[i] = ("%d x%d%s"):format(d.id, d.n, d.by and " " .. d.by or "") end
    return table.concat(out, ", ")
end
local function dropped(ns, id)
    local n = 0
    for _, d in ipairs(ns.db.drops) do if d.id == id then n = n + d.n end end
    return n
end

-- The raider's window, line by line.
local function rows()
    local out = {}
    for _, f in ipairs(wow.frames) do
        if f.best and f.tag and f.drop and f:IsVisible() then out[#out + 1] = f end
    end
    return out
end
local function lines()
    local out = {}
    for i, f in ipairs(rows()) do
        out[i] = plain(f.item:GetText()):match("|h(.-)|h") .. (f.drop.n > 1 and " x" .. f.drop.n or "") .. ": " .. f.state:GetText()
    end
    return table.concat(out, "\n")
end
local function shown() return NoctisLootCouncilRaidLoot ~= nil and NoctisLootCouncilRaidLoot:IsShown() end

---------------------------------------------------------------------------
-- Another raid, another kill
---------------------------------------------------------------------------
test("drops: another raid has its own, whatever dropped in the one before", function()
    for _, killed in ipairs({ 300, "" }) do -- with the time of the kill, and without
        local ns = raid()
        wow.kill(THORNS, "Council of Thorns")
        wow.addonResult = 3 -- the game won't take the report yet
        wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
        wow.close()
        wow.open({ { GLOVES, 4, wow.npc(12345) } })
        wow.close()
        wow.wait(4)
        leave()
        wow.wait(60)
        join()
        wow.addonResult = nil
        report("Ilsa Marrow", DAGGER, FIRST, 1, 20, killed)
        report("Ilsa Marrow", GLOVES, 12345, 1, 20, "", "")
        eq(drops(ns), "280001 x1, 280002 x1, 280001 x1 Ilsa Marrow, 280002 x1 Ilsa Marrow")
        eq(lines(), "Astralthorn Dagger: Waiting for the loot master\nGloves of Flourishing Grace: Waiting for the loot master")
        wow.wait(400)
        eq(#wow.messages("D"), 0, "the first raid's loot is nobody's business here")
        -- Who wins it has this raid's, not the one left lying in the first.
        wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280001, time())
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        eq(ns.CopiesLeft(ns.tonight[3]), 0)
    end
end)

test("drops: a raid is still another one after a /reload in it", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.wait(5)
    leave()
    wow.wait(60)
    join(true)
    ns = reload(true)
    wow.wait(20)
    local before = #wow.messages("D")
    hello("Ilsa Marrow")
    wow.wait(5)
    eq(#wow.messages("D"), before)
    report("Ilsa Marrow", DAGGER, FIRST, 1, 20, 300)
    eq(drops(ns), "280001 x1, 280001 x1 Ilsa Marrow")
end)

test("drops: out of the group and back in, it's still the drop it was", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(20)
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.wait(5)
    leave()
    wow.wait(30)
    join(true)
    report("Ilsa Marrow", DAGGER, FIRST, 1, 30, 56) -- of that kill, a second out
    eq(drops(ns), "280001 x1")
end)

test("drops: the same boss killed twice in an hour is two kills, after another boss and a /reload too", function()
    local ns = raid(true)
    local before
    local function told() -- what the loot master's addon tells someone who comes in
        before = #wow.messages("D")
        hello("Ilsa Marrow")
        wow.wait(5)
        local out, all = {}, wow.messages("D")
        for i = before + 1, #all do out[#out + 1] = all[i][6]:match("item:(%d+)") .. " x" .. all[i][4] end
        return table.concat(out, ", ")
    end
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.close()
    ns.LogAward({ id = 280001, link = DAGGER, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1])
    wow.wait(1500)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(20)
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.close()
    wow.wait(60)
    wow.kill(OTHER, "Lucifron")
    eq(told(), "280001 x1")
    eq(drops(ns), "280001 x1, 280001 x1")
    report("Seren Vale", DAGGER, FIRST, 1, 60, 85)
    eq(drops(ns), "280001 x1, 280001 x1")
    ns = reload(true)
    wow.wait(20)
    eq(told(), "280001 x1")
    report("Seren Vale", DAGGER, FIRST, 1, 100, 115)
    eq(drops(ns), "280001 x1, 280001 x1")
    eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 1)
    -- Reloaded between the kill and its loot: still that kill's.
    wow.wait(600)
    wow.kill(THORNS, "Council of Thorns")
    ns = reload(true)
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    eq(#ns.tonight, 3)
    eq(ns.db.items[280001].seen, 3)
end)

test("drops: someone who came in late tells two kills of a boss apart by what they're told", function()
    local ns = raid()
    report("Seren Vale", DAGGER, FIRST, 1, 1500, 1530)
    report("Seren Vale", DAGGER, FIRST, 1, 20, 50)
    eq(#ns.tonight, 2)
    report("Ilsa Marrow", DAGGER, FIRST, 1, 5, 51)
    report("Ilsa Marrow", DAGGER, FIRST, 1, 1490, 1529)
    eq(#ns.tonight, 2)
end)

---------------------------------------------------------------------------
-- A /reload, an older save, a source that comes late
---------------------------------------------------------------------------
test("drops: a body opened again after a /reload counts once in what goes to the bot, a copy more as one more", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    report("Ilsa Marrow", BOOTS, FIRST, 1)
    ns = reload(true)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } }) -- the game gives the body another GUID
    eq(drops(ns), "280003 x1")
    eq(ns.db.items[280003].seen, 1)
    eq(dropped(ns, 280003), 1)
    -- One more on it than before.
    wow.close()
    ns = reload(true)
    local corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    eq(drops(ns), "280003 x2")
    eq(ns.db.items[280003].seen, 2)
    eq(dropped(ns, 280003), 2)
    wow.open(wow.loot)
    eq(ns.db.items[280003].seen, 2)
    -- A copy only somebody else saw isn't ours until we do.
    wow.close()
    report("Ilsa Marrow", BOOTS, FIRST, 3)
    ns = reload(true)
    corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    eq(drops(ns), "280003 x3")
    eq(ns.db.items[280003].seen, 3)
    eq(dropped(ns, 280003), 3)
    -- And another body's is another drop.
    wow.close()
    wow.open({ { BOOTS, 4, wow.npc(SECOND) } })
    eq(drops(ns), "280003 x3, 280003 x1")
    eq(ns.db.items[280003].seen, 4)
    -- Trash as well; a second one of its kind is another drop.
    wow.close()
    wow.open({ { GLOVES, 4, wow.npc(12345) } })
    wow.close()
    ns = reload(true)
    wow.open({ { GLOVES, 4, wow.npc(12345) } })
    eq(ns.db.items[280002].seen, 1)
    wow.close()
    wow.open({ { GLOVES, 4, wow.npc(12345) } })
    eq(ns.db.items[280002].seen, 2)
    eq(drops(ns), "280003 x3, 280003 x1, 280002 x1, 280002 x1")
end)

test("drops: a list saved by 1.8.0 says which boss's its rows are", function()
    for _, learned in ipairs({ true, false }) do -- a body the addon had learned, or one it knows itself
        local ns = raid(true, {
            encounters = { [THORNS] = { name = "Council of Thorns", inst = 409 } },
            bossSources = learned and { ["n250085"] = THORNS } or {},
            tonight = { [ME] = { { id = 280001, link = DAGGER, boss = learned and "Council of Thorns" or nil, n = 1, at = 1790000000 - 60,
                guid = wow.npc(FIRST) } } },
        })
        report("Ilsa Marrow", DAGGER, FIRST, 1, 30, 90)
        eq(drops(ns), "280001 x1")
        eq(ns.tonight[1].boss, "Council of Thorns")
        hello("Ilsa Marrow")
        wow.wait(5)
        eq(wow.messages("D")[1][2], "3347")
    end
end)

test("drops: one whose body the game names a moment late is told once, with its body", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.loot = { { BOOTS, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    wow.wait(0.5)
    eq(#wow.messages("D"), 0)
    report("Ilsa Marrow", BOOTS, FIRST) -- meanwhile
    wow.loot[1][3] = wow.npc(FIRST)
    wow.fire("LOOT_OPENED", false, false)
    eq(drops(ns), "280003 x1")
    wow.wait(20)
    for _, d in ipairs(wow.messages("D")) do eq(d[2] .. d[3], "3347n250085") end
end)

test("drops: one whose body the game never names is told in the end, and is the same as somebody's who knows", function()
    -- Ours, unnamed: told after a while, and theirs is joined to it.
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.SECRET } })
    wow.wait(5)
    eq(#wow.messages("D"), 0)
    wow.wait(15)
    eq(#wow.messages("D"), 1)
    eq(wow.messages("D")[1][2] .. wow.messages("D")[1][3], "")
    report("Ilsa Marrow", BOOTS, FIRST, 1, 0, 25)
    eq(drops(ns), "280003 x1")
    eq(ns.tonight[1].boss, "Council of Thorns")
    -- Another of the same on the other body is one more.
    report("Ilsa Marrow", BOOTS, SECOND, 1, 0, 25)
    eq(drops(ns), "280003 x1, 280003 x1 Ilsa Marrow")
    -- Theirs came first.
    ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.SECRET } })
    report("Ilsa Marrow", BOOTS, FIRST)
    wow.wait(20)
    eq(drops(ns), "280003 x1")
    eq(ns.tonight[1].boss, "Council of Thorns")
    -- And for a raider who hears both.
    ns = raid()
    report("Seren Vale", BOOTS, nil, 1, 12, "", "")
    report("Ilsa Marrow", BOOTS, FIRST)
    eq(drops(ns), "280003 x1 Seren Vale")
    eq(ns.tonight[1].boss, "Council of Thorns")
    -- We open the body it's on ourselves, with its name at once or a moment late.
    for _, late in ipairs({ false, true }) do
        ns = raid()
        wow.kill(THORNS, "Council of Thorns")
        report("Seren Vale", BOOTS, nil, 1, 12, "", "")
        wow.loot = { { BOOTS, 4, late and wow.SECRET or wow.npc(FIRST) } }
        wow.fire("LOOT_READY", false)
        wow.loot[1][3] = wow.npc(FIRST)
        wow.fire("LOOT_OPENED", false, false)
        eq(drops(ns), "280003 x1")
        eq(ns.tonight[1].boss, "Council of Thorns")
        eq(ns.db.items[280003].seen, 1)
    end
end)

---------------------------------------------------------------------------
-- Who has it
---------------------------------------------------------------------------
test("drops: loot chat about an awarded copy isn't a second copy handed out", function()
    for _, chatFirst in ipairs({ false, true }) do
        raid()
        report("Seren Vale", BOOTS, FIRST, 2)
        local at = time()
        local function told() wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at) end
        if not chatFirst then told() end
        wow.wait(5)
        wow.receives("Ilsa Marrow", BOOTS)
        if chatFirst then told() end
        eq(lines(), "Footpads of the Sisterhood x2: 1 of 2 handed out · Ilsa Marrow")
        wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
        eq(lines(), "Footpads of the Sisterhood x2: Rolling now · 0:30 left")
        wow.message("Seren Vale", "RAID", "E", 7, "")
        award("Seren Vale", BOOTS, "Ilsa Marrow", at)
        eq(lines(), "Footpads of the Sisterhood x2: 1 of 2 handed out · Ilsa Marrow · main spec 88")
        -- The second goes without a word from the loot master: loot chat's.
        wow.wait(60)
        wow.receives("Seren Vale", BOOTS)
        eq(lines(), "Footpads of the Sisterhood x2: Ilsa Marrow · main spec 88; Seren Vale")
    end
end)

test("drops: one loot chat line is one of two bodies' copies, not both", function()
    raid()
    report("Seren Vale", BOOTS, FIRST)
    report("Seren Vale", BOOTS, SECOND)
    wow.wait(5)
    wow.receives("Ilsa Marrow", BOOTS)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nFootpads of the Sisterhood: Ilsa Marrow")
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, time())
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nFootpads of the Sisterhood: Ilsa Marrow")
    wow.receives("Ilsa Marrow", BOOTS)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow\nFootpads of the Sisterhood: Ilsa Marrow")
end)

test("drops: an award taken back while we were gone is let go of when we're back, one that stands isn't", function()
    -- The raider's side: what they're waiting for goes with their hello.
    local ns = raid()
    report("Seren Vale", BOOTS, FIRST)
    local at = time()
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at)
    ns = reload()
    eq(ns.CopiesLeft(ns.tonight[1]), 0)
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.wait(15)
    local last = said("LH")
    last = last[#last]
    eq(last[5], "", "not as an award we have: it would never be sent")
    eq(last[7], "280003:" .. at)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    -- Nor can it come back with a word that was late.
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at)
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    ns = reload()
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at)
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    -- Only from those who run the loot.
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at + 5)
    wow.message("Ilsa Marrow", "RAID", "U", 280003, "Ilsa Marrow", at + 5)
    eq(ns.CopiesLeft(ns.tonight[1]), 0)

    -- The loot master's: the one taken back is said to be, the one that stands is sent.
    ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { DAGGER, 4, corpse } })
    local gone = ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1])
    local stands = ns.LogAward({ id = 280001, link = DAGGER, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[2])
    ns.TakeBackAward(gone)
    wow.wait(30)
    local undone, awards = #said("U"), #said("LA")
    hello("Ilsa Marrow", nil, "", ("280003:%d,280001:%d"):format(gone.at, stands.at))
    wow.wait(12)
    eq(#said("U"), undone + 1)
    eq(table.concat(said("U")[undone + 1], "|"), "U|280003|Ilsa Marrow|" .. gone.at)
    eq(#said("LA"), awards + 1)
    eq(said("LA")[awards + 1][3], "280001")
end)

test("drops: raiders from another guild hear of awards made before they came, and of those changed", function()
    -- The loot master's side.
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    local first = ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1])
    wow.wait(30)
    local ended = #said("E")
    hello("Ilsa Marrow", "")
    wow.wait(8)
    eq(#said("E"), ended + 1)
    eq(table.concat(said("E")[ended + 1], "|"), "E|0|Ilsa Marrow|280003|" .. first.at)
    -- Changed: at once, and to everyone.
    local undone = #said("U")
    local second = ns.ChangeAward(first, "Seren Vale")
    eq(#said("U"), undone + 1)
    eq(said("U")[undone + 1][3], "Ilsa Marrow")
    eq(said("E")[#said("E")][3], "Seren Vale")

    -- The guest's: no loot log of ours is written, but the window says who has it.
    ns = raid(false, nil, "Strangers")
    report("Seren Vale", BOOTS, FIRST, 2)
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, first.at)
    eq(lines(), "Footpads of the Sisterhood x2: 1 of 2 handed out · Ilsa Marrow")
    wow.wait(5)
    wow.receives("Ilsa Marrow", BOOTS)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", first.at)
    eq(lines(), "Footpads of the Sisterhood x2: Waiting for the loot master", "what loot chat said went with the award")
    wow.message("Seren Vale", "RAID", "E", 0, "Seren Vale", 280003, second.at)
    eq(lines(), "Footpads of the Sisterhood x2: 1 of 2 handed out · Seren Vale")
    eq(#ns.db.log, 0)
    eq(#ns.db.undone, 0)
end)

test("drops: what's told to someone who comes in is tried again when the game won't take it", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    local corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { DAGGER, 4, corpse }, { GLOVES, 4, corpse } })
    wow.wait(5)
    local before = #wow.messages("D")
    eq(before, 3)
    wow.addonResult = 3
    hello("Ilsa Marrow")
    wow.wait(4)
    eq(#wow.messages("D"), before)
    ns.LogAward({ id = 280001, link = DAGGER, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[2])
    wow.addonResult = nil
    wow.wait(10)
    eq(#wow.messages("D"), before + 2, "the two still to be handed out, once each")
    -- Not into another raid.
    wow.addonResult = 3
    hello("Ilsa Marrow")
    wow.wait(4)
    leave()
    join(true)
    wow.addonResult = nil
    wow.wait(30)
    eq(#wow.messages("D"), before + 2)
end)

---------------------------------------------------------------------------
-- Items the loot master starts that aren't on the list
---------------------------------------------------------------------------
test("drops: an item only its roll told of follows its winner being changed or taken back", function()
    raid()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
    local at = time()
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at)
    award("Seren Vale", BOOTS, "Ilsa Marrow", at)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow · main spec 88")
    wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Ilsa Marrow", at)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
    wow.message("Seren Vale", "RAID", "E", 0, "Seren Vale", 280003, at + 1)
    eq(lines(), "Footpads of the Sisterhood: Seren Vale")
    award("Seren Vale", BOOTS, "Seren Vale", at + 1, "os")
    eq(lines(), "Footpads of the Sisterhood: Seren Vale · off spec 88")
    -- Taken back and rolled for again: the same line.
    wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Seren Vale", at + 1)
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2")
    eq(lines(), "Footpads of the Sisterhood: Rolling now · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 8, "Ilsa Marrow", 280003, at + 40)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow")
    -- Another of it, with the first one given out, is another line.
    wow.message("Seren Vale", "RAID", "S", 9, BOOTS, "roll", 30, "2")
    eq(#rows(), 2)
    wow.message("Seren Vale", "RAID", "E", 9, "Seren Vale", 280003, at + 80)
    eq(#rows(), 2)
    assert(lines():find("Sisterhood: Ilsa Marrow", 1, true) and lines():find("Sisterhood: Seren Vale", 1, true), lines())
    -- Two in one roll, one of them taken back and rolled for again.
    raid()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at)
    wow.message("Seren Vale", "RAID", "E", 7, "Seren Vale", 280003, at + 1)
    eq(lines(), "Footpads of the Sisterhood x2: Ilsa Marrow; Seren Vale")
    wow.wait(3)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    eq(lines(), "Footpads of the Sisterhood x2: 1 of 2 handed out · Seren Vale")
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2")
    eq(lines(), "Footpads of the Sisterhood x2: Rolling now · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 8, "Kadmai Moonwhisper", 280003, at + 40)
    eq(lines(), "Footpads of the Sisterhood x2: Seren Vale; You won it")
end)

test("drops: a blue item the loot master rolls stays until its winner has been seen, and the window closes after it", function()
    raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BLUE, 3, wow.npc(FIRST) } })
    assert(not shown())
    wow.message("Seren Vale", "RAID", "S", 7, BLUE, "roll", 30, "2")
    eq(lines(), "Thorny Stick: Rolling now · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280004, time())
    eq(lines(), "Thorny Stick: Ilsa Marrow")
    wow.wait(50)
    assert(shown())
    wow.wait(11)
    assert(not shown())
    -- Its winner taken back, and rolled for again: the window is back for it.
    wow.message("Seren Vale", "RAID", "U", 280004, "Ilsa Marrow", time() - 61)
    assert(not shown())
    wow.message("Seren Vale", "RAID", "S", 8, BLUE, "roll", 30, "2")
    eq(lines(), "Thorny Stick: Rolling now · 0:30 left")
    -- Looted by us while it was being rolled.
    raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.message("Seren Vale", "RAID", "S", 7, BLUE, "roll", 30, "2")
    wow.open({ { BLUE, 3, wow.npc(FIRST) } })
    eq(lines(), "Thorny Stick: Rolling now · 0:30 left")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280004, time())
    eq(lines(), "Thorny Stick: Ilsa Marrow")
    -- Called off, it goes from the list, and the window closes as well.
    raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BLUE, 3, wow.npc(FIRST) } })
    wow.message("Seren Vale", "RAID", "S", 7, BLUE, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 7, "")
    eq(#rows(), 0)
    wow.wait(61)
    assert(not shown())
    -- Opened by hand it stays, with nothing on it.
    wow.type("/nlc drops show")
    wow.wait(120)
    assert(shown())
end)

---------------------------------------------------------------------------
-- Best in slot
---------------------------------------------------------------------------
test("drops: a token is had by the piece of the spec it's best for, not another spec's", function()
    -- 279025 is a token whose Protection piece (280928 is Retribution's) is best; 280934 is Holy's, just below the best.
    local TOKEN = wow.link(279025, "Corrupted Chestguard of the Sentinel", 4)
    local ns = raid()
    wow.player.class = "PALADIN"
    ns.SetBisSpecs({ "holy", "protection" })
    local want, names = ns.BisWanted(279025)
    eq(want, "bis")
    eq(names, "Protection")
    wow.owned[280934] = 1
    eq(ns.BisWanted(279025), "bis", "Holy's piece isn't Protection's")
    for _, piece in ipairs(ns.TOKEN_PIECES[279025]) do
        local how = ns.BisFor(piece, "PALADIN", 2)
        if how == "b" then wow.owned[piece] = 1 end
    end
    eq(ns.BisWanted(279025), "have")
    -- The token itself in the bags will do for any of them.
    wow.owned = { [279025] = 1 }
    eq(ns.BisWanted(279025), "have")
end)

test("drops: the pop-up follows a change of spec, and keeps what's been filled in", function()
    raid()
    wow.player.class, wow.player.talents = "WARLOCK", { 0, 11, 40 }
    local SHAWL = wow.link(279484, "Shawl of the Seventh Vision", 4)
    wow.message("Seren Vale", "RAID", "S", 7, 279484, "council", 30, "Seren Vale", "Seren Vale", SHAWL, "k", "", "gc")
    local f = NoctisLootCouncilPopup
    assert(f:IsShown() and not f.gold:IsShown())
    f.note:SetText("last piece")
    f.chips[1]:SetChecked(true)
    wow.wait(10)
    wow.type("/nlc spec affliction")
    assert(f.gold:IsShown())
    eq(f.bis:GetText(), "Best in slot for your spec (Affliction)")
    eq(f.note:GetText(), "last piece")
    eq(f.chips[1]:GetChecked(), true)
    eq(f.timer:GetText(), "0:20")
    wow.type("/nlc bis off")
    assert(not f.gold:IsShown())
    eq(f.bis:GetText(), "")
    wow.type("/nlc bis on")
    -- And of the talents.
    wow.type("/nlc spec auto")
    assert(not f.gold:IsShown())
    wow.player.talents = { 40, 11, 0 }
    wow.fire("PLAYER_TALENT_UPDATE")
    wow.wait(1)
    assert(f.gold:IsShown())
end)
