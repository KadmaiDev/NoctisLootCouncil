-- Master Looter: Forever has the loot method, but nowhere in its own interface to set it, so the
-- raid's leader would have to type a script. Here it's a button in the loot master's window (for the
-- group's leader: who, or back to group loot) and /nlc masterlooter, and the leader is asked when the
-- group becomes a raid, or when loot is set to a master looter some other way.
--
-- C_PartyInfo.SetLootMethod is restricted: only ever called from a click or a typed command, never
-- by itself or from a timer. A refusal may be silent, so a moment later we look at what the loot
-- method is, and say so if it isn't what was asked, with the script to type.
--
-- The loot threshold (from which quality items go to the master looter) is the leader's too, and set
-- the same way: a button in the loot master's window, a row in the question below, /nlc threshold.
-- Always by a click of its own, never along with the master looter: in the older clients each of the
-- two sent the other's value as well, as that client last knew it, so the second undid the first.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local type, pcall = type, pcall
local Plain = ns.Plain

local LOOK = 2 -- seconds for the server to change it

local asked = 0 -- the last change asked for: only its outcome is told
local askedAt   -- and when, to tell our own changes from others'

local function Methods() return Enum and Enum.LootMethod or {} end

-- The group's loot method, and its master looter's number in the party or raid. nil: the game won't say.
local function Method()
    local get = C_PartyInfo and C_PartyInfo.GetLootMethod
    if not get then return nil end
    local ok, method, party, raid = pcall(get)
    if ok and Plain(method) then return method, party, raid end
end

-- Whether loot goes to a master looter, and who (nil if the game doesn't say, or they've left).
function ns.MasterLooter()
    local master = Methods().Masterlooter
    if not master or not (IsInGroup and IsInGroup()) then return false end
    local method, party, raid = Method()
    if method ~= master then return false end
    local unit
    if IsInRaid and IsInRaid() then
        unit = Plain(raid) and type(raid) == "number" and "raid" .. raid
    elseif Plain(party) and type(party) == "number" then
        unit = party == 0 and "player" or "party" .. party
    end
    return true, unit and ns.PlayerName(unit) or nil
end

-- The loot method is the group's leader's to set.
function ns.MaySetLoot()
    return not ns.previewing and IsInGroup and IsInGroup() and UnitIsGroupLeader and UnitIsGroupLeader("player") and true or false
end

-- The name as the game wants it.
local function GameName(m)
    local name = GetUnitName and GetUnitName(m.unit, true)
    return Plain(name) and type(name) == "string" and name ~= "" and name or m.name
end

local function Look(want, m, script)
    if ns.DropsChanged then ns.DropsChanged() end
    if not (IsInGroup and IsInGroup()) then return end -- the group is gone, and its loot method with it
    local method = Method()
    local on, who = ns.MasterLooter()
    if method == nil or m and on and not who then
        ns.Say(L["The game doesn't say what the loot method is now: check it before you pull."])
    elseif want == "group" and method == Methods().Group then
        ns.Say(L["Back to group loot."])
    elseif m and on and who and ns.NameKey(who) == m.key then
        ns.Say(L["Master looter: %s."]:format(m.name))
    else
        ns.Say(L["The game didn't change the loot method. Try it in chat: %s"]:format(script))
    end
end

-- Makes this member of the group master looter, or with nil goes back to group loot. Only from a
-- click or a typed command. Returns true if the game was asked.
function ns.SetMasterLooter(name)
    if not ns.MaySetLoot() then
        ns.Say(L["Only the group's leader can set the master looter."])
        return false
    end
    local m = name and ns.GroupMember(name)
    if name and not m then
        ns.Say(L["%s isn't in your group."]:format(name))
        return false
    end
    local set = C_PartyInfo and C_PartyInfo.SetLootMethod
    local method = m and Methods().Masterlooter or not m and Methods().Group
    if not set or not method then
        ns.Say(L["This version of the game doesn't let addons set the loot method."])
        return false
    end
    local player = m and GameName(m)
    local script = m and ('/run C_PartyInfo.SetLootMethod(Enum.LootMethod.Masterlooter, "%s")'):format(player)
        or "/run C_PartyInfo.SetLootMethod(Enum.LootMethod.Group)"
    asked = asked + 1
    local mine = asked
    askedAt = time()
    if m then pcall(set, method, player) else pcall(set, method) end
    if C_Timer and C_Timer.After then
        C_Timer.After(LOOK, function()
            if mine == asked then Look(m and "master" or "group", m, script) end
        end)
    end
    return true
end

-- The qualities the game's own menu had for it.
ns.THRESHOLDS = { 2, 3, 4 }
local QUALITIES = { uncommon = 2, green = 2, rare = 3, blue = 3, epic = 4, purple = 4 }

