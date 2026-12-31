-- A small fake of the WoW: Forever client API, just enough to load Noctis Loot Council outside
-- the game: frames and events, slash commands, the instance, the loot window, loot chat and
-- roll windows. It encodes what we believe the client does; Forever's raids can't be checked
-- until launch, so every assumption here is one to confirm in game.
local M = {}
M.errors = {} -- errors handlers raised, cleared by whoever reads them

local KNOWN_EVENTS = {
    ADDON_LOADED = true, PLAYER_LOGIN = true, ENCOUNTER_END = true, BOSS_KILL = true,
    LOOT_READY = true, LOOT_OPENED = true, CHAT_MSG_LOOT = true, START_LOOT_ROLL = true,
    ENCOUNTER_LOOT_RECEIVED = true, CHAT_MSG_SYSTEM = true, GET_ITEM_INFO_RECEIVED = true, BAG_UPDATE_DELAYED = true,
    CHAT_MSG_ADDON = true, PLAYER_ENTERING_WORLD = true, TRAIT_CONFIG_UPDATED = true,
    ACTIVE_TALENT_GROUP_CHANGED = true, PLAYER_TALENT_UPDATE = true,
    GUILD_ROSTER_UPDATE = true, PLAYER_GUILD_UPDATE = true, GROUP_ROSTER_UPDATE = true, PARTY_LEADER_CHANGED = true, ENCOUNTER_START = true, LOOT_CLOSED = true,
    PARTY_LOOT_METHOD_CHANGED = true, PLAYER_REGEN_ENABLED = true, READY_CHECK = true, CHAT_MSG_WHISPER = true,
    ADDON_ACTION_BLOCKED = true, INSPECT_READY = true, CHAT_MSG_ADDON_LOGGED = true,
    INSTANCE_ENCOUNTER_ENGAGE_UNIT = true,
}

-- A secret value: issecretvalue says so, and using it the ways the game forbids throws.
local function forbidden() error("attempt to use a secret value", 2) end
M.SECRET = setmetatable({}, { __index = forbidden, __eq = forbidden, __lt = forbidden, __le = forbidden,
    __concat = forbidden, __len = forbidden, __call = forbidden })

-- An item link as the client makes one. quality picks the colour.
local HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000" }
function M.link(id, name, quality)
    return ("|cff%s|Hitem:%d::::::::60:::::::::|h[%s]|h|r"):format(HEX[quality or 4], id, name)
end

-- A creature GUID for an NPC ID (the spawn part is made unique per call).
local spawn = 0
function M.npc(npcID)
    spawn = spawn + 1
    return ("Creature-0-4170-409-12345-%d-%010X"):format(npcID, spawn)
end
function M.object(objectID)
    spawn = spawn + 1
    return ("GameObject-0-4170-409-12345-%d-%010X"):format(objectID, spawn)
end

