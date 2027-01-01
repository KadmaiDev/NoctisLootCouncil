-- The loot log and Discord's decisions, shared between the addons in the raid (Share.lua).

local SASH = wow.link(18000, "Sash of the Unseen", 4)
local HELM = wow.link(16866, "Helm of Might", 4)
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local DORAN = { "Doran", "Pike", rank = "Officer", class = "WARRIOR" }

local function copy(m, with)
    local out = {}
    for k, v in pairs(m) do out[k] = v end
    for k, v in pairs(with or {}) do out[k] = v end
    return out
end

-- What went over the raid, put together again: a list of decoded messages of this kind.
local function shared(ns, kind)
    local out, parts = {}, {}
    for _, m in ipairs(wow.addon) do
        if m.prefix == "NoctisLS" then
            assert(m.channel == "RAID", "shared on " .. tostring(m.channel))
            local i, n, text = m.text:match("^%d+:(%d+):(%d+):(.*)$")
            if i == "1" then parts = {} end
            parts[#parts + 1] = text
            if i == n then
                local fields = ns.Decode(table.concat(parts))
                if fields[1] == kind then out[#out + 1] = fields end
            end
        end
    end
    return out
end

-- Someone else's addon says this, in one part.
local function hear(ns, who, ...)
    wow.fire("CHAT_MSG_ADDON", "NoctisLS", "1:1:1:" .. ns.Encode(...), "RAID", who, "", 0, 0, "", 0)
end

local function award(ns, who, at, over)
    local a = { id = 18000, link = SASH, to = "Vespera Ashward", class = "WARLOCK", how = "ms", roll = 88, by = who }
    for k, v in pairs(over or {}) do a[k] = v end
    hear(ns, who, "LA", a.guild or "Noctis", a.id, a.link, a.to, a.class, at, a.how, a.roll, a.note, "Molten Core",
        "Lucifron", 3, 1, a.tags, a.by)
end

local function rolled(ns, item, roll)
    wow.type("/nlc start " .. item)
    wow.roll("Vespera Ashward", roll)
    wow.wait(31)
end

test("an award goes to the whole raid, with everything the bot wants to know", function()
    local ns = start()
    wow.raid({ VESPERA })
    wow.kill(663, "Lucifron")
    rolled(ns, SASH, 40)
    local e = ns.db.log[1]
    local sent = shared(ns, "LA")
    eq(#sent, 1)
    eq(table.concat(sent[1], "/"), table.concat({ "LA", "Noctis", "18000", SASH, "Vespera Ashward", "WARLOCK", tostring(e.at),
        "ms", "40", "", "Molten Core", "Lucifron", "1", "0", "", "Kadmai Moonwhisper", "", "", "", "", "1" }, "/"))
    eq(#ns.db.log, 1, "our own message coming back adds nothing")
    eq(e.by, nil)
end)

test("an award another loot master made is in our log too, once, in time order", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    local now = time()
    award(ns, "Seren Vale", now - 10, { note = "council vote, 3 of 4: biggest upgrade", how = "council", tags = "Long-term upgrade", roll = "" })
    award(ns, "Seren Vale", now - 60, { id = 16866, link = HELM })
    award(ns, "Seren Vale", now - 10, { how = "council" })
    eq(#ns.db.log, 2)
    eq(ns.db.log[1].id, 16866)
    local e = ns.db.log[2]
    eq(e.who, "Vespera Ashward")
    eq(e.at, now - 10)
    eq(e.how, "council")
    eq(e.note, "council vote, 3 of 4: biggest upgrade")
    eq(e.tags, "Long-term upgrade")
    eq(e.roll, nil)
    eq(e.nms, 3)
    eq(e.by, "Seren Vale")
    assert(ns.WonTonight("vespera ashward"), "it counts as a win tonight")
    eq(#ns.Repair(NoctisLootCouncilDB).log, 2)
    eq(ns.db.log[2].by, "Seren Vale", "kept at the next login")
end)

test("awards count only from who may run the loot, in our guild, and from tonight", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN, DORAN })
    local now = time()
    award(ns, "Vespera Ashward", now)                        -- a raider
    award(ns, "Seren Vale", now, { guild = "Other Guild" })
    award(ns, "Seren Vale", now - 3 * 86400)
    award(ns, "Seren Vale", now + 2 * 86400)
    award(ns, "Seren Vale", now, { how = "stolen" })
    award(ns, "Seren Vale", "soon")
    award(ns, "Bran Holloway", now)                          -- not in the raid
    hear(ns, "Seren Vale", "LA", "Noctis")
    eq(#ns.db.log, 0)
end)

test("outside a guild nothing is shared or taken", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    wow.player.guild = nil
    rolled(ns, SASH, 40)
    award(ns, "Seren Vale", time(), { guild = "" })
    eq(#shared(ns, "LA"), 0)
    eq(#ns.db.log, 1)
end)

test("an award taken back goes from everyone's log, and can't come back", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    rolled(ns, SASH, 40)
    local at = ns.db.log[1].at
    wow.type("/nlc undo")
    wow.wait(5)
    local sent = shared(ns, "LU")
    eq(table.concat(sent[1], "/"), "LU/Noctis/18000/Vespera Ashward/" .. at)
    eq(#ns.db.undone, 1, "our own message coming back adds nothing")

    award(ns, "Seren Vale", at + 5)
    eq(#ns.db.log, 1)
    hear(ns, "Vespera Ashward", "LU", "Noctis", 18000, "Vespera Ashward", at + 5)
    eq(#ns.db.log, 1, "a raider can't take one back")
    hear(ns, "Seren Vale", "LU", "Noctis", 18000, "Vespera Ashward", at + 5)
    eq(#ns.db.log, 0)
    eq(ns.db.undone[2].at, at + 5)
    award(ns, "Seren Vale", at + 5)
    eq(#ns.db.log, 0)
end)

test("/nlc undo takes back our own last award, never another loot master's", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    rolled(ns, HELM, 40)
    award(ns, "Seren Vale", time() + 5)
    wow.type("/nlc undo")
    eq(#ns.db.log, 1)
    eq(ns.db.log[1].by, "Seren Vale")
    clearPrinted()
    wow.type("/nlc undo")
    eq(#ns.db.log, 1)
    assert(printed():find("Seren Vale gave out the last item", 1, true), printed())
end)

test("a long award goes in parts of 255 bytes, whole letters in each, and comes together again", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    local note = ("é"):rep(150) .. "\ttab\\slash"
    ns.ShareAward({ id = 18000, link = SASH, who = "Vespera Ashward", at = time(), how = "council", note = note })
    wow.wait(10)
    local parts = {}
    for _, m in ipairs(wow.addon) do if m.prefix == "NoctisLS" then parts[#parts + 1] = m.text end end
    assert(#parts >= 2)
    for _, p in ipairs(parts) do
        assert(#p <= 255)
        local first = p:match("^%d+:%d+:%d+:(.*)$"):byte(1)
        assert(first < 128 or first >= 192, "a letter was cut in two")
    end
    eq(shared(ns, "LA")[1][10], note)
    ns.db.log = {}
    for _, p in ipairs(parts) do wow.fire("CHAT_MSG_ADDON", "NoctisLS", p, "RAID", "Seren Vale", "", 0, 0, "", 0) end
    eq(ns.db.log[1].note, note)
    -- A part went missing: the rest is nothing.
    ns.db.log = {}
    wow.fire("CHAT_MSG_ADDON", "NoctisLS", parts[2], "RAID", "Seren Vale", "", 0, 0, "", 0)
    eq(#ns.db.log, 0)
end)

test("what the game won't send now is sent once it will, and not for ever", function()
    local ns = start()
    wow.raid({ VESPERA })
    wow.addonResult = 3
    ns.ShareAward({ id = 18000, link = SASH, who = "Vespera Ashward", at = time(), how = "ms" })
    wow.wait(60)
    eq(#shared(ns, "LA"), 0)
    wow.addonResult = nil
    wow.wait(6)
    eq(#shared(ns, "LA"), 1)
    wow.addonResult = 3
    ns.ShareAward({ id = 16866, link = HELM, who = "Vespera Ashward", at = time(), how = "ms" })
    wow.wait(1000)
    wow.addonResult = nil
    wow.wait(60)
    eq(#shared(ns, "LA"), 1)
end)

test("a hello after each loading screen in a raid says what we know, and no more than once a minute", function()
    local ns = start()
    wow.wait(30)
    eq(#shared(ns, "LH"), 0, "not outside a raid")
    wow.raid({ VESPERA, SEREN })
    award(ns, "Seren Vale", time() - 100)
    local at = ns.db.log[1].at
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(10)
    eq(table.concat(shared(ns, "LH")[1], "/"), "LH/Noctis/0//18000:" .. at .. "/" .. ns.AddonVersion() .. "/")
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.fire("PLAYER_ENTERING_WORLD", false, false)
    wow.wait(30)
    eq(#shared(ns, "LH"), 1)
    wow.wait(40)
    eq(#shared(ns, "LH"), 2)
end)

test("a raider's hello asks for no decisions", function()
    local ns = start()
    wow.player.rank = "Raider"
    wow.raid({ VESPERA, SEREN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(10)
    eq(shared(ns, "LH")[1][3], "")
    wow.leader = true -- made raid leader: now they're of use
    wow.fire("PARTY_LEADER_CHANGED")
    wow.wait(70)
    eq(shared(ns, "LH")[2][3], "0")
end)

test("whoever may run the loot sends a newcomer what they lack, unless someone else just has", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    wow.leader = true
    local now = time()
    for i = 1, 3 do award(ns, "Seren Vale", now - i * 10) end
    ns.db.log[#ns.db.log + 1] = { id = 16866, link = HELM, who = "Seren Vale", at = now, how = "ms" }
    ns.db.log[#ns.db.log + 1] = nil
    table.insert(ns.db.log, 1, { id = 16866, link = HELM, who = "Seren Vale", at = now - 13 * 3600, how = "ms" })
    hear(ns, "Vespera Ashward", "LH", "Noctis", "", "", "18000:" .. now - 10)
    wow.wait(1)
    award(ns, "Seren Vale", now - 20) -- Seren's addon was quicker with this one
    wow.wait(20)
    local sent = shared(ns, "LA")
    eq(#sent, 2)
    local ats = { [sent[1][7]] = sent[1], [sent[2][7]] = sent[2] }
    eq(ats[tostring(now - 30)][16], "Seren Vale", "whose award it is goes with it")
    eq(ats[tostring(now)][16], "Kadmai Moonwhisper")
end)

test("a raider's addon answers no hello", function()
    local ns = start()
    wow.player.rank = "Raider"
    wow.raid({ VESPERA, SEREN })
    award(ns, "Seren Vale", time() - 10)
    hear(ns, "Vespera Ashward", "LH", "Noctis", "", "", "")
    wow.wait(20)
    eq(#shared(ns, "LA"), 0)
end)

test("a newcomer who still has an award taken back hears of it", function()
    local ns = start()
    wow.raid({ VESPERA })
    wow.leader = true
    local at = time() - 50
    ns.db.undone = { { id = 18000, who = "Vespera Ashward", at = at } }
    hear(ns, "Vespera Ashward", "LH", "Noctis", "", "", "18000:" .. at)
    wow.wait(20)
    eq(#shared(ns, "LU"), 1)
end)

test("our own awards lost in a crash come back as ours", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    award(ns, "Seren Vale", time() - 10, { by = "Kadmai Moonwhisper" })
    eq(ns.db.log[1].by, nil)
end)

test("a hello that knows of an award we don't makes us ask for it", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    hear(ns, "Seren Vale", "LH", "Noctis", "", "", "18000:" .. time() - 10)
    wow.wait(20)
    eq(#shared(ns, "LH"), 1)
end)

local FETCHED = { at = 1789000000, items = { [18000] = { h = "council", note = "Warlock priority", name = "Sash" },
    [16866] = { h = "roll" }, [17109] = { h = "none" } } }

test("decisions an officer's companion app fetched go to a loot master without them", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    NoctisLootDecisions = FETCHED
    hear(ns, "Vespera Ashward", "LH", "Noctis", "", "", "") -- a raider has no use for them
    hear(ns, "Seren Vale", "LH", "Noctis", FETCHED.at, "", "") -- has them
    wow.wait(20)
    eq(#shared(ns, "LD"), 0)
    hear(ns, "Seren Vale", "LH", "Noctis", 0, "", "")
    wow.wait(20)
    eq(table.concat(shared(ns, "LD")[1], "/"), "LD/Noctis/1789000000/16866r/17109n/18000cWarlock priority")
end)

test("decisions another officer sends are applied like our own companion app's", function()
    local ns = start({ items = { [17109] = { seen = 1, handling = "roll", first = 1, last = 1 } } })
    wow.raid({ VESPERA, DORAN })
    hear(ns, "Vespera Ashward", "LD", "Noctis", 1789000000, "18000r")
    eq(ns.db.decisionsAt, nil, "not from a raider")
    hear(ns, "Doran Pike", "LD", "Noctis", time() + 86400, "18000r")
    eq(ns.db.decisionsAt, nil, "nor from the future, which would shut out the real ones")
    hear(ns, "Doran Pike", "LD", "Noctis", 1789000000, "16866r", "17109n", "18000cWarlock priority", "rubbish")
    eq(ns.db.items[18000].handling, "council")
    eq(ns.db.items[18000].note, "Warlock priority")
    eq(ns.db.items[16866].handling, "roll")
    eq(ns.db.items[17109].handling, nil)
    eq(ns.db.decisionsAt, 1789000000)
    assert(printed():find("sent by Doran Pike: 1 council, 1 roll.", 1, true), printed())
    hear(ns, "Doran Pike", "LD", "Noctis", 1788000000, "18000r")
    eq(ns.db.items[18000].handling, "council", "older ones change nothing")
end)

test("a raider's list stays as it is when decisions go by", function()
    local ns = start()
    wow.player.rank = "Raider"
    wow.raid({ SEREN })
    hear(ns, "Seren Vale", "LD", "Noctis", 1789000000, "18000r")
    eq(ns.db.items[18000], nil)
end)

test("bids and votes don't wait for the shared log", function()
    local ns = start()
    wow.raid({ VESPERA })
    for i = 1, 20 do ns.ShareAward({ id = 18000, link = SASH, who = "Vespera Ashward", at = time() + i, how = "ms" }) end
    ns.Broadcast("E", 1, "")
    eq(wow.addon[#wow.addon].prefix, "NoctisLC")
end)

test("/nlc who asks everyone's addon and lists the raid by version", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN, DORAN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.type("/nlc who")
    wow.wait(1)
    eq(#shared(ns, "LW"), 1)
    assert(printed():find("Asking everyone's addon...", 1, true))
    hear(ns, "Seren Vale", "LH", "Noctis", "", "", "", "0.1.10")
    hear(ns, "Vespera Ashward", "LH", "Noctis", "", "", "") -- 0.1.8 says no version
    clearPrinted()
    wow.wait(8)
    local lines = {}
    for line in printed():gmatch("[^\n]+") do lines[#lines + 1] = line:gsub("^|c%x+Noctis Loot Council|r ", "") end
    -- Newest first, by each number in turn: 1.0.0 (ours), then 0.1.10 before 0.1.8.
    eq(table.concat(lines, "\n"), "Noctis Loot Council in your raid: 3 of 4.\n" .. ns.AddonVersion() .. ": Kadmai Moonwhisper\n0.1.10: Seren Vale\n"
        .. "0.1.8: Vespera Ashward\nNot heard from (no addon, or older than 0.1.8): Doran Pike")
    eq(select(1, ns.AddonCount()), 3)
    wow.type("/nlc who") -- again at once: no new question, the list now
    eq(#shared(ns, "LW"), 1)
end)

test("our addon answers who is there with a hello, at most every 15 seconds", function()
    local ns = start()
    wow.raid({ VESPERA, SEREN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(70)
    local before = #shared(ns, "LH")
    hear(ns, "Seren Vale", "LW")
    wow.wait(5)
    eq(#shared(ns, "LH"), before + 1)
    eq(shared(ns, "LH")[before + 1][6], ns.AddonVersion())
    hear(ns, "Vespera Ashward", "LW")
    wow.wait(5)
    eq(#shared(ns, "LH"), before + 1, "asked again too soon")
    wow.wait(10)
    hear(ns, "Vespera Ashward", "LW")
    wow.wait(5)
    eq(#shared(ns, "LH"), before + 2)
end)

test("outside a guild the hello says only the version; leaving the raid forgets who was heard", function()
    local ns = start()
    wow.player.guild = nil
    wow.raid({ VESPERA })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(10)
    eq(table.concat(shared(ns, "LH")[1], "/"), "LH/////" .. ns.AddonVersion() .. "/")
    hear(ns, "Vespera Ashward", "LH", "", "", "", "", "0.1.9")
    eq(select(1, ns.AddonCount()), 2)
    wow.inRaid, wow.group = false, { wow.player }
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.raid({ VESPERA })
    wow.fire("GROUP_ROSTER_UPDATE")
    eq(select(1, ns.AddonCount()), 1)
end)


test("a leader or assistant from another guild can't write our guild's name on a message and be believed", function()
    local ns = start()
    wow.raid({ VESPERA, copy(SEREN, { guild = "Other Guild" }) })
    local now = time()
    award(ns, "Seren Vale", now) -- says "Noctis"
    eq(#ns.db.log, 0)
    ns.db.log[1] = { id = 18000, who = "Vespera Ashward", at = now - 60, how = "ms" }
    hear(ns, "Seren Vale", "LU", "Noctis", 18000, "Vespera Ashward", now - 60)
    eq(#ns.db.log, 1)
    hear(ns, "Seren Vale", "LD", "Noctis", now, "18000cWarlock priority")
    eq(ns.db.items[18000], nil)
    -- One whose guild the game hasn't loaded yet isn't believed either.
    ns = start()
    wow.raid({ VESPERA, copy(SEREN, { guild = false }) })
    award(ns, "Seren Vale", now)
    eq(#ns.db.log, 0)
end)