local thresholds = 0 -- the last threshold asked for: only its outcome is told
local wanted         -- and which, until we've looked

-- The quality from which items go to the master looter (or are rolled for in group loot). nil: the
-- game won't say.
function ns.LootThreshold()
    if not GetLootThreshold then return nil end
    local ok, q = pcall(GetLootThreshold)
    return ok and Plain(q) and type(q) == "number" and q or nil
end

-- What the windows show: the one just asked for, until the game has had its moment.
function ns.ShownThreshold() return wanted or ns.LootThreshold() end

local Refill -- the question's window, below

local function LookThreshold(want)
    wanted = nil
    if ns.DropsChanged then ns.DropsChanged() end
    Refill()
    if not (IsInGroup and IsInGroup()) then return end
    local q = ns.LootThreshold()
    if q == want then
        ns.Say(L["Loot threshold: %s and up."]:format(ns.QualityText(q)))
    elseif q == nil then
        ns.Say(L["The game doesn't say what the loot threshold is now: check it before you pull."])
    else
        ns.Say(L["The game didn't change the loot threshold (it's %s). Try it in chat: %s"]:format(ns.QualityText(q),
            ("/run SetLootThreshold(%d)"):format(want)))
    end
end

-- Sets it, as the group's leader. Only from a click or a typed command.
function ns.SetLootThreshold(q)
    if not ns.MaySetLoot() then
        return ns.Say(L["Only the group's leader can set the loot threshold."])
    elseif not SetLootThreshold then
        return ns.Say(L["This version of the game doesn't let addons set the loot threshold."])
    elseif q == ns.ShownThreshold() then
        if not wanted then ns.Say(L["Loot threshold: %s and up."]:format(ns.QualityText(q))) end
        return
    end
    thresholds = thresholds + 1
    local mine = thresholds
    pcall(SetLootThreshold, q)
    if C_Timer and C_Timer.After then
        wanted = q
        C_Timer.After(LOOK, function()
            if mine == thresholds then LookThreshold(q) end
        end)
    end
    if ns.DropsChanged then ns.DropsChanged() end
end

ns.Command("threshold", function(text)
    text = (text or ""):match("^%s*(.-)%s*$"):lower()
    local q = QUALITIES[text]
    for _, known in ipairs(ns.THRESHOLDS) do -- the game's own word for it, or its number
        local name = _G["ITEM_QUALITY" .. known .. "_DESC"]
        if text == tostring(known) or type(name) == "string" and text == name:lower() then q = known end
    end
    if q then return ns.SetLootThreshold(q) end
    if text ~= "" then return ns.Say(L["Type /nlc threshold uncommon, rare or epic."]) end
    q = ns.LootThreshold()
    ns.Say(q and L["Loot threshold: %s and up."]:format(ns.QualityText(q)) or L["The game doesn't say what the loot threshold is."])
end, L["[uncommon|rare|epic]: from which quality items go to the master looter, as the group's leader"])

ns.Command("masterlooter", function(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" then
        local on, who = ns.MasterLooter()
        ns.Say(on and L["Master looter: %s."]:format(who or "?") or L["Loot isn't set to a master looter."])
    elseif text:lower() == "me" then
        ns.SetMasterLooter(ns.PlayerName())
    elseif text:lower() == "off" then
        ns.SetMasterLooter(nil)
    else
        ns.SetMasterLooter(text)
    end
end, L["[me|First Last|off]: make someone master looter, as the group's leader (off: group loot)"])

---------------------------------------------------------------------------
-- The question, for the leader alone: when the group becomes a raid without a master looter
-- (ourselves ticked), and when loot is set to a master looter by something else, such as a script
-- (whoever it is ticked). Not in a fight: it waits for the end.
---------------------------------------------------------------------------
local WIDTH, PAD = 420, 16
local INNER = WIDTH - 2 * PAD
local SETTLE = 1   -- seconds after the change, so who leads and the names are in
local OURS = 6     -- seconds in which a change is taken for the one we asked for
local ARRIVING = 10 -- seconds after logging in, when the group is only being told to us again

local frame, chips, choice = nil, {}, nil
local qualities = {} -- the threshold's chips
local wasRaid, wasMaster, loadedAt
local pending -- nil, "raid" or "method": a question to ask

function ns.AskingLooter() return frame ~= nil and frame:IsShown() or pending ~= nil end

local Fill
function Fill()
    local f = frame
    local on, master = ns.MasterLooter()
    if choice and not ns.GroupMember(choice) then choice = nil end
    local rows = ns.PersonChips(f, chips, ns.GroupMembers(), choice, PAD, -ns.HEADER - 44, INNER, function(who)
        choice = who
        Fill()
    end)
    f.ok:SetText(not choice and L["Pick someone"]
        or (on and master and ns.NameKey(master) == ns.NameKey(choice) and L["Keep %s"] or L["Set %s"]):format(choice))
    f.ok:SetEnabled(choice ~= nil)
    f.ok:Paint()
    f.none:SetText(on and L["Back to group loot"] or L["Leave loot as it is"])
    -- From which quality items go to them: set by its own click.
    local height = ns.HEADER + 44 + rows * 30 + 6
    local threshold = SetLootThreshold and ns.ShownThreshold()
    f.from:SetShown(threshold and true or false)
    for i, q in ipairs(ns.THRESHOLDS) do
        local c = qualities[i]
        c:SetShown(threshold and true or false)
        c:SetChecked(threshold == q)
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + (i - 1) * 96, -height - 26)
    end
    if threshold then
        f.from:ClearAllPoints()
        f.from:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -height - 6)
        height = height + 26 + 24 + 14
    end
    f:SetHeight(height + 30 + 40)