function M.load(files, addonName)
    NoctisLootCouncilRunning, NoctisLootCouncilNS, NoctisLootCouncilDB = nil, nil, M.saved
    M.saved = nil
    for k in pairs(_G) do
        if type(k) == "string" and k:find("^SLASH_") then _G[k] = nil end
    end
    for _, f in ipairs(M.frames or {}) do -- the last load's named frames
        if f.name then _G[f.name] = nil end
    end
    M.frames, M.printed, M.now, M.clock = {}, {}, 0, 1790000000
    M.instance = { "Molten Core", "raid", 9, "40 Player", 40, 0, false, 409 }
    M.loot = {}      -- the open loot window: { { link, quality, guid } or { money = true } }
    M.rolls = {}     -- [rollID] = { link, quality }
    M.qualities = {} -- [itemID] = quality the item cache knows (nil = not cached)
    M.cache = {}     -- [itemID] = { name, quality }: items the client has loaded (GetItemInfo answers)
    M.requested = {} -- item IDs the addon asked the client to load
    M.player = { "Kadmai", "Moonwhisper", guild = "Noctis", rank = "Officer", class = "HUNTER" }
    M.group = {}     -- the group, the player first (raid1 / player, then raid2 / party1, ...); empty = solo
    M.inRaid, M.instanceGroup = false, nil
    M.timers = {}    -- { at, fn }, run by M.wait
    M.sent = {}      -- chat lines the addon sent: { text, chatType }
    M.lockdown = false

    wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    print = function(msg) M.printed[#M.printed + 1] = msg end
    -- An error in an event or message handler is caught by the addon's xpcall, as in the game,
    -- but kept here, so the test that caused it fails (tests/run.lua, the realm's client).
    geterrorhandler = function() return function(err) M.errors[#M.errors + 1] = debug.traceback(tostring(err), 2) end end
    issecretvalue = function(x) return x == nil and false or rawequal(x, M.SECRET) end
    GetTime = function() return M.now end
    -- Buffs: { name, id, seconds left, seconds it lasts } on a group member's table (`buffs`), who may
    -- also be `offline`, `dead` or `far`. In a fight (M.combat) reading them throws, as on Forever.
    -- M.hiddenReads counts those tries, since the addon catches the error.
    M.combat, M.hiddenReads = nil, 0
    InCombatLockdown = nil
    C_Secrets = { ShouldAurasBeSecret = function() return M.combat == true end }
    time = function() return M.clock + math.floor(M.now) end
    local function Unit(unit)
        if unit == "player" then return M.player end
        local kind, i = unit:match("^(%a+)(%d+)$")
        i = tonumber(i)
        if kind == "raid" and M.inRaid then return M.group[i] end
        if kind == "party" and not M.inRaid then return M.group[i + 1] end
    end
    UnitIsConnected = function(unit) local u = Unit(unit) return u ~= nil and not u.offline end
    UnitIsDeadOrGhost = function(unit) local u = Unit(unit) return u ~= nil and u.dead == true end
    UnitIsVisible = function(unit) local u = Unit(unit) return u ~= nil and not u.far and not u.offline end
    C_UnitAuras = { GetAuraDataByIndex = function(unit, i, filter)
        if M.combat then M.hiddenReads = M.hiddenReads + 1 error("Auras cannot be accessed when secret while tainted") end
        local u = Unit(unit)
        local b = u and filter == "HELPFUL" and u.buffs and u.buffs[i]
        if not b then return nil end
        return { name = b[1], spellId = b[2] or 1, expirationTime = b[3] and M.now + b[3] or 0, duration = b[4] or b[3] or 0 }
    end }
    UnitName = function(unit)
        local u = Unit(unit)
        if u then return u[1], u[2] end
    end
    UnitClass = function(unit)
        local u = Unit(unit)
        if u and u.class then return u.class:sub(1, 1) .. u.class:sub(2):lower(), u.class, 1 end
    end
    date = os.date
    NoctisLootDecisions = nil
    SimpleLootCouncil = nil -- another loot addon's global; 19_other_councils.lua sets it
    M.focus = nil -- the edit box with the keyboard
    -- The 4th value is the guild's realm, nil when it's the player's own (as in retail).
    GetGuildInfo = function(unit)
        local u = Unit(unit)
        if u and u.guild then return u.guild, u.rank, 1, u.guildRealm end
    end
    M.realm = "Forever"
    GetRealmName = function() return M.realm end
    -- The .toc's fields, as the game read them at start (M.version: another version for a test).
    C_AddOns = { GetAddOnMetadata = function(name, field)
        if field == "Version" and M.version then return M.version end
        local toc = io.open(name .. ".toc") or io.open("NoctisLootCouncil.toc")
        local text = toc and toc:read("*a") or ""
        if toc then toc:close() end
        return text:match("## " .. field .. ":%s*([^\r\n]+)")
    end }
    IsInGuild = function() return M.player.guild ~= nil end
    -- The guild's ranks, highest first (M.ranks).
    M.ranks = { "Guild Master", "Officer", "Officer Alt", "Raider", "Member", "Alt", "Trial" }
    GuildControlGetNumRanks = function() return M.player.guild and #M.ranks or 0 end
    GuildControlGetRankName = function(i) return M.player.guild and M.ranks[i] or "" end
    -- The guild roster as the client last heard it from the server: { name = "First Last",
    -- level, class = "DRUID", rank = "Raider", online = true|nil, note, officerNote }. The addon
    -- asks for a fresh one with C_GuildInfo.GuildRoster (counted in M.rosterRequests);
    -- M.rosterArrives() is the server's answer.
    M.roster, M.rosterRequests = {}, 0
    GetNumGuildMembers = function()
        if not M.player.guild then return 0, 0 end
        local online = 0
        for _, m in ipairs(M.roster) do if m.online then online = online + 1 end end
        return #M.roster, online
    end
    -- name, rankName, rankIndex, level, class (localised), zone, note, officer note, online,
    -- status, class file name, achievement points, achievement rank, mobile, can Scroll of
    -- Resurrection, reputation, GUID: retail's order, unchecked on Forever.
    GetGuildRosterInfo = function(i)
        local m = M.player.guild and M.roster[i]
        if not m then return nil end
        local class = m.class and (m.class:sub(1, 1) .. m.class:sub(2):lower())
        return m.name, m.rank or "Member", m.rankIndex or 3, m.level, class, "Orgrimmar", m.note or "", m.officerNote or "",
            m.online or false, 0, m.class, 0, 0, false, false, 4, m.guid or ("Player-4170-" .. i)
    end
    -- Officer: what the guild's rank permissions say (M.player.officer; else rank "Officer" or
    -- "Guild Master"); a character outside a guild isn't one.
    local function Officer()
        if not M.player.guild then return false end
        if M.player.officer ~= nil then return M.player.officer end
        return M.player.rank == "Officer" or M.player.rank == "Guild Master"
    end
    C_GuildInfo = { GuildRoster = function() M.rosterRequests = M.rosterRequests + 1 end,
        IsGuildOfficer = Officer, CanViewOfficerNote = Officer }
    M.leader = false
    -- Others lead or assist with leader = true or assist = true on their member table.
    UnitIsGroupLeader = function(unit)
        if unit == "player" then return M.leader end
        local u = Unit(unit)
        return u and u.leader or false
    end
    UnitIsGroupAssistant = function(unit)
        local u = Unit(unit)
        return u and u.assist or false
    end
    IsInRaid = function() return M.inRaid end
    -- category 2 = a group the game made for an instance (M.instanceGroup), whose chat is INSTANCE_CHAT
    IsInGroup = function(category) return #M.group > 0 and (category ~= 2 or M.instanceGroup == true) end
    GetNumGroupMembers = function() return #M.group end
    C_Timer = { After = function(seconds, fn) M.timers[#M.timers + 1] = { at = M.now + seconds, fn = fn } end }
    C_ChatInfo = {
        InChatMessagingLockdown = function() return M.lockdown end,
        IsLoggingCombat = function() return M.logging, M.cvars.advancedCombatLogging == "1" end,
        SendChatMessage = function(text, chatType)
            assert(#text <= 255, "chat line over 255 characters")
            M.sent[#M.sent + 1] = { text, chatType }
        end,
        RegisterAddonMessagePrefix = function(prefix) assert(#prefix <= 16) return 0 end,
        -- Recorded; raid, party and guild messages come back to the sender, as in the game.
        -- M.addonResult (else 0, success) is what the game answers; M.whisperFails makes
        -- whispers fail (the name format a whisper wants on Forever isn't known).
        SendAddonMessage = function(prefix, text, channel, target)
            assert(#text <= 255, "addon message over 255 bytes")
            if M.addonResult and M.addonResult ~= 0 then return M.addonResult end
            if channel == "WHISPER" and M.whisperFails then return 9 end
            M.addon[#M.addon + 1] = { prefix = prefix, text = text, channel = channel, target = target }
            if channel == "RAID" or channel == "PARTY" or channel == "GUILD" then
                M.fire("CHAT_MSG_ADDON", prefix, text, channel, M.player[1] .. " " .. M.player[2], "", 0, 0, "", 0)
            end
            return 0
        end,
        -- The same, kept by the server and heard as an event of its own.
        SendAddonMessageLogged = function(prefix, text, channel)
            assert(#text <= 255, "addon message over 255 bytes")
            if M.addonResult and M.addonResult ~= 0 then return M.addonResult end
            M.addon[#M.addon + 1] = { prefix = prefix, text = text, channel = channel, logged = true }
            M.fire("CHAT_MSG_ADDON_LOGGED", prefix, text, channel, M.player[1] .. " " .. M.player[2], "", 0, 0, "", 0)
            return 0
        end,
    }
    -- The server's clock (M.gameTime), and whether a boss is being fought (M.encounter).
    M.gameTime, M.encounter = { 21, 30 }, false
    GetGameTime = function() return M.gameTime[1], M.gameTime[2] end
    IsEncounterInProgress = function() return M.encounter end
    -- Boss mods and Fojji's addon, which 28_break.lua turns on.
    DBM, BigWigsLoader, FojjiCore, ForeverAurasSaved = nil, nil, nil, nil
    -- The combat log: M.logging, the settings and how often it was started or stopped. M.loggingBlocked: the game refuses.
    M.logging, M.logSwitched, M.loggingBlocked, M.cvars = false, 0, nil, { advancedCombatLogging = "0" }
    LoggingCombat = function(on)
        if on ~= nil and not M.loggingBlocked and on ~= M.logging then M.logging, M.logSwitched = on, M.logSwitched + 1 end
        return M.logging
    end
    SetCVar = function(name, value) if not M.loggingBlocked then M.cvars[name] = tostring(value) end end
    M.addon = {}       -- addon messages sent: { prefix, text, channel, target }
    M.addonResult, M.whisperFails = nil, nil
    M.nextRoll = 50    -- what RandomRoll rolls
    M.rolled = nil     -- the last RandomRoll's { low, high }
    RandomRoll = function(low, high)
        M.rolled = { low, high }
        M.fire("CHAT_MSG_SYSTEM", RANDOM_ROLL_RESULT:format(M.player[1] .. " " .. M.player[2], M.nextRoll, low, high))
    end
    M.sounds = {}      -- sounds played: { id, channel }
    SOUNDKIT = { ALARM_CLOCK_WARNING_3 = 12889, READY_CHECK = 8960, RAID_WARNING = 8959 }
    PlaySound = function(id, channel) M.sounds[#M.sounds + 1] = { id, channel } end
    M.gear = {}        -- [slot] = item link the player wears
    M.stats = {}       -- [itemID] = { ITEM_MOD_..._SHORT = value }
    -- [slot] = { left, whole }: how worn the player's gear is.
    M.durability = {}
    GetInventoryItemDurability = function(slot)
        local d = M.durability[slot]
        if d then return d[1], d[2] end
    end
    -- Anyone else's gear (`gear` on their member table) can be read only once the game has it: after
    -- NotifyInspect and INSPECT_READY, and until someone else is inspected. M.unloaded: links the
    -- client hasn't loaded yet, by item ID. M.inspects: the names asked about. `far`: out of reach;
    -- `shy`: the game never answers.
    M.inspects, M.inspected, M.unloaded, M.levels = {}, nil, {}, {}
    -- M.bosses: the GUIDs behind the boss frames, "boss1" on.
    M.bosses = {}
    UnitGUID = function(unit)
        local boss = tostring(unit):match("^boss(%d)$")
        if boss then return M.bosses[tonumber(boss)] end
        local u = Unit(unit)
        return u and ("Player-4170-" .. u[1] .. u[2])
    end
    local function GearOf(unit)
        if unit == "player" then return M.gear end
        local u = Unit(unit)
        return u and M.inspected == UnitGUID(unit) and u.gear or {}
    end
    GetInventoryItemID = function(unit, slot)
        local link = GearOf(unit)[slot]
        return link and tonumber(link:match("item:(%d+)"))
    end
    GetInventoryItemLink = function(unit, slot)
        if not M.unloaded[GetInventoryItemID(unit, slot)] then return GearOf(unit)[slot] end
    end
    CanInspect = function(unit) local u = Unit(unit) return u ~= nil and not u.far and not u.offline end
    NotifyInspect = function(unit)
        local u, guid = Unit(unit), UnitGUID(unit)
        M.inspects[#M.inspects + 1] = u[1] .. " " .. u[2]
        if u.shy then return end
        C_Timer.After(0.3, function()
            M.inspected = guid
            M.fire("INSPECT_READY", guid)
        end)
    end
    -- Talents: points in each tab, { 31, 20, 0 }, on the player's or a member's table. One node a
    -- tab, its column saying which, as on Forever.
    -- With a second spec (player.secondary), the game lists that one first; player.group is the active one.
    local function TalentsOf(config)
        if config == 7 then return M.player.talents end
        if config == 8 then return M.player.secondary end
        for _, u in ipairs(M.group) do
            if config == -1 and M.inspected == "Player-4170-" .. u[1] .. u[2] then return u.talents end
        end
    end
    C_Traits = {
        GetConfigsByType = function(kind) return kind == 4 and M.player.talents and (M.player.secondary and { 8, 7 } or { 7 }) or {} end,
        GetConfigInfo = function(config) return TalentsOf(config) and { treeIDs = { 1100 } } or nil end,
        GetTreeNodes = function() return { 1, 2, 3 } end,
        GetNodeInfo = function(config, node)
            return { ID = node, posX = 600 + (node - 1) * 2800, currentRank = TalentsOf(config)[node], ranksPurchased = 0 }
        end,
        HasValidInspectData = function() return M.inspected ~= nil and TalentsOf(-1) ~= nil end,
    }
    C_SpecializationInfo = {
        GetActiveSpecGroup = function() return M.player.group or 1 end,
        GetCombatConfigIDForSpecGroup = function(group)
            if group == 1 then return M.player.talents and 7 end
            return M.player.secondary and 8 or nil
        end,
    }
    RANDOM_ROLL_RESULT = "%s rolls %d (%d-%d)"
    SlashCmdList = {}
    -- Interface code of the game's own: what's added to a tooltip once it has built an item's.
    local afterItem = {}
    TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) if kind == 0 then afterItem[#afterItem + 1] = fn end end }
    M.afterItem = afterItem
    Enum = { TooltipDataType = { Item = 0 }, TraitConfigType = { CamelotCombat = 4 }, LootSlotType = { None = 0, Item = 1, Money = 2, Currency = 3 }, LootMethod = { Freeforall = 0, Masterlooter = 2, Group = 3 } }
    -- The master looter: M.masterLooter = { party = n } or { raid = n } (Forever's IDs).
    -- Without one, the loot method is M.lootMethod. M.lootUnreadable: the game won't say.
    M.masterLooter, M.lootMethod, M.lootUnreadable = nil, Enum.LootMethod.Freeforall, nil
    C_PartyInfo = { GetLootMethod = function()
        if M.lootUnreadable then return M.SECRET end
        local ml = M.masterLooter
        if not ml then return M.lootMethod end
        return Enum.LootMethod.Masterlooter, ml.party, ml.raid
    end }
    -- Setting it, as the leader: the server changes it a moment later. M.lootRefused: it says nothing
    -- and changes nothing. M.lootAsked: every call, { method, name }.
    M.lootAsked, M.lootRefused = {}, nil
    function C_PartyInfo.SetLootMethod(method, name)
        M.lootAsked[#M.lootAsked + 1] = { method, name }
        if M.lootRefused or not M.leader then return false end
        C_Timer.After(0.5, function()
            M.masterLooter = nil
            if method ~= Enum.LootMethod.Masterlooter then
                M.lootMethod = method
            else
                for i, m in ipairs(M.group) do
                    if m[1] .. " " .. m[2] == name then M.masterLooter = M.inRaid and { raid = i } or { party = i - 1 } end
                end
            end
            M.fire("PARTY_LOOT_METHOD_CHANGED")
        end)
        return true
    end
    -- The loot threshold, changed the same way. M.thresholdAsked: every quality asked for.
    M.threshold, M.thresholdAsked = 2, {}
    GetLootThreshold = function() return M.lootUnreadable and M.SECRET or M.threshold end
    SetLootThreshold = function(q)
        M.thresholdAsked[#M.thresholdAsked + 1] = q
        if M.lootRefused or not M.leader then return end
        C_Timer.After(0.5, function()
            M.threshold = q
            M.fire("PARTY_LOOT_METHOD_CHANGED")
        end)
    end
    -- Invites the addon sent (names as given), and how often it asked for the party to be made a
    -- raid (M.converted), which the server does a moment later (M.convertTakes seconds; false: never).
    M.invited, M.converted, M.convertTakes = {}, 0, 0.5
    function C_PartyInfo.InviteUnit(name) M.invited[#M.invited + 1] = name end
    function C_PartyInfo.ConvertToRaid()
        M.converted = M.converted + 1
        if not M.convertTakes then return end
        C_Timer.After(M.convertTakes, function()
            if #M.group == 0 then return end
            M.inRaid = true
            M.fire("GROUP_ROSTER_UPDATE")
        end)
    end
    ITEM_QUALITY2_DESC, ITEM_QUALITY3_DESC, ITEM_QUALITY4_DESC = "Uncommon", "Rare", "Epic"
    LOOT_ITEM = "%s receives loot: %s."
    LOOT_ITEM_MULTIPLE = "%s receives loot: %sx%d."
    LOOT_ITEM_SELF = "You receive loot: %s."
    LOOT_ITEM_SELF_MULTIPLE = "You receive loot: %sx%d."
    LOOT_ROLL_NEED = "%s has selected Need for: %s"

    GetInstanceInfo = function() return unpack(M.instance) end
    GetNumLootItems = function() return #M.loot end
    GetLootSlotType = function(slot)
        local s = M.loot[slot]
        if not s then return 0 end
        return s.money and 2 or 1
    end
    GetLootSlotLink = function(slot) local s = M.loot[slot] return s and not s.money and s[1] or nil end
    GetLootSlotInfo = function(slot)
        local s = M.loot[slot]
        if not s then return nil end
        return 134400, "item", 1, nil, s[2] or 4, false, false, nil, true, s.money or false
    end
    GetLootSourceInfo = function(slot) local s = M.loot[slot] return s and s[3], 1 end
    GetLootRollItemLink = function(id) return M.rolls[id] and M.rolls[id][1] end
    GetLootRollItemInfo = function(id)
        local r = M.rolls[id]
        if r then return 134400, "item", 1, r[2] or 4, false end
    end
    C_Item = {
        GetItemQualityByID = function(id) return M.qualities[id] end,
        GetItemIconByID = function(id) return 134400 end,
        GetItemInfo = function(id)
            local c = M.cache[id]
            if c then return c[1], M.link(id, c[1], c[2]), c[2] end
        end,
        RequestLoadItemDataByID = function(id) M.requested[#M.requested + 1] = id end,
        -- itemID, type, subtype, equip location (from M.equip), as the client answers for any
        -- item ID even when it isn't cached.
        -- M.owned[itemID] = how many the player has, worn, in the bags or (asked for too) in the bank.
        GetItemCount = function(id, bank)
            local have = M.owned[id]
            if type(have) == "table" then return have.bags + (bank and have.bank or 0) end
            return have or 0
        end,
        GetItemInfoInstant = function(item)
            local id = tonumber(tostring(item):match("item:(%d+)") or item)
            local e = id and M.equip[id]
            if e then return id, e[1], e[2], e[3], 134400, e.class or 4, e.sub or 1 end
            return id
        end,
        GetDetailedItemLevelInfo = function(link) return M.levels[tonumber(tostring(link):match("item:(%d+)"))] end,
        GetItemStats = function(link)
            local id = tonumber(tostring(link):match("item:(%d+)"))
            local s = id and M.stats[id]
            if not s then return nil end
            local copy = {}
            for k, v in pairs(s) do copy[k] = v end
            return copy
        end,
    }
    M.owned = {}
    M.equip = {}     -- [itemID] = { type, subtype, equipLoc, class = classID, sub = subclassID }
    Enum.SendAddonMessageResult = { Success = 0, GeneralError = 9 }

    local frameMethods = {}
    local function ignored(self) return self end
    local meta = { __index = function(_, k)
        if type(k) ~= "string" or not k:match("^%u") then return nil end
        return frameMethods[k] or ignored
    end }
    local function newObject(kind, name)
        local f = setmetatable({ kind = kind, events = {}, scripts = {}, shown = true, name = name }, meta)
        if name then _G[name] = f end
        M.frames[#M.frames + 1] = f
        return f
    end
    function frameMethods:RegisterEvent(event)
        if not KNOWN_EVENTS[event] then error("Attempt to register unknown event \"" .. event .. "\"") end
        self.events[event] = true
    end
    function frameMethods:SetScript(script, fn) self.scripts[script] = fn end
    function frameMethods:GetScript(script) return self.scripts[script] end
    function frameMethods:HookScript(script, fn)
        self.hooks = self.hooks or {}
        self.hooks[script] = self.hooks[script] or {}
        table.insert(self.hooks[script], fn)
    end
    -- Runs a script and its hooks, as the client does.
    function frameMethods:Run(script, ...)
        if self.scripts[script] then self.scripts[script](self, ...) end
        for _, fn in ipairs(self.hooks and self.hooks[script] or {}) do fn(self, ...) end
    end
    function frameMethods:Show()
        if self.shown then return end
        self.shown = true
        self:Run("OnShow")
    end
    function frameMethods:Hide()
        if not self.shown then return end
        self.shown = false
        -- An edit box loses the keyboard when it, or a frame it's in, is hidden.
        local f = M.focus
        while f and f ~= self do f = f.parent end
        if f then M.focus:ClearFocus() end
        self:Run("OnHide")
    end
    -- Keyboard focus, one edit box at a time; each change runs the box's focus scripts.
    function frameMethods:SetFocus()
        if M.focus == self then return end
        if M.focus then M.focus:ClearFocus() end
        M.focus = self
        self:Run("OnEditFocusGained")
    end
    function frameMethods:ClearFocus()
        if M.focus ~= self then return end
        M.focus = nil
        self:Run("OnEditFocusLost")
    end
    function frameMethods:HasFocus() return M.focus == self end
    function frameMethods:SetShown(on) if on then self:Show() else self:Hide() end end
    function frameMethods:IsShown() return self.shown end
    function frameMethods:IsVisible() return self.shown and (not self.parent or self.parent:IsVisible()) end
    function frameMethods:SetText(text) self.text = text end
    function frameMethods:GetText() return self.text end
    function frameMethods:SetFormattedText(fmt, ...) self.text = fmt:format(...) end
    function frameMethods:SetScale(s) self.scale = s end
    function frameMethods:GetScale() return self.scale or 1 end
    function frameMethods:GetParent() return self.parent end
    function frameMethods:Enable() self.disabled = nil end
    function frameMethods:Disable() self.disabled = true end
    function frameMethods:SetEnabled(on) self.disabled = not on or nil end
    function frameMethods:IsEnabled() return not self.disabled end
    function frameMethods:SetChecked(on) self.checked = on and true or false end
    function frameMethods:GetChecked() return self.checked end
    function frameMethods:GetRegions() end
    function frameMethods:GetCenter() end
    function frameMethods:GetPoint() end
    function frameMethods:GetFont() end
    function frameMethods:Click(...)
        if self.disabled then return end
        if self.kind == "CheckButton" then self.checked = not self.checked end -- as the game does, before OnClick
        self:Run("OnClick", ...)
    end
    function frameMethods:CreateFontString(_, layer, template)
        local o = newObject("FontString")
        o.parent, o.layer, o.template = self, layer, template
        return o
    end
    function frameMethods:CreateTexture(_, layer, _, sub)
        local o = newObject("Texture")
        o.parent, o.layer, o.sublevel = self, layer, sub
        return o
    end
    -- Where things are and how they're drawn: kept only so tools/render_windows.lua can draw the
    -- windows (the game lays them out itself; no test depends on it).
    function frameMethods:SetPoint(point, a, b, c, d)
        local rel, relPoint, x, y
        if type(a) == "number" then x, y = a, b -- SetPoint("TOP", 0, -6)
        elseif type(b) == "number" then rel, x, y = a, b, c
        else rel, relPoint, x, y = a, b, c, d end
        self.points = self.points or {}
        self.points[#self.points + 1] = { point, rel, relPoint or point, x or 0, y or 0, parent = a == nil }
    end
    function frameMethods:ClearAllPoints() self.points = nil end
    function frameMethods:SetAllPoints(rel)
        self.points = { { "TOPLEFT", rel, "TOPLEFT", 0, 0, parent = rel == nil }, { "BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0, parent = rel == nil } }
    end
    function frameMethods:SetSize(w, h) self.width, self.height = w, h end
    function frameMethods:SetWidth(w) self.width = w end
    function frameMethods:SetHeight(h) self.height = h end
    function frameMethods:GetWidth() return self.width or 0 end
    function frameMethods:GetHeight() return self.height or 0 end
    function frameMethods:GetStringWidth() return #tostring(self.text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") * 6.5 end
    function frameMethods:SetColorTexture(r, g, b, a) self.colour = { r, g, b, a or 1 } end
    function frameMethods:SetVertexColor(r, g, b, a) self.vertex = { r, g, b, a or 1 } end
    function frameMethods:SetTextColor(r, g, b, a) self.textColour = { r, g, b, a or 1 } end
    function frameMethods:SetShadowColor(r, g, b, a) self.shadow = { r, g, b, a or 1 } end
    function frameMethods:SetTexture(t) self.texture = t end
    function frameMethods:SetJustifyH(j) self.justify = j end
    function frameMethods:SetWordWrap(on) self.wrap = on end
    function frameMethods:SetAlpha(a) self.alpha = a end
    function frameMethods:GetAlpha() return self.alpha or 1 end
    function frameMethods:SetFontObject(o) self.template = type(o) == "string" and o or self.template end
    CreateFrame = function(kind, name, parent, template)
        local f = newObject(kind, name)
        f.parent = parent
        if template == "BasicFrameTemplateWithInset" then
            f.TitleText = f:CreateFontString()
            f.CloseButton = newObject("Button")
            f.CloseButton.parent = f
            f.Inset = newObject("Frame")
        end
        -- Frames start shown, as in the game; a window hides itself after it's built.
        return f
    end
    UIParent = newObject("Frame", "UIParent")
    -- The game's tooltip: what it was last asked to show is in .link, and whose it is in .owner.
    function frameMethods:SetHyperlink(link)
        assert(type(link) == "string" and link:match("^item:%d"), "not an item link: " .. tostring(link))
        self.link = link
        self.tipLines = self.tipLines or {}
        for _, fn in ipairs(M.afterItem) do fn(self, { type = 0, id = tonumber(link:match("%d+")) }) end
    end
    function frameMethods:SetOwner(owner) self.owner, self.tipLines = owner, {} end
    function frameMethods:IsForbidden() return false end
    -- A tooltip's own lines: { text } or { left, right }.
    function frameMethods:AddLine(text) self.tipLines[#self.tipLines + 1] = { text } end
    function frameMethods:AddDoubleLine(left, right) self.tipLines[#self.tipLines + 1] = { left, right } end
    GameTooltip = newObject("GameTooltip", "GameTooltip")
    GameTooltip.shown = false
    UISpecialFrames = {}
    hooksecurefunc = function() end

    local ns = {}
    for _, file in ipairs(files) do assert(loadfile(file))(addonName or "NoctisLootCouncil", ns) end
    -- Then the raid tools, an addon of their own that needs ours (M.noRaidTools: turned off).
    if #files > 0 and not M.noRaidTools then
        for _, file in ipairs(M.raidTools()) do assert(loadfile(file))("NoctisRaidTools", {}) end
    end
    M.ns = ns
    return ns
end

-- The raid tools' files, as their .toc lists them.
function M.raidTools()
    local files = {}
    for line in io.lines("../raidtools/NoctisRaidTools.toc") do
        line = line:match("^%s*(.-)%s*$")
        if line ~= "" and not line:match("^#") then files[#files + 1] = "../raidtools/" .. line end
    end
    return files
end

function M.fire(event, ...)
    for _, f in ipairs(M.frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

function M.login()
    M.fire("ADDON_LOADED", "NoctisLootCouncil")
    M.fire("PLAYER_LOGIN")
end

-- The server sends the guild roster (after C_GuildInfo.GuildRoster, or when someone in the guild
-- logs on, levels, changes rank...). members, if given, replaces M.roster first.
function M.rosterArrives(members)
    if members then M.roster = members end
    M.fire("GUILD_ROSTER_UPDATE", false)
end

-- Moves the clock on, running timers that come due on the way, in order.
function M.wait(seconds)
    local stop = M.now + seconds
    while true do
        local next, at
        for i, t in ipairs(M.timers) do
            if t.at <= stop and (not at or t.at < at) then next, at = i, t.at end
        end
        if not next then break end
        local t = table.remove(M.timers, next)
        M.now = t.at
        t.fn()
    end
    M.now = stop
end

-- Puts the player in a raid with these members ({ "First", "Last", rank = "Member" }; guild
-- Noctis unless guild is given, or guild = false for someone outside it).
function M.raid(members)
    M.inRaid = true
    M.group = { M.player }
    for _, m in ipairs(members) do
        if m.guild == nil then m.guild = "Noctis" elseif m.guild == false then m.guild = nil end
        M.group[#M.group + 1] = m
    end
end

-- The client finishes loading an item (as after RequestLoadItemDataByID).
function M.itemLoads(id, name, quality)
    M.cache[id] = { name, quality or 4 }
    M.fire("GET_ITEM_INFO_RECEIVED", id, true)
end

-- Someone's roll, as the system line everyone in the group sees.
function M.roll(who, roll, max, min)
    M.fire("CHAT_MSG_SYSTEM", RANDOM_ROLL_RESULT:format(who, roll, min or 1, max or 100), "", "", "", "", "", 0, 0, "", 0, 1, nil, 0)
end

-- A whisper to the player, as CHAT_MSG_WHISPER brings it (text, sender, ..., guid).
function M.whisper(from, text)
    M.fire("CHAT_MSG_WHISPER", text, from, "", "", from, "", 0, 0, "", 0, 1, "Player-4170-00000001")
end

-- An addon message from another player's copy of the addon (fields as the addon encodes them).
function M.message(who, channel, kind, ...)
    M.fire("CHAT_MSG_ADDON", "NoctisLC", M.ns.Encode(kind, ...), channel, who, "", 0, 0, "", 0)
end

-- The addon messages sent, decoded: { kind, fields..., channel = , target = }.
function M.messages(kind)
    local out = {}
    for _, a in ipairs(M.addon) do
        local f = M.ns.Decode(a.text)
        if not kind or f[1] == kind then
            f.channel, f.target = a.channel, a.target
            out[#out + 1] = f
        end
    end
    return out
end

-- Every chat line sent so far, joined.
function M.said()
    local out = {}
    for _, s in ipairs(M.sent) do out[#out + 1] = s[1] end
    return table.concat(out, "\n")
end

-- A boss dies.
function M.kill(encounterID, name)
    M.fire("ENCOUNTER_END", encounterID, name, 9, 40, 1)
end

-- Opens a loot window with these slots ({ link, quality, guid }).
function M.open(slots)
    M.loot = slots
    M.fire("LOOT_READY", false)
    M.fire("LOOT_OPENED", false, false)
end

function M.close()
    M.loot = {}
    M.fire("LOOT_CLOSED")
end

-- Someone receives an item, as the chat line everyone in the group sees.
function M.receives(who, link)
    M.fire("CHAT_MSG_LOOT", LOOT_ITEM:format(who, link), "", "", "", who, "", 0, 0, "", 0, 1, nil, 0, false, false)
end

function M.type(line)
    local cmd, rest = line:match("^(/%S+)%s*(.*)$")
    for name, fn in pairs(SlashCmdList) do
        local i = 1
        while _G["SLASH_" .. name .. i] do
            if _G["SLASH_" .. name .. i]:lower() == cmd:lower() then return fn(rest) end
            i = i + 1
        end
    end
    error("no slash command " .. cmd)
end

return M
