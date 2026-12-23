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
wow.cache = { [12618] = { "Enchanted Thorium Breastplate", 3 }, [14624] = { "Deathbone Chestplate", 3 }, [11926] = { "Deathdealer Breastplate", 3 },
    [22302] = { "Ironweave Cowl", 3 }, [18727] = { "Crimson Felt Hat", 3 }, [10041] = { "Dreamweave Circlet", 3 } }
wow.gear[5] = wow.link(11926, "Deathdealer Breastplate", 3)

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
    elseif step == "pick" then -- the loot master's window: who disenchants
        NoctisLootCouncilLoot.disenchanter:Click()
    elseif step == "won" then -- the raider's pop-up again, having won a main-spec item tonight
        local me = ns.PlayerName()
        ns.db.log[#ns.db.log + 1] = { id = 279517, link = wow.link(279517, "Girdle of the Fallen Crusader", 4), who = me,
            how = "ms", at = time() - 600 }
        ns.Receive(ns.PreviewMember(ns.NameKey("Seren Vale")), "S", ns.NewSession(), wow.link(278555, "Hammer of the Vigil", 4), "roll", 30, "2")
    elseif step == "looter" or step == "looterpick" then -- a real raid of ours to lead: its master looter, or picking one
        wow.leader, wow.masterLooter = true, step == "looter" and { raid = 4 } or nil
        ns.db.disenchanter = "Vespera Ashward"
        ns.ShowLootWindow("drops")
        if step == "looterpick" then NoctisLootCouncilLoot.looter:Click() end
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
