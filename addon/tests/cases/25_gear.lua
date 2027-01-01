-- What raiders wear, their gear score and their spec (Gear.lua, Spec.lua), as the council sees them:
-- sent with a bid, sent by itself with a roll, or looked at by inspecting them.
local RING = wow.link(18500, "Tarnished Elven Ring", 4)
local BANDS = { wow.link(18501, "Band of Mending", 3), wow.link(18502, "Fordring's Seal", 3) }
local TOKEN = wow.link(279024, "Corrupted Chestguard of the Warden", 4)
local ROBE = wow.link(18503, "Truefaith Vestments", 4)
local BLADE, STAFF = wow.link(18504, "Gift of the Elven Magi", 3), wow.link(18505, "Glowing Brightwood Staff", 4)
local WAND = wow.link(18506, "Torch of Light", 4)
local SHAWL, GLOOM = wow.link(279484, "Shawl of the Seventh Vision", 4), wow.link(278426, "Gloomrunner's Ring", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }

local function Equip()
    wow.equip[18500] = { "Armor", "Miscellaneous", "INVTYPE_FINGER" }
    wow.equip[18504] = { "Weapon", "Dagger", "INVTYPE_WEAPON" }
    wow.equip[18505] = { "Weapon", "Staff", "INVTYPE_2HWEAPON" }
    wow.levels = { [18501] = 58, [18502] = 63, [18503] = 62, [18504] = 60, [18505] = 66, [18506] = 56 }
end

-- Us as loot master, with these in the raid beside Seren.
local function lootMaster(...)
    local ns = start()
    Equip()
    wow.raid({ SEREN, ... })
    wow.leader = true
    wow.type("/nlc councillors Seren Vale, Kadmai Moonwhisper")
    clearPrinted()
    return ns
end

-- Us as a raider, Seren the loot master.
local function raider()
    local ns = start()
    Equip()
    wow.raid({ SEREN, { "Doran", "Pike", rank = "Officer", class = "WARRIOR" } })
    wow.gear = { [11] = BANDS[1], [12] = BANDS[2], [5] = ROBE }
    wow.player.talents = { 0, 10, 41 }
    return ns
