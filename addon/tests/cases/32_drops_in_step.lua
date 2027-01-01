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

local DORAN = { "Doran", "Pike", class = "WARRIOR" }
local BRAN = { "Bran", "Holloway", class = "PALADIN" }
local ODO = { "Odo", "Fenwick", class = "DRUID" }

local function join(master, members)
    SEREN.leader = not master or nil
    wow.leader = master or false
    wow.raid(members or { SEREN, ILSA })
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
    for i, d in ipairs(ns.tonight) do
        local by = ns.SeenBy(d)
        out[i] = ("%d x%d%s"):format(d.id, d.n, by and " " .. by or "")
    end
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
    -- Told first by somebody who has only come in since.
    leave()
    wow.wait(30)
    join(true, { SEREN, ILSA, DORAN })
    report("Doran Pike", DAGGER, FIRST, 1, 60, 86)
    report("Ilsa Marrow", DAGGER, FIRST, 1, 60, 86)
    eq(drops(ns), "280001 x1")
    ns = reload(true)
    report("Ilsa Marrow", DAGGER, FIRST, 1, 60, 86)
    eq(drops(ns), "280001 x1")
end)

test("drops: another group's kill of the same boss at the same moment doesn't make it the raid we left", function()
    -- Nobody we know, and one who came along with us.
    for _, party in ipairs({ { DORAN, BRAN }, { ILSA, DORAN, BRAN, ODO } }) do
        local ns = raid()
        wow.kill(THORNS, "Council of Thorns")
        report("Seren Vale", GLOVES, SECOND, 1, 0, 0) -- seen by others only
        wow.addonResult = 3
        wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
        wow.close()
        wow.wait(4)
        local was = ns.ThisRaid()
        leave()
        wow.wait(56)
        DORAN.leader = true
        join(false, party)
        wow.addonResult = nil
        report("Doran Pike", BOOTS, SECOND, 1, 58, 60)
        if party[1] == ILSA then report("Ilsa Marrow", BOOTS, SECOND, 1, 58, 60) end
        wow.message("Doran Pike", "RAID", "E", 0, "Bran Holloway", 280003, time())
        DORAN.leader = nil
        assert(ns.ThisRaid() ~= was)
        eq(lines(), "Footpads of the Sisterhood: Bran Holloway")
        eq(ns.tonight[#ns.tonight].raid, ns.ThisRaid())
        wow.wait(400)
        eq(#wow.messages("D"), 0, "what's on the first group's bodies")
    end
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
    wow.wait(5)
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
    eq(drops(ns), "280003 x1 Ilsa Marrow")
    eq(ns.tonight[1].boss, "Council of Thorns")
    -- We open the body it's on ourselves, with its name at once or a moment late.
    for _, late in ipairs({ false, true }) do
        ns = raid()
        wow.kill(THORNS, "Council of Thorns")
        wow.wait(15)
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

test("drops: a boss's body opened by someone who came in after the kill is the boss's all the same", function()
    local BOSS = 250099 -- one nobody's addon knows yet
    -- The loot master's list, and what a raider who came in too late is told.
    local ns = raid(true)
    wow.kill(OTHER, "Lucifron")
    wow.wait(20)
    wow.open({ { BOOTS, 4, wow.npc(BOSS) } })
    wow.wait(60)
    report("Ilsa Marrow", BOOTS, BOSS, 1, 0, "", "")
    eq(drops(ns), "280003 x1")
    eq(ns.tonight[1].enc, OTHER)
    -- That raider's.
    ns = raid()
    wow.open({ { BOOTS, 4, wow.npc(BOSS) } })
    eq(ns.tonight[1].enc, nil)
    report("Seren Vale", BOOTS, BOSS, 1, 60, 80, OTHER)
    eq(drops(ns), "280003 x1")
    eq(ns.tonight[1].enc, OTHER)
    eq(ns.tonight[1].boss, "Council of Thorns", "as the report says")
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, time(), OTHER, "n" .. BOSS, 60, 80)
    eq(ns.CopiesLeft(ns.tonight[1]), 0)
    -- Reported first, by one who can't tell.
    ns = raid(true)
    wow.kill(OTHER, "Lucifron")
    report("Ilsa Marrow", BOOTS, BOSS, 1, 0, "", "")
    wow.open({ { BOOTS, 4, wow.npc(BOSS) } })
    eq(drops(ns), "280003 x1")
    eq(ns.tonight[1].enc, OTHER)
    eq(ns.tonight[1].boss, "Lucifron")
end)

test("drops: two of an item told of before its body was named are still two once it is", function()
    local ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(15)
    report("Seren Vale", BOOTS, nil, 2, 12, "", "")
    wow.loot = { { BOOTS, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    eq(drops(ns), "280003 x2")
    wow.loot[1][3] = wow.npc(FIRST)
    wow.fire("LOOT_OPENED", false, false)
    eq(drops(ns), "280003 x1 Seren Vale, 280003 x1", "one we know the body of, and another")
    eq(ns.tonight[2].own, 1)
    eq(ns.tonight[2].boss, "Council of Thorns")
    eq(ns.db.items[280003].seen, 1)
    eq(dropped(ns, 280003), 1)
end)

test("drops: what we saw and couldn't tell the raid of is told after a /reload", function()
    local ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.addonResult = 3
    local corpse = wow.npc(FIRST)
    wow.open({ { DAGGER, 4, corpse }, { BOOTS, 4, corpse } })
    wow.close()
    report("Ilsa Marrow", BOOTS, FIRST) -- this one somebody else got through
    wow.wait(4)
    ns = reload()
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.wait(4)
    wow.addonResult = nil
    wow.wait(15)
    eq(#wow.messages("D"), 1)
    eq(wow.messages("D")[1][3], "n250085")
    eq(wow.messages("D")[1][6]:match("item:(%d+)"), "280001")
    -- Told once is told, and the body opened again has nothing new.
    ns = reload()
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    corpse = wow.npc(FIRST)
    wow.open({ { DAGGER, 4, corpse }, { BOOTS, 4, corpse } })
    wow.wait(20)
    eq(#wow.messages("D"), 0)
    eq(#ns.tonight, 2)
    eq(ns.tonight[1].n + ns.tonight[2].n, 2)
    -- Nor is it told to another raid.
    ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.addonResult = 3
    wow.open({ { DAGGER, 4, wow.npc(FIRST) } })
    wow.wait(4)
    leave()
    join()
    wow.addonResult = nil
    ns = reload()
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.wait(20)
    eq(#wow.messages("D"), 0)
end)

---------------------------------------------------------------------------
-- Who has it
---------------------------------------------------------------------------
test("drops: an award made before we came is of its own drop, not of the same item that dropped since", function()
    -- What the loot master's addon says to a guest, with one given out and the same one down again.
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    local first = ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1])
    wow.wait(60)
    wow.open({ { BOOTS, 4, wow.npc(SECOND) } })
    wow.close()
    wow.wait(5)
    local told = #wow.messages("D")
    hello("Ilsa Marrow", "")
    wow.wait(12)
    eq(#wow.messages("D"), told + 1)
    eq(wow.messages("D")[told + 1][3], "n250083")
    local e = said("E")[#said("E")]
    eq(e[3] .. e[4] .. e[5], "Ilsa Marrow280003" .. first.at)
    eq(e[6] .. e[7], "3347n250085")
    local sent = #said("LA")
    -- And to one of ours who was gone, in the award itself.
    hello("Ilsa Marrow")
    wow.wait(12)
    eq(#said("LA"), sent + 1)
    local la = said("LA")[sent + 1]
    eq(la[17] .. la[18], "3347n250085")
    eq(la[21], "1")

    for _, guest in ipairs({ true, false }) do
        ns = raid(false, nil, guest and "Strangers" or nil)
        local at = time() - 30 -- after the second one dropped
        report("Seren Vale", BOOTS, SECOND, 1, 60, 125)
        if guest then
            wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at, THORNS, "n" .. FIRST, 120, 125)
        else
            wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, "Ilsa Marrow", "WARLOCK", at, "ms", 88, "", "",
                "Council of Thorns", "", "", "", "Seren Vale", THORNS, "n" .. FIRST, 120, 125, 1)
        end
        eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        -- Nor is it hers when she's handed the first one.
        wow.wait(5)
        wow.receives("Ilsa Marrow", BOOTS)
        eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
        -- The first one after all: it has its award already.
        report("Seren Vale", BOOTS, FIRST, 1, 125, 130)
        eq(#ns.tonight, 2)
        eq(ns.tonight[1].body, "n" .. FIRST)
        eq(ns.CopiesLeft(ns.tonight[1]), 0)
        eq(ns.CopiesLeft(ns.tonight[2]), 1)
        ns = reload(false, guest and "Strangers" or nil)
        eq(ns.CopiesLeft(ns.tonight[1]), 0)
        eq(ns.CopiesLeft(ns.tonight[2]), 1)
        -- An item only its roll told of isn't that one either.
        wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280001, at, THORNS, "n" .. FIRST, 125, 130)
        wow.message("Seren Vale", "RAID", "S", 7, DAGGER, "roll", 30, "2")
        assert(lines():find("Astralthorn Dagger: Rolling now", 1, true), lines())
        wow.message("Seren Vale", "RAID", "E", 0, "Seren Vale", 280001, at + 1, THORNS, "n" .. FIRST, 125, 130)
        assert(lines():find("Astralthorn Dagger: Rolling now", 1, true), lines())
        wow.message("Seren Vale", "RAID", "E", 7, "Kadmai Moonwhisper", 280001, at + 40, THORNS, "n" .. SECOND, 60, 130)
        assert(lines():find("Astralthorn Dagger: You won it", 1, true), lines())
    end
end)

test("drops: the same item on two bodies, seen in the same second, is awarded from each", function()
    local ns = raid(true)
    report("Seren Vale", BOOTS, FIRST)
    report("Ilsa Marrow", BOOTS, SECOND)
    for i, d in ipairs({ ns.tonight[1], ns.tonight[2] }) do
        wow.wait(5)
        ns.SayAward(0, ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, d))
        eq(said("E")[i][7], d.body)
        eq(ns.CopiesLeft(d), 0)
    end
    assert(said("E")[1][7] ~= said("E")[2][7])
end)

test("drops: the guild's awards from another raid are in the log, and close nothing in this one", function()
    local function la(at, age, here, body, who)
        wow.message("Seren Vale", "RAID", "LA", "Noctis", 280002, GLOVES, who or "Ilsa Marrow", "WARLOCK", at, "ms", 88, "", "", "", "", "", "",
            "Seren Vale", "", "n" .. (body or 12345), age, "", here)
    end
    -- We were only in this raid: the same item, off the same kind of trash, minutes apart.
    for _, reported in ipairs({ true, false }) do
        local ns = raid()
        if reported then report("Seren Vale", GLOVES, 12345, 1, 60, "", "") else wow.open({ { GLOVES, 4, wow.npc(12345) } }) end
        la(time() - 20, 400, 0) -- by its loot master's clock, after ours dropped
        eq(#ns.db.log, 1)
        eq(lines(), "Gloves of Flourishing Grace: Waiting for the loot master")
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        -- What she's given here is this one.
        wow.wait(5)
        wow.receives("Ilsa Marrow", GLOVES)
        eq(lines(), "Gloves of Flourishing Grace: Ilsa Marrow")
        ns = reload()
        eq(ns.db.log[1].who, "Ilsa Marrow")
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        -- One of this raid's does close it, and one nobody can place if it was made after it dropped.
        wow.message("Seren Vale", "RAID", "LU", "Noctis", 280002, "Ilsa Marrow", ns.db.log[1].at)
        la(time() - 900, 65, "", nil, "Seren Vale")
        eq(ns.CopiesLeft(ns.tonight[1]), 1, "made before it dropped")
        la(time(), 65, "", nil, "Seren Vale")
        eq(ns.CopiesLeft(ns.tonight[1]), 0)
        ns = raid()
        report("Seren Vale", GLOVES, 12345, 1, 60, "", "")
        la(time() - 900, 60, 1) -- a clock that's behind
        eq(ns.CopiesLeft(ns.tonight[1]), 0)
    end
    -- We were in both, and hear of the first one's award in the second.
    local ns = raid()
    report("Seren Vale", GLOVES, 12345, 1, 60, "", "")
    leave()
    wow.wait(60)
    join()
    report("Seren Vale", GLOVES, 12345, 1, 5, "", "")
    la(time() - 40, 120, 0)
    eq(ns.CopiesLeft(ns.tonight[1]), 0)
    eq(ns.CopiesLeft(ns.tonight[2]), 1)

    -- What an officer says of the awards of a raid they've left: with nobody from it, or one of many, it was
    -- another; with most of them, it may be that one still.
    for _, case in ipairs({ { { DORAN, BRAN }, "0" }, { { ILSA, DORAN, BRAN, ODO }, "0" }, { { SEREN, ILSA, DORAN }, "" } }) do
        ns = raid(true)
        wow.open({ { GLOVES, 4, wow.npc(12345) } }) -- trash: nothing was killed that a raid is known by
        ns.LogAward({ id = 280002, link = GLOVES, who = "Seren Vale", how = "ms" }, nil, ns.tonight[1])
        wow.wait(20)
        local sent = said("LA")
        eq(sent[#sent][21], "1")
        leave()
        wow.wait(10)
        join(true, case[1])
        ns = reload(true)
        join(true, case[1])
        hello(case[1][1][1] .. " " .. case[1][1][2])
        wow.wait(12)
        sent = said("LA")
        eq(#sent, 1)
        eq(sent[1][18] .. sent[1][21], "n12345" .. case[2])
    end
end)

test("drops: what's still to be said to a raider in one raid isn't said in the next", function()
    for _, when in ipairs({ "asked", "refused" }) do
        local ns = raid(true)
        wow.kill(THORNS, "Council of Thorns")
        local corpse = wow.npc(FIRST)
        wow.open({ { BOOTS, 4, corpse }, { DAGGER, 4, corpse } })
        wow.close()
        ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1])
        local gone = ns.LogAward({ id = 280001, link = DAGGER, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[2])
        ns.TakeBackAward(gone)
        wow.wait(40)
        local ends, undone = #said("E"), #said("U")
        if when == "refused" then wow.addonResult = 3 end
        hello("Ilsa Marrow", "", "", "280001:" .. gone.at)
        if when == "refused" then wow.wait(9) end
        leave()
        join(true)
        wow.addonResult = nil
        wow.wait(30)
        eq(#said("E"), ends, when)
        eq(#said("U"), undone, when)
        -- An award of that raid's taken back or changed now is the guild's business, not this raid's.
        local again = ns.ChangeAward(ns.db.log[1], "Seren Vale")
        ns.TakeBackAward(again)
        wow.wait(30)
        eq(#said("E"), ends, when)
        eq(#said("U"), undone, when)
        eq(#said("LU") >= 2, true)
    end
end)

test("drops: an award taken back says nothing about what the same raider gets later, or in another raid", function()
    for _, how in ipairs({ "another raid", "the same raid", "never received" }) do
        raid()
        report("Seren Vale", BOOTS, FIRST)
        local at = time()
        wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at, THORNS, "n" .. FIRST, 0, "")
        award("Seren Vale", BOOTS, "Ilsa Marrow", at)
        wow.wait(5)
        if how ~= "never received" then wow.receives("Ilsa Marrow", BOOTS) end
        wow.wait(5)
        wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
        wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Ilsa Marrow", at)
        eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
        wow.wait(60)
        if how == "another raid" then
            leave()
            join()
        end
        report("Seren Vale", BOOTS, SECOND)
        wow.wait(5)
        wow.receives("Ilsa Marrow", BOOTS)
        local text = lines()
        assert(text:find("Sisterhood: Ilsa Marrow", 1, true), how .. "\n" .. text)
        eq(#rows(), how == "another raid" and 1 or 2)
    end
end)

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
    eq(table.concat(said("E")[ended + 1], "|", 1, 7), ("E|0|Ilsa Marrow|280003|%d|3347|n250085"):format(first.at))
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

test("drops: a roll's result stays when the same item turns up on another body", function()
    local A, B = { THORNS, "n" .. FIRST }, { THORNS, "n" .. SECOND }
    local function ends(sid, who, at, from, age) wow.message("Seren Vale", "RAID", "E", sid, who, 280003, at, from[1], from[2], age, age + 5) end
    -- Reported once the roll is over, and in the middle of it.
    for _, during in ipairs({ false, true }) do
        local ns = raid()
        local at = time()
        wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
        if during then report("Ilsa Marrow", BOOTS, SECOND, 1, 0, 25) end
        wow.wait(20)
        ends(7, "Ilsa Marrow", at + 20, A, 40)
        wow.wait(3)
        if not during then
            eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow")
            report("Ilsa Marrow", BOOTS, SECOND, 1, 0, 45)
        end
        eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nFootpads of the Sisterhood: Ilsa Marrow")
        -- The body it was on, after all: that line becomes this drop's, and the other is still to be had.
        report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
        eq(#ns.tonight, 2)
        eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nFootpads of the Sisterhood: Ilsa Marrow")
        for _, f in ipairs(rows()) do
            eq(f.drop.body, f.state:GetText() == "Ilsa Marrow" and "n" .. FIRST or "n" .. SECOND)
        end
        -- And the other is rolled for as ever.
        wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2")
        ends(8, "Seren Vale", at + 90, B, 5)
        eq(#rows(), 2)
        local text = lines()
        assert(text:find("Sisterhood: Ilsa Marrow", 1, true) and text:find("Sisterhood: Seren Vale", 1, true), text)
    end
    -- Two won in one roll, off a body nobody has reported.
    raid()
    local at = time()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
    report("Ilsa Marrow", BOOTS, SECOND, 1, 0, 25)
    ends(7, "Ilsa Marrow", at, A, 40)
    ends(7, "Seren Vale", at + 1, A, 40)
    wow.wait(3)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nFootpads of the Sisterhood x2: Ilsa Marrow; Seren Vale")
    report("Seren Vale", BOOTS, FIRST, 2, 45, 50)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master\nFootpads of the Sisterhood x2: Ilsa Marrow; Seren Vale")
end)

-- Each line's winners, in any order: "Ilsa Marrow | Seren Vale", with x2 before the ones of a line of two.
local function winners()
    local out = {}
    for i, f in ipairs(rows()) do out[i] = (f.drop.n > 1 and "x" .. f.drop.n .. " " or "") .. f.state:GetText() end
    table.sort(out)
    return table.concat(out, " | ")
end

test("drops: both winners of a roll for two are shown, whatever is known of the bodies the copies were on", function()
    local function ends(who, at, body)
        wow.message("Seren Vale", "RAID", "E", 7, who, 280003, at, body and THORNS or "", body and "n" .. body or "", body and 40 or "", body and 45 or "")
    end
    local function starts() wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2) end
    -- /nlc start <item> x2 with one copy on the loot master's list: only the first award says where it's from.
    for _, late in ipairs({ "one", "both", "another", "after" }) do
        raid()
        local at = time()
        starts()
        ends("Ilsa Marrow", at, FIRST)
        ends("Seren Vale", at + 1)
        eq(winners(), "Ilsa Marrow | Seren Vale", late)
        wow.wait(3)
        eq(winners(), "Ilsa Marrow | Seren Vale", late)
        if late == "one" then
            report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
            eq(winners(), "Ilsa Marrow | Seren Vale", late)
            -- The other one's body as well, seen before the roll was over.
            report("Seren Vale", BOOTS, SECOND, 1, 45, 50)
            eq(winners(), "Ilsa Marrow | Seren Vale", late)
        elseif late == "both" then
            report("Seren Vale", BOOTS, FIRST, 2, 45, 50)
            eq(winners(), "x2 Ilsa Marrow; Seren Vale", late)
        elseif late == "another" then -- before the first's: the one nobody has placed may be this one
            report("Seren Vale", BOOTS, SECOND, 1, 45, 50)
            eq(winners(), "Ilsa Marrow | Seren Vale", late)
            report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
            eq(winners(), "Ilsa Marrow | Seren Vale", late)
        else -- found on a body only now: one more, still to be had
            report("Seren Vale", BOOTS, SECOND, 1, 0, 50)
            eq(winners(), "Ilsa Marrow | Seren Vale | Waiting for the loot master", late)
        end
    end
    -- The other way round, and with the one body reported in the middle of the roll.
    for _, during in ipairs({ false, true }) do
        for _, first in ipairs({ true, false }) do
            raid()
            local at = time()
            starts()
            if during then report("Seren Vale", BOOTS, FIRST, 1, 5, 25) end
            wow.wait(30)
            ends("Ilsa Marrow", at, first and FIRST or nil)
            ends("Seren Vale", at + 1, not first and FIRST or nil)
            wow.wait(3)
            eq(winners(), "Ilsa Marrow | Seren Vale")
            report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
            eq(winners(), "Ilsa Marrow | Seren Vale")
        end
    end
    -- Two on one body, rolled for together: from the moment the first winner is said.
    raid()
    report("Seren Vale", BOOTS, FIRST, 2, 5, 25)
    starts()
    ends("Ilsa Marrow", time(), FIRST)
    eq(winners(), "x2 1 of 2 handed out · Ilsa Marrow")
    ends("Seren Vale", time() + 1, FIRST)
    eq(winners(), "x2 Ilsa Marrow; Seren Vale")
    -- Two off one body, of which somebody has reported a single copy.
    raid()
    local at = time()
    starts()
    ends("Ilsa Marrow", at, FIRST)
    ends("Seren Vale", at + 1, FIRST)
    report("Ilsa Marrow", BOOTS, FIRST, 1, 45, 50)
    eq(winners(), "Ilsa Marrow | Seren Vale")
    report("Seren Vale", BOOTS, FIRST, 2, 45, 50)
    eq(winners(), "x2 Ilsa Marrow; Seren Vale")
    -- One taken back is still to be had, whichever it was, and is that body's once it's reported.
    for _, who in ipairs({ "Ilsa Marrow", "Seren Vale" }) do
        raid()
        at = time()
        starts()
        ends("Ilsa Marrow", at, FIRST)
        ends("Seren Vale", at + 1)
        wow.wait(3)
        wow.message("Seren Vale", "RAID", "U", 280003, who, who == "Ilsa Marrow" and at or at + 1)
        local other = who == "Ilsa Marrow" and "Seren Vale" or "Ilsa Marrow"
        eq(winners(), other .. " | Waiting for the loot master")
        report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
        eq(winners(), other .. " | Waiting for the loot master")
        report("Seren Vale", BOOTS, SECOND, 1, 45, 50)
        eq(winners(), other .. " | Waiting for the loot master")
    end
    -- Both taken back, and one of them rolled for again.
    raid()
    at = time()
    starts()
    ends("Ilsa Marrow", at)
    ends("Seren Vale", at + 1)
    wow.wait(3)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    wow.message("Seren Vale", "RAID", "U", 280003, "Seren Vale", at + 1)
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 8, "Ilsa Marrow", 280003, at + 40)
    wow.wait(3)
    eq(winners(), "x2 1 of 2 handed out · Ilsa Marrow")
end)

-- Up to three winners, one roll for them all or one each, by a loot master's addon of today or one from before
-- its ends named the award (old), with everything there is to be heard of them in any order. Looked at after every line.
-- On[drop] copies of it are there; drops are the bodies of one kill, and the first of them again on a second one.
test("drops: each winner is shown once and each copy counted once, whatever comes in whichever order", function()
    local FIRSTS = { "Seren", "Ilsa", "Doran", "Bran", "Odo", "Vespera", "Kesh", "Lorn", "Mirel", "Nadia", "Perrin", "Quill" }
    for seed = 1, 160 do
        math.randomseed(seed)
        local function Chance(p) return math.random() < p end
        raid()
        local start, blue = time(), Chance(0.25)
        -- (body, when looted, when killed)
        local DROPS = { { FIRST, 195, 200 }, { SECOND, 190, 200 }, { FIRST, 45, 50 } }
        local on, given, told = {}, { 0, 0, 0 }, {}
        for d = 1, 3 do on[d] = math.random(0, d == 3 and 1 or 2) end
        if blue then on[3] = 0 end
        -- Nobody tells of any of them: all we know is what the loot master says of the awards, and that's exact, if
        -- each is of another drop.
        local unseen = not blue and Chance(0.3)
        if unseen then on = { 1, 1, 1 } end
        local copies, old, what = math.random(3), Chance(0.4), "seed " .. seed .. ":" .. (unseen and " unseen" or "")
        local together, skew = not old and Chance(0.6), ({ -300, 0, 200 })[math.random(3)] -- the loot master's clock
        local exact = unseen and not old
        local names, said, gone, after, rolling, idle = {}, {}, {}, {}, false, true
        -- [who] = true: has one that was given out without any roll. It's nowhere to be seen until its body is told,
        -- nor after, if it was gone by then.
        local quiet, quietly = {}, 0
        -- When each was first told of, and taken back; whose place each has; and the body that's been said of it.
        local nr, toldAt, goneAt, placeOf, exactly = 0, {}, {}, {}, {}
        local function Next() nr = nr + 1 return nr end
        -- Whose place was given away before we were told it's free; what time each award has; and who has theirs by a
        -- change, which keeps the time (Winner.lua).
        local lately, atOf, changes = {}, {}, {}
        -- Whether q, whose own copy nobody has been told of, may be shown for i, who isn't: q was told of after
        -- somebody lost the very copy that i has now (by the log of an older addon, it may have been), and nothing
        -- that's been said of that one's body shows that it's another. Or q was told of before that, but has that
        -- award's time but for some seconds, as one in its place would, and i hasn't, or not as nearly. One whose body is
        -- on the list has to be there.
        local function Instead(q, i)
            if exactly[i] and told[exactly[i]] and not blue then return false end
            local j = placeOf[i]
            while j do
                local near = lately[j] and changes[q] and atOf[q] > atOf[j] and atOf[q] <= atOf[j] + 5
                    and not (changes[i] and atOf[i] < atOf[q])
                if not quiet[j] and goneAt[j] and (old or near or goneAt[j] < toldAt[q])
                    and not (exactly[j] and exactly[q] and exactly[j] ~= exactly[q]) then return true end
                j = placeOf[j]
            end
            return false
        end
        local off = Chance(0.2) -- the window's off till the end, when it has it all to work out at once
        if off then what = what .. " off" wow.type("/nlc drops off") end
        -- A blue one nobody tells of: we've looted it ourselves, and it's only shown for what's done with it.
        local id, link = 280003, BOOTS
        if blue then
            what, id, link = what .. " blue", 280004, BLUE
            wow.kill(THORNS, "Council of Thorns")
        end
        local function Name()
            names[#names + 1] = FIRSTS[#names + 1] .. " Vale"
            return #names
        end
        local function Check(all)
            if off and not all then return end
            -- (It closes a minute after the last one was handed out.)
            if NoctisLootCouncilRaidLoot and not shown() then wow.type("/nlc drops show") end
            local text, total = {}, 0
            for i, f in ipairs(rows()) do text[i], total = f.state:GetText(), total + f.drop.n end
            text = table.concat(text, " | ")
            if blue and not rolling and not next(gone) then
                for _, f in ipairs(rows()) do assert(f.state:GetText() ~= "Waiting for the loot master", what .. " " .. text) end
            end
            local missing, instead = {}, {}
            for i, name in ipairs(names) do
                local _, times = text:gsub(name, "")
                local due = said[i] and not gone[i] and 1 or 0
                -- (A line of two says that its other copy is being rolled for, rather than who has the first.)
                if due == 1 and rolling and text:find("Rolling now", 1, true) then due = times == 1 and 1 or 0 end
                if due == 1 and quiet[i] then
                    if times == 0 then due = 0 else instead[#instead + 1] = i end
                elseif due == 1 and times == 0 then
                    missing[#missing + 1], due = i, 0
                end
                eq(times, due, what .. " " .. name .. " in " .. text)
            end
            local has = {} -- [who's shown] = the one it's for
            local function Excused(i, tried)
                for _, q in ipairs(instead) do
                    if not tried[q] and Instead(q, i) then
                        tried[q] = true
                        if not has[q] or Excused(has[q], tried) then has[q] = i return true end
                    end
                end
                -- Or it's shown for one who is there, given that one's copy without a roll as well, whose own such a one has.
                for x in pairs(placeOf) do
                    if x ~= i and not quiet[x] and not gone[x] and not tried[x] and Instead(x, i) then
                        tried[x] = true
                        if Excused(x, tried) then return true end
                    end
                end
                return false
            end
            for _, i in ipairs(missing) do assert(Excused(i, {}), what .. " " .. names[i] .. " missing in " .. text) end
            if not all or blue then return end
            local there = (unseen and (exact and copies or 0) or on[1] + on[2] + on[3]) - quietly
            assert(total >= there and total <= math.max(there + quietly, copies), what .. " " .. total .. " copies in " .. text)
        end
        local function Report(d)
            if on[d] == 0 or told[d] or unseen then return end
            what = what .. " D" .. d .. "x" .. on[d]
            if blue then
                told[d] = true
                local slot = { BLUE, 3, wow.npc(DROPS[d][1]) }
                wow.open(on[d] == 1 and { slot } or { slot, slot })
            else
                local now = time() - start
                report("Seren Vale", BOOTS, DROPS[d][1], on[d], now + DROPS[d][2], now + DROPS[d][3])
            end
            Check()
        end
        -- What may come now, or later.
        local function Perhaps(p)
            for _, d in ipairs(({ { 1, 2, 3 }, { 3, 1, 2 }, { 2, 3, 1 } })[math.random(3)]) do if Chance(p) then Report(d) end end
            for i = #after, 1, -1 do if after[i] and Chance(p) then table.remove(after, i)() end end
        end
        -- Something that starts anew, not in the middle of another roll.
        local function Later(fn)
            local function Now()
                if idle then fn() else after[#after + 1] = Now end
            end
            after[#after + 1] = Now
        end
        -- One winner's, i, told in every way there is. Sid is their roll's (nil: they've been given it without one);
        -- d the drop their copy is of, if that's ever said; depth how often that copy has been taken back.
        local Wins
        local function Again(d, depth, was)
            wow.wait(1)
            local i = Name()
            -- (Of one given out without a roll, a loot master with an older addon only sends the log's entry: if their
            -- clock's behind, that may look older than the drop.)
            if Chance(0.4) and not (old and skew < 0) then
                quiet[i] = quiet[was]
                wow.wait(math.random(2, 8))
                return Wins(i, nil, d, depth, nil, was)
            end
            what, rolling = what .. " S" .. i, true
            wow.message("Seren Vale", "RAID", "S", i, link, "roll", 30, "2")
            Check()
            Wins(i, i, d, depth)
        end
        function Wins(i, sid, d, depth, changed, was) -- was = who had it before; changed = the time it has then
            local at, name = changed or time() + skew + i, names[i]
            placeOf[i], atOf[i], changes[i] = was, at, changed ~= nil
            -- Which drop's it was, if that's said: with its end, or only later. Before it is, perhaps when it
            -- was looted, or which boss's it is.
            local function Source(p)
                if not d then return "", "", "", "" end
                local age, killed = time() - start, time() - start
                if not blue then age, killed = age + DROPS[d][2], killed + DROPS[d][3] end
                if Chance(exact and 1 or p) or was and exactly[was] then -- (which says as much as was said before)
                    what = what .. "@" .. d
                    if not gone[i] then exactly[i] = d end -- (what's said of one taken back comes to nothing)
                    return THORNS, "n" .. DROPS[d][1], age, killed
                end
                local vague = math.random(3)
                if vague == 1 then what = what .. "@time" return "", "", age, "" end
                if vague == 2 then what = what .. "@boss" return THORNS, "", age, killed end
                return "", "", "", ""
            end
            local function Shared()
                what = what .. " LA" .. i
                wow.message("Seren Vale", "RAID", "LA", "Noctis", id, link, name, "WARLOCK", at, "council", "", "", "", "", "", "", "", "Seren Vale", Source(0.5))
            end
            local function Repeated()
                what = what .. " E0:" .. i
                wow.message("Seren Vale", "RAID", "E", 0, name, id, at, Source(0.8))
            end
            local first = Chance(0.2)
            said[i], toldAt[i] = true, Next()
            if sid then rolling = false end
            if not sid then
                if old then Shared() else Repeated() end
            else
                if first then Shared() end -- the award before the end that names it: by its drop's row, if that's there
                what = what .. " E" .. i .. (old and " by name" or "")
                if old then
                    wow.message("Seren Vale", "RAID", "E", sid, name)
                else
                    wow.message("Seren Vale", "RAID", "E", sid, name, id, at, Source(0.6))
                end
            end
            Check()
            if not first and Chance(0.7) then after[#after + 1] = function() Shared() Check() end end
            if not old and Chance(0.4) then after[#after + 1] = function() Repeated() Check() end end
            local how = math.random()
            if how < 0.25 and depth < 3 and not (old and skew < 0) then -- changed to somebody else, at once
                Later(function()
                    wow.wait(math.random(5, 12)) -- (nobody changes a winner faster, and it'd be told of like a new one)
                    local late = not old and Chance(0.4) -- a loot master on 1.8, whose addon only says in its turn that it's taken back
                    local other = Name()
                    local before = quiet[i]
                    quiet[other] = late or before
                    lately[i] = late
                    if late then quiet[i] = true end -- two who have the same one, until that comes
                    if not late then
                        what = what .. (old and " LU" or " U") .. i
                        gone[i], goneAt[i] = true, Next()
                        wow.message("Seren Vale", "RAID", old and "LU" or "U", unpack(old and { "Noctis", id, name, at } or { id, name, at }))
                        Check()
                    end
                    what = what .. " to"
                    Wins(other, nil, d, depth + 1, at + 1, i)
                    if old then return end
                    wow.wait(late and math.random(0, 30) or 0)
                    if late then what = what .. " LU" .. i end
                    gone[i], quiet[i], quiet[other] = true, before, before
                    goneAt[i] = goneAt[i] or Next()
                    wow.message("Seren Vale", "RAID", "LU", "Noctis", id, name, at)
                    Check()
                end)
            elseif how < 0.5 then
                Later(function()
                    wow.wait(1)
                    what = what .. (old and " LU" or " U") .. i
                    gone[i], goneAt[i] = true, Next()
                    if not old then wow.message("Seren Vale", "RAID", "U", id, name, at) end
                    wow.message("Seren Vale", "RAID", "LU", "Noctis", id, name, at)
                    Check()
                    if depth < 3 and Chance(0.7) then Later(function() Again(d, depth + 1, i) end) end
                end)
            end
        end
        Perhaps(0.2)
        for i = 1, copies do Name() end
        for i = 1, copies do
            -- Or given to somebody without a roll, to be disenchanted say.
            local free = not together and Chance(0.25) and not (old and skew < 0)
            if free then
                wow.wait(math.random(2, 8))
                quiet[i], quietly = true, quietly + 1
            elseif i == 1 or not together then
                wow.wait(1)
                what, rolling, idle = what .. " S" .. i, true, false
                wow.message("Seren Vale", "RAID", "S", i, link, "roll", 30, "2", together and copies > 1 and copies or nil)
                Perhaps(0.2)
            end
            local d = math.random(3)
            if exact then while given[d] > 0 do d = d % 3 + 1 end end
            if given[d] < on[d] and (exact or Chance(0.6)) then given[d] = given[d] + 1 else d = nil end
            Wins(i, not free and (together and 1 or i) or nil, d, 0)
            if free then wow.wait(math.random(2, 8)) end
            idle = i == copies or not together
            Perhaps(0.25)
        end
        wow.wait(3)
        Check()
        Perhaps(0.5)
        while #after > 0 do Perhaps(1) end
        for d = 1, 3 do Report(d) end
        if off then
            wow.type("/nlc drops on")
            wow.type("/nlc drops show")
        end
        Check(true)
    end
end)

-- Up to 1.0.1 a council's end said its winner's name and no more: its award is that one, whenever it comes.
test("drops: a winner an older addon only names is the award that comes for it, and has one line", function()
    local function council(sid)
        wow.message("Seren Vale", "RAID", "S", sid, 280003, "council", 30, "Seren Vale", "Seren Vale", BOOTS)
    end
    for _, skew in ipairs({ -300, 0, 200 }) do
        for _, order in ipairs({ "E LA D", "LA E D", "E D LA", "D E LA", "D LA E", "E D", "D E" }) do
            local what = order .. " " .. skew
            local ns = raid()
            council(7)
            wow.wait(20)
            local at = time() + skew
            for step in order:gmatch("%a+") do
                if step == "E" then wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow")
                elseif step == "LA" then award("Seren Vale", BOOTS, "Ilsa Marrow", at, "council")
                else report("Seren Vale", BOOTS, FIRST, 1, 40, 45) end
                wow.wait(1)
            end
            wow.wait(3)
            eq(#rows(), 1, what)
            eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow" .. (order:find("LA") and " · council 88" or ""), what)
            eq(ns.CopiesLeft(ns.tonight[1]), 0, what)
            -- What loot chat says of it is that copy, not another.
            wow.receives("Ilsa Marrow", BOOTS)
            eq(#rows(), 1, what)
            -- Taken back, it's to be had again.
            wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Ilsa Marrow", at)
            eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master", what)
        end
    end
    -- The same raider wins the other body's too: two awards, neither of them the other's, over a /reload as well.
    for _, again in ipairs({ false, true }) do
        local ns = raid()
        report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
        report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
        council(7)
        wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow")
        local at = time()
        wow.wait(40)
        council(8)
        wow.message("Seren Vale", "RAID", "E", 8, "Ilsa Marrow")
        if again then ns = reload() end
        eq(#ns.PromisedAwards(), 2)
        award("Seren Vale", BOOTS, "Ilsa Marrow", at, "council")
        eq(#ns.PromisedAwards(), 1)
        eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 0)
        award("Seren Vale", BOOTS, "Ilsa Marrow", at, "council") -- said again
        eq(#ns.PromisedAwards(), 1)
        award("Seren Vale", BOOTS, "Ilsa Marrow", at + 40, "council")
        eq(#ns.PromisedAwards(), 0)
        eq(#ns.db.log, 2)
        eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 0)
    end
    -- An award of another raid's isn't it.
    local ns = raid()
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    council(7)
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow")
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, "Ilsa Marrow", "WARLOCK", time() - 600, "council", "", "", "", "", "", "", "",
        "Seren Vale", "", "", "", "", 0)
    eq(#ns.db.log, 1)
    eq(#ns.PromisedAwards(), 1)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow")
    -- In another guild's raid no award comes, but whoever runs the loot may say its end again, in full.
    ns = raid()
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    council(7)
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow")
    local at = time()
    wow.wait(20)
    local hellos = said("LH")
    eq(#hellos, 1)
    eq(hellos[1][7] or "", "", "it has no time that anybody could answer")
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at, THORNS, "n" .. FIRST, 60, 65)
    eq(#ns.PromisedAwards(), 1)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    eq(#ns.PromisedAwards(), 0)
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
end)

test("drops: an award that comes before the end naming its winner doesn't take the place of one named already", function()
    raid()
    local at = time()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
    wow.message("Seren Vale", "RAID", "E", 7, "Seren Vale", 280003, at)
    award("Seren Vale", BOOTS, "Ilsa Marrow", at + 1)
    eq(winners(), "Seren Vale")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at + 1)
    eq(#rows(), 1)
    eq(winners(), "x2 Seren Vale; Ilsa Marrow · main spec 88")
end)

test("drops: a body reported between two winners of a roll for three takes one of them, and adds no copy", function()
    raid()
    local at = time()
    local function ends(i, who) wow.message("Seren Vale", "RAID", "E", 7, who, 280003, at + i) end
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 3)
    ends(1, "Seren Vale")
    ends(2, "Ilsa Marrow")
    report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
    eq(winners(), "Ilsa Marrow | Seren Vale")
    ends(3, "Doran Pike")
    eq(winners(), "Seren Vale | x2 Ilsa Marrow; Doran Pike")
    -- One of them taken back is still to be had, beside the next roll's.
    wow.message("Seren Vale", "RAID", "U", 280003, "Doran Pike", at + 3)
    eq(winners(), "Seren Vale | x2 1 of 2 handed out · Ilsa Marrow")
    wow.wait(3)
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2", 2)
    wow.message("Seren Vale", "RAID", "E", 8, "Doran Pike", 280003, at + 10)
    wow.message("Seren Vale", "RAID", "E", 8, "Ilsa Marrow", 280003, at + 11)
    eq(winners(), "Seren Vale | x3 Ilsa Marrow; Doran Pike; Ilsa Marrow")
end)

-- As above: a council run by an addon up to 1.0.1.
local function namedCouncil(sid, who)
    wow.message("Seren Vale", "RAID", "S", sid, 280003, "council", 30, "Seren Vale", "Seren Vale", BOOTS)
    if who then wow.message("Seren Vale", "RAID", "E", sid, who) end
end

test("drops: a name left over from one raid isn't what an award of the next is for", function()
    local function shared(at, here)
        wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, "Ilsa Marrow", "WARLOCK", at, "council", "", "", "", "", "", "", "", "Seren Vale",
            "", "", "", "", here)
    end
    for _, here in ipairs({ 1, "" }) do -- today's addon says it's of the raid we're in; one of that time says nothing
        for _, same in ipairs({ false, true }) do -- its time is the very second we heard the other's name
            local ns = raid()
            report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
            namedCouncil(7, "Ilsa Marrow")
            local at = time()
            local first = ns.ThisRaid()
            leave()
            wow.wait(600)
            join()
            report("Seren Vale", BOOTS, SECOND, 1, same and 700 or 5, same and 705 or 10)
            namedCouncil(8)
            wow.wait(5)
            if not same then at = time() end
            shared(at, here)
            eq(#ns.PromisedAwards(), 1, "the first raid's")
            eq(ns.PromisedAwards()[1].raid, first)
            wow.message("Seren Vale", "RAID", "E", 8, "Ilsa Marrow")
            eq(#ns.PromisedAwards(), 1)
            eq(ns.db.log[1].raid, ns.ThisRaid())
            eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 0)
            eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow · council")
            -- Taken back, it's this raid's again, and the first one's is as it was.
            wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Ilsa Marrow", at)
            eq(#ns.PromisedAwards(), 1)
            eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
        end
    end
    -- What's said to be of another raid is what that one's was for.
    local ns = raid()
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    namedCouncil(7, "Ilsa Marrow")
    local at, first = time(), ns.ThisRaid()
    leave()
    wow.wait(600)
    join()
    namedCouncil(8, "Ilsa Marrow")
    shared(at + 5, 0)
    eq(#ns.PromisedAwards(), 1)
    eq(ns.PromisedAwards()[1].raid, ns.ThisRaid())
    eq(ns.db.log[1].raid, first)
    -- An award that came before this council began is another's.
    ns = raid()
    report("Seren Vale", BOOTS, FIRST, 2, 40, 45)
    shared(time() - 20, "")
    wow.wait(20)
    namedCouncil(7, "Ilsa Marrow")
    eq(ns.CopiesLeft(ns.tonight[1]), 0)
end)

test("drops: a winner only named goes to the body its award is said to be from, in the very second as well", function()
    for _, skew in ipairs({ 0, 1, -300 }) do
        local ns = raid(nil, nil, "Others")
        report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
        report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
        namedCouncil(7, "Ilsa Marrow")
        local at = time() + skew
        eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 1)
        wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at, THORNS, "n" .. SECOND, 40, 45)
        eq(#ns.PromisedAwards(), 1)
        for _, drop in ipairs(ns.tonight) do eq(ns.CopiesLeft(drop), drop.body == "n" .. SECOND and 0 or 1, drop.body) end
        eq(winners(), "Ilsa Marrow | Waiting for the loot master")
        -- Its time is known now, so whoever runs the loot can say if it was taken back while we were away.
        wow.wait(90)
        ns = reload(nil, "Others")
        wow.wait(20)
        local hellos = said("LH")
        eq(hellos[#hellos][7], "280003:" .. at)
        wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
        eq(#ns.PromisedAwards(), 0)
    end
end)

test("drops: an award's line goes with it once it's said which body it was on", function()
    local source = { THORNS, "n" .. FIRST, 40, 45 }
    local function tell(how, who, at)
        if how == "E" then wow.message("Seren Vale", "RAID", "E", 0, who, 280003, at, unpack(source))
        else
            wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, who, "WARLOCK", at, "council", "", "", "", "", "", "", "", "Seren Vale", unpack(source))
        end
    end
    for _, how in ipairs({ "E", "LA" }) do
        for _, named in ipairs({ true, false }) do -- or by an addon that says which award, but not what it's of
            for _, skew in ipairs({ 0, 3 }) do
                raid()
                namedCouncil(7, named and "Ilsa Marrow" or nil)
                local at = time() + skew
                if not named then wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at) end
                tell(how, "Ilsa Marrow", at)
                eq(#rows(), 1, how)
                assert(winners():find("^Ilsa Marrow"), winners())
                wow.wait(3)
                eq(#rows(), 1, how)
                report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
                eq(#rows(), 2, how)
                report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
                eq(#rows(), 2, how)
                assert(winners():find("^Ilsa Marrow.* | Waiting for the loot master$"), winners())
            end
        end
        -- One of two won together.
        raid()
        local at = time()
        wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
        wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at)
        wow.message("Seren Vale", "RAID", "E", 7, "Seren Vale", 280003, at + 1)
        eq(winners(), "x2 Ilsa Marrow; Seren Vale")
        tell(how, "Ilsa Marrow", at)
        eq(#rows(), 2)
        report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
        eq(#rows(), 2)
        report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
        eq(#rows(), 2)
        assert(not winners():find("Waiting", 1, true), winners())
    end
    -- One that had a reported drop's row, as nobody knew better: the winner who takes its place there leaves it theirs.
    raid()
    namedCouncil(7, "Ilsa Marrow")
    local at = time()
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    wow.wait(2)
    namedCouncil(8, "Seren Vale")
    eq(winners(), "Ilsa Marrow | Seren Vale")
    tell("E", "Ilsa Marrow", at)
    eq(winners(), "Ilsa Marrow | Seren Vale")
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    eq(winners(), "Ilsa Marrow | Seren Vale")
    -- The same with a third, who has a line too.
    raid()
    namedCouncil(7, "Ilsa Marrow")
    at = time()
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    wow.wait(2)
    namedCouncil(8, "Seren Vale")
    wow.wait(2)
    namedCouncil(9, "Doran Pike")
    tell("E", "Ilsa Marrow", at)
    eq(winners(), "Doran Pike | Ilsa Marrow | Seren Vale")
    -- Or a third whose award was taken back: that copy is the one on the row now.
    raid()
    namedCouncil(7, "Ilsa Marrow")
    at = time()
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    wow.wait(2)
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 8, "Seren Vale", 280003, time())
    wow.message("Seren Vale", "RAID", "U", 280003, "Seren Vale", time())
    eq(winners(), "Ilsa Marrow | Waiting for the loot master")
    tell("E", "Ilsa Marrow", at)
    eq(winners(), "Ilsa Marrow | Waiting for the loot master")
    -- And a fourth, off the very body the first was on.
    raid()
    namedCouncil(7, "Ilsa Marrow")
    at = time()
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    wow.wait(2)
    wow.message("Seren Vale", "RAID", "S", 8, BOOTS, "roll", 30, "2", 2)
    wow.message("Seren Vale", "RAID", "E", 8, "Seren Vale", 280003, time())
    wow.message("Seren Vale", "RAID", "U", 280003, "Seren Vale", time())
    wow.message("Seren Vale", "RAID", "E", 8, "Doran Pike", 280003, time() + 1, unpack(source))
    tell("E", "Ilsa Marrow", at)
    eq(winners(), "Doran Pike | Ilsa Marrow | Waiting for the loot master")
    -- With the window off meanwhile.
    raid()
    wow.type("/nlc drops off")
    at = time()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at, unpack(source))
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    wow.message("Seren Vale", "RAID", "E", 7, "Seren Vale", 280003, at + 1)
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    wow.type("/nlc drops on")
    wow.type("/nlc drops show")
    eq(winners(), "Ilsa Marrow | Seren Vale")
    -- The award first, then its end, which says the body: that's its line, and it has no other.
    raid()
    at = time()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, "Ilsa Marrow", "WARLOCK", at, "ms")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at, unpack(source))
    wow.wait(3)
    eq(#rows(), 1)
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    eq(#rows(), 1)
end)

-- The game may say which body the loot master has open only after its award was made.
test("drops: an award told more exactly later goes to that body, and the other is to be had again", function()
    for _, how in ipairs({ "E", "LA" }) do
        for _, vague in ipairs({ { "", "", 40, "" }, { THORNS, "", 40, 45 } }) do -- when it was looted, or off which boss
            for _, first in ipairs({ "E", "LA" }) do -- and which of the two said that
                local ns = raid()
                report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
                report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
                local at = time()
                local function tell(kind, sid, source)
                    if kind == "E" then wow.message("Seren Vale", "RAID", "E", sid, "Ilsa Marrow", 280003, at, unpack(source))
                    else
                        wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, "Ilsa Marrow", "WARLOCK", at, "ms", "", "", "", "", "", "", "",
                            "Seren Vale", unpack(source))
                    end
                end
                wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
                if first == "LA" then tell("LA", nil, vague) end
                tell("E", 7, vague)
                eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 1)
                for _ = 1, 2 do -- the second time it has nothing new
                    tell(how, 0, { THORNS, "n" .. SECOND, 40, 45 })
                    for _, drop in ipairs(ns.tonight) do eq(ns.CopiesLeft(drop), drop.body == "n" .. SECOND and 0 or 1, how .. first .. drop.body) end
                    eq(#rows(), 2)
                    -- Nor does what says less, or something else, change it back.
                    tell("E", 0, vague)
                    tell("E", 0, { THORNS, "n" .. FIRST, 40, 45 })
                end
                for _, f in ipairs(rows()) do
                    eq(f.state:GetText():find("Ilsa Marrow", 1, true) ~= nil, f.drop.body == "n" .. SECOND)
                end
            end
        end
    end
    -- One that's told exactly has its row before one that could be on either.
    local ns = raid()
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    local at = time()
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2", 2)
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at, "", "", 40, "")
    wow.message("Seren Vale", "RAID", "E", 7, "Doran Pike", 280003, at + 1, THORNS, "n" .. FIRST, 40, 45)
    eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 0)
    eq(winners(), "Doran Pike | Ilsa Marrow")
end)

test("drops: a blue item's winner stays in sight when it's said to be off the other body, and the window still closes", function()
    local function start(ends)
        raid()
        wow.kill(THORNS, "Council of Thorns")
        wow.open({ { BLUE, 3, wow.npc(FIRST) } })
        wow.open({ { BLUE, 3, wow.npc(SECOND) } })
        assert(not shown())
        wow.message("Seren Vale", "RAID", "S", 7, BLUE, "roll", 30, "2")
        local at = time()
        wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280004, at, unpack(ends))
        eq(lines(), "Thorny Stick: Ilsa Marrow")
        return at
    end
    for _, ends in ipairs({ {}, { "", "", 0, "" }, { THORNS, "", 0, 0 } }) do
        for _, how in ipairs({ "E", "LA" }) do
            local at = start(ends)
            eq(rows()[1].drop.body, "n" .. FIRST, "for want of anything better")
            wow.wait(20)
            if how == "E" then wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280004, at, THORNS, "n" .. SECOND, 20, 20)
            else
                wow.message("Seren Vale", "RAID", "LA", "Noctis", 280004, BLUE, "Ilsa Marrow", "WARLOCK", at, "ms", "", "", "", "", "", "", "", "Seren Vale",
                    THORNS, "n" .. SECOND, 20, 20)
            end
            eq(#rows(), 1)
            eq(rows()[1].drop.body, "n" .. SECOND)
            eq(lines(), "Thorny Stick: Ilsa Marrow" .. (how == "LA" and " · main spec" or ""))
            wow.wait(38)
            assert(shown())
            wow.wait(5)
            assert(not shown())
        end
    end
    -- Given to somebody else without another roll, it's theirs that's in sight.
    local was = start({})
    wow.message("Seren Vale", "RAID", "U", 280004, "Ilsa Marrow", was)
    wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280004, was + 1)
    eq(lines(), "Thorny Stick: Doran Pike")
    -- On its way to a body we haven't opened it has a line of its own, and the one it was taken for has none.
    local at = start({})
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280004, at, 3339, "n12399", 5, 5)
    eq(lines(), "Thorny Stick: Ilsa Marrow")
    -- One taken back is still to be had, on the row it was on last, whoever else was taken to be on it.
    at = start({ THORNS, "n" .. FIRST, 0, 0 })
    wow.message("Seren Vale", "RAID", "U", 280004, "Ilsa Marrow", at)
    eq(lines(), "Thorny Stick: Waiting for the loot master")
    wow.message("Seren Vale", "RAID", "S", 8, BLUE, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 8, "Doran Pike", 280004, at + 9)
    eq(winners(), "Doran Pike")
    wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280004, at + 9, THORNS, "n" .. SECOND, 0, 0)
    eq(winners(), "Doran Pike | Waiting for the loot master")
end)

test("drops: a new roll is for the one taken back that it can be for, once its body is told", function()
    raid()
    report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
    report("Seren Vale", BOOTS, SECOND, 1, 45, 50)
    local at = time()
    wow.message("Seren Vale", "RAID", "S", 1, BOOTS, "roll", 30, "2", 3) -- the third is on a body nobody told of
    wow.message("Seren Vale", "RAID", "E", 1, "Seren Vale", 280003, at)
    wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280003, at + 1, THORNS, "n" .. SECOND, 45, 50)
    wow.message("Seren Vale", "RAID", "E", 1, "Doran Pike", 280003, at + 2)
    wow.wait(3)
    wow.message("Seren Vale", "RAID", "U", 280003, "Doran Pike", at + 2)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at + 1)
    eq(winners(), "Seren Vale | Waiting for the loot master | Waiting for the loot master")
    wow.message("Seren Vale", "RAID", "S", 2, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 2, "Vespera Ashward", 280003, at + 9)
    eq(#rows(), 3)
    wow.message("Seren Vale", "RAID", "E", 0, "Vespera Ashward", 280003, at + 9, THORNS, "n" .. FIRST, 45, 50)
    eq(winners(), "Seren Vale | Vespera Ashward | Waiting for the loot master") -- Doran's: Ilsa's was on the other body

    -- Two rolls after one was taken back: the first looks like the new one for it, until its body is told.
    raid()
    at = time()
    local function roll(sid, who, body)
        wow.message("Seren Vale", "RAID", "S", sid, BOOTS, "roll", 30, "2")
        wow.message("Seren Vale", "RAID", "E", sid, who, 280003, at + sid, body and THORNS, body and "n" .. body, body and 45, body and 50)
    end
    roll(1, "Seren Vale", FIRST)
    wow.message("Seren Vale", "RAID", "U", 280003, "Seren Vale", at + 1)
    roll(2, "Ilsa Marrow")
    roll(3, "Doran Pike")
    eq(winners(), "Doran Pike | Ilsa Marrow")
    wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at + 2, THORNS, "n" .. SECOND, 45, 50)
    eq(winners(), "Doran Pike | Ilsa Marrow")
    -- And that one taken back is to be had again.
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at + 2)
    eq(winners(), "Doran Pike | Waiting for the loot master")
end)

test("drops: who has a copy given out again without a roll stays in sight when another one is rolled", function()
    for _, how in ipairs({ "E", "LA" }) do
        for _, skew in ipairs({ -300, 0, 200 }) do
            raid()
            local at = time() + skew
            local function given(who, when)
                if how == "E" then wow.message("Seren Vale", "RAID", "E", 0, who, 280003, when) else award("Seren Vale", BOOTS, who, when) end
            end
            wow.message("Seren Vale", "RAID", "S", 1, BOOTS, "roll", 30, "2")
            wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280003, at)
            wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
            given("Seren Vale", at + 1)
            local seren = "Seren Vale" .. (how == "LA" and " · main spec 88" or "")
            eq(winners(), seren)
            wow.message("Seren Vale", "RAID", "S", 2, BOOTS, "roll", 30, "2")
            eq(#rows(), 2)
            wow.message("Seren Vale", "RAID", "E", 2, "Doran Pike", 280003, at + 30)
            eq(winners(), "Doran Pike | " .. seren)
            -- And that second one, given out again in the same way.
            wow.message("Seren Vale", "RAID", "U", 280003, "Doran Pike", at + 30)
            given("Bran Holloway", at + 31)
            eq(winners(), "Bran Holloway" .. (how == "LA" and " · main spec 88" or "") .. " | " .. seren)
        end
    end
end)

test("drops: the same boss's next kill has a line of its own, and leaves what was taken back from the first one", function()
    raid()
    local at = time()
    wow.message("Seren Vale", "RAID", "S", 1, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280003, at, THORNS, "n" .. FIRST, 5, 10)
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    eq(winners(), "Waiting for the loot master")
    wow.wait(120)
    wow.message("Seren Vale", "RAID", "S", 2, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 2, "Doran Pike", 280003, at + 120, THORNS, "n" .. FIRST, 5, 10)
    eq(winners(), "Doran Pike | Waiting for the loot master")
    -- Handed out without a roll: the first kill's, or a third one's.
    wow.message("Seren Vale", "RAID", "E", 0, "Seren Vale", 280003, at + 121, THORNS, "n" .. FIRST, 125, 130)
    eq(winners(), "Doran Pike | Seren Vale")
    wow.message("Seren Vale", "RAID", "U", 280003, "Doran Pike", at + 120)
    wow.message("Seren Vale", "RAID", "E", 0, "Bran Holloway", 280003, at + 122, THORNS, "n" .. FIRST, 200, 205)
    eq(winners(), "Seren Vale | Waiting for the loot master")
end)

test("drops: a copy taken back twice is one copy, and can't be off two bodies", function()
    raid()
    local at = time()
    local function roll(sid, who, body)
        wow.wait(1)
        wow.message("Seren Vale", "RAID", "S", sid, BOOTS, "roll", 30, "2")
        wow.message("Seren Vale", "RAID", "E", sid, who, 280003, at + sid, body and THORNS, body and "n" .. body, body and 45, body and 50)
    end
    local function undo(sid, who) wow.message("Seren Vale", "RAID", "U", 280003, who, at + sid) end
    roll(1, "Seren Vale", FIRST)
    undo(1, "Seren Vale")
    roll(2, "Ilsa Marrow")
    undo(2, "Ilsa Marrow")
    eq(winners(), "Waiting for the loot master")
    roll(3, "Doran Pike", SECOND) -- so whatever Ilsa's was, there's still the first
    eq(winners(), "Doran Pike | Waiting for the loot master")
    roll(4, "Bran Holloway", FIRST)
    eq(winners(), "Bran Holloway | Doran Pike")
end)

test("drops: the winner named by someone who may no longer hand out loot counts for nothing", function()
    for _, full in ipairs({ false, true }) do
        for _, reported in ipairs({ true, false }) do
            local ns = raid()
            ILSA.assist = true
            if reported then report("Seren Vale", BOOTS, FIRST, 1, 40, 45) end
            wow.message("Ilsa Marrow", "RAID", "S", 7, 280003, "council", 30, "Ilsa Marrow", "Ilsa Marrow", BOOTS)
            eq(#rows(), 1)
            ILSA.assist = nil
            wow.fire("GROUP_ROSTER_UPDATE")
            if full then wow.message("Ilsa Marrow", "RAID", "E", 7, "Ilsa Marrow", 280003, time())
            else wow.message("Ilsa Marrow", "RAID", "E", 7, "Ilsa Marrow") end
            eq(#ns.PromisedAwards(), 0)
            eq(#NoctisLootCouncilDB.promised["kadmai moonwhisper"], 0)
            eq(lines(), reported and "Footpads of the Sisterhood: Waiting for the loot master" or "")
            if reported then eq(ns.CopiesLeft(ns.tonight[1]), 1) end
        end
    end
end)

-- An early version kept who won and how, but not what.
test("drops: an award in the log without its item's ID stops nothing", function()
    raid()
    NoctisLootCouncilDB.log[1] = { who = "Ilsa Marrow", at = time(), how = "ms" }
    local ns = reload()
    eq(#ns.db.log, 1)
    report("Seren Vale", BOOTS, FIRST)
    wow.type("/nlc drops show")
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, time())
    wow.wait(3)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow")
    -- And as the loot master, with its window open.
    ns = reload(true)
    wow.type("/nlc show")
    wow.wait(20)
    wow.type("/nlc undo")
    eq(#ns.db.log, 0)
    wow.wait(20)
end)

test("drops: an award taken back before it came, after the winner was handed the item, is off the window at once", function()
    raid()
    report("Seren Vale", BOOTS, FIRST)
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "2")
    local at = time()
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at) -- as 1.8.0 says it
    wow.wait(5)
    wow.receives("Ilsa Marrow", BOOTS)
    eq(lines(), "Footpads of the Sisterhood: Ilsa Marrow")
    wow.wait(5)
    wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Ilsa Marrow", at) -- no LA before it, and no U
    eq(lines(), "Footpads of the Sisterhood: Waiting for the loot master")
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
-- Recommended items
---------------------------------------------------------------------------
test("drops: a token is had by the piece of the spec it's best for, not another spec's", function()
    -- 279025 is a token whose Protection piece (280928 is Retribution's) is best on Wowhead; 280934 is Holy's, just below.
    local TOKEN = wow.link(279025, "Corrupted Chestguard of the Sentinel", 4)
    local ns = raid()
    wow.player.class = "PALADIN"
    ns.SetBisSpecs({ "holy", "protection" })
    local want, names = ns.BisWanted(279025)
    eq(want, "want")
    eq(names, "Holy on Wowhead, Protection", "recommended is recommended")
    wow.owned[280934] = 1
    want, names = ns.BisWanted(279025)
    eq(want, "want")
    eq(names, "Protection", "Holy's piece isn't Protection's")
    for _, piece in ipairs(ns.TOKEN_PIECES[279025]) do
        local how = ns.BisFor(piece, "PALADIN", 2)
        if how == "r" then wow.owned[piece] = 1 end
    end
    eq(ns.BisWanted(279025), "have")
    -- The token itself in the bags will do for any of them.
    wow.owned = { [279025] = 1 }
    eq(ns.BisWanted(279025), "have")
end)

test("drops: the spec that goes with the bid is the one still without the token's piece", function()
    local TOKEN = wow.link(279025, "Corrupted Chestguard of the Sentinel", 4)
    local ns = raid()
    wow.player.class = "PALADIN"
    ns.SetBisSpecs({ "protection", "retribution" })
    local function bid(sid)
        wow.message("Seren Vale", "RAID", "S", sid, 279025, "council", 30, "Seren Vale", "Seren Vale", TOKEN, "k", "", "gc")
        local bis = NoctisLootCouncilPopup.bis:GetText()
        NoctisLootCouncilPopup.ms:Click()
        local b = wow.messages("B")
        return bis, b[#b][9]
    end
    local bis, tab = bid(7)
    eq(bis, "Recommended for your spec (Protection, Retribution)")
    eq(tab, "2")
    wow.owned[280941] = 1 -- Protection's piece of it
    bis, tab = bid(8)
    eq(bis, "Recommended for your spec (Retribution)")
    eq(tab, "3")
    wow.owned[279025] = 1
    eq(select(2, bid(9)), "2")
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
    eq(f.bis:GetText(), "Recommended on Wowhead (Affliction)")
    eq(f.note:GetText(), "last piece")
    eq(f.chips[1]:GetChecked(), true)
    eq(f.timer:GetText(), "0:20")
    wow.type("/nlc recommended none")
    assert(not f.gold:IsShown())
    eq(f.bis:GetText(), "")
    wow.type("/nlc recommended on")
    -- And of the talents.
    wow.type("/nlc spec auto")
    assert(not f.gold:IsShown())
    wow.player.talents = { 40, 11, 0 }
    wow.fire("PLAYER_TALENT_UPDATE")
    wow.wait(1)
    assert(f.gold:IsShown())
end)

---------------------------------------------------------------------------
-- Coming back, hearing of things late, and what can't be told yet
---------------------------------------------------------------------------
test("drops: what was looted before a boss died isn't that boss's, though nobody can say whose it was", function()
    -- An award the loot master's addon only knows the time of, and the same item from a kill two minutes later.
    local ns = raid()
    local at = time()
    wow.message("Seren Vale", "RAID", "S", 1, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280003, at, "", "", 5, "")
    wow.wait(120)
    report("Seren Vale", BOOTS, FIRST, 1, 5, 10)
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    eq(winners(), "Ilsa Marrow | Waiting for the loot master")
    -- Taken back, it's still to be had when the second one is won.
    raid()
    at = time()
    wow.message("Seren Vale", "RAID", "S", 1, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280003, at, "", "", 5, "")
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    wow.wait(120)
    wow.message("Seren Vale", "RAID", "S", 2, BOOTS, "roll", 30, "2")
    wow.message("Seren Vale", "RAID", "E", 2, "Doran Pike", 280003, at + 120, THORNS, "n" .. FIRST, 5, 10)
    eq(winners(), "Doran Pike | Waiting for the loot master")
    -- The other way round: the award's boss has died since the drop on the list was seen.
    ns = raid()
    report("Ilsa Marrow", BOOTS, nil, 1, 5, "", "")
    wow.wait(120)
    wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280003, time(), THORNS, "n" .. FIRST, 5, 10)
    eq(ns.CopiesLeft(ns.tonight[1]), 1)
    -- Two sightings: one by somebody who can't say whose body it was, or whose the body's kill was.
    for _, body in ipairs({ false, FIRST }) do
        for _, first in ipairs({ "them", "us" }) do
            ns = raid()
            if first == "them" then
                report("Ilsa Marrow", BOOTS, body or nil, 1, 5, "", "")
            else
                wow.open({ { BOOTS, 4, body and wow.npc(body) or nil } })
                wow.close()
                wow.wait(15)
            end
            wow.wait(120)
            report("Seren Vale", BOOTS, FIRST, 1, 5, 10)
            eq(#ns.tonight, 2, first .. " " .. tostring(body))
        end
    end
end)

test("drops: a body opened again in a raid we're back in counts once, also when it's only known later that we are", function()
    for _, more in ipairs({ 0, 1 }) do
        for _, given in ipairs({ false, true }) do
            local ns = raid(true)
            wow.kill(THORNS, "Council of Thorns")
            wow.wait(20)
            wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
            wow.close()
            wow.wait(5)
            leave()
            ns = reload(true)
            local corpse = wow.npc(FIRST)
            wow.open(more == 1 and { { BOOTS, 4, corpse }, { BOOTS, 4, corpse } } or { { BOOTS, 4, corpse } })
            wow.close()
            eq(#ns.tonight, 2, "as far as we know, another raid's")
            if given then ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "ms" }, nil, ns.tonight[2]) end
            wow.open({ { BOOTS, 4, wow.npc(SECOND) } }) -- another body's is another drop
            wow.close()
            report("Ilsa Marrow", BOOTS, FIRST, 1, 5, 25) -- of that kill, which we saw
            eq(drops(ns), ("280003 x%d, 280003 x1"):format(1 + more))
            eq(ns.CopiesLeft(ns.tonight[1]), 1 + more - (given and 1 or 0))
            eq(ns.CopiesLeft(ns.tonight[2]), 1)
            eq(ns.db.items[280003].seen, 2 + more)
            eq(ns.db.items[280003].from["e" .. THORNS], 2 + more)
            eq(dropped(ns, 280003), 2 + more)
            -- Looked at again, nothing's new.
            wow.open(more == 1 and { { BOOTS, 4, corpse }, { BOOTS, 4, corpse } } or { { BOOTS, 4, corpse } })
            wow.close()
            eq(drops(ns), ("280003 x%d, 280003 x1"):format(1 + more))
            eq(ns.db.items[280003].seen, 2 + more)
            eq(dropped(ns, 280003), 2 + more)
        end
    end
end)

test("drops: an award of which only the time is known is of the drop seen then, and leaves the other its own", function()
    for _, order in ipairs({ { 1, 2 }, { 2, 1 } }) do
        local ns = raid()
        report("Seren Vale", BOOTS, SECOND, 1, 190, 200)
        report("Seren Vale", BOOTS, FIRST, 1, 45, 50)
        local at = time()
        for i, k in ipairs(order) do
            wow.message("Seren Vale", "RAID", "E", 0, ({ "Ilsa Marrow", "Doran Pike" })[k], 280003, at + i, "", "", ({ 189, 44 })[k], "")
        end
        eq(ns.CopiesLeft(ns.tonight[1]) + ns.CopiesLeft(ns.tonight[2]), 0)
        eq(ns.HandedOut()[ns.tonight[1]][1].who, ns.tonight[1].body == "n" .. SECOND and "Ilsa Marrow" or "Doran Pike")
    end
end)

test("drops: an award passed on to a guest says no more of its body than we were told", function()
    local ns = raid()
    wow.player.assist = true
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    report("Seren Vale", BOOTS, SECOND, 1, 40, 45)
    local at = time()
    wow.message("Seren Vale", "RAID", "LA", "Noctis", 280003, BOOTS, "Odo Fenwick", "DRUID", at, "ms", "", "", "", "", "", "", "", "Seren Vale", THORNS, "", 40, 45)
    eq(ns.CopiesLeft(ns.tonight[1]), 0, "on the first one, for want of anything better")
    ILSA.guild = "Strangers"
    hello("Ilsa Marrow", "")
    wow.wait(8)
    ILSA.guild = nil
    local e = said("E")[1]
    eq(table.concat(e, "|", 1, 7), ("E|0|Odo Fenwick|280003|%d|3347|"):format(at))
    -- And one with no more than its item.
    ns = raid()
    wow.player.assist = true
    report("Seren Vale", BOOTS, FIRST, 1, 40, 45)
    award("Seren Vale", BOOTS, "Odo Fenwick", at)
    ILSA.guild = "Strangers"
    hello("Ilsa Marrow", "")
    wow.wait(8)
    ILSA.guild = nil
    e = said("E")[1]
    eq(table.concat(e, "|", 1, 7), ("E|0|Odo Fenwick|280003|%d||"):format(at))
    wow.player.assist = nil
end)

test("drops: one that was given out before another's winner was changed isn't what it was changed to", function()
    for _, source in ipairs({ {}, { THORNS, "n" .. FIRST, 40, 45 } }) do
        for _, link in ipairs({ BOOTS, BLUE }) do
            for _, how in ipairs({ "at once", "queued" }) do -- before 1.9 that it's taken back is only said in its turn
                raid()
                local id = tonumber(link:match("item:(%d+)"))
                local at = time()
                wow.message("Seren Vale", "RAID", "S", 1, link, "roll", 30, "2")
                wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", id, at, unpack(source))
                wow.wait(10)
                wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", id, at + 10, unpack(source)) -- to disenchant
                eq(winners(), "Ilsa Marrow")
                wow.wait(10)
                if how == "at once" then wow.message("Seren Vale", "RAID", "U", id, "Ilsa Marrow", at) end
                wow.message("Seren Vale", "RAID", "E", 0, "Seren Vale", id, at + 1, unpack(source))
                wow.wait(10)
                wow.message("Seren Vale", "RAID", "LU", "Noctis", id, "Ilsa Marrow", at)
                eq(winners(), "Seren Vale")
                -- And changed once more.
                wow.wait(10)
                if how == "at once" then wow.message("Seren Vale", "RAID", "U", id, "Seren Vale", at + 1) end
                wow.message("Seren Vale", "RAID", "E", 0, "Bran Holloway", id, at + 2, unpack(source))
                wow.wait(10)
                wow.message("Seren Vale", "RAID", "LU", "Noctis", id, "Seren Vale", at + 1)
                eq(winners(), "Bran Holloway")
                -- Taken back for good, with the other one still where it went.
                wow.wait(10)
                if how == "at once" then wow.message("Seren Vale", "RAID", "U", id, "Bran Holloway", at + 2) end
                wow.message("Seren Vale", "RAID", "LU", "Noctis", id, "Bran Holloway", at + 2)
                if how == "at once" then eq(winners(), "Waiting for the loot master") end
            end
        end
    end
end)

test("drops: an assistant who changes a winner sees who has it now, on a line and on a row", function()
    for _, listed in ipairs({ false, true }) do
        local ns = raid()
        wow.player.assist = true
        if listed then report("Seren Vale", BOOTS, FIRST, 2, 40, 45) end
        local at = time()
        wow.message("Seren Vale", "RAID", "S", 1, BOOTS, "roll", 30, "2")
        wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280003, at)
        award("Seren Vale", BOOTS, "Ilsa Marrow", at)
        wow.wait(8)
        wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280003, at + 8)
        wow.wait(8)
        assert(ns.ChangeAward(ns.db.log[1], "Seren Vale"))
        assert(winners():find("Seren Vale", 1, true), winners())
        assert(not winners():find("Waiting", 1, true) and not winners():find("Ilsa", 1, true), winners())
        -- Taken back, and given to the disenchanter instead.
        wow.wait(8)
        wow.type("/nlc undo")
        assert(winners():find(listed and "1 of 2 handed out · Doran Pike" or "Waiting", 1, true) and not winners():find("Seren", 1, true), winners())
        ns.db.disenchanter = "Ilsa Marrow"
        wow.wait(8)
        ns.Disenchant(280003, BOOTS, ns.tonight[1])
        assert(winners():find("Ilsa Marrow", 1, true) and winners():find("Doran Pike", 1, true) == (listed and winners():find("Doran Pike", 1, true) or nil), winners())
        wow.player.assist = nil
    end
end)

test("drops: a guild award taken back is anyone's to hand out at once, whichever of its messages comes last", function()
    for _, last in ipairs({ "LU", "LA" }) do
        local ns = raid(true)
        report("Seren Vale", BOOTS, FIRST, 2, 40, 45)
        local at = time()
        SEREN.assist = true
        wow.message("Seren Vale", "RAID", "E", 0, "Ilsa Marrow", 280003, at, THORNS, "n" .. FIRST, 40, 45)
        if last == "LU" then award("Seren Vale", BOOTS, "Ilsa Marrow", at) end
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
        eq(ns.CopiesLeft(ns.tonight[1]), 2, last)
        wow.message("Seren Vale", "RAID", "E", 0, "Odo Fenwick", 280003, at + 1, THORNS, "n" .. FIRST, 40, 45)
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        if last == "LA" then award("Seren Vale", BOOTS, "Ilsa Marrow", at) end
        wow.message("Seren Vale", "RAID", "LU", "Noctis", 280003, "Ilsa Marrow", at)
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        award("Seren Vale", BOOTS, "Odo Fenwick", at + 1)
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        eq(#ns.db.log, 1)
        eq(ns.db.log[1].who, "Odo Fenwick")
        eq(#ns.db.undone, 1, "for the bot, once")
        SEREN.assist = nil
    end
    -- Somebody from another guild doesn't write in our log.
    local ns = raid(true)
    report("Seren Vale", BOOTS, FIRST, 2, 40, 45)
    local at = time()
    SEREN.assist = true
    award("Seren Vale", BOOTS, "Ilsa Marrow", at)
    SEREN.guild = "Strangers"
    wow.message("Seren Vale", "RAID", "U", 280003, "Ilsa Marrow", at)
    eq(#ns.db.log, 1)
    eq(#ns.db.undone, 0)
    SEREN.assist, SEREN.guild = nil, nil
end)

test("drops: a loot master who comes back is told of what we have seen, once by one of us", function()
    local ns = raid()
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    wow.wait(15)
    eq(#wow.messages("D"), 1)
    hello("Ilsa Marrow") -- a raider: the loot master tells them
    wow.wait(15)
    eq(#wow.messages("D"), 1)
    hello("Seren Vale")
    wow.wait(15)
    eq(#wow.messages("D"), 2)
    -- Somebody else has said it first.
    hello("Seren Vale")
    report("Ilsa Marrow", BOOTS, FIRST, 1, 30)
    wow.wait(15)
    eq(#wow.messages("D"), 2)
    -- Only seen by others who may have gone: we know of it all the same.
    report("Ilsa Marrow", GLOVES, SECOND, 1, 30)
    hello("Seren Vale")
    wow.wait(15)
    eq(#wow.messages("D"), 4)
    -- Handed out, it's nobody's business any more.
    wow.message("Seren Vale", "RAID", "E", 0, "Odo Fenwick", 280003, time(), THORNS, "n" .. FIRST, 30, "")
    hello("Seren Vale")
    wow.wait(15)
    eq(#wow.messages("D"), 5)
    eq(#ns.tonight, 2)
end)

test("drops: slots whose bodies the game names a moment late are each on their own, and none twice", function()
    local A, B = "A", "B"
    for i, case in ipairs({
        -- what each look at the window shows, and the copies there are on A, on B and without a body
        { { { "?", "?" }, { A, B } }, 1, 1, 0 },
        { { { "?", "?", A }, { A, B, B } }, 1, 2, 0 },
        { { { "?", "?" }, { A, "?" }, { A, B } }, 1, 1, 0 },
        { { { "?", "?" }, { A, "?" } }, 1, 0, 1 },
        { { { "?", A }, { A, B } }, 1, 1, 0 },
        { { { "?", A }, { A, A } }, 2, 0, 0 },
        { { { A, B }, { "?", "?" } }, 1, 1, 0 },
        { { { A }, { "?" } }, 1, 0, 0 },
        { { { "?", "?" }, { A, A } }, 2, 0, 0 },
        { { { "?", "?", "?" }, { A, "?", B }, { A, A, B } }, 2, 1, 0 },
        { { { "?" }, { A, B } }, 1, 1, 0 },
        { { { "?", "?" }, { A } }, 1, 0, 1 },
        { { { "?", "?" }, { A }, { A, B } }, 1, 1, 0 },
    }) do
        for _, trash in ipairs({ false, true }) do
            local ns = raid(true)
            if not trash then wow.kill(THORNS, "Council of Thorns") end
            local guid = { A = wow.npc(trash and 12345 or FIRST), B = wow.npc(trash and 12346 or SECOND) }
            for n, look in ipairs(case[1]) do
                wow.loot = {}
                for j, body in ipairs(look) do wow.loot[j] = { BOOTS, 4, guid[body] } end
                wow.fire(n == 1 and "LOOT_READY" or "LOOT_OPENED", false, false)
            end
            local on, all = { [""] = 0 }, 0
            for _, d in ipairs(ns.tonight) do
                on[d.body or ""], all = (on[d.body or ""] or 0) + d.n, all + d.n
            end
            local what = "case " .. i .. (trash and " trash" or "")
            local a, b, none = case[2], case[3], case[4]
            eq(on[trash and "n12345" or "n" .. FIRST] or 0, a, what .. " A")
            eq(on[trash and "n12346" or "n" .. SECOND] or 0, b, what .. " B")
            eq(on[""], none, what .. " ?")
            eq(ns.db.items[280003].seen, a + b + none, what)
            eq(dropped(ns, 280003), a + b + none, what)
            wow.close()
            -- After a /reload, the same bodies looked at the same way have nothing new.
            if none == 0 then
                ns = reload(true)
                guid = { A = wow.npc(trash and 12345 or FIRST), B = wow.npc(trash and 12346 or SECOND) }
                for n, look in ipairs(case[1]) do
                    wow.loot = {}
                    for j, body in ipairs(look) do wow.loot[j] = { BOOTS, 4, guid[body] } end
                    wow.fire(n == 1 and "LOOT_READY" or "LOOT_OPENED", false, false)
                end
                all = 0
                for _, d in ipairs(ns.tonight) do all = all + d.n end
                eq(all, a + b, what .. " again")
                eq(ns.db.items[280003].seen, a + b, what .. " again")
                eq(dropped(ns, 280003), a + b, what .. " again")
                wow.close()
            end
        end
    end
end)

test("drops: each winner of a roll for two that began before we came is shown, though its items were never told of", function()
    raid()
    wow.message("Seren Vale", "RAID", "H", 7, 280003, 20)
    local at = time()
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, at)
    wow.message("Seren Vale", "RAID", "E", 7, "Doran Pike", 280003, at + 1)
    local text = winners()
    assert(text:find("Ilsa Marrow", 1, true) and text:find("Doran Pike", 1, true), text)
    assert(not text:find("now", 1, true), text)
    wow.wait(5)
    eq(winners(), text)
end)

test("drops: the pop-up's gold frame goes once we've been handed the item, and what's been filled in stays", function()
    raid()
    wow.player.class, wow.player.talents = "WARLOCK", { 40, 11, 0 }
    local SHAWL = wow.link(279484, "Shawl of the Seventh Vision", 4)
    wow.message("Seren Vale", "RAID", "S", 7, 279484, "council", 30, "Seren Vale", "Seren Vale", SHAWL, "k", "", "gc")
    local f = NoctisLootCouncilPopup
    assert(f.gold:IsShown())
    f.note:SetText("last piece")
    wow.owned[279484] = 1
    wow.fire("BAG_UPDATE_DELAYED")
    wow.wait(1)
    assert(not f.gold:IsShown())
    eq(f.note:GetText(), "last piece")
    wow.owned[279484] = nil
end)

test("drops: a body opened again belongs to the kill it was, when the same boss died twice", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(5)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    wow.wait(1800)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(5)
    local corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    wow.close()
    eq(drops(ns), "280003 x1, 280003 x2")
    leave()
    ns = reload(true)
    corpse = wow.npc(FIRST)
    wow.open({ { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    wow.close()
    report("Ilsa Marrow", BOOTS, FIRST, 1, 5, 10) -- of the second kill, ten seconds ago
    eq(drops(ns), "280003 x1, 280003 x2")
    eq(ns.db.items[280003].seen, 3)
    eq(ns.db.items[280003].from["e" .. THORNS], 3)
    eq(dropped(ns, 280003), 3)
end)

test("drops: copies whose bodies we never learn are the ones others have told of, not more of the last", function()
    local function total(ns)
        local n = 0
        for _, d in ipairs(ns.tonight) do n = n + d.n end
        return n
    end
    local function onBodies(ns)
        local out = {}
        for i, d in ipairs(ns.tonight) do out[i] = (d.body or "?") .. " x" .. d.n end
        table.sort(out)
        return table.concat(out, ", ")
    end
    local A, B = "n" .. FIRST, "n" .. SECOND
    for _, when in ipairs({ "meanwhile", "before", "after" }) do
        -- Two slots without a source, and one on each body from somebody else.
        local ns = raid()
        wow.kill(THORNS, "Council of Thorns")
        local function theirs()
            report("Ilsa Marrow", BOOTS, FIRST, 1)
            report("Ilsa Marrow", BOOTS, SECOND, 1)
        end
        if when == "before" then theirs() end
        wow.open({ { BOOTS, 4, wow.SECRET }, { BOOTS, 4, wow.SECRET } })
        wow.close()
        if when == "meanwhile" then theirs() end
        wow.wait(20)
        if when == "after" then
            eq(#wow.messages("D"), 1)
            eq(wow.messages("D")[1][4], "2")
            theirs()
            wow.wait(20)
        end
        eq(onBodies(ns), B .. " x1, " .. A .. " x1", when)
        eq(#wow.messages("D"), when == "after" and 1 or 0, "nobody is told of more")
        eq(ns.db.items[280003].seen, 2)
        -- Three, one of them on neither: that's one more, told as what there is in all.
        ns = raid()
        wow.kill(THORNS, "Council of Thorns")
        if when == "before" then theirs() end
        wow.open({ { BOOTS, 4, wow.SECRET }, { BOOTS, 4, wow.SECRET }, { BOOTS, 4, wow.SECRET } })
        wow.close()
        if when == "meanwhile" then theirs() end
        wow.wait(20)
        if when == "after" then theirs() wow.wait(20) end
        eq(onBodies(ns), "? x1, " .. B .. " x1, " .. A .. " x1", when)
        eq(#wow.messages("D"), 1)
        eq(wow.messages("D")[1][3] .. wow.messages("D")[1][4], "3")
        report("Seren Vale", BOOTS, 250099, 1)
        eq(onBodies(ns), B .. " x1, " .. A .. " x1, n250099 x1", when)
    end
    -- Told by somebody who couldn't tell either: how many there are in all, whichever comes first.
    for _, order in ipairs({ { 1, 2, 3 }, { 3, 1, 2 }, { 1, 3, 2 }, { 2, 3, 1 } }) do
        local ns = raid(true)
        for _, i in ipairs(order) do
            if i == 1 then report("Ilsa Marrow", BOOTS, FIRST, 1, 5, 20)
            elseif i == 2 then report("Ilsa Marrow", BOOTS, SECOND, 1, 5, 20)
            else report("Seren Vale", BOOTS, nil, 2, 5, "", "") end
        end
        eq(onBodies(ns), B .. " x1, " .. A .. " x1")
        report("Seren Vale", BOOTS, nil, 3, 5, "", "")
        eq(onBodies(ns), "? x1, " .. B .. " x1, " .. A .. " x1")
        -- One we see ourselves, by its name: the one that had none.
        wow.open({ { BOOTS, 4, wow.npc(250099) } })
        wow.close()
        eq(total(ns), 3)
        eq(ns.db.items[280003].seen, 1)
    end
    -- Ours are named in the end, long after: the bodies they were put with stand, and none is counted twice.
    for _, look in ipairs({ { "A", "B" }, { "A", "A" }, { "A", "?" }, { "B", "?" } }) do
        local ns = raid(true)
        wow.kill(THORNS, "Council of Thorns")
        wow.loot = { { BOOTS, 4, wow.SECRET }, { BOOTS, 4, wow.SECRET } }
        wow.fire("LOOT_READY", false)
        report("Ilsa Marrow", BOOTS, FIRST, look[2] == "A" and 2 or 1)
        report("Ilsa Marrow", BOOTS, SECOND, 1)
        for i = 1, 3 do wow.wait(5) wow.fire("LOOT_OPENED", false, false) end
        local guid = { A = wow.npc(FIRST), B = wow.npc(SECOND), ["?"] = wow.SECRET }
        wow.loot[1][3], wow.loot[2][3] = guid[look[1]], guid[look[2]]
        wow.fire("LOOT_OPENED", false, false)
        wow.wait(20)
        eq(onBodies(ns), B .. " x1, " .. A .. (look[2] == "A" and " x2" or " x1"), table.concat(look))
        eq(ns.db.items[280003].seen, 2, table.concat(look))
        eq(dropped(ns, 280003), 2, table.concat(look))
        eq(#wow.messages("D"), 0, table.concat(look))
        wow.close()
    end
    -- One we looted by its name, and one we couldn't tell the body of: two, and others hear that there are two.
    for _, named in ipairs({ "first", "last" }) do
        local ns = raid(true)
        wow.kill(THORNS, "Council of Thorns")
        if named == "first" then wow.open({ { BOOTS, 4, wow.npc(FIRST) } }) wow.close() wow.wait(12) end
        wow.open({ { BOOTS, 4, wow.SECRET } })
        wow.close()
        wow.wait(20)
        if named == "last" then wow.open({ { BOOTS, 4, wow.npc(FIRST) } }) wow.close() wow.wait(12) end
        eq(onBodies(ns), "? x1, " .. A .. " x1")
        local most = 0
        for _, m in ipairs(wow.messages("D")) do if m[3] == "" then most = math.max(most, tonumber(m[4])) end end
        eq(most, 2)
    end
end)

test("drops: a copy whose body we don't know, looted after the next boss, isn't one the last boss had", function()
    local ns = raid(true)
    wow.kill(OTHER, "Lucifron")
    report("Ilsa Marrow", BOOTS, 250099, 1, 0, 0, OTHER)
    wow.wait(600)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.SECRET } })
    wow.close()
    eq(drops(ns), "280003 x1 Ilsa Marrow, 280003 x1")
    wow.wait(20)
    eq(#wow.messages("D"), 1)
    eq(wow.messages("D")[1][4], "1", "in all, since that boss")
    -- Somebody opens this boss's with its name: that's the one.
    report("Ilsa Marrow", BOOTS, FIRST, 1, 0, 20)
    eq(drops(ns), "280003 x1 Ilsa Marrow, 280003 x1")
    eq(ns.tonight[2].body, "n" .. FIRST)
end)

test("drops: a roll started for a copy without a body is of that copy when its body becomes known, and it's still new", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.SECRET } })
    wow.close()
    eq(ns.tonight[1].new, true)
    local row = ns.tonight[1]
    ns.StartItem(280003, BOOTS, "roll", row)
    wow.wait(5)
    wow.roll("Ilsa Marrow", 70)
    report("Ilsa Marrow", BOOTS, SECOND, 1)
    eq(#ns.tonight, 1)
    eq(ns.tonight[1].body, "n" .. SECOND)
    eq(ns.tonight[1].new, true)
    report("Seren Vale", BOOTS, FIRST, 1)
    wow.wait(40)
    eq(#ns.db.log, 1)
    for _, d in ipairs(ns.tonight) do eq(ns.CopiesLeft(d), d.body == "n" .. SECOND and 0 or 1) end
end)

test("drops: whatever is told of whichever bodies, there are never more copies than there were, and all in the end", function()
    local BODIES = { FIRST, SECOND, 250099 }
    for seed = 1, 400 do
        math.randomseed(seed)
        local master = math.random() < 0.5
        local ns = raid(master)
        wow.kill(THORNS, "Council of Thorns")
        local start, on, all, what, given = time(), {}, 0, "seed " .. seed .. ":", 0
        for i = 1, 3 do on[i] = math.random(0, 2) all = all + on[i] end
        local todo = {}
        local function Total()
            local n = 0
            for _, d in ipairs(ns.tonight) do n = n + d.n end
            return n
        end
        -- Somebody sees all that's on a body.
        for i = 1, 3 do
            if on[i] > 0 then
                todo[#todo + 1] = function()
                    what = what .. " D" .. i .. "x" .. on[i]
                    local now = time() - start
                    report(math.random() < 0.5 and "Seren Vale" or "Ilsa Marrow", BOOTS, BODIES[i], on[i], now, now)
                end
            end
        end
        -- Somebody sees what's on some of them, and can't tell which.
        for _ = 1, math.random(0, 2) do
            local n = 0
            for i = 1, 3 do if math.random() < 0.5 then n = n + on[i] end end
            if n > 0 then
                todo[#todo + 1] = function()
                    what = what .. " D?x" .. n
                    report(math.random() < 0.5 and "Seren Vale" or "Ilsa Marrow", BOOTS, nil, n, time() - start, "", "")
                end
            end
        end
        -- And so do we, once; and it may be named in the end, in a while.
        local ours, seen = {}, 0
        for i = 1, 3 do if math.random() < 0.6 then for _ = 1, on[i] do ours[#ours + 1] = i end end end
        if ours[1] then
            local slots, guid = {}, {}
            for i = 1, 3 do guid[i] = wow.npc(BODIES[i]) end
            for k = 1, #ours do slots[k] = { BOOTS, 4, math.random() < 0.8 and wow.SECRET or guid[ours[k]] } end
            local function Look() wow.loot = slots wow.fire("LOOT_OPENED", false, false) end
            todo[#todo + 1] = function()
                what = what .. " us?x" .. #ours
                seen = #ours
                Look()
                if math.random() < 0.6 then
                    for k = 1, #ours do
                        if math.random() < 0.7 then
                            todo[#todo + 1] = function()
                                -- (The window has been looked at every few seconds since, or it would be another one.)
                                what = what .. " named:" .. ours[k]
                                slots[k][3] = guid[ours[k]]
                                Look()
                            end
                        end
                    end
                end
            end
        end
        while #todo > 0 do
            table.remove(todo, math.random(#todo))()
            for _ = 1, math.random(0, 4) do
                wow.wait(4)
                if wow.loot[1] then wow.fire("LOOT_OPENED", false, false) end
            end
            assert(Total() <= all, what .. " " .. Total() .. " of " .. all .. ": " .. drops(ns))
            -- One is given out from its row, which stays given whatever we hear of where it was from.
            if master and math.random() < 0.3 then
                for _, d in ipairs(ns.tonight) do
                    if ns.CopiesLeft(d) > 0 then
                        what, given = what .. " award", given + 1
                        ns.LogAward({ id = 280003, link = BOOTS, who = given % 2 == 0 and "Ilsa Marrow" or "Seren Vale", how = "ms" }, nil, d)
                        break
                    end
                end
            end
            local left = 0
            for _, d in ipairs(ns.tonight) do left = left + ns.CopiesLeft(d) end
            eq(left, Total() - given, what .. " " .. drops(ns))
        end
        wow.wait(20)
        eq(Total(), all, what .. " " .. drops(ns))
        eq(ns.db.items[280003] and ns.db.items[280003].seen or 0, seen, what)
        eq(dropped(ns, 280003), seen, what)
        for _, d in ipairs(ns.tonight) do assert(d.body, what .. " " .. drops(ns)) end
        -- What we've told the raid is no more than there is, on any body or in all.
        for _, m in ipairs(wow.messages("D")) do
            local most = all
            for i = 1, 3 do if m[3] == "n" .. BODIES[i] then most = on[i] end end
            assert(tonumber(m[4]) <= most, what .. " told " .. m[3] .. " x" .. m[4])
        end
    end
end)

test("drops: an award that names its body is of that body, though another copy was seen nearer to its time", function()
    local ns = raid()
    report("Ilsa Marrow", BOOTS, FIRST, 1, 60, 70)
    report("Ilsa Marrow", BOOTS, nil, 2, 20, "", "") -- one more than that
    eq(#ns.tonight, 2)
    wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280003, time(), THORNS, "n" .. FIRST, 20, 70)
    for _, d in ipairs(ns.tonight) do eq(ns.CopiesLeft(d), d.body and 0 or 1) end
    -- And one that only names the boss and its death, over one that names nothing.
    ns = raid()
    report("Ilsa Marrow", BOOTS, FIRST, 1, 60, 70)
    report("Ilsa Marrow", BOOTS, nil, 2, 20, "", "")
    wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280003, time(), THORNS, "", 20, 70)
    for _, d in ipairs(ns.tonight) do eq(ns.CopiesLeft(d), d.body and 0 or 1) end
end)

test("drops: a changed winner is found though somebody was given another copy right after the first one's roll", function()
    for _, late in ipairs({ 10, 90 }) do -- how long the word that it's taken back waits in the loot master's queue
        for _, ours in ipairs({ false, "change", "copy" }) do -- which of the two is of our own doing, as an assistant
            local ns = raid()
            wow.player.assist = ours and true or nil
            local at = time()
            wow.message("Seren Vale", "RAID", "S", 1, BLUE, "roll", 30, "2")
            wow.message("Seren Vale", "RAID", "E", 1, "Ilsa Marrow", 280004, at)
            wow.wait(3)
            if ours == "copy" then ns.LogAward({ id = 280004, link = BLUE, who = "Doran Pike", how = "de" })
            else wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280004, at + 3) end
            wow.wait(40)
            if ours == "change" then
                wow.message("Seren Vale", "RAID", "LA", "Noctis", 280004, BLUE, "Ilsa Marrow", "WARLOCK", at, "ms", 88, "", "", "", "", "", "", "Seren Vale")
                assert(ns.ChangeAward(ns.db.log[1], "Seren Vale"))
            else
                wow.message("Seren Vale", "RAID", "E", 0, "Seren Vale", 280004, at + 1)
                wow.wait(late)
                wow.message("Seren Vale", "RAID", "LU", "Noctis", 280004, "Ilsa Marrow", at)
            end
            wow.type("/nlc drops show")
            local text = winners()
            assert(text:find("Seren Vale", 1, true) and not text:find("Doran", 1, true), late .. " " .. tostring(ours) .. " " .. text)
            -- Changed once more, and so is the other copy's, which was given out nearly as soon.
            if not ours then
                wow.wait(20)
                wow.message("Seren Vale", "RAID", "U", 280004, "Doran Pike", at + 3)
                wow.message("Seren Vale", "RAID", "E", 0, "Bran Holloway", 280004, at + 4)
                wow.message("Seren Vale", "RAID", "U", 280004, "Seren Vale", at + 1)
                wow.wait(5)
                wow.message("Seren Vale", "RAID", "E", 0, "Odo Fenwick", 280004, at + 2)
                wow.type("/nlc drops show")
                text = winners()
                assert(text:find("Odo Fenwick", 1, true) and not text:find("Bran", 1, true), late .. " " .. text)
            end
            wow.player.assist = nil
        end
    end
end)

-- What the loot master's addon has told the raid of its awards, as another raider's gets it.
local function relay(ns, kinds)
    for _, kind in ipairs(kinds) do
        for _, m in ipairs(kinds[kind]) do wow.message("Seren Vale", "RAID", unpack(m, 1, 21)) end
    end
    return ns
end

test("drops: a roll for two copies without a body gives each winner one of the bodies they turn out to be on", function()
    for _, when in ipairs({ "both", "one", "none" }) do
        local ns = raid(true)
        ns.db.rollCopies = true
        wow.kill(THORNS, "Council of Thorns")
        wow.open({ { BOOTS, 4, wow.SECRET }, { BOOTS, 4, wow.SECRET } })
        wow.close()
        eq(#ns.tonight, 1)
        ns.StartItem(280003, BOOTS, "roll", ns.tonight[1])
        wow.wait(5)
        wow.roll("Ilsa Marrow", 70)
        wow.roll("Seren Vale", 60)
        if when ~= "none" then report("Ilsa Marrow", BOOTS, FIRST, 1, 0, 5) end
        if when == "both" then report("Ilsa Marrow", BOOTS, SECOND, 1, 0, 5) end
        wow.wait(40)
        eq(#ns.db.log, 2)
        for _, d in ipairs(ns.tonight) do eq(ns.CopiesLeft(d), 0, when) end
        if when == "one" then report("Ilsa Marrow", BOOTS, SECOND, 1, 45, 50) end
        for _, d in ipairs(ns.tonight) do eq(ns.CopiesLeft(d), 0, when) end
        -- Each E and each award says which: another raider who knows of both bodies has neither to be had again.
        local told = { "E", "LA", E = said("E"), LA = said("LA") }
        eq(#told.E, 2)
        eq(#told.LA, 2)
        if when == "both" then
            for _, kind in ipairs({ { "E", 7 }, { "LA", 18 } }) do
                local bodies = { told[kind[1]][1][kind[2]], told[kind[1]][2][kind[2]] }
                table.sort(bodies)
                eq(table.concat(bodies, " "), "n" .. SECOND .. " n" .. FIRST, kind[1])
            end
        end
        for _, kinds in ipairs({ { "E" }, { "LA" }, { "E", "LA" } }) do
            for _, kind in ipairs(kinds) do kinds[kind] = told[kind] end
            ns = raid()
            wow.kill(THORNS, "Council of Thorns")
            wow.wait(40) -- (about as long after it as they were said)
            report("Ilsa Marrow", BOOTS, FIRST, 1, 35, 40)
            report("Ilsa Marrow", BOOTS, SECOND, 1, 35, 40)
            relay(ns, kinds)
            for _, d in ipairs(ns.tonight) do eq(ns.CopiesLeft(d), 0, when .. " " .. table.concat(kinds, "+")) end
        end
    end
end)

test("drops: copies told of without a body are of the kill they were seen after, and an award that says no more too", function()
    -- One without a body, which turned out to be on A; and ten minutes and a boss later another one.
    for _, named in ipairs({ true, false }) do
        for _, ours in ipairs({ true, false }) do -- we saw the second boss die, or it's only known from what's said later
            local ns = raid()
            if ours then wow.kill(OTHER, "Lucifron") end
            report("Ilsa Marrow", BOOTS, nil, 1, 0, "", "")
            if named then report("Seren Vale", BOOTS, 250099, 1, 0, 3, OTHER) end
            eq(#ns.tonight, 1)
            wow.wait(600)
            if ours then wow.kill(THORNS, "Council of Thorns") end
            wow.wait(5)
            report("Seren Vale", BOOTS, nil, 1, 0, "", "")
            if not ours then report("Ilsa Marrow", GLOVES, FIRST, 1, 0, 5) end
            local n = 0
            for _, d in ipairs(ns.tonight) do if d.id == 280003 then n = n + d.n end end
            eq(n, 2, tostring(named) .. tostring(ours))
            eq(ns.tonight[1].at + 600 < ns.tonight[2].at, true)
            -- It's on this boss's body: that one, not one more.
            report("Seren Vale", BOOTS, FIRST, 1, 0, 5)
            n = 0
            for _, d in ipairs(ns.tonight) do if d.id == 280003 then n = n + d.n end end
            eq(n, 2)
        end
    end
    -- What was said of the first isn't said of the second, which we've looted ourselves, nor of it to one who comes back.
    local ns = raid()
    wow.kill(OTHER, "Lucifron")
    report("Ilsa Marrow", BOOTS, nil, 1, 0, "", "")
    wow.wait(600)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(5)
    wow.open({ { BOOTS, 4, wow.SECRET } })
    wow.close()
    eq(#ns.tonight, 2)
    eq(#wow.messages("D"), 0)
    wow.wait(20)
    eq(#wow.messages("D"), 1)
    wow.wait(60)
    hello("Seren Vale")
    report("Ilsa Marrow", BOOTS, nil, 1, 685, "", "")
    wow.wait(10)
    eq(#wow.messages("D"), 2)
    eq(wow.messages("D")[2][5] + 0 < 200, true, "ours, not the first one's")
    -- The loot master gives the second one out before anybody has told of it: the first is still to be had.
    for _, named in ipairs({ true, false }) do
        local ns = raid()
        wow.kill(OTHER, "Lucifron")
        report("Ilsa Marrow", BOOTS, named and 250099 or nil, 1, 0, named and 0 or "", named and OTHER or "")
        wow.wait(600)
        wow.kill(THORNS, "Council of Thorns")
        wow.wait(8)
        wow.message("Seren Vale", "RAID", "E", 0, "Doran Pike", 280003, time(), "", "", 3, "")
        eq(#ns.tonight, 1)
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        report("Seren Vale", BOOTS, nil, 1, 5, "", "")
        eq(#ns.tonight, 2)
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        eq(ns.CopiesLeft(ns.tonight[2]), 0)
        report("Ilsa Marrow", BOOTS, FIRST, 1, 5, 8)
        eq(#ns.tonight, 2)
        eq(ns.CopiesLeft(ns.tonight[1]), 1)
        eq(ns.CopiesLeft(ns.tonight[2]), 0)
    end
end)

test("drops: a copy whose body we couldn't tell counts once when that body is opened again after a /reload", function()
    local function counts(ns, n, what)
        eq(ns.db.items[280003] and ns.db.items[280003].seen or 0, n, what)
        eq(dropped(ns, 280003), n, what)
    end
    for _, told in ipairs({ true, false }) do -- somebody has said it's on A
        for _, left in ipairs({ false, true }) do -- out of the raid, and back in it after the /reload
            for _, now in ipairs({ "named", "hidden, then named" }) do
                local what = tostring(told) .. " " .. tostring(left) .. " " .. now
                local ns = raid(true)
                wow.kill(THORNS, "Council of Thorns")
                wow.wait(5)
                wow.open({ { BOOTS, 4, wow.SECRET } })
                wow.close()
                if told then report("Ilsa Marrow", BOOTS, FIRST, 1, 0, 5) end
                eq(drops(ns), "280003 x1", what)
                counts(ns, 1, what)
                wow.wait(20)
                if left then leave() end
                ns = reload(true)
                eq(drops(ns), "280003 x1", what)
                local corpse = wow.npc(FIRST)
                wow.loot = { { BOOTS, 4, now == "named" and corpse or wow.SECRET } }
                wow.fire("LOOT_READY", false)
                if now == "hidden, then named" then wow.loot[1][3] = corpse end
                wow.fire("LOOT_OPENED", false, false)
                wow.close()
                if left then report("Ilsa Marrow", GLOVES, SECOND, 1, 10, 25) end -- by which we know we're back
                local n = 0
                for _, d in ipairs(ns.tonight) do
                    if d.id == 280003 then
                        n = n + d.n
                        eq(d.body, "n" .. FIRST, what)
                    end
                end
                eq(n, 1, what)
                counts(ns, 1, what)
                -- The other body's is another one.
                wow.wait(15)
                wow.open({ { BOOTS, 4, wow.npc(SECOND) } })
                wow.close()
                counts(ns, 2, what)
            end
        end
    end
    -- One we've only been told of was never ours: it counts when we open it.
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    report("Ilsa Marrow", BOOTS, FIRST, 1, 0, 0)
    counts(ns, 0)
    ns = reload(true)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    eq(drops(ns), "280003 x1")
    counts(ns, 1)
    -- (And a damaged save is only that.)
    NoctisLootCouncilDB.nameless = { [ME] = { 5, { id = "x" }, { id = 280003, link = BOOTS, at = time(), n = 0, own = "1", rest = 1 } }, [3] = {}, other = 1 }
    ns = reload(true)
    eq(#ns.nameless, 1)
    eq(ns.nameless[1].own, nil)
    eq(drops(ns), "280003 x1")
    -- Two of ours without a body, both on one: one is there still, and a third is new.
    ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    wow.open({ { BOOTS, 4, wow.SECRET }, { BOOTS, 4, wow.SECRET } })
    wow.close()
    report("Ilsa Marrow", BOOTS, FIRST, 2, 0, 0)
    ns = reload(true)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    eq(drops(ns), "280003 x2")
    counts(ns, 2)
    local corpse = wow.npc(SECOND)
    wow.open({ { BOOTS, 4, corpse }, { BOOTS, 4, corpse } })
    wow.close()
    counts(ns, 3)
end)

test("drops: the winner of an award without an item's ID can be changed too", function()
    for _, to in ipairs({ "Seren Vale", "nobody" }) do
        raid(true)
        NoctisLootCouncilDB.log[1] = { who = "Ilsa Marrow", at = time(), how = "ms" }
        local ns = reload(true)
        wow.type("/nlc show")
        wow.type("/nlc winner " .. to)
        eq(#ns.db.log, to == "nobody" and 0 or 1)
        if ns.db.log[1] then
            eq(ns.db.log[1].who, "Seren Vale")
            eq(ns.db.log[1].how, "ms")
        end
        assert(wow.said():find(to == "nobody" and "no longer goes to Ilsa Marrow" or "goes to Seren Vale", 1, true), wow.said())
        wow.type("/nlc undo")
        eq(#ns.db.log, 0)
    end
end)

test("drops: two bosses, and a /reload, rolls and a while out of the raid in between: as many copies as there were, each counted once and given to one", function()
    -- The first boss's body and a creature's by it, and the second boss's two.
    local BODIES = { { 250099, OTHER, 1 }, { 12345, nil, 1 }, { FIRST, THORNS, 2 }, { SECOND, THORNS, 2 } }
    local WHO = { "Seren Vale", "Ilsa Marrow" }
    local chance, random = function(p) return math.random() < p end, math.random
    for seed = 1, 300 do
        math.randomseed(seed)
        local master = chance(0.5)
        local there = chance(0.7) -- we see the bosses die
        local opens = there or chance(0.7) -- and open bodies ourselves
        local ns = raid(master)
        local what, on, all, killed = "seed " .. seed .. ":", {}, 0, {}
        local late, opened, hidden, distinct, fuzzy = {}, {}, {}, 0, false
        local given, roll, firsts = 0, nil, {}
        local of = {} -- [an award's time] = the body it was given from, if that had a name
        local guids = {} -- (each body's stays what it is until a /reload)
        local known = {} -- [boss] = true: the raid's kills we know of, by which we know it again
        local function Total()
            local n = 0
            for _, d in ipairs(ns.tonight) do if d.id == 280003 then n = n + d.n end end
            return n
        end
        local function Check()
            assert(Total() <= all, what .. " " .. Total() .. " of " .. all .. ": " .. drops(ns))
            local left = 0
            for _, d in ipairs(ns.tonight) do if d.id == 280003 then left = left + ns.CopiesLeft(d) end end
            eq(left, Total() - given, what .. " " .. drops(ns))
            local seen = ns.db.items[280003] and ns.db.items[280003].seen or 0
            eq(dropped(ns, 280003), seen, what)
            assert(seen <= distinct and (fuzzy or seen == distinct), what .. " seen " .. seen .. " of " .. distinct)
            -- What the bot gets is each body as we first opened it.
            if not fuzzy then
                local sent = {}
                for _, d in ipairs(ns.db.drops) do
                    for _ = 1, d.id == 280003 and d.n or 0 do sent[#sent + 1] = d.at end
                end
                table.sort(sent)
                table.sort(firsts)
                eq(table.concat(sent, " "), table.concat(firsts, " "), what)
            end
        end
        local function Won(row)
            given = given + 1
            local now = ns.RowNow(row)
            local e = ns.LogAward({ id = 280003, link = BOOTS, who = WHO[given % 2 + 1], how = "ms" }, nil, row)
            of[e.at] = now.body
        end
        local function Named(i, at)
            local who, b = WHO[random(2)], BODIES[i]
            at = at or time()
            return function()
                what = what .. " D" .. i .. "x" .. on[i]
                local age = time() - at
                known[b[3]] = known[b[3]] or b[2] ~= nil
                report(who, BOOTS, b[1], on[i], age, b[2] and time() - killed[b[3]] or "", b[2] or "")
            end
        end
        local function Unnamed(n)
            local who, at = WHO[random(2)], time()
            return function()
                what = what .. " D?x" .. n
                report(who, BOOTS, nil, n, time() - at, "", "")
            end
        end
        local function Open(i, secret)
            if on[i] == 0 then return end
            what = what .. " open" .. i .. (secret and "?" or "") .. "x" .. on[i]
            if not opened[i] then
                distinct = distinct + on[i]
                for _ = 1, on[i] do firsts[#firsts + 1] = time() end
            end
            guids[i] = guids[i] or wow.npc(BODIES[i][1])
            local guid, slots = secret and wow.SECRET or guids[i], {}
            for k = 1, on[i] do slots[k] = { BOOTS, 4, guid } end
            if secret and chance(0.3) then -- the game names it a moment later, one given out by then or not
                what, secret = what .. "named", false
                wow.loot = slots
                wow.fire("LOOT_READY", false)
                wow.wait(random(0, 3))
                local row, e
                for _, d in ipairs(ns.tonight) do
                    if d.id == 280003 and not d.body and d.own == on[i] and d.n == on[i] and not d.rest and d.at >= time() - 3 then row = d end
                end
                if row and master and not roll and chance(0.7) then -- (not while there's a roll on: it may be for these)
                    what = what .. "given"
                    Won(row)
                    e = ns.db.log[#ns.db.log]
                end
                for k = 1, on[i] do slots[k][3] = guids[i] end
                wow.fire("LOOT_OPENED", false, false)
                if e then of[e.at] = "n" .. BODIES[i][1] end
            else
                wow.open(slots)
            end
            if hidden[i] == "before" or not opened[i] then
                for j in pairs(hidden) do if j ~= i and hidden[j] == "before" and not secret then fuzzy = true end end
            end
            opened[i], hidden[i] = true, secret and "now" or nil
            wow.close()
        end
        local function Reload()
            what, roll, guids = what .. " reload", nil, {}
            ns = reload(master)
            for j in pairs(hidden) do hidden[j] = "before" end
        end
        -- Out of the raid and back in, which we only know once somebody tells of a kill we knew of.
        local function Away(era, here)
            what = what .. " leave"
            leave()
            wow.wait(random(1, 20))
            join(master)
            local twice = chance(0.4) and random(4)
            for k = 1, random(0, 4) do
                local i, p = here[random(#here)], random()
                if k == twice then
                    what = what .. " leave"
                    leave()
                    wow.wait(random(1, 20))
                    join(master)
                end
                if p < 0.35 then
                    Reload()
                elseif p < 0.8 then
                    if opens and hidden[i] ~= "now" then Open(i, not opened[i] and chance(0.5)) end
                elseif #late > 0 then
                    table.remove(late, random(#late))()
                end
                wow.wait(random(1, 8))
            end
            what = what .. " back"
            report(WHO[random(2)], GLOVES, era == 1 and 250099 or FIRST, 1, 0, time() - killed[era], era == 1 and OTHER or THORNS)
        end
        for era = 1, 2 do
            wow.wait(era == 1 and 5 or random(120, 700))
            killed[era], known[era] = time(), there
            if there then wow.kill(era == 1 and OTHER or THORNS, era == 1 and "Lucifron" or "Council of Thorns") end
            what = what .. " kill"
            local here = {}
            for i, b in ipairs(BODIES) do
                if b[3] == era then
                    here[#here + 1], on[i] = i, random(0, 2)
                    all = all + on[i]
                end
            end
            wow.wait(6)
            for _ = 1, random(3, 8) do
                local i, p = here[random(#here)], random()
                if p < 0.25 then
                    if on[i] > 0 then
                        local say = Named(i)
                        if chance(0.4) then late[#late + 1] = say else say() end
                    end
                elseif p < 0.45 then
                    local n = 0
                    for _, j in ipairs(here) do if chance(0.6) then n = n + on[j] end end
                    if n > 0 then
                        local say = Unnamed(n)
                        if chance(0.4) then late[#late + 1] = say else say() end
                    end
                elseif p < 0.7 then
                    -- (One we've looted without its name is opened again only after a /reload: until then it's another.)
                    if opens and hidden[i] ~= "now" then Open(i, not opened[i] and chance(0.5)) end
                elseif p < 0.77 then
                    Reload()
                elseif p < 0.84 then
                    if known[era] then Away(era, here) end
                elseif p < 0.92 and #late > 0 then
                    table.remove(late, random(#late))()
                elseif master and roll then
                    what = what .. " won" .. roll.n
                    for _ = 1, roll.n do Won(roll.row) end
                    roll = nil
                elseif master then
                    for _, d in ipairs(ns.tonight) do
                        if d.id == 280003 and ns.CopiesLeft(d) > 0 and chance(0.6) then
                            roll = { row = d, n = ns.CopiesLeft(d) }
                            what = what .. " roll" .. roll.n
                            break
                        end
                    end
                end
                Check()
                wow.wait(random(1, 12))
            end
            -- (What we've looted without its name, and don't open again, is on none of the next boss's bodies: as long as
            -- we know of that one's death.)
            fuzzy = fuzzy or not there and next(hidden) ~= nil
            for j in pairs(hidden) do hidden[j] = nil end
        end
        while #late > 0 do
            table.remove(late, random(#late))()
            Check()
        end
        for i, b in ipairs(BODIES) do if on[i] > 0 then Named(i, killed[b[3]] + 8)() end end
        Check()
        if roll then for _ = 1, roll.n do Won(roll.row) end end
        wow.wait(20)
        Check()
        eq(Total(), all, what .. " " .. drops(ns))
        local handed = ns.HandedOut()
        for _, d in ipairs(ns.tonight) do
            assert(d.body, what .. " " .. drops(ns))
            -- What was given out before the second boss died is of none of its bodies; nor does the bot have any of those from before.
            for _, e in ipairs(handed[d]) do
                assert(d.enc ~= THORNS or e.at >= killed[2], what .. " given before: " .. drops(ns))
                assert(not of[e.at] or of[e.at] == d.body, what .. " given from " .. tostring(of[e.at]) .. ", now " .. d.body)
            end
        end
        for _, d in ipairs(ns.db.drops) do
            assert(d.src ~= "e" .. THORNS or d.at >= killed[2], what .. " in the upload from before")
        end
    end
end)

test("drops: of two ways to say who has whose copy, it's the one there's room for on the drops", function()
    raid()
    report("Seren Vale", BOOTS, FIRST, 1, 195, 200)
    report("Seren Vale", BOOTS, SECOND, 1, 190, 200)
    report("Seren Vale", BOOTS, FIRST, 1, 45, 50) -- the same boss again
    local start = time()
    local function rolled(sid, who, ...)
        wow.wait(5)
        wow.message("Seren Vale", "RAID", "S", sid, BOOTS, "roll", 30, "2")
        wow.message("Seren Vale", "RAID", "E", sid, who, 280003, start + sid * 10, ...)
        wow.wait(3)
    end
    local function back(sid, who) wow.message("Seren Vale", "RAID", "U", 280003, who, start + sid * 10) end
    local function since(seconds) return time() - start + seconds end
    rolled(1, "Seren Vale", "", "", since(195), "")
    rolled(2, "Ilsa Marrow", THORNS, "n" .. FIRST, since(45), since(50))
    back(2, "Ilsa Marrow")
    rolled(3, "Doran Pike")
    back(3, "Doran Pike")
    -- Rolled for once more, and the winner changed: they had the second kill's, though only one of them says its body.
    rolled(4, "Bran Holloway", "", "", since(45), "")
    back(4, "Bran Holloway")
    wow.message("Seren Vale", "RAID", "E", 0, "Odo Fenwick", 280003, start + 41, THORNS, "n" .. FIRST, since(45), since(50))
    rolled(6, "Kesh Vale")
    eq(winners(), "Kesh Vale | Odo Fenwick | Seren Vale")
    back(6, "Kesh Vale")
    eq(winners(), "Odo Fenwick | Seren Vale | Waiting for the loot master")
end)

test("drops: back in the raid, a body opened again is one of those looted without a name, however often we leave", function()
    -- Two bodies with the same boots, looted without the game saying which; then one of them again after a /reload.
    local function Counted(ns)
        local n, left = 0, 0
        for _, d in ipairs(ns.tonight) do if d.id == 280003 then n, left = n + d.n, left + ns.CopiesLeft(d) end end
        return ("shown %d, left %d, seen %d, drops %d"):format(n, left, ns.db.items[280003].seen, dropped(ns, 280003))
    end
    for _, away in ipairs({ true, false }) do -- opened before we know that we're back in the raid, or never having left
        local ns = raid(true)
        wow.kill(THORNS, "Council of Thorns")
        wow.wait(5)
        for _ = 1, 2 do
            wow.open({ { BOOTS, 4, wow.SECRET } })
            wow.close()
            wow.wait(5)
        end
        local killed = time() - 10
        eq(Counted(ns), "shown 2, left 2, seen 2, drops 2")
        if away then leave() end
        ns = reload(true)
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        if away then report("Ilsa Marrow", GLOVES, SECOND, 1, 5, time() - killed) end
        eq(Counted(ns), "shown 2, left 2, seen 2, drops 2", tostring(away))
        for _ = 1, 2 do
            leave()
            wow.wait(5)
            join(true)
            report("Ilsa Marrow", GLOVES, SECOND, 1, 5, time() - killed)
            eq(Counted(ns), "shown 2, left 2, seen 2, drops 2", tostring(away) .. ", left again")
        end
        -- The other one is there to be opened still.
        wow.open({ { BOOTS, 4, wow.npc(SECOND) } })
        wow.close()
        eq(Counted(ns), "shown 2, left 2, seen 2, drops 2", tostring(away) .. ", both open")
        eq(#ns.tonight, 3)
    end
end)

test("drops: back in the raid after another /reload, a body opened again counts once, and two opened side by side twice", function()
    local function Counted(ns)
        local n = 0
        for _, d in ipairs(ns.tonight) do if d.id == 280003 then n = n + d.n end end
        return ("shown %d, seen %d, drops %d"):format(n, ns.db.items[280003].seen, dropped(ns, 280003))
    end
    local guid -- (a body's stays what it is until a /reload)
    local function open(from)
        if from ~= wow.SECRET then guid = guid or wow.npc(from) end
        wow.open({ { BOOTS, 4, from == wow.SECRET and from or guid } })
        wow.close()
        wow.wait(5)
    end
    for i, case in ipairs({
        { first = FIRST, reload = true, copies = 1, named = 1 },      -- opened again, and a /reload before we know where we are
        { first = wow.SECRET, reload = true, copies = 1, named = 0 }, -- looted without a name the first time
        { first = wow.SECRET, copies = 2, named = 1 },                -- both without a /reload in between: two bodies
        { first = wow.SECRET, again = true, copies = 2, named = 1 },  -- and still when that one is opened once more after it
        { first = FIRST, reload = true, twice = true, again = true, copies = 1, named = 1 }, -- opened in each, having left twice
        { first = wow.SECRET, reload = true, twice = true, again = true, copies = 1, named = 0 },
    }) do
        local ns = raid(true)
        guid = nil
        wow.kill(THORNS, "Council of Thorns")
        local killed, all = time(), ("shown %d, seen %d, drops %d"):format(case.copies, case.copies, case.copies)
        wow.wait(5)
        open(case.first)
        leave()
        wow.wait(5)
        if case.reload then ns, guid = reload(true), nil else join(true) end
        open(FIRST)
        if case.twice then leave() end
        ns, guid = reload(true), nil
        if case.again then open(FIRST) end
        report("Ilsa Marrow", GLOVES, SECOND, 1, 5, time() - killed)
        eq(Counted(ns), all, "case " .. i)
        open(FIRST)
        eq(Counted(ns), all, "case " .. i .. ", opened after")
        local told = 0 -- of the bot, as that boss's
        for _, e in ipairs(ns.db.drops) do if e.src == "e" .. THORNS then told = told + e.n end end
        eq(told, case.named, "case " .. i)
    end
end)

test("drops: a boss we only hear of later died in between: what was looted before isn't on that one's body", function()
    local function Counted(ns)
        local n = 0
        for _, d in ipairs(ns.tonight) do if d.id == 280003 then n = n + d.n end end
        return ("shown %d, seen %d, drops %d"):format(n, ns.db.items[280003].seen, dropped(ns, 280003))
    end
    local function open(from)
        wow.open({ { BOOTS, 4, from } })
        wow.close()
    end
    -- Looted without a name, and after a /reload a body opened that it might have been on.
    local ns = raid(true)
    open(wow.SECRET)
    wow.wait(60)
    ns = reload(true)
    open(wow.npc(FIRST))
    eq(Counted(ns), "shown 1, seen 1, drops 1")
    report("Ilsa Marrow", GLOVES, SECOND, 1, 5, 10)
    eq(Counted(ns), "shown 2, seen 2, drops 2")
    eq(ns.db.drops[2].src, "e" .. THORNS)
    eq(ns.db.items[280003].from["e" .. THORNS], 1)
    -- (And kept: it isn't taken to be on it again after the next one.)
    wow.wait(5)
    ns = reload(true)
    open(wow.npc(FIRST))
    eq(Counted(ns), "shown 2, seen 2, drops 2")

    -- Told of without a name, and then our own look at one without.
    ns = raid(true)
    report("Ilsa Marrow", BOOTS, nil, 1, 120, "", "")
    open(wow.SECRET)
    eq(drops(ns), "280003 x1")
    report("Ilsa Marrow", GLOVES, SECOND, 1, 5, 10)
    eq(Counted(ns), "shown 2, seen 1, drops 1")
    -- And at one with.
    ns = raid(true)
    report("Ilsa Marrow", BOOTS, nil, 1, 120, "", "")
    open(wow.npc(FIRST))
    eq(drops(ns), "280003 x1")
    report("Ilsa Marrow", GLOVES, SECOND, 1, 5, 10)
    eq(Counted(ns), "shown 2, seen 1, drops 1")
end)

test("drops: back in the raid, one with other people in between stays another", function()
    for _, others in ipairs({ true, false }) do
        local ns = raid(true)
        wow.kill(THORNS, "Council of Thorns")
        local killed = time()
        wow.wait(5)
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        leave()
        ns = reload(true)
        if others then
            join(true, { DORAN, BRAN, ODO })
            leave()
            join(true, { DORAN, BRAN, ODO })
        end
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        leave()
        join(true)
        report("Ilsa Marrow", GLOVES, SECOND, 1, 5, time() - killed)
        local ours, seen = 0, ns.db.items[280003].seen
        for _, d in ipairs(ns.tonight) do if d.id == 280003 then ours = ours + (ns.ThisRaids(d) and d.n or 0) end end
        eq(("this raid's %d, seen %d, drops %d"):format(ours, seen, dropped(ns, 280003)),
            others and "this raid's 1, seen 2, drops 2" or "this raid's 1, seen 1, drops 1")
    end
end)

---------------------------------------------------------------------------
-- The third review
---------------------------------------------------------------------------
-- Who has the copies of this item, by its rows: "3347n250085: Seren Vale | : waiting".
local function had(ns, id)
    local out, handed = {}, ns.HandedOut()
    for _, d in ipairs(ns.tonight) do
        if d.id == id then
            local who = {}
            for _, e in ipairs(handed[d]) do who[#who + 1] = e.who end
            for _ = #who + 1, d.n do who[#who + 1] = "waiting" end
            out[#out + 1] = (d.enc or "") .. (d.body or "") .. ": " .. table.concat(who, ", ")
        end
    end
    return table.concat(out, " | ")
end

test("drops: a slot whose body is named a moment late keeps the time it was seen", function()
    local ns = raid(true)
    report("Ilsa Marrow", BOOTS, nil, 1, 120, "", "")
    wow.loot = { { BOOTS, 4, wow.SECRET } }
    wow.fire("LOOT_READY", false)
    wow.loot[1][3] = wow.npc(FIRST)
    wow.fire("LOOT_OPENED", false, false)
    eq(drops(ns), "280003 x1")
    wow.wait(5)
    eq(tonumber(wow.messages("D")[1][5]) <= 5, true) -- its age, as we tell it
    wow.close()
    report("Ilsa Marrow", GLOVES, SECOND, 1, 5, 15)
    eq(drops(ns), "280003 x1 Ilsa Marrow, 280002 x1 Ilsa Marrow, 280003 x1")
end)

test("drops: what was given before a boss died that we only hear of later is of the earlier drop", function()
    for _, n in ipairs({ 1, 2 }) do -- all of them on the later body, as it looked, or one of two
        local ns = raid(true)
        local slots, start = {}, time()
        for i = 1, n do slots[i] = { BOOTS, 4, wow.SECRET } end
        wow.open(slots)
        wow.close()
        wow.wait(20)
        for i = 1, n do ns.LogAward({ id = 280003, link = BOOTS, who = i == 1 and "Seren Vale" or "Ilsa Marrow", how = "ms" }, nil, ns.tonight[1]) end
        wow.wait(40)
        ns = reload(true)
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        eq(had(ns, 280003), n == 1 and "3347n250085: Seren Vale" or ": Seren Vale | 3347n250085: Ilsa Marrow")
        report("Ilsa Marrow", GLOVES, SECOND, 1, 5, 10)
        local right = (n == 1 and ": Seren Vale" or ": Seren Vale, Ilsa Marrow") .. " | 3347n250085: waiting"
        eq(had(ns, 280003), right)
        -- To the bot it's one more than it took it for, at the time it was seen.
        local sent = {}
        for _, d in ipairs(ns.db.drops) do sent[#sent + 1] = (d.src or "-") .. " x" .. d.n .. " " .. d.at - start .. " " .. d.guild end
        eq(table.concat(sent, ", "), "- x" .. n .. " 0 Noctis, e3347 x1 60 Noctis")
        ns = reload(true)
        eq(had(ns, 280003), right)
        eq(ns.AwardSource(ns.db.log[1]).body, nil)
        -- One given since is the later one's, whatever else we hear of.
        ns.LogAward({ id = 280003, link = BOOTS, who = "Seren Vale", how = "ms" }, nil, ns.tonight[2])
        report("Ilsa Marrow", GLOVES, 250099, 1, 200, 210, OTHER)
        eq(had(ns, 280003), (right:gsub("waiting", "Seren Vale")))
    end
    -- One an older addon tells of, without saying from where.
    local ns = raid()
    report("Ilsa Marrow", BOOTS, nil, 1, 120, "", "")
    wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30)
    wow.message("Seren Vale", "RAID", "E", 7, "Ilsa Marrow", 280003, time())
    wow.wait(60)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    eq(had(ns, 280003), "3347n250085: Ilsa Marrow")
    report("Ilsa Marrow", GLOVES, SECOND, 1, 5, 10)
    eq(had(ns, 280003), ": Ilsa Marrow | 3347n250085: waiting")
end)

test("drops: back in the raid, what's taken back from the bot is the body opened again, not the next kill's", function()
    local ns = raid(true)
    wow.kill(THORNS, "Council of Thorns")
    local first = time()
    wow.wait(5)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    leave()
    wow.wait(5)
    ns = reload(true)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    wow.wait(1500)
    wow.kill(THORNS, "Council of Thorns")
    wow.wait(5)
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    local second = time()
    eq(dropped(ns, 280003), 3)
    -- And another of the account's characters had it since, with another guild.
    table.insert(ns.db.drops, { id = 280003, at = time() + 60, src = "e3347", inst = 409, n = 1, guild = "Discouraged" })
    ns.db.items[280003].seen = 4
    wow.wait(90)
    report("Ilsa Marrow", GLOVES, SECOND, 1, time() - first - 5, time() - first)
    local at = {}
    for _, d in ipairs(ns.db.drops) do at[#at + 1] = d.at - first .. " " .. d.guild end
    eq(table.concat(at, ", "), "5 Noctis, " .. second - first .. " Noctis, " .. second - first + 60 .. " Discouraged")
    eq(ns.db.items[280003].seen, 3)
end)

test("drops: the number 1.8.0 gave a row's raid, good for that session alone, isn't taken for one of ours", function()
    local function saved()
        return {
            encounters = { [THORNS] = { name = "Council of Thorns", inst = 409 } },
            bossSources = {},
            tonight = { [ME] = { { id = 280001, link = DAGGER, n = 1, at = time() - 60, guid = wow.npc(FIRST), raid = 2 } } },
        }
    end
    local ns = raid(true, saved())
    report("Ilsa Marrow", DAGGER, FIRST, 1, 30, 90)
    eq(drops(ns), "280001 x1")
    eq(ns.ThisRaids(ns.tonight[1]), true)
    leave()
    join(true)
    eq(ns.ThisRaids(ns.tonight[1]), false)
    wow.addon = {}
    hello("Ilsa Marrow")
    wow.wait(20)
    eq(#wow.messages("D"), 0)
end)

test("drops: one who floods the list is stopped, and heard again later", function()
    local ns = raid(true)
    for i = 1, 60 do report("Ilsa Marrow", wow.link(290000 + i, "Junk", 4), FIRST) end
    eq(#ns.tonight, 40)
    report("Seren Vale", wow.link(290050, "Junk", 4), FIRST) -- (what was left out hasn't been heard)
    eq(#ns.tonight, 41)
    wow.wait(600)
    for i = 1, 60 do
        wow.wait(120)
        report("Ilsa Marrow", wow.link(291000 + i, "Loot", 4), FIRST)
    end
    eq(#ns.tonight, 101)
end)

test("drops: a leader the game won't tell us of isn't taken for the one who hands out the loot", function()
    raid()
    report("Ilsa Marrow", DAGGER, FIRST, 1, 30, 60)
    local was = UnitIsGroupLeader
    UnitIsGroupLeader = function(unit) if unit == "player" then return false end return wow.SECRET end
    wow.addon = {}
    hello("Seren Vale")
    wow.wait(20)
    UnitIsGroupLeader = was
    eq(#wow.messages("D"), 0)
    wow.addon = {}
    hello("Seren Vale")
    wow.wait(20)
    eq(#wow.messages("D"), 1)
end)

test("raid loot: who received one in loot chat before we knew its body still has it after", function()
    local ns = raid()
    report("Ilsa Marrow", BOOTS, nil, 1, 120, "", "")
    wow.wait(20)
    wow.fire("CHAT_MSG_LOOT", "Ilsa Marrow receives loot: " .. BOOTS .. ".")
    wow.wait(20)
    eq(winners(), "Ilsa Marrow")
    wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
    wow.close()
    wow.wait(2)
    eq(drops(ns), "280003 x1")
    eq(winners(), "Ilsa Marrow")
end)

test("drops: a roll for copies that turn out to be on two bodies, one only heard of while we'd left, has a winner for each", function()
    local ns = raid(true)
    wow.kill(OTHER, "Lucifron")
    local died = time()
    wow.wait(10)
    report("Ilsa Marrow", BOOTS, nil, 3, 0, "", "")
    local row = ns.tonight[1]
    leave()
    join(true)
    report("Seren Vale", BOOTS, 12345, 1, 5)
    report("Ilsa Marrow", GLOVES, 250099, 1, 0, time() - died, OTHER) -- back
    report("Seren Vale", BOOTS, 250099, 2, 5, time() - died, OTHER)
    for _, who in ipairs({ "Seren Vale", "Ilsa Marrow", "Seren Vale" }) do
        ns.LogAward({ id = 280003, link = BOOTS, who = who, how = "ms" }, nil, row)
    end
    eq(had(ns, 280003):find("waiting", 1, true), nil)
    local of = {}
    for i, e in ipairs(ns.db.log) do of[i] = ns.AwardSource(e).body end
    table.sort(of)
    eq(table.concat(of, " "), "n12345 n250099 n250099")
end)

test("drops: one given out before the game has named its body is of that body, not of an older copy still open", function()
    -- How many slots there are, and how many of them it names: all, or one of two.
    for _, c in ipairs({ { 1, 1 }, { 2, 2 }, { 2, 1 } }) do
        for _, known in ipairs({ false, true }) do -- somebody else has told us of that body, or not
            local ns = raid(true)
            wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
            wow.close()
            wow.wait(10)
            if known then report("Ilsa Marrow", BOOTS, SECOND, c[2], 5) end
            wow.loot = {}
            for i = 1, c[1] do wow.loot[i] = { BOOTS, 4, wow.SECRET } end
            wow.fire("LOOT_READY", false)
            wow.wait(2)
            local row
            for _, d in ipairs(ns.tonight) do if not d.body then row = d end end
            if row then ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "de" }, nil, row) end
            local corpse = wow.npc(SECOND)
            for i = 1, c[2] do wow.loot[i][3] = corpse end
            wow.fire("LOOT_OPENED", false, false)
            for pass = 1, 2 do
                local what = c[1] .. " " .. c[2] .. tostring(known) .. pass
                local left = {}
                for _, d in ipairs(ns.tonight) do left[#left + 1] = (d.body or "-") .. " " .. ns.CopiesLeft(d) .. "/" .. d.n end
                table.sort(left)
                if c[1] == c[2] then
                    if row then
                        eq(ns.AwardSource(ns.db.log[1]).body, "n" .. SECOND, what)
                        eq(table.concat(left, ", "), "n250083 " .. c[2] - 1 .. "/" .. c[2] .. ", n250085 1/1", what)
                    end
                elseif row then
                    assert(ns.AwardSource(ns.db.log[1]) and ns.AwardSource(ns.db.log[1]).body ~= "n" .. FIRST, what)
                    assert(table.concat(left, ", "):find("n250085 1/1", 1, true), what .. table.concat(left, ", "))
                end
                wow.close()
                ns = reload(true)
            end
        end
    end
end)

test("drops: one given out before its body was named, opened again after a /reload, is of that body, not of an older copy still open", function()
    for _, n in ipairs({ 1, 2 }) do
        local ns = raid(true)
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        wow.wait(10)
        local slots = {}
        for i = 1, n do slots[i] = { BOOTS, 4, wow.SECRET } end
        wow.open(slots)
        wow.close()
        ns.LogAward({ id = 280003, link = BOOTS, who = "Ilsa Marrow", how = "de" }, nil, ns.tonight[2])
        wow.wait(5)
        ns = reload(true)
        local corpse = wow.npc(SECOND)
        for i = 1, n do slots[i][3] = corpse end
        wow.open(slots)
        wow.close()
        for _ = 1, 2 do
            eq(ns.AwardSource(ns.db.log[1]).body, "n" .. SECOND)
            eq(had(ns, 280003), "3347n250085: waiting | 3347n250083: Ilsa Marrow" .. (n == 2 and ", waiting" or ""))
            ns = reload(true)
        end
    end
end)

test("drops: back in the raid, it's what we noted again that's taken back from the bot, whenever others had seen it", function()
    for _, before in ipairs({ false, true }) do -- a raider's report of it came before we opened it the first time too
        local ns = raid(true)
        wow.kill(THORNS, "Council of Thorns")
        local died = time()
        wow.wait(5)
        if before then report("Ilsa Marrow", BOOTS, FIRST, 1, 3) end
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        eq(ns.db.drops[1].guild, "Noctis")
        leave()
        wow.wait(5)
        ns = reload(true)
        -- Somebody from another guild leads by now, and neither has more than half.
        SEREN.guild, ILSA.guild = "Discouraged", "Discouraged"
        join(true, { SEREN, ILSA, DORAN })
        wow.wait(10)
        report("Ilsa Marrow", BOOTS, FIRST, 1, time() - died - 5)
        wow.wait(10)
        wow.open({ { BOOTS, 4, wow.npc(FIRST) } })
        wow.close()
        eq(dropped(ns, 280003), 2)
        ns.db.drops[2].guild = "Discouraged"
        report("Ilsa Marrow", GLOVES, SECOND, 1, time() - died - 5, time() - died)
        SEREN.guild, ILSA.guild = nil, nil
        eq(drops(ns), "280003 x1, 280002 x1 Ilsa Marrow")
        eq(#ns.db.drops, 1)
        eq(ns.db.drops[1].at - died .. " " .. ns.db.drops[1].guild, "5 Noctis")
    end
end)

test("raid loot: of two taken back, the one we know the time of has its drop before the one we know nothing of", function()
    local ILSAS, SERENS = { "Ilsa Marrow", "Seren Vale" }, { "Seren Vale", "Ilsa Marrow" }
    for _, won in ipairs({ ILSAS, SERENS }) do
        for _, back in ipairs({ ILSAS, SERENS }) do
            raid()
            local start = time()
            report("Seren Vale", BOOTS, FIRST, 1, 195, 200)
            report("Seren Vale", BOOTS, FIRST, 1, 45, 50) -- the same boss again
            wow.message("Seren Vale", "RAID", "S", 7, BOOTS, "roll", 30, "", 2)
            for _, who in ipairs(won) do -- of Ilsa's we know nothing, of Seren's when it was seen
                wow.message("Seren Vale", "RAID", "E", 7, who, 280003, start, "", "", who == "Seren Vale" and time() - start + 195 or "", "")
            end
            wow.wait(5)
            eq(winners(), "Ilsa Marrow | Seren Vale")
            for _, who in ipairs(back) do -- (with the first one's gone, the other's may be taken to be of either row)
                wow.message("Seren Vale", "RAID", "U", 280003, who, start)
                wow.wait(5)
            end
            eq(winners(), "Waiting for the loot master | Waiting for the loot master", won[1] .. ", " .. back[1])
        end
    end
end)