end

function Refill()
    if frame and frame:IsShown() then Fill() end
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilMasterLooter", L["Master looter"], WIDTH, 200)
    frame = f
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "TOP", 0, -160)
    f.ask = ns.Label(f, "GameFontHighlight")
    f.ask:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -ns.HEADER - 14)
    f.ask:SetWidth(INNER)
    f.from = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.from:SetWidth(INNER)
    f.from:SetText(L["Items of this quality and up go to them. Set as soon as you pick it:"])
    for i, q in ipairs(ns.THRESHOLDS) do
        local c = ns.Chip(f, ns.QualityText(q))
        c:SetSize(90, 24)
        c:SetScript("OnClick", function()
            ns.SetLootThreshold(q) -- straight from the click
            Fill()
        end)
        qualities[i] = c
    end
    f.ok = ns.Button(f, "", 200, function()
        local who = choice
        local on, master = ns.MasterLooter()
        if who and not (on and master and ns.NameKey(master) == ns.NameKey(who)) then
            ns.SetMasterLooter(who) -- straight from the click
        end
        f:Hide()
    end, "primary")
    f.ok:SetHeight(28)
    f.ok:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 34)
    f.none = ns.Button(f, "", 140, function()
        if ns.MasterLooter() then ns.SetMasterLooter(nil) end
        f:Hide()
    end, "ghost")
    f.none:SetHeight(28)
    f.none:SetPoint("LEFT", f.ok, "RIGHT", 8, 0)
    f.foot = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    f.foot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 14)
    f.foot:SetText(L["Change it any time in the loot master's window (/nlc show)."])
    f:HookScript("OnHide", function()
        choice = nil
        ns.CheckDisenchanter() -- it waited for this one
    end)
end

local function Ask()
    local why = pending
    if not why or InCombatLockdown and InCombatLockdown() then return end
    pending = nil
    local on, master = ns.MasterLooter()
    if not ns.MaySetLoot() or not (C_PartyInfo and C_PartyInfo.SetLootMethod)
        or why == "raid" and (on or not (IsInRaid and IsInRaid())) or why == "method" and not on then
        return ns.CheckDisenchanter()
    end
    if not frame then CreateWindow() end
    choice = on and master or not on and ns.PlayerName() or nil
    frame.ask:SetText(on and L["Loot is set to a master looter. Who should it be?"]
        or L["Your group is a raid now. Who is master looter?"])
    frame:Show()
    Fill()
end

local function Watch()
    if ns.previewing then return end
    local raid = IsInRaid and IsInRaid() and true or false
    local master = ns.MasterLooter()
    local arriving = loadedAt == nil or time() - loadedAt < ARRIVING
    local why
    if not arriving then
        if raid and wasRaid == false then why = "raid" end
        if master and wasMaster == false and not (askedAt and time() - askedAt < OURS) then why = "method" end
    end
    wasRaid, wasMaster = raid, master
    if frame and frame:IsShown() then
        if ns.MaySetLoot() then Fill() else frame:Hide() end -- the lead passed on, or the group left
    end
    if why and ns.MaySetLoot() and C_Timer and C_Timer.After then
        if not pending then C_Timer.After(SETTLE, Ask) end
        pending = why
    end
end

ns.On("PLAYER_ENTERING_WORLD", function(login, reload)
    if loadedAt == nil or login or reload then loadedAt = time() end
    Watch()
end)
ns.On("PLAYER_REGEN_ENABLED", Ask)

-- The window's button follows the loot method and who leads.
for _, event in ipairs({ "PARTY_LOOT_METHOD_CHANGED", "PARTY_LEADER_CHANGED", "GROUP_ROSTER_UPDATE" }) do
    ns.On(event, function()
        if ns.DropsChanged then ns.DropsChanged() end
        Watch()
    end)
end