end
local function starts(...)
    wow.message("Seren Vale", "RAID", "S", 201, 18500, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", RING, "k", ...)
end

local function rowOf(name)
    for _, f in ipairs(wow.frames) do
        if f.said and f.bid and f:IsShown() and f.bid.name == name then return f end
    end
end

local function Bidder(more)
    local m = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK", gear = { [11] = BANDS[1], [12] = BANDS[2] }, talents = { 40, 11, 0 } }
    for k, v in pairs(more or {}) do m[k] = v end
    return m
end

test("gear score: the average over 16 slots, a two-hander for both hands, the ranged slot only if worn", function()
    local ns = start()
    Equip()
    eq(ns.GearScore(), nil, "nothing on")
    wow.gear = { [11] = BANDS[1], [12] = BANDS[2], [5] = ROBE, [16] = BLADE }
    eq(ns.GearScore(), (58 + 63 + 62 + 60) / 16)
    wow.gear[16] = STAFF
    eq(ns.GearScore(), (58 + 63 + 62 + 66 * 2) / 16)
    wow.gear[18] = WAND
    eq(ns.GearScore(), (58 + 63 + 62 + 66 * 2 + 56) / 17)
    wow.gear[4] = BLADE -- a shirt
    eq(ns.GearScore(), (58 + 63 + 62 + 66 * 2 + 56) / 17)
    wow.unloaded[18503] = true
    eq(ns.GearScore(), nil, "one the client hasn't loaded: not yet")
end)

test("a bid from the pop-up carries both rings, the gear score and the spec", function()
    raider()
    starts("", "g")
    eq(NoctisLootCouncilPopup.info:GetText(), "Also sent: your gear, gear score.")
    NoctisLootCouncilPopup.ms:Click()
    local b = wow.messages("B")[1]
    eq(b[7], "18501,18502")
    eq(b[8], ("%.1f"):format((58 + 63 + 62) / 16))
    eq(b[9], "3")
end)

test("with gear scores off, a raider's isn't sent", function()
    raider()
    starts()
    eq(NoctisLootCouncilPopup.info:GetText(), "Also sent: your gear.")
    NoctisLootCouncilPopup.ms:Click()
    local b = wow.messages("B")[1]
    eq(b[7], "18501,18502")
    eq(b[8], "")
end)

test("a raider who types /roll, or has the pop-up off: their addon sends both rings by itself, once", function()
    local ns = raider()
    wow.player.class, wow.player.talents = "WARLOCK", { 10, 0, 41 }
    wow.gear[5] = wow.link(14153, "Robe of the Void", 4) -- before raids for Destruction
    wow.gear[1] = wow.link(278520, "Moonscribe Trousers", 4) -- just below the best for it, on Wowhead
    ns.db.popupOff = true
    starts("", "gc")
    RandomRoll(1, 100)
    local g = wow.messages("G")
    eq(#g, 2, "the loot master and the council")
    eq(g[1].channel, "WHISPER")
    eq(g[1].target, "Seren Vale")
    eq(g[1][2], "201")
    eq(g[1][3], "18501,18502")
    eq(g[1][5], "3")
    eq(g[1][6], "", "where 1.5 to 1.9 count another way")
    eq(g[1][7], "1")
    RandomRoll(1, 100)
    eq(#wow.messages("G"), 2)
end)

test("nothing is sent for someone else's roll, another range, after the bids, or once the pop-up has bid", function()
    local ns = raider()
    starts("", "g")
    wow.roll("Doran Pike", 50)
    RandomRoll(1, 50)
    eq(#wow.messages("G"), 0)
    NoctisLootCouncilPopup.ms:Click()
    RandomRoll(1, 100)
    eq(#wow.messages("G"), 0)
    ns.db.popupOff = true
    wow.message("Seren Vale", "RAID", "S", 202, 18500, "council", 30, "Seren Vale", "Seren Vale", RING, "k", "", "g")
    wow.wait(31)
    RandomRoll(1, 100)
    eq(#wow.messages("G"), 0)
end)

test("a tier token: the council sees what's worn where its piece goes", function()
    raider()
    wow.message("Seren Vale", "RAID", "S", 203, 279024, "council", 30, "Seren Vale", "Seren Vale", TOKEN, "k")
    NoctisLootCouncilPopup.ms:Click()
    eq(wow.messages("B")[1][7], "18503")
end)

test("the council window shows both rings of someone who rolled with the addon, before or after their roll is seen", function()
    local ns = lootMaster(Bidder(), { "Odo", "Fenwick", rank = "Raider", class = "MAGE" })
    ns.StartItem(18500, RING, "council")
    local sid = ns.CouncilSession().sid
    wow.message("Ilsa Marrow", "WHISPER", "G", sid, "18501,18502", "61.2", "1", "", "4")
    eq(rowOf("Ilsa Marrow"), nil, "gear alone is no bid")
    wow.roll("Ilsa Marrow", 40)
    wow.roll("Odo Fenwick", 50)
    wow.message("Odo Fenwick", "WHISPER", "G", sid, "0,18502", "59.1", "2", "", "0")
    local ilsa, odo = rowOf("Ilsa Marrow"), rowOf("Odo Fenwick")
    eq(ilsa.worn[1].id, 18501)
    eq(ilsa.worn[2].id, 18502)
    assert(ilsa.worn[1]:IsShown() and ilsa.worn[2]:IsShown())
    eq(ilsa.score:GetText(), "61.2")
    eq(ilsa.said:GetText(), "rolled 40")
    eq(odo.worn[1].text:GetText(), "nothing")
    eq(odo.worn[2].id, 18502)
    wow.wait(10)
    eq(#wow.inspects, 0, "nobody needed inspecting")
end)

test("someone without the addon is inspected: both rings, the gear score and the spec", function()
    local ns = lootMaster(Bidder())
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    eq(rowOf("Ilsa Marrow").wears:GetText(), "-")
    wow.wait(4)
    eq(#wow.inspects, 1)
    local row = rowOf("Ilsa Marrow")
    eq(row.worn[1].id, 18501)
    eq(row.worn[2].id, 18502)
    eq(row.wears:GetText(), "")
    eq(row.score:GetText(), ("%.1f"):format((58 + 63) / 16))
    eq(row.bid.tab, 1)
    eq(row.said:GetText(), "no addon: rolled 40")
end)

test("an older addon's bid has no score: they're inspected for it, and what they sent stays", function()
    local ns = lootMaster(Bidder())
    ns.StartItem(18500, RING, "council")
    wow.message("Ilsa Marrow", "WHISPER", "B", ns.CouncilSession().sid, "ms", "", "", "", "18502,18502")
    wow.wait(4)
    local row = rowOf("Ilsa Marrow")
    eq(row.worn[1].id, 18502)
    eq(row.score:GetText(), ("%.1f"):format((58 + 63) / 16))
end)

test("out of reach they're tried again, and given up on when the item is over", function()
    local ilsa = Bidder({ far = true })
    local ns = lootMaster(ilsa)
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.roll("Seren Vale", 60)
    wow.wait(12)
    local asked = #wow.inspects
    eq(rowOf("Ilsa Marrow").wears:GetText(), "-")
    ilsa.far = nil
    wow.wait(8)
    eq(rowOf("Ilsa Marrow").worn[2].id, 18502)
    assert(#wow.inspects > asked)
    -- One the game never answers for.
    ns = lootMaster(Bidder({ shy = true }))
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.wait(10)
    assert(#wow.inspects >= 1)
    wow.type("/nlc cancel")
    wow.wait(10)
    asked = #wow.inspects
    wow.wait(60)
    eq(#wow.inspects, asked)
end)

test("items still loading are waited for; another addon's inspect in between is no mix-up", function()
    local ns = lootMaster(Bidder(), { "Odo", "Fenwick", rank = "Raider", class = "MAGE", gear = { [11] = BANDS[2] } })
    ns.StartItem(18500, RING, "council")
    wow.unloaded[18502] = true
    wow.roll("Ilsa Marrow", 40)
    wow.wait(2.8)
    eq(rowOf("Ilsa Marrow").wears:GetText(), "-")
    NotifyInspect("raid4") -- someone else's: the game now has Odo's gear
    wow.wait(0.4)
    wow.unloaded = {}
    wow.wait(1)
    eq(rowOf("Ilsa Marrow").wears:GetText(), "-", "not Odo's ring")
    wow.wait(10)
    eq(rowOf("Ilsa Marrow").worn[1].id, 18501)
    eq(rowOf("Ilsa Marrow").worn[2].id, 18502)
end)

test("nobody is inspected while the inspect window is open", function()
    local ns = lootMaster(Bidder())
    InspectFrame = CreateFrame("Frame", "InspectFrame")
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.wait(8)
    eq(#wow.inspects, 0)
    InspectFrame:Hide()
    wow.wait(8)
    eq(#wow.inspects, 1)
    InspectFrame = nil
end)

test("/nlc gearscore off: the start says so, none are shown, and nobody is inspected for one", function()
    local ns = lootMaster(Bidder())
    ns.StartItem(18500, RING, "council")
    eq(wow.messages("S")[1][11], "gc")
    wow.type("/nlc reccount off")
    assert(NoctisLootCouncilCouncil.scoreHead:IsShown())
    wow.type("/nlc cancel")
    wow.type("/nlc gearscore off")
    eq(ns.db.gearScoreOff, true)
    ns.StartItem(18500, RING, "council")
    eq(#wow.messages("S")[2], 9)
    wow.message("Ilsa Marrow", "WHISPER", "B", ns.CouncilSession().sid, "ms", "", "", "", "18501,18502", "61.2", "1")
    wow.wait(6)
    local row = rowOf("Ilsa Marrow")
    eq(row.score:GetText(), "")
    eq(row.bid.score, nil)
    assert(not NoctisLootCouncilCouncil.scoreHead:IsShown())
    eq(#wow.inspects, 0)
    wow.type("/nlc gearscore on")
    eq(ns.db.gearScoreOff, nil)
end)

test("recommended count: what we wear that's recommended for our own spec goes with a bid", function()
    local ns = raider()
    wow.player.class, wow.player.talents = "WARLOCK", { 40, 11, 0 }
    wow.gear = { [1] = SHAWL, [11] = GLOOM, [12] = BANDS[1] } -- the ring is a Hunter's
    starts("", "gc")
    eq(NoctisLootCouncilPopup.info:GetText(), "Also sent: your gear, gear score, recommended pieces.")
    NoctisLootCouncilPopup.ms:Click()
    eq(wow.messages("B")[1][11], "1")
    eq(wow.messages("B")[1][10], "", "1.9's council counts another way, and looks for itself")
    -- The same whichever guide they go by, or none: the council compares these. Not for a spec that
    -- can't be told.
    for _, guide in ipairs({ "icy", "wowhead", "none" }) do
        wow.type("/nlc recommended " .. guide)
        eq(#ns.BisWorn("player"), 1, guide)
    end
    wow.type("/nlc recommended both")
    clearPrinted()
    wow.type("/nlc recommended")
    assert(plain(printed()):find("Recommended for your spec that you're wearing: 1 (", 1, true), printed())
    wow.player.talents = { 0, 0, 51 }
    eq(#ns.BisWorn("player"), 0, "nothing for Destruction")
    wow.player.talents = nil
    eq(ns.BisWorn("player"), nil)
end)

-- A bid by someone who picked several specs is for the one the item is best for. Which that is, and so
-- the count, mustn't hang on whose recommendations they're shown.
local function bidsBy(class, talents, specs, gear, item, owned)
    local said = {}
    for _, guide in ipairs({ "both", "wowhead", "icy", "none" }) do
        for _, before in ipairs({ "wowhead", "icy" }) do
            raider()
            wow.player.class, wow.player.talents = class, talents
            wow.gear = gear
            for id in pairs(owned or {}) do wow.owned[id] = { bags = 1, bank = 0 } end
            wow.type("/nlc spec " .. specs)
            wow.type("/nlc recommended " .. before)
            wow.type("/nlc recommended " .. guide)
            wow.message("Seren Vale", "RAID", "S", 201, item, "council", 30, "Seren Vale", "Seren Vale,Doran Pike", wow.link(item, "Something", 4), "k", "", "gc")
            NoctisLootCouncilPopup.ms:Click()
            local b = wow.messages("B")[1]
            said[#said + 1] = b[9] .. ":" .. b[11]
            eq(said[#said], said[1], "with " .. guide .. " after " .. before)
        end
    end
    return said[1]
end

test("recommended count: a bid's spec and count are the same whichever guide is shown", function()
    -- 279484 is Affliction's best on Wowhead, and not on Icy Veins at all; 14153 is best for Affliction.
    eq(bidsBy("WARLOCK", { 0, 0, 51 }, "affliction, destruction", { [5] = wow.link(14153, "Robe of the Void", 4) }, 279484), "1:1")
    -- 280908 is on Icy Veins alone, for Protection: that's who it's for, as Wowhead has no other idea.
    eq(bidsBy("WARRIOR", { 0, 51, 0 }, "fury, protection", { [11] = BANDS[1] }, 280908), "3:0")
    -- A token both guides call Protection's and Retribution's best, had by Protection in the piece only
    -- Wowhead gives it: so it's for Retribution.
    eq(bidsBy("PALADIN", { 0, 51, 0 }, "protection, retribution", { [11] = BANDS[1] }, 279025, { [280941] = true }), "3:0")
end)

test("recommended count: the kind of Feral with more of them", function()
    local ns = start()
    local bear, cat = {}, {}
    wow.type("/nlc recommended wowhead")
    for id in pairs(ns.BIS_ITEMS) do
        local is = {}
        for _, e in ipairs(ns.Bis(id) or {}) do if e.how == "r" then is[e.name] = true end end
        if is["Feral bear"] and not is["Feral cat"] then bear[#bear + 1] = id end
        if is["Feral cat"] and not is["Feral bear"] then cat[#cat + 1] = id end
    end
    eq(#ns.BisAmong({ bear[1], cat[1], cat[2] }, "DRUID", 2), 2)
    eq(#ns.BisAmong({ bear[1], bear[2], bear[3], cat[1] }, "DRUID", 2), 3)
end)

test("recommended count: in the council window, from their addon or by inspecting, and off when the loot master says", function()
    local ilsa = Bidder({ gear = { [1] = SHAWL, [11] = BANDS[1], [12] = BANDS[2] } })
    local ns = lootMaster(ilsa, { "Vespera", "Ashward", rank = "Raider", class = "PALADIN" }, { "Odo", "Fenwick", rank = "Raider", class = "MAGE", gear = { [11] = BANDS[1] } })
    wow.levels[279484] = 70
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.roll("Odo Fenwick", 30) -- talents the game won't show
    wow.message("Vespera Ashward", "WHISPER", "B", ns.CouncilSession().sid, "ms", "", "", "", "0,0", "61.2", "2", "", "7")
    eq(rowOf("Vespera Ashward").have:GetText(), "7")
    eq(rowOf("Ilsa Marrow").have:GetText(), "-")
    wow.wait(10)
    eq(rowOf("Ilsa Marrow").have:GetText(), "1")
    eq(rowOf("Odo Fenwick").have:GetText(), "-")
    assert(NoctisLootCouncilCouncil.haveHead:IsShown())
    rowOf("Vespera Ashward").haveTip.scripts.OnEnter(rowOf("Vespera Ashward").haveTip)
    eq(GameTooltip.tipLines[1][1], "Recommended pieces: 7")
    local narrow = NoctisLootCouncilCouncil.wearsW
    wow.type("/nlc cancel")
    wow.type("/nlc reccount off")
    ns.StartItem(18500, RING, "council")
    eq(wow.messages("S")[2][11], "g")
    wow.message("Vespera Ashward", "WHISPER", "B", ns.CouncilSession().sid, "ms", "", "", "", "0,0", "61.2", "2", "", "7")
    eq(rowOf("Vespera Ashward").have:GetText(), "")
    assert(not NoctisLootCouncilCouncil.haveHead:IsShown() and NoctisLootCouncilCouncil.scoreHead:IsShown())
    assert(NoctisLootCouncilCouncil.wearsW > narrow, "the room goes to what they wear")
end)

test("recommended count: what 1.5 to 1.9 call best in slot pieces isn't shown as it: they're inspected", function()
    local ilsa = Bidder({ gear = { [1] = SHAWL, [11] = BANDS[1], [12] = BANDS[2] } })
    local ns = lootMaster(ilsa)
    wow.levels[279484] = 70
    ns.StartItem(18500, RING, "council")
    local sid = ns.CouncilSession().sid
    wow.message("Ilsa Marrow", "WHISPER", "B", sid, "ms", "BIS", "", "", "18501,18502", "61.2", "1", "0")
    local row = rowOf("Ilsa Marrow")
    eq(row.have:GetText(), "-")
    eq(row.score:GetText(), "61.2")
    assert(plain(row.said:GetText()):find("BIS", 1, true), "what they ticked is theirs to word")
    wow.wait(10)
    eq(#wow.inspects, 1)
    eq(row.have:GetText(), "1")
end)

test("recommended count: an older addon's bidder is counted for the spec they bid as, not the one they're in", function()
    -- Destruction by their talents, bidding for Affliction: 14153 is that one's on Wowhead.
    local ROBES = wow.link(14153, "Robe of the Void", 4)
    for _, how in ipairs({ "B", "G first", "G after" }) do
        local ns = lootMaster(Bidder({ gear = { [5] = ROBES }, talents = { 0, 0, 51 } }))
        wow.levels[14153] = 62
        ns.StartItem(18500, RING, "council")
        local sid = ns.CouncilSession().sid
        local function G() wow.message("Ilsa Marrow", "WHISPER", "G", sid, "0,0", "61.2", "1", "1") end
        if how == "B" then
            wow.message("Ilsa Marrow", "WHISPER", "B", sid, "ms", "", "", "", "0,0", "61.2", "1", "1")
        elseif how == "G first" then
            G()
            wow.roll("Ilsa Marrow", 40)
        else
            wow.roll("Ilsa Marrow", 40)
            G()
        end
        wow.wait(10)
        eq(#wow.inspects, 1, how)
        local b = rowOf("Ilsa Marrow").bid
        eq(b.tab .. ":" .. tostring(b.have), "1:1", how)
    end
    -- One who has said nothing is counted for the spec they're in.
    local ns = lootMaster(Bidder({ gear = { [5] = ROBES }, talents = { 0, 0, 51 } }))
    wow.levels[14153] = 62
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.wait(10)
    local b = rowOf("Ilsa Marrow").bid
    eq(b.tab .. ":" .. tostring(b.have), "3:0")
end)

test("recommended count: the command's old name still works", function()
    local ns = start()
    wow.type("/nlc biscount off")
    eq(ns.db.bisCountOff, true)
    wow.type("/nlc biscount on")
    eq(ns.db.bisCountOff, nil)
end)

test("the settings' council tab says what the council sees of the candidates' gear", function()
    local ns = start()
    wow.type("/nlc options council")
    local function press(label)
        for _, f in ipairs(wow.frames) do
            if f.kind == "Button" and f:IsVisible() and f:GetText() == label then return f:Click() end
        end
        error("no button " .. label)
    end
    press("Gear score")
    eq(ns.db.bisCountOff, true)
    eq(ns.db.gearScoreOff, nil)
    press("Recommended")
    eq(ns.db.bisCountOff, nil)
    eq(ns.db.gearScoreOff, true)
    press("None")
    eq(ns.db.bisCountOff, true)
    press("Both")
    eq(ns.db.bisCountOff, nil)
    eq(ns.db.gearScoreOff, nil)
end)

test("nothing is sent for a roll once the council takes no more bids, however it ended", function()
    local function Rolled(fn)
        local ns = raider()
        ns.db.popupOff = true
        starts("", "gc")
        fn(ns)
        RandomRoll(1, 100)
        return #wow.messages("G")
    end
    eq(Rolled(function() end), 2)
    eq(Rolled(function() wow.message("Seren Vale", "RAID", "E", 201, "") end), 0, "called off")
    eq(Rolled(function() wow.message("Seren Vale", "RAID", "P", 201, "vote", 300, "ms") end), 0, "bids closed early")
    eq(Rolled(function() wow.message("Seren Vale", "RAID", "S", 202, BLADE, "roll", 30) end), 0, "a roll for something else")
    eq(Rolled(function()
        wow.message("Seren Vale", "RAID", "E", 201, "")
        wow.message("Seren Vale", "RAID", "S", 202, BLADE, "roll", 30)
    end), 0, "called off, then a roll")
    -- Not ended by another number, someone else's word, or a raider who doesn't run the loot.
    eq(Rolled(function()
        wow.message("Seren Vale", "RAID", "E", 200, "")
        wow.message("Doran Pike", "RAID", "E", 201, "")
        wow.message("Doran Pike", "RAID", "S", 202, BLADE, "roll", 30)
    end), 2)
    -- Out of the group, or its loot master is.
    eq(Rolled(function()
        table.remove(wow.group, 2)
        wow.fire("GROUP_ROSTER_UPDATE")
    end), 0)
    eq(Rolled(function(ns) ns.DropGear() end), 0, "the preview ending")
end)

test("the preview leaves no council item behind for our rolls to answer", function()
    local ns = start()
    Equip()
    wow.type("/nlc preview raider")
    wow.wait(60)
    wow.type("/nlc preview off")
    wow.raid({ SEREN })
    RandomRoll(1, 100)
    eq(#wow.messages("G"), 0)
end)

test("an item our client hasn't loaded is still sent, by its ID; the score is left for the council to find", function()
    raider()
    wow.unloaded[18502] = true
    starts("", "g")
    NoctisLootCouncilPopup.ms:Click()
    local b = wow.messages("B")[1]
    eq(b[7], "18501,18502")
    eq(b[8], "")
    -- A slot the game won't tell us about: nothing rather than "nothing worn".
    raider()
    wow.player.class, wow.player.talents = "WARLOCK", { 40, 11, 0 }
    wow.gear[1] = SHAWL -- would count, if the rest could be seen
    local ID = GetInventoryItemID
    GetInventoryItemID = function(unit, slot) if slot == 12 then return wow.SECRET end return ID(unit, slot) end
    wow.gear[12] = nil
    starts("", "gc")
    NoctisLootCouncilPopup.ms:Click()
    b = wow.messages("B")[1]
    eq(b[7], "")
    eq(b[8], "")
    eq(b[9], "1")
    eq(b[10], "")
    eq(b[11], "")
end)

test("what a raider's addon couldn't say is found by inspecting them", function()
    local ns = lootMaster(Bidder())
    ns.StartItem(18500, RING, "council")
    wow.message("Ilsa Marrow", "WHISPER", "B", ns.CouncilSession().sid, "ms", "", "", "", "", "", "1", "")
    wow.wait(4)
    local row = rowOf("Ilsa Marrow")
    eq(row.worn[1].id, 18501)
    eq(row.worn[2].id, 18502)
    eq(row.score:GetText(), ("%.1f"):format((58 + 63) / 16))
end)

test("a pass says nothing of what we wear", function()
    raider()
    starts("", "gc")
    NoctisLootCouncilPopup.pass:Click()
    local b = wow.messages("B")[1]
    eq(b[3], "pass")
    for i = 4, 11 do assert(b[i] == nil or b[i] == "", "field " .. i .. ": " .. tostring(b[i])) end
end)

test("an inspect that goes wrong is tried again, and the next in line has their turn", function()
    local ns = lootMaster(Bidder(), { "Odo", "Fenwick", rank = "Raider", class = "MAGE", gear = { [11] = BANDS[2] } })
    local Link, failed = GetInventoryItemLink, 0
    GetInventoryItemLink = function(unit, slot)
        if unit == "raid3" and failed < 1 then
            failed = failed + 1
            error("not now")
        end
        return Link(unit, slot)
    end
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.roll("Odo Fenwick", 30)
    wow.wait(6)
    eq(failed, 1)
    eq(#wow.errors, 1, "told like any other error")
    assert(wow.errors[1]:find("not now", 1, true))
    wow.errors = {}
    eq(rowOf("Ilsa Marrow").wears:GetText(), "-")
    eq(rowOf("Odo Fenwick").worn[1].id, 18502)
    wow.wait(8)
    eq(rowOf("Ilsa Marrow").worn[2].id, 18502)
end)

test("a raider the game hides: whether they're near or who they are doesn't stop the others", function()
    local ns = lootMaster(Bidder(), { "Odo", "Fenwick", rank = "Raider", class = "MAGE", gear = { [11] = BANDS[2] } })
    local GUID, Visible = UnitGUID, UnitIsVisible
    UnitIsVisible = function(unit) if unit == "raid3" then return wow.SECRET end return Visible(unit) end
    local hides = false
    UnitGUID = function(unit) if unit == "raid3" and hides then return wow.SECRET end return GUID(unit) end
    ns.StartItem(18500, RING, "council")
    wow.roll("Ilsa Marrow", 40)
    wow.roll("Odo Fenwick", 30)
    wow.wait(2.1)
    eq(wow.inspects[1], "Ilsa Marrow", "asked about all the same")
    hides = true -- by the time the game answers
    wow.wait(5)
    eq(rowOf("Odo Fenwick").worn[1].id, 18502)
    eq(rowOf("Ilsa Marrow").wears:GetText(), "-")
    hides = false
    wow.wait(10)
    eq(rowOf("Ilsa Marrow").worn[1].id, 18501)
end)
