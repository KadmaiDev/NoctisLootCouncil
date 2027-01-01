-- Draws the addon's windows without the game, to check a layout: loads the addon in the tests'
-- fake client, opens a /nlc preview view, and writes every frame's place, colour and text as JSON
-- for tools/render_windows.py to draw. From the addon folder:
--   luajit tools/render_windows.lua master 16 > frames.json
--   python tools/render_windows.py frames.json master.png
-- An approximation (its own fonts, no skins): good for spotting overlaps and misalignment, not
-- for judging the final look.
package.path = "tests/?.lua;" .. package.path
local wow = require("wow")
local view, seconds = arg[1] or "master", tonumber(arg[2]) or 16

local files = {}
for line in io.lines("NoctisLootCouncil.toc") do
    line = line:match("^%s*(.-)%s*$")
    if line ~= "" and not line:match("^#") then files[#files + 1] = line end
end
local ns = wow.load(files)
wow.login()
-- What the game knows about the sample items: names, icons and slots.
RAID_CLASS_COLORS = { WARRIOR = { colorStr = "ffc79c6e" }, PRIEST = { colorStr = "ffffffff" }, WARLOCK = { colorStr = "ff9482c9" },
    ROGUE = { colorStr = "fffff569" }, PALADIN = { colorStr = "fff58cba" }, SHAMAN = { colorStr = "ff0070de" }, MAGE = { colorStr = "ff69ccf0" },
    HUNTER = { colorStr = "ffabd473" } }
INVTYPE_CHEST, INVTYPE_HEAD, INVTYPE_WEAPON, INVTYPE_SHIELD, INVTYPE_FINGER, INVTYPE_WAIST = "Chest", "Head", "One-Hand", "Off Hand", "Finger", "Waist"
wow.equip = { [279486] = { "Armor", "Plate", "INVTYPE_CHEST" }, [279484] = { "Armor", "Cloth", "INVTYPE_HEAD" },
    [278555] = { "Weapon", "One-Handed Maces", "INVTYPE_WEAPON" }, [278658] = { "Armor", "Shields", "INVTYPE_SHIELD" },
    [278519] = { "Armor", "Miscellaneous", "INVTYPE_FINGER" }, [278426] = { "Armor", "Miscellaneous", "INVTYPE_FINGER" },
    [279517] = { "Armor", "Plate", "INVTYPE_WAIST" } }
wow.cache = { [15855] = { "Ring of Protection", 3 }, [10795] = { "Drakeclaw Band", 3 }, [13098] = { "Painweaver Band", 3 }, [19325] = { "Don Julio's Band", 4 },
    [12618] = { "Enchanted Thorium Breastplate", 3 }, [14624] = { "Deathbone Chestplate", 3 }, [11926] = { "Deathdealer Breastplate", 3 },
    [22302] = { "Ironweave Cowl", 3 }, [18727] = { "Crimson Felt Hat", 3 }, [10041] = { "Dreamweave Circlet", 3 } }
wow.gear[5] = wow.link(11926, "Deathdealer Breastplate", 3)
wow.gear[11], wow.gear[12] = wow.link(15855, "Ring of Protection", 3), wow.link(13098, "Painweaver Band", 3)

local steps = {}
for step in (arg[3] or ""):gmatch("[^,]+") do steps[#steps + 1] = step end
wow.type("/nlc preview " .. view)
wow.wait(seconds)
-- Extra steps: "council" starts the breastplate's council from the loot master's window, a
-- number waits that many seconds, "vote" ticks a reason.
for _, step in ipairs(steps) do
    if tonumber(step) then
        wow.wait(tonumber(step))
    elseif step == "council" then
        if ns.CurrentRoll() then wow.type("/nlc cancel") end
        ns.StartItem(279486, ns.db.items[279486].link, "council")
    elseif step == "multivote" then -- the council may vote for several (before "council")
        ns.db.multiVote = true
    elseif step == "councilall" then -- every item to the council but those marked as roll items
        wow.type("/nlc councilall on")
    elseif step == "votetwo" then -- we vote for the first two candidates
        ns.SetVoteReason("fit", true)
        for i, key in ipairs(ns.CouncilPool(ns.CouncilSession())) do
            if i <= 2 then ns.ToggleVote(key) end
        end
    elseif step == "pick" then -- the loot master's window: who disenchants
        NoctisLootCouncilLoot.disenchanter:Click()
    elseif step == "won" then -- the raider's pop-up again, having won a main-spec item tonight
        local me = ns.PlayerName()
        ns.db.log[#ns.db.log + 1] = { id = 279517, link = wow.link(279517, "Girdle of the Fallen Crusader", 4), who = me,
            how = "ms", at = time() - 600 }
        ns.Receive(ns.PreviewMember(ns.NameKey("Seren Vale")), "S", ns.NewSession(), wow.link(278555, "Hammer of the Vigil", 4), "roll", 30, "2")
    elseif step == "open" then -- an open roll's pop-up
        ns.Receive(ns.PreviewMember(ns.NameKey("Seren Vale")), "S", ns.NewSession(), wow.link(278555, "Hammer of the Vigil", 4), "roll", 30, "open")
    elseif step == "two" then -- a roll's pop-up for two of the item
        ns.Receive(ns.PreviewMember(ns.NameKey("Seren Vale")), "S", ns.NewSession(), wow.link(278555, "Hammer of the Vigil", 4), "roll", 30, "2", 2)
    elseif step == "copies" then -- several of the same item in one roll, the belt's two running
        ns.db.rollCopies = true
        if ns.CurrentRoll() then wow.type("/nlc cancel") end
        ns.StartItem(279517, wow.link(279517, "Frost Giant Belt", 4), "roll")
    elseif step == "raid40" then -- 40 in the raid (after "raid")
        for i = #wow.group + 1, 40 do wow.group[i] = { "Raider" .. i, "Of The Hold", rank = "Raider", class = "MAGE", guild = "Noctis" } end
        wow.fire("GROUP_ROSTER_UPDATE")
    elseif step == "break" then -- another's break on our screen, a while in (after "raid")
        wow.type("/nlc break on")
        wow.group[2].leader = true
        wow.fire("CHAT_MSG_ADDON", "D5", "\t1\tBT\t600", "RAID", wow.group[2][1] .. " " .. wow.group[2][2])
        wow.wait(201)
    elseif step == "raidloot" or step == "seenby" then -- a raid of someone else's (or ours), two of a boss's bodies opened by others
        wow.player.class, wow.player.talents = "PRIEST", { 0, 0, 51 }
        local people = { { "Seren", "Vale", class = "PRIEST", leader = step == "raidloot" }, { "Moogorn", "Bullring", class = "WARRIOR" }, { "Bengee", "Lionheart", class = "DRUID" } }
        wow.leader = step == "seenby"
        wow.raid(people)
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.kill(3347, "Council of Thorns")
        local DAGGER = wow.link(279484, "Shawl of the Seventh Vision", 4) -- just below the best for Shadow
        for id = 270000, 290000 do -- one that's best for Shadow, under the dagger's name
            if (ns.BIS_ITEMS[id] or ""):find("%f[%d]16b") then DAGGER = wow.link(id, "Astralthorn Dagger", 4) break end
        end
        ns.db.dePrompted = time()
        local GLOVES, BOOTS = wow.link(18000, "Gloves of Flourishing Grace", 4), wow.link(18001, "Footpads of the Sisterhood", 4)
        local function Report(who, link, body, n) wow.message(who, "RAID", "D", 3347, body, n or 1, 0, link, "Council of Thorns") end
        if step == "seenby" then
            wow.open({ { BOOTS, 4, wow.npc(250085) }, { GLOVES, 4, wow.npc(250085) } })
            ns.LogAward({ id = 18001, link = BOOTS, who = "Bengee Lionheart", how = "ms", roll = 88 }, nil, ns.OpenDrop(18001))
            Report("Moogorn Bullring", DAGGER, "n250083")
            ns.StartItem(18000, GLOVES, "roll")
            wow.wait(12)
        else
            Report("Seren Vale", BOOTS, "n250085", 2)
            Report("Seren Vale", GLOVES, "n250085")
            Report("Moogorn Bullring", DAGGER, "n250083")
            wow.message("Seren Vale", "RAID", "LA", "Noctis", 18001, BOOTS, "Bengee Lionheart", "DRUID", time(), "ms", 88, "", "", "", "", "", "", "Seren Vale")
            wow.message("Seren Vale", "RAID", "S", 7, GLOVES, "roll", 30, "2")
            ns.PopupClose()
            wow.wait(12)
        end
    elseif step == "bisroll" then -- the pop-up for something recommended for us that we don't have (after "raidloot")
        wow.message("Seren Vale", "RAID", "E", 7, "Moogorn Bullring", 18000, time())
        for _, d in ipairs(ns.tonight) do
            if d.link:find("Astralthorn", 1, true) then wow.message("Seren Vale", "RAID", "S", 8, d.link, "roll", 30, "2") end
        end
        wow.wait(6)
    elseif step == "ownlist" then -- the settings with a council list of our own
        wow.type("/nlc councillors Seren Vale")
    elseif step == "openroll" then -- the loot master's window with an open roll running
        if ns.CurrentRoll() then wow.type("/nlc cancel") end
        ns.StartItem(278555, wow.link(278555, "Hammer of the Vigil", 4), "open")
    elseif step == "looter" or step == "looterpick" or step == "threshold" then -- a real raid of ours to lead: its master looter, picking one, or the loot threshold
        wow.leader, wow.masterLooter = true, step ~= "looterpick" and { raid = 4 } or nil
        ns.db.disenchanter = "Vespera Ashward"
        ns.ShowLootWindow("drops")
        if step == "looterpick" then NoctisLootCouncilLoot.looter:Click() end
        if step == "threshold" then NoctisLootCouncilLoot.threshold:Click() end
    elseif step == "looterask" then -- the party the leader has just made a raid
        wow.leader, wow.inRaid = true, false
        wow.fire("PLAYER_ENTERING_WORLD", true, false)
        wow.wait(11)
        wow.inRaid = true
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.wait(1)
    elseif step == "raidcheck" then -- the raid's buffs, some missing
        local F, M, W = { "Power Word: Fortitude", 1, 1500, 1800 }, { "Mark of the Wild", 2, 1500, 1800 }, { "Well Fed", 3, 700, 900 }
        local K, E, I = { "Blessing of Kings", 4, 200, 300 }, { "Elixir of the Mongoose", 17538, 130, 3600 }, { "Arcane Intellect", 5, 1500, 1800 }
        wow.player.buffs = { F, M, W, K, E, I }
        wow.group[2].buffs, wow.group[3].buffs = { F, K, W, I }, { M, { "Flask of the Titans", 17626, 5000, 7200 } }
        wow.group[4].buffs, wow.group[5].buffs, wow.group[6].offline = { F, M, K, I }, { M }, true
        wow.group[#wow.group + 1] = { "Aldric", "Stone", class = "PALADIN", buffs = { F, M, K, W, E } }
        wow.group[#wow.group + 1] = { "Pam", "Oakes", class = "PALADIN", buffs = { F, M, K, W, E } }
        wow.group[#wow.group + 1] = { "Rolf", "Ember", class = "ROGUE", buffs = { F } }
        wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@333333333", "RAID", "Aldric Stone")
        wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@221222111", "RAID", "Pam Oakes")
        wow.type("/nlc raidcheck")
    elseif step == "raidcheck20" or step == "raidcheck20bad" then -- 20 people: a usual night, or hardly anyone ready
        local bad = step == "raidcheck20bad"
        local F, M, W = { "Prayer of Fortitude", 1, 1500, 1800 }, { "Gift of the Wild", 2, 1500, 1800 }, { "Well Fed", 3, 700, 900 }
        local K, V, E, I = { "Blessing of Kings", 4, 700, 900 }, { "Blessing of Wisdom", 7, 700, 900 }, { "Elixir of the Mongoose", 17538, 3000, 3600 }, { "Arcane Brilliance", 5, 1500, 1800 }
        local people = {}
        for i, who in ipairs({ "Seren Vale PRIEST", "Odo Fenwick MAGE", "Doran Pike WARRIOR", "Ilsa Marrow WARLOCK", "Corvin Dusk ROGUE",
            "Bran Holloway PALADIN", "Mira Thornfield SHAMAN", "Tobin Ashgrove WARRIOR", "Vespera Ashward MAGE", "Aldric Stone PALADIN",
            "Hesper Quill PRIEST", "Rolf Ember ROGUE", "Wren Hollowell DRUID", "Garrick Thane WARRIOR", "Lysa Brightwater HUNTER",
            "Percival Oakes WARLOCK", "Nadia Frostmere MAGE", "Jorah Blackwood HUNTER", "Tamsin Redfern SHAMAN" }) do
            local first, last, class = who:match("(%S+) (%S+) (%S+)")
            local melee = class == "WARRIOR" or class == "ROGUE" or class == "HUNTER"
            local buffs = {}
            local function Has(b, lacks) if (bad and i % 4 == 0) or (not bad and not lacks) then buffs[#buffs + 1] = b end end
            Has(F, i == 7) Has(M, i == 12 or i == 18) Has(W, i == 5 or i == 14 or i == 16) Has(({ E, { "Flask of the Titans", 17626, 5000, 7200 }, { "Supreme Power", 17628, 5000, 7200 }, { "Greater Agility", 11334, 2000, 3600 } })[i % 4 + 1], i == 4 or i == 12)
            if i == 7 and not bad then Has({ "Greater Armor", 11348, 2000, 3600 }) end
            Has(I, i == 11)
            Has(melee and K or V, i == 15)
            people[i] = { first, last, class = class, buffs = buffs }
        end
        wow.player.buffs = bad and {} or { F, M, W, K, E, I }
        wow.durability = { [1] = { 84, 100 } }
        wow.raid(people)
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@330003000", "RAID", "Bran Holloway")
        wow.fire("CHAT_MSG_ADDON", "PLPWR", "SELF nn@001110111", "RAID", "Aldric Stone")
        wow.type("/nlc raidcheck")
        for i, m in ipairs(people) do
            local told = (bad and i <= 14) or (not bad and i ~= 9 and i ~= 17)
            local worn = bad and ("%d,%d"):format(12 + i * 2, i % 5 == 0 and 1 or 0) or i == 3 and "23,1" or i == 12 and "44,0" or "82,0"
            if told then wow.fire("CHAT_MSG_ADDON", "LibDRBLT", worn, "RAID", m[1] .. " " .. m[2]) end
        end
        wow.wait(2)
    elseif step:match("^hover:") then -- the raid check's line of that name under the mouse, its tooltip drawn as a panel
        for _, f in ipairs(wow.frames) do
            if f.label and f.tell and f:IsVisible() and f.label:GetText() == step:sub(7) then
                f:Run("OnEnter")
                local lines = GameTooltip.tipLines
                local p = ns.Panel(UIParent)
                p:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 0) -- the game keeps a tooltip on the screen itself
                p:SetSize(330, #lines * 14 + 16)
                for i, l in ipairs(lines) do
                    local left = ns.Label(p, "GameFontHighlightSmall")
                    left:SetPoint("TOPLEFT", p, "TOPLEFT", 10, 6 - i * 14)
                    left:SetWidth(120)
                    left:SetText(l[1])
                    if l[2] then
                        local right = ns.Label(p, "GameFontHighlightSmall", ns.C.dim)
                        right:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, 6 - i * 14)
                        right:SetWidth(200)
                        right:SetJustifyH("RIGHT")
                        right:SetText(l[2])
                    end
                end
                break
            end
        end
    elseif step == "endpreview" then
        wow.type("/nlc preview off")
    elseif step == "raid" then -- a real raid, and officer notes with [LC]
        local people = { { "Seren", "Vale", class = "PRIEST" }, { "Doran", "Pike", class = "WARRIOR" },
            { "Vespera", "Ashward", class = "MAGE" }, { "Bran", "Holloway", class = "WARLOCK" }, { "Ilsa", "Marrow", class = "DRUID" } }
        wow.raid(people)
        wow.roster = { { name = "Seren Vale", officerNote = "[LC]" }, { name = "Doran Pike", officerNote = "[LC] tank" },
            { name = "Kadmai Moonwhisper", officerNote = "[LC]" }, { name = "Aldric Stone", officerNote = "[LC]" },
            { name = "Vespera Ashward", officerNote = "Raid leader" }, { name = "Bran Holloway", officerNote = "" } }
        wow.fire("GROUP_ROSTER_UPDATE")
        wow.fire("GUILD_ROSTER_UPDATE")
    elseif step == "raider" then -- not an officer, not running the loot
        wow.player.officer = false
        wow.player.rank = "Raider"
    elseif step:match("^deprompt") then -- the loot master asked who disenchants, last time's set
        ns.db.disenchanter = step:match("^deprompt:(.+)$") or "Vespera Ashward"
        ns.AskDisenchanter()
    elseif step == "log" then -- the loot log of a raid we lead, with a council's award, a long bid and a disenchant
        wow.leader = true
        local at = time()
        for i, e in ipairs({
            { id = 16805, link = "|cnIQ4:|Hitem:16805::::::::60::::::::::|h[Felheart Boots]|h|r", who = "Vespera Ashward", class = "WARLOCK", how = "ms", roll = 88 },
            { id = 16866, link = "|cnIQ4:|Hitem:16866::::::::60::::::::::|h[Helm of Might]|h|r", who = "Bran Holloway", class = "MAGE", how = "de" },
            { id = 18000, link = "|cnIQ4:|Hitem:18000::::::::60::::::::::|h[Corrupted Chestguard of the Warden]|h|r", who = "Ilsa Marrow", class = "DRUID", how = "council",
                note = 'council vote, 3 of 4: biggest upgrade, less loot so far; bid: Long-term upgrade, Big upgrade "first upgrade in weeks, would be used every raid"' },
            { id = 16805, link = "|cnIQ4:|Hitem:16805::::::::60::::::::::|h[Felheart Boots]|h|r", who = "Doran Pike", class = "WARRIOR", how = "ms", note = "changed by the loot master, was Vespera Ashward" },
        }) do
            e.at = at + i
            ns.db.log[#ns.db.log + 1] = e
        end
        ns.ShowLootWindow("log")
    elseif step == "winner" then -- who gets the newest award instead (after "log")
        for _, f in ipairs(wow.frames) do
            if f.award and f:IsVisible() then f.change:Click() break end
        end
    elseif step:match("^options:") then
        ns.ShowOptions(step:sub(9))
    elseif step:match("^click:") then -- a shown button of the settings window, by its text
        for _, f in ipairs(wow.frames) do
            if f.kind == "Button" and f:IsVisible() and f:GetText() == step:sub(7) then f:Click() break end
        end
    elseif step == "closepopup" then
        ns.PopupClose()
    elseif step:match("^hide:") then
        local f = _G[step:sub(6)]
        if f then f:Hide() end
    elseif step:match("^tick:") then
        local n = 0
        for _, f in ipairs(wow.frames) do
            if f.kind == "CheckButton" and f:IsVisible() then
                n = n + 1
                if step:sub(6):find(tostring(n), 1, true) then f:SetChecked(true) end
            end
        end
    end
end

local ids = {}
for i, f in ipairs(wow.frames) do ids[f] = i end
local function str(s)
    return '"' .. tostring(s):gsub('[%c"\\]', function(c) return ("\\u%04x"):format(c:byte()) end) .. '"'
end
local function list(t)
    local out = {}
    for i, v in ipairs(t) do out[i] = tostring(v) end
    return "[" .. table.concat(out, ",") .. "]"
end
local out = {}
for i, f in ipairs(wow.frames) do
    local parts = { '"id":' .. i, '"kind":' .. str(f.kind), '"shown":' .. tostring(f.shown and true or false) }
    if f.parent and ids[f.parent] then parts[#parts + 1] = '"parent":' .. ids[f.parent] end
    if f.name then parts[#parts + 1] = '"name":' .. str(f.name) end
    if f.width then parts[#parts + 1] = '"w":' .. f.width end
    if f.height then parts[#parts + 1] = '"h":' .. f.height end
    if f.text ~= nil and type(f.text) ~= "table" then parts[#parts + 1] = '"text":' .. str(f.text) end
    if f.template then parts[#parts + 1] = '"template":' .. str(f.template) end
    if f.fontSize then parts[#parts + 1] = '"size":' .. f.fontSize end
    if f.layer then parts[#parts + 1] = '"layer":' .. str(f.layer) end
    if f.sublevel then parts[#parts + 1] = '"sub":' .. f.sublevel end
    if f.justify then parts[#parts + 1] = '"justify":' .. str(f.justify) end
    if f.wrap == false then parts[#parts + 1] = '"nowrap":true' end
    if f.alpha then parts[#parts + 1] = '"alpha":' .. f.alpha end
    if f.disabled then parts[#parts + 1] = '"disabled":true' end
    if f.texture ~= nil then parts[#parts + 1] = '"texture":' .. str(f.texture) end
    for _, key in ipairs({ "colour", "vertex", "textColour" }) do
        if f[key] then parts[#parts + 1] = '"' .. key .. '":' .. list(f[key]) end
    end
    if f.points then
        local pts = {}
        for _, p in ipairs(f.points) do
            local rel = p[2] and ids[p[2]] or (p.parent or p[2] == nil) and "null" or "null"
            pts[#pts + 1] = "[" .. str(p[1]) .. "," .. rel .. "," .. str(p[3]) .. "," .. p[4] .. "," .. p[5] .. "]"
        end
        parts[#parts + 1] = '"points":[' .. table.concat(pts, ",") .. "]"
    end
    out[#out + 1] = "{" .. table.concat(parts, ",") .. "}"
end
io.write("[" .. table.concat(out, ",\n") .. "]\n")
