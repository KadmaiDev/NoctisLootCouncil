-- Who disenchants tonight: asked of the loot master once a raid night, on entering the raid
-- (or on becoming loot master there), with last time's disenchanter already ticked so keeping
-- them is one click. Not during a fight: it waits for the fight to end. Setting the
-- disenchanter any other way that night (the loot master's window, the settings, /nlc
-- disenchanter) counts as answered.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, type, floor, max = ipairs, type, math.floor, math.max

local WIDTH, PAD = 420, 16
local INNER = WIDTH - 2 * PAD
local DELAY = 3 -- seconds after arriving, so the raid's names have loaded

local frame, chips, choice = nil, {}, nil

local function Due()
    if ns.previewing or not ns.db then return false end
    if not (IsInRaid and IsInRaid()) then return false end
    local _, kind = GetInstanceInfo()
    if not (ns.Plain(kind) and kind == "raid") then return false end
    if not ns.IsLootMaster() then return false end
    return (ns.db.dePrompted or 0) < ns.NightStart()
end

local function Answered()
    ns.db.dePrompted = time()
end
ns.DisenchanterAnswered = Answered

local function Fill()
    local f = frame
    local last = ns.db.disenchanter
    local list = ns.GroupMembers()
    local lastIn = last and ns.GroupMember(last)
    if choice == nil and lastIn then choice = lastIn.name end
    for _, c in ipairs(chips) do c:Hide() end
    local shown = {}
    for i, m in ipairs(list) do
        local c = chips[i]
        if not c then
            c = ns.Chip(f, "")
            c:SetScript("OnClick", function(self)
                choice = self:GetChecked() and self.who or nil
                Fill()
            end)
            chips[i] = c
        end
        c.who = m.name
        c.label:SetText(ns.ClassName(m.unit, m.name, m.class))
        local w = c.label:GetStringWidth()
        if type(w) ~= "number" or w <= 0 then w = #m.name * 6 end
        c:SetSize(floor(w + 22.5), 24)
        c:SetChecked(choice ~= nil and ns.NameKey(choice) == m.key)
        c:Show()
        shown[#shown + 1] = c
    end
    local rows = #shown > 0 and ns.FlowChips(shown, f, PAD, -ns.HEADER - 44, INNER) or 0
    local y = -ns.HEADER - 44 - rows * 30 - 6
    f.last:ClearAllPoints()
    f.last:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y)
    f.last:SetText(last and not lastIn and L["Last time: %s, who isn't in the group (yet)."]:format(last)
        or last and L["Last time: %s, ticked already."]:format(lastIn.name)
        or L["Nobody was set last time."])
    f.ok:SetText(choice and (last and ns.NameKey(choice) == ns.NameKey(last) and L["Keep %s"] or L["%s disenchants"]):format(choice)
        or L["Pick someone"])
    f.ok:SetEnabled(choice ~= nil)
    f.ok:Paint()
    f:SetHeight(-y + 18 + 30 + 40)
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilDisenchanter", L["Disenchanter"], WIDTH, 200)
    frame = f
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "TOP", 0, -160)
    f.ask = ns.Label(f, "GameFontHighlight")
    f.ask:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -ns.HEADER - 14)
    f.ask:SetWidth(INNER)
    f.ask:SetText(L["Who disenchants the items nobody wants tonight?"])
    f.last = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.last:SetWidth(INNER)
    f.ok = ns.Button(f, "", 200, function()
        if choice then
            ns.RunQuietly("disenchanter", choice)
            ns.Say(L["Disenchanter tonight: %s."]:format(choice))
        end
        Answered()
        f:Hide()
    end, "primary")
    f.ok:SetHeight(28)
    f.ok:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 34)
    f.none = ns.Button(f, L["Nobody tonight"], 120, function()
        ns.RunQuietly("disenchanter", "none")
        ns.Say(L["No disenchanter tonight."])
        Answered()
        f:Hide()
    end, "ghost")
    f.none:SetHeight(28)
    f.none:SetPoint("LEFT", f.ok, "RIGHT", 8, 0)
    f.foot = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    f.foot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 14)
    f.foot:SetText(L["Change it any time: the loot master's window, or Settings, Rolls."])
    -- Closed by its cross or Escape: asked, so not again tonight; nothing changed.
    f:HookScript("OnHide", function() choice = nil end)
end

-- Asks now (whether or not it's due).
function ns.AskDisenchanter()
    if not frame then CreateWindow() end
    choice = nil
    Answered()
    frame:Show()
    Fill()
end

local waiting
local function Check()
    if waiting or not Due() or not (C_Timer and C_Timer.After) then return end
    waiting = true
    C_Timer.After(DELAY, function()
        waiting = nil
        if not Due() then return end
        if InCombatLockdown and InCombatLockdown() then return end -- asked once the fight ends
        ns.AskDisenchanter()
    end)
end

for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "GROUP_ROSTER_UPDATE", "PARTY_LOOT_METHOD_CHANGED",
    "PARTY_LEADER_CHANGED", "PLAYER_REGEN_ENABLED" }) do
    ns.On(event, Check)
end
-- The group changes while it's open: its names follow.
ns.On("GROUP_ROSTER_UPDATE", function()
    if frame and frame:IsShown() then Fill() end
end)
