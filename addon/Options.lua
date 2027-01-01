-- The settings window: every setting of the addon, with what it does, on its tabs. /nlc alone
-- or /nlc options opens it, so does the Settings button on the loot master's window and the
-- game's Options > AddOns > Noctis Loot. Each click runs the same command a player could type
-- (ns.RunQuietly), so the two never disagree; the window shows the result instead of chat.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, pairs, type, tostring, tonumber, pcall = ipairs, pairs, type, tostring, tonumber, pcall
local floor, max, ceil = math.floor, math.max, math.ceil
local concat, sort = table.concat, table.sort

local WIDTH, PAD = 684, 18
local INNER = WIDTH - 2 * PAD
local TEXT_W = 330 -- a setting's name and what it does
local CTRL_X = PAD + TEXT_W + 24 -- its control, at the right
local CTRL_W = WIDTH - PAD - CTRL_X
local TOP = -ns.HEADER - 16
local GAP = 16 -- between settings
local MIN_HEIGHT = 300
local NAMES_MAX = 15                       -- the most of the group listed to pick a disenchanter from here
local LOGO = "Interface\\AddOns\\" .. ADDON .. "\\media\\icon.tga" -- the guild's owl

-- Who made it, with the version: the settings window's foot and the Options page.
local function Credit()
    return L["Noctis Loot %s · made by Kadmai"]:format(ns.AddonVersion and ns.AddonVersion() or "?")
end

local frame, tab, pages = nil, "council", {}
local ownList -- the council tab shows "My own list" though nobody is ticked yet

local function Me() return ns.NameKey(ns.PlayerName()) end

-- A button as wide as its text, plus room either side.
local function FitWidth(b, text, room)
    local w = b.fs:GetStringWidth()
    if type(w) ~= "number" or w <= 0 then w = #text * 6 end
    b:SetWidth(floor(w + room + 0.5))
end

-- How tall a wrapped line of text is (the client measures it; the tests' client can't).
local function TextHeight(fs, width)
    local h = fs.GetStringHeight and fs:GetStringHeight()
    if type(h) == "number" and h > 0 then return h end
    local w = fs:GetStringWidth() or 0
    return max(1, ceil(w / width)) * 13
end

---------------------------------------------------------------------------
-- Pieces
---------------------------------------------------------------------------
local Refresh

-- A row of choices, one lit: { { value, label }, ... }; get() gives the value in force.
local function Choice(parent, options, get, set)
    local box = ns.Panel(parent, "plain")
    box.buttons = {}
    local x = 1
    for i, o in ipairs(options) do
        local b = ns.Button(box, o[2], 60, function()
            set(o[1])
            Refresh()
        end, "tab")
        FitWidth(b, o[2], 24)
        b:SetHeight(22)
        b:SetPoint("LEFT", box, "LEFT", x, 0)
        x = x + b:GetWidth()
        b.value = o[1]
        box.buttons[i] = b
    end
    box:SetSize(x + 1, 24)
    function box:Update()
        local v = get()
        for _, b in ipairs(self.buttons) do
            if b.value == v then b:Disable() else b:Enable() end
            b:Paint()
        end
    end
    return box
end

-- Chips made as they're needed and used again: a tab's names change with the group.
local function Pool(parent)
    local pool = { used = 0 }
    function pool:Get(text, checked, onClick)
        self.used = self.used + 1
        local c = self[self.used]
        if not c then
            c = ns.Chip(parent, text)
            self[self.used] = c
        end
        c.label:SetText(text)
        local w = c.label:GetStringWidth()
        c:SetSize((type(w) == "number" and w > 0 and floor(w + 0.5) or 60) + 22, 24)
        c:SetChecked(checked and true or false)
        c:SetScript("OnClick", onClick)
        c:EnableMouse(onClick ~= nil)
        c:Show()
        return c
    end
    function pool:Reset()
        for i = 1, #self do self[i]:Hide() end
        self.used = 0
    end
    return pool
end

-- Lays a tab out from the top: each setting is a name, what it does, its control at the right,
-- and anything wider (names to tick, a box to type in) under it.
local function Layout(page)
    local y = TOP + 4
    page.used = 0
    local lay = {}
    function lay.Setting(title, text, control)
        page.used = page.used + 1
        local r = page.rows[page.used]
        if not r then
            r = { title = ns.Label(page, "GameFontHighlight"), text = ns.Label(page, "GameFontHighlightSmall", ns.C.dim),
                rule = ns.Rule(page, 0) }
            r.title:SetWidth(TEXT_W)
            r.title:SetWordWrap(false)
            r.text:SetWidth(TEXT_W)
            r.text:SetWordWrap(true)
            page.rows[page.used] = r
        end
        r.title:SetText(title)
        r.text:SetText(text or "")
        r.title:ClearAllPoints()
        r.title:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, y)
        r.text:ClearAllPoints()
        r.text:SetPoint("TOPLEFT", r.title, "BOTTOMLEFT", 0, -4)
        r.title:Show()
        r.text:Show()
        r.rule:Hide() -- placed by Next(), if another setting follows
        r.rule:ClearAllPoints()
        local h = 16 + 4 + (text and text ~= "" and TextHeight(r.text, TEXT_W) or 0)
        if control then
            control:ClearAllPoints()
            control:SetPoint("TOPLEFT", page, "TOPLEFT", CTRL_X, y + 2)
            control:Show()
            control.placed = true
            if control.Update then control:Update() end
            h = max(h, control:GetHeight())
        end
        y = y - h
        return r
    end
    -- Something under the setting, across the window, `height` tall.
    function lay.Under(widget, height, x)
        y = y - 8
        widget:ClearAllPoints()
        widget:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + (x or 0), y)
        widget:Show()
        widget.placed = true
        y = y - (height or widget:GetHeight())
    end
    -- Chips under the setting, wrapping.
    function lay.Chips(chips)
        if #chips == 0 then return end
        y = y - 8
        local rows = ns.FlowChips(chips, page, PAD, y, INNER)
        y = y - rows * 30 + 6
    end
    -- A line of small text under the setting.
    function lay.Note(fs, text)
        fs:SetText(text)
        fs:SetWidth(INNER)
        y = y - 12
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, y)
        fs:Show()
        y = y - TextHeight(fs, INNER)
    end
    -- The end of a setting: a thin line, then the next.
    function lay.Next()
        local r = page.rows[page.used]
        y = y - GAP
        r.rule:SetPoint("TOPLEFT", page, "TOPLEFT", PAD, y)
        r.rule:SetPoint("TOPRIGHT", page, "TOPRIGHT", -PAD, y)
        r.rule:Show()
        y = y - GAP
    end
    function lay.Height() return -y + 56 end
    return lay
end

local function NewPage(name)
    local page = CreateFrame("Frame", nil, frame)
    page:SetAllPoints(frame)
    page.rows, page.pool = {}, Pool(page)
    page.notes = {}
    page.note = function(i)
        if not page.notes[i] then
            page.notes[i] = ns.Label(page, "GameFontHighlightSmall", ns.C.dim)
            page.notes[i]:SetWordWrap(true)
        end
        return page.notes[i]
    end
    pages[name] = page
    return page
end

-- Hides a page's rows, chips and notes before it's laid out again. The box being typed in stays:
-- hiding it would take the keyboard away and save what's half typed.
local function Typing(w) return w.typing or w.HasFocus and w:HasFocus() end
local function Clear(page)
    for _, r in ipairs(page.rows) do
        r.title:Hide()
        r.text:Hide()
        r.rule:Hide()
    end
    for _, n in pairs(page.notes) do n:Hide() end
    page.pool:Reset()
    for _, w in ipairs(page.widgets or {}) do
        w.placed = nil
        if not (page:IsShown() and Typing(w)) then w:Hide() end
    end
end

local function OnOff()
    return { { "on", L["On"] }, { "off", L["Off"] } }
end

-- Less, what it is now, more, and back to the default: step(-1 or 1), reset(), and state() giving
-- the text and whether it's been changed.
local function Stepper(parent, width, step, reset, state)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(CTRL_W, 24)
    local function By(n)
        return function()
            step(n)
            Refresh()
        end
    end
    box.less = ns.Button(box, "-", 28, By(-1))
    box.less:SetPoint("LEFT", box, "LEFT", 0, 0)
    box.text = ns.Label(box, "GameFontHighlight")
    box.text:SetWidth(width)
    box.text:SetJustifyH("CENTER")
    box.text:SetPoint("LEFT", box.less, "RIGHT", 4, 0)
    box.more = ns.Button(box, "+", 28, By(1))
    box.more:SetPoint("LEFT", box.text, "RIGHT", 4, 0)
    box.default = ns.Button(box, L["Default"], 62, function()
        reset()
        Refresh()
    end, "ghost")
    box.default:SetPoint("LEFT", box.more, "RIGHT", 8, 0)
    function box:Update()
        local text, changed = state()
        self.text:SetText(text)
        self.default:SetShown(changed)
    end
    return box
end

-- The raid tools' break timer, on the windows' tab and the raider's page; nil if they're turned off.
local function BreakChoice(p)
    if not ns.BreakTimerOn then return nil end
    return Choice(p, OnOff(), function() return ns.BreakTimerOn() and "on" or "off" end, function(v) ns.RunQuietly("break", v) end)
end
local function BreakSetting(lay, control)
    lay.Setting(L["Break timer"], L["Shows breaks your own DBM, BigWigs or Fojji timer doesn't, whichever addon they're started with. On by default if you have none of those. To start one as leader or assistant: /nlc break 10."], control)
end

---------------------------------------------------------------------------
-- Council
---------------------------------------------------------------------------
local function CouncilList()
    local key = Me()
    local list = key and ns.db.councils and ns.db.councils[key]
    local out = {}
    for _, n in ipairs(type(list) == "table" and list or {}) do out[#out + 1] = n end
    return out
end

local function SaveCouncil(list)
    ns.RunQuietly("councillors", #list > 0 and concat(list, ", ") or "none")
end

local function BuildCouncil()
    local p = NewPage("council")
    p.source = Choice(p, { { "notes", L["Officer notes"] }, { "list", L["My own list"] } },
        function()
            local _, from = ns.Council()
            return (from == "set" or ownList) and "list" or "notes"
        end,
        function(v)
            if v == "notes" then
                ownList = nil
                SaveCouncil({})
            else
                ownList = true
            end
        end)
    p.input = ns.Input(p, "NoctisLootCouncilOptionsCouncillor", 260, L["Someone not in your group: First Last"])
    p.add = ns.Button(p, L["Add"], 70, function()
        local name = (p.input:GetText() or ""):match("^%s*(.-)%s*$")
        if name == "" then return end
        local list = CouncilList()
        for _, n in ipairs(list) do if ns.NameKey(n) == ns.NameKey(name) then name = nil break end end
        if name then
            list[#list + 1] = name
            SaveCouncil(list)
        end
        p.input:SetText("")
        p.input:ClearFocus()
        Refresh()
    end)
    p.input:SetScript("OnEnterPressed", function() p.add:Click() end)
    p.reread = ns.Button(p, L["Read the notes again"], 150, function()
        ns.RunQuietly("councillors", "")
        Refresh()
    end, "ghost")
    p.multi = Choice(p, { { "one", L["One"] }, { "several", L["Several"] } },
        function() return ns.db.multiVote and "several" or "one" end,
        function(v) ns.RunQuietly("multivote", v == "several" and "on" or "off") end)
    p.all = Choice(p, OnOff(),
        function() return ns.CouncilAll() and "on" or "off" end,
        function(v) ns.RunQuietly("councilall", v) end)
    p.scores = Choice(p, { { "both", L["Both"] }, { "score", L["Gear score"] }, { "count", L["BiS count"] }, { "none", L["None"] } },
        function()
            if ns.GearScoresOn() then return ns.BisCountsOn() and "both" or "score" end
            return ns.BisCountsOn() and "count" or "none"
        end,
        function(v)
            ns.RunQuietly("gearscore", (v == "both" or v == "score") and "on" or "off")
            ns.RunQuietly("biscount", (v == "both" or v == "count") and "on" or "off")
        end)
    p.widgets = { p.source, p.input, p.add, p.reread, p.multi, p.all, p.scores }
    p.Fill = function(lay)
        local council, from = ns.Council()
        local list = from == "set" or ownList
        lay.Setting(L["Who votes on council items"], L["The guild's way: [LC] in a council member's officer note, and everyone in the raid with it votes. Or keep your own list on this character."], p.source)
        if not list then
            if from == "unread" then
                lay.Note(p.note(1), L["Only officers can read officer notes. Without them, the loot master decides council items alone."])
            else
                local all = ns.TaggedCouncil(true) or {}
                if #all == 0 then
                    lay.Note(p.note(1), L["Nobody has [LC] in their officer note yet. Put it in each council member's officer note: Guild & Communities, Roster, click their name. (The game doesn't let addons change notes.)"])
                else
                    local chips, inGroup = {}, {}
                    for _, n in ipairs(council) do inGroup[ns.NameKey(n)] = true end
                    for _, n in ipairs(all) do chips[#chips + 1] = p.pool:Get(n, inGroup[ns.NameKey(n)]) end
                    lay.Note(p.note(1), IsInGroup and IsInGroup()
                        and L["With [LC] in their officer note. Lit: in your group, so they vote on the next council item."]
                        or L["With [LC] in their officer note. Those in the raid vote."])
                    lay.Chips(chips)
                    lay.Note(p.note(3), L["To add or remove someone: Guild & Communities, Roster, click their name, and change their officer note. The game doesn't let addons change notes."])
                end
            end
            lay.Under(p.reread, 24)
            p.input:Hide()
            p.add:Hide()
        else
            local saved, chips, seen = CouncilList(), {}, {}
            local function Toggle(name)
                return function(c)
                    local out, key = {}, ns.NameKey(name)
                    for _, n in ipairs(CouncilList()) do if ns.NameKey(n) ~= key then out[#out + 1] = n end end
                    if c:GetChecked() then out[#out + 1] = name end
                    SaveCouncil(out)
                    Refresh()
                end
            end
            for _, n in ipairs(saved) do
                seen[ns.NameKey(n)] = true
                chips[#chips + 1] = p.pool:Get(n, true, Toggle(n))
            end
            for _, m in ipairs(ns.GroupMembers()) do
                if not seen[m.key] then chips[#chips + 1] = p.pool:Get(m.name, false, Toggle(m.name)) end
            end
            lay.Note(p.note(1), #chips > 0 and L["Ticked people vote; only those in the raid at the time count. Your group is listed to pick from."]
                or L["Join your raid to pick from it, or type names below. Nobody ticked: the officer notes are used."])
            lay.Chips(chips)
            lay.Under(p.input, 26)
            p.add:ClearAllPoints()
            p.add:SetPoint("LEFT", p.input, "RIGHT", 8, 0)
            p.add:Show()
            p.reread:Hide()
        end
        lay.Next()
        lay.Setting(L["Council for every item"], L["On: every item goes to the council unless it's marked as a roll item. Off: only council items do. On items you run as loot master, on this character."], p.all)
        lay.Next()
        lay.Setting(L["Candidates each may vote for"], L["One each, or as many as they like: the most votes still wins. On items you run as loot master."], p.multi)
        lay.Next()
        lay.Setting(L["Candidates' gear"], L["What the council sees beside the pieces it would replace: a gear score (the average item level of everything they wear) and how many pieces they already have that are best in slot for their spec. On items you run as loot master."], p.scores)
        lay.Next()
        lay.Note(p.note(2), L["A council member who's a candidate for an item doesn't vote on it. Votes need a reason, from the guild's rules."])
    end
end

---------------------------------------------------------------------------
-- Rolls
---------------------------------------------------------------------------
local function GuildRanks()
    local out = {}
    if not (GuildControlGetNumRanks and GuildControlGetRankName) then return out end
    local ok, n = pcall(GuildControlGetNumRanks)
    for i = 1, ok and ns.Typed(n, "number") or 0 do
        local okName, name = pcall(GuildControlGetRankName, i)
        name = okName and ns.Typed(name, "string")
        if name and name ~= "" then out[#out + 1] = name end
    end
    return out
end

local function BuildRolls()
    local p = NewPage("rolls")
    p.second = Choice(p, { { "on", L["On (guild rule)"] }, { "off", L["Off"] } },
        function() return ns.SecondMainRule() and "on" or "off" end,
        function(v) ns.RunQuietly("secondms", v) end)
    p.warn = Choice(p, { { "off", L["Raid chat"] }, { "on", L["Raid warning"] } },
        function() return ns.db.raidWarning and "on" or "off" end,
        function(v) ns.RunQuietly("raidwarning", v) end)
    p.trialDefault = ns.Button(p, L["Back to the default"], 140, function()
        ns.RunQuietly("trials", "default")
        Refresh()
    end, "ghost")
    p.trialInput = ns.Input(p, "NoctisLootCouncilOptionsTrials", 260, L["Rank names, with commas"])
    p.trialInput:SetScript("OnEnterPressed", function(self)
        local text = (self:GetText() or ""):match("^%s*(.-)%s*$")
        if text ~= "" then ns.RunQuietly("trials", text) end
        self:SetText("")
        self:ClearFocus()
        Refresh()
    end)
    p.dePick = ns.Button(p, L["Pick from your group"], 160, function() ns.PickDisenchanter() end)
    p.deInput = ns.Input(p, "NoctisLootCouncilOptionsDisenchanter", 260, L["Someone not in your group: First Last"])
    p.deSet = ns.Button(p, L["Set"], 70, function()
        local name = (p.deInput:GetText() or ""):match("^%s*(.-)%s*$")
        if name ~= "" then ns.RunQuietly("disenchanter", name) end
        p.deInput:SetText("")
        p.deInput:ClearFocus()
        Refresh()
    end)
    p.deInput:SetScript("OnEnterPressed", function() p.deSet:Click() end)
    p.deNone = ns.Button(p, L["Nobody"], 80, function()
        ns.RunQuietly("disenchanter", "none")
        Refresh()
    end, "ghost")
    p.copies = Choice(p, { { "off", L["One by one"] }, { "on", L["All in one roll"] } },
        function() return ns.db.rollCopies and "on" or "off" end,
        function(v) ns.RunQuietly("copies", v) end)
    p.widgets = { p.warn, p.copies, p.second, p.trialDefault, p.trialInput, p.dePick, p.deInput, p.deSet, p.deNone }
    p.Fill = function(lay)
        lay.Setting(L["Items you start"], L["Where each roll or council item is announced. Raid warnings take the raid's leader or an assistant. Everything else stays in raid chat."], p.warn)
        lay.Next()
        lay.Setting(L["Several of the same item"], L["In one roll, the top rolls win one each, as many as there are. Council items still go one at a time."], p.copies)
        lay.Next()
        lay.Setting(L["Second main spec"], L["Someone who has won a main-spec item tonight rolls main spec after those who haven't. They're told on the roll pop-up. Only the loot master's setting counts."], p.second)
        lay.Next()
        -- Trials
        lay.Setting(L["Trial ranks"], ns.db.trialRanks and L["Trials roll after members. Ticked ranks are trials."]
            or L["Trials roll after members. Now: any rank with \"trial\" in its name. Tick ranks to choose them yourself."])
        local ranks = GuildRanks()
        if #ranks > 0 then
            local chips = {}
            for _, rank in ipairs(ranks) do
                chips[#chips + 1] = p.pool:Get(rank, ns.IsTrialRank(rank), function()
                    local out = {}
                    for _, c in ipairs(chips) do
                        if c:GetChecked() then out[#out + 1] = c.label:GetText() end
                    end
                    ns.db.trialRanks = out -- none ticked: nobody is a trial
                    Refresh()
                end)
            end
            lay.Chips(chips)
            p.trialInput:Hide()
        else
            lay.Note(p.note(1), ns.db.trialRanks and L["Trial ranks: %s. Your guild's ranks show here once it has loaded."]:format(#ns.db.trialRanks > 0 and concat(ns.db.trialRanks, ", ") or L["none"])
                or L["Your guild's ranks show here once it has loaded; or type them."])
            lay.Under(p.trialInput, 26)
        end
        if ns.db.trialRanks then lay.Under(p.trialDefault, 24) else p.trialDefault:Hide() end
        lay.Next()
        -- Disenchanter
        local de = ns.db.disenchanter
        lay.Setting(L["Disenchanter"], de and L["%s gets items nobody wants, to disenchant: the Disenchant button on each drop. Logged, never a win."]:format(de)
            or L["Who gets items nobody wants, to disenchant. Logged, never a win. Pick someone from your group."])
        local chips, deKey = {}, de and ns.NameKey(de)
        local inGroup = false
        -- A raid's names would fill the screen: the loot master's window has a list for them.
        local members = ns.GroupMembers()
        local big = #members > NAMES_MAX
        for _, m in ipairs(members) do
            if m.key == deKey then inGroup = true end
            if not big or m.key == deKey then
                chips[#chips + 1] = p.pool:Get(m.name, m.key == deKey, function(c)
                    ns.RunQuietly("disenchanter", c:GetChecked() and m.name or "none")
                    Refresh()
                end)
            end
        end
        if de and not inGroup then
            table.insert(chips, 1, p.pool:Get(de, true, function()
                ns.RunQuietly("disenchanter", "none")
                Refresh()
            end))
        end
        lay.Chips(chips)
        if big then lay.Under(p.dePick, 24) else p.dePick:Hide() end
        lay.Under(p.deInput, 26)
        p.deSet:ClearAllPoints()
        p.deSet:SetPoint("LEFT", p.deInput, "RIGHT", 8, 0)
        p.deSet:Show()
        if de then
            p.deNone:ClearAllPoints()
            p.deNone:SetPoint("LEFT", p.deSet, "RIGHT", 8, 0)
            p.deNone:Show()
        else
            p.deNone:Hide()
        end
    end
end

---------------------------------------------------------------------------
-- Timers
---------------------------------------------------------------------------
local TIMER_TEXT = {
    roll = L["How long the raid has to roll, in a roll-off and a re-rolled tie too."],
    bids = L["How long raiders have to say whether they want a council item."],
    vote = L["The longest the council takes to vote. It ends sooner once everyone has voted; if time runs out first, the most votes win."],
    warning = L["How long before the end of a roll or of council bids raid chat is reminded."],
}

local function BuildTimers()
    local p = NewPage("timers")
    p.widgets = {}
    for i, t in ipairs(ns.TIMERS) do
        p.widgets[i] = Stepper(p, 96,
            function(by) ns.SetTimer(t.key, ns.TimerSet(t.key) + by * t.step) end,
            function() ns.SetTimer(t.key) end,
            function()
                local v = ns.TimerSet(t.key)
                return v == 0 and L["Off"] or ns.Span(v), v ~= t.default
            end)
    end
    p.Fill = function(lay)
        for i, t in ipairs(ns.TIMERS) do
            lay.Setting(t.label, TIMER_TEXT[t.key], p.widgets[i])
            lay.Next()
        end
        lay.Note(p.note(1), L["For the items you run as loot master, from the next one on. The pop-up's and the council's clocks follow yours, whatever they have set. Any time between, typed: /nlc timers roll 45."])
    end
end

---------------------------------------------------------------------------
-- Windows
---------------------------------------------------------------------------
local function SizeStepper(p)
    return Stepper(p, 56,
        function(by) ns.RunQuietly("scale", tostring(floor(ns.WindowScale() * 100 + 0.5) + by * 10)) end,
        function() ns.RunQuietly("scale", "default") end,
        function() return ("%d%%"):format(floor(ns.WindowScale() * 100 + 0.5)), ns.db.scale ~= nil end)
end

-- What a raider sees of the loot: everyone's own, whoever runs it.
local function BuildLoot()
    local p = NewPage("loot")
    p.popup = Choice(p, OnOff(), function() return ns.db.popupOff and "off" or "on" end,
        function(v) ns.RunQuietly("popup", v) end)
    p.drops = Choice(p, OnOff(), function() return ns.RaidLootOn() and "on" or "off" end,
        function(v) ns.RunQuietly("drops", v) end)
    p.bis = Choice(p, { { "none", L["None"] }, { "wowhead", "Wowhead" }, { "icy", "Icy Veins" }, { "both", L["Both"] } },
        ns.BisGuide, function(v) ns.RunQuietly("bis", v) end)
    p.widgets = { p.popup, p.drops, p.bis }
    p.Fill = function(lay)
        lay.Setting(L["Loot pop-up"], L["Main spec, Off spec or Pass, when a roll or council item starts. Without it, type /roll (main spec) or /roll 99 (off spec)."], p.popup)
        lay.Next()
        lay.Setting(L["Raid's loot window"], L["Opens when anyone with the addon loots a boss: what dropped, what's being rolled and who won. Your best in slot is in gold if you don't have it. Not while you're loot master, who has a window of their own. /nlc drops show opens it any time."], p.drops)
        lay.Next()
        lay.Setting(L["Show best in slot"], L["Whose class guides to go by: what they call best, and for which specs, is marked on item tooltips, the loot pop-up and the loot windows. With both, it says which guide when only one calls an item that. Tier tokens count as their pieces."], p.bis)
        lay.Next()
        local picked, own = ns.BisSpecs()
        local specs, now = ns.MySpecs(), {}
        for _, s in ipairs(specs) do if picked and picked[s.spec] then now[#now + 1] = s.name end end
        lay.Setting(L["Your spec, for best in slot"], own and L["Best in slot is for what's ticked, whatever your talents are. The council is told that spec too when you bid."]
            or picked and L["Goes by your talents (now %s). If you gather for another spec than the one you raid in, tick it, or several."]:format(concat(now, ", "))
            or L["Your talents can't be read yet, so nothing is marked as yours. Tick your spec, or several."])
        local chips = { p.pool:Get(L["From my talents"], not own, function() ns.SetBisSpecs({}) end) }
        for i, s in ipairs(specs) do
            chips[i + 1] = p.pool:Get(s.name, own and picked[s.spec], function()
                local keys = {}
                for _, other in ipairs(specs) do
                    local on = own and picked[other.spec] or false
                    if other == s then on = not on end
                    if on then keys[#keys + 1] = other.key end
                end
                ns.SetBisSpecs(keys)
            end)
        end
        lay.Chips(chips)
    end
end

local function BuildWindows()
    local p = NewPage("windows")
    p.auto = Choice(p, { { "on", L["By itself"] }, { "off", L["When I ask"] } },
        function() return ns.db.autoOpenOff and "off" or "on" end,
        function(v) ns.RunQuietly("autoopen", v) end)
    p.size = SizeStepper(p)
    p.widgets = { p.auto, p.size }
    if ns.ShowRaidCheck then -- the raid tools are on
        p.check = Choice(p, { { "on", L["Mine"] }, { "any", L["Anyone's"] }, { "off", L["When I ask"] } },
            function() return ns.db.raidCheckOff and "off" or ns.db.raidCheckAny and "any" or "on" end,
            function(v) ns.RunQuietly("raidcheck", "ready " .. v) end)
        p.widgets[#p.widgets + 1] = p.check
    end
    p.breaks = BreakChoice(p)
    p.widgets[#p.widgets + 1] = p.breaks
    p.Fill = function(lay)
        lay.Setting(L["Loot master's window"], L["Opens when a boss is looted while you're loot master. /nlc show opens it any time."], p.auto)
        lay.Next()
        if p.check then
            lay.Setting(L["Raid check"], L["Who is missing raid buffs, a flask or food, or needs a repair. Opens by itself on a ready check, yours or anyone's; /nlc raidcheck opens it any time."], p.check)
            lay.Next()
        end
        if p.breaks then
            BreakSetting(lay, p.breaks)
            lay.Next()
        end
        lay.Setting(L["Window size"], L["The size of this addon's windows. Default: EllesmereUI's window scale if you use it, else 100%."], p.size)
    end
end

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------
local function BuildRecording()
    local p = NewPage("recording")
    p.quality = Choice(p, { { 2, L["Uncommon"] }, { 3, L["Rare"] }, { 4, L["Epic"] } },
        function() return ns.MinQuality() end,
        function(v) ns.RunQuietly("quality", tostring(v)) end)
    p.where = Choice(p, { { "raids", L["Raids"] }, { "both", L["Raids and dungeons"] } },
        function() return ns.db.dungeons and "both" or "raids" end,
        function(v) ns.RunQuietly("dungeons", v == "both" and "on" or "off") end)
    p.logging = Choice(p, { { "auto", L["If officer"] }, { "on", L["Always"] }, { "off", L["Off"] } },
        function() return ns.db.logging == true and "on" or ns.db.logging == false and "off" or "auto" end,
        function(v) ns.RunQuietly("logging", v) end)
    p.widgets = { p.quality, p.where, p.logging }
    p.Fill = function(lay)
        lay.Setting(L["Drops noted from"], L["The lowest quality noted when it drops. The guild's loot list on Discord takes epics only."], p.quality)
        lay.Next()
        lay.Setting(L["Where"], L["Dungeons only for trying it out: their drops would go to Discord too."], p.where)
        lay.Next()
        lay.Setting(L["Combat log in raids"], ns.IsGuildOfficer() and L["Keeps the game's combat log running in raids, with advanced logging, for Warcraft Logs and the raid check. You're an officer, so If officer means on. Off: left to you."]
            or L["Keeps the game's combat log running in raids, with advanced logging, for Warcraft Logs and the raid check. If officer: only on officers' characters. Off: left to you."], p.logging)
    end
end

---------------------------------------------------------------------------
-- Milestones (officers)
---------------------------------------------------------------------------
-- A box that keeps what's typed into it: saved on Enter and whenever it loses the keyboard (a
-- click elsewhere, another tab, the window closing), so leaving it doesn't throw the change
-- away. Escape puts back what was saved. save gets the trimmed text, or "default" for empty.
local saving = {}
local function SavingBox(box, current, save)
    saving[#saving + 1] = box
    box:SetScript("OnEnterPressed", function(self)
        self.typing = true -- Enter always saves
        self:Commit()
    end)
    box:SetScript("OnEscapePressed", function(self)
        self.typing = nil
        self:ClearFocus()
    end)
    box:HookScript("OnEditFocusGained", function(self)
        self.typing = true
        self.before = self:GetText() or ""
    end)
    box:HookScript("OnEditFocusLost", function(self) self:Commit() end)
    function box:Commit()
        if self.typing then
            self.typing = nil
            local text = self:GetText() or ""
            -- Clicked into and left as it was: nothing to save (the default line may have changed
            -- with the words since, and the old one isn't the player's own).
            local changed = text ~= self.before
            self.before = nil
            text = text:match("^%s*(.-)%s*$")
            if changed and text ~= current() then save(text ~= "" and text or "default") end
        end
        self:ClearFocus()
        self:SetText(current())
    end
    function box:Update()
        if not self.typing then self:SetText(current()) end
    end
end

-- Saves any box still being typed in (the window closing, the page about to be hidden).
local function CommitTyping(except)
    for _, box in ipairs(saving) do
        if box.typing and box:GetParent() ~= except then box:Commit() end
    end
end

---------------------------------------------------------------------------
local function BuildMilestones()
    local p = NewPage("milestones")
    local function Sub(word)
        return function(v)
            ns.RunQuietly("milestones", word .. " " .. v)
        end
    end
    p.on = Choice(p, OnOff(), function() local ms = ns.MS() return ms and ms.on and "on" or "off" end,
        function(v) ns.RunQuietly("milestones", v) end)
    p.tell = Choice(p, OnOff(), function() local ms = ns.MS() return ms and ms.tell and "on" or "off" end, Sub("tell"))
    p.sound = Choice(p, OnOff(), function() local ms = ns.MS() return ms and ms.sound and "on" or "off" end, Sub("sound"))
    p.levels = ns.Input(p, "NoctisLootCouncilOptionsLevels", CTRL_W, L["10, 20, 30, 40, 50, 60"])
    p.levels:SetHeight(24)
    SavingBox(p.levels, function() return concat(ns.Levels(), ", ") end,
        function(text) ns.RunQuietly("milestones", "levels " .. text) end)
    p.widgets = { p.on, p.tell, p.sound, p.levels }
    p.Fill = function(lay)
        if not ns.IsGuildOfficer() then
            lay.Setting(L["Guild level milestones"], L["For officers: this character isn't one, so they do nothing here."])
            return
        end
        lay.Setting(L["Guild level milestones"], L["Reads the guild roster every minute and notes level-ups, for the companion app to post in Discord. Every character on this account."], p.on)
        local ms = ns.MS()
        if not (ms and ms.on) then
            p.tell:Hide()
            p.sound:Hide()
            p.levels:Hide()
            return
        end
        lay.Next()
        lay.Setting(L["Tell me in chat"], L["A line in your own chat window when someone reaches a milestone. Only you see it."], p.tell)
        lay.Next()
        lay.Setting(L["Sound"], L["A sound when someone reaches one: your cue to /reload, so it reaches Discord."], p.sound)
        lay.Next()
        lay.Setting(L["Levels"], L["The levels posted about. Saved when you press Enter or click away (Escape undoes); empty goes back to the default."], p.levels)
    end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Auto-invite: its own tab, and the same three on the raider's page
---------------------------------------------------------------------------
local function InviteWidgets(p, boxName)
    p.inviteOn = Choice(p, OnOff(), function() return ns.AutoInviteOn() and "on" or "off" end,
        function(v) ns.RunQuietly("autoinvite", v) end)
    p.inviteFrom = Choice(p, { { "anyone", L["Anyone"] }, { "guild", L["Guild only"] } },
        function() return ns.db.inviteGuildOnly and "guild" or "anyone" end,
        function(v) ns.RunQuietly("autoinvite", v) end)
    p.inviteWords = ns.Input(p, boxName, CTRL_W, L["inv, invite"])
    p.inviteWords:SetHeight(24)
    SavingBox(p.inviteWords, function() return concat(ns.InviteWords(), ", ") end,
        function(text) ns.RunQuietly("autoinvite", "words " .. text) end)
    return p.inviteOn, p.inviteWords, p.inviteFrom
end

local function FillInvites(lay, p)
    lay.Setting(L["Auto-invite"], L["Invites whoever whispers you one of the words, on its own or in a sentence. For this character only; you're reminded at login while it's on."], p.inviteOn)
    lay.Next()
    lay.Setting(L["Words"], L["Whole words or phrases, with commas between. Saved when you press Enter or click away (Escape undoes); empty goes back to inv, invite."], p.inviteWords)
    lay.Next()
    lay.Setting(L["From"], L["Anyone who whispers, or members of your guild only."], p.inviteFrom)
end

local function BuildInvites()
    local p = NewPage("invites")
    local on, words, from = InviteWidgets(p, "NoctisLootCouncilOptionsInviteWords")
    p.advert = ns.Input(p, "NoctisLootCouncilOptionsInviteAdvert", CTRL_W, L["Raid invites: whisper me inv"])
    p.advert:SetHeight(24)
    p.advert:SetMaxLetters(200)
    SavingBox(p.advert, function() return ns.InviteAdvert() end, function(text) ns.RunQuietly("autoinvite", "message " .. text) end)
    p.post = ns.Button(p, L["Post in guild chat"], 150, function()
        -- What's in the boxes is what's posted, typed or saved: the words first, since the
        -- default line names one.
        words:Commit()
        p.advert:Commit()
        ns.AdvertiseInvites()
        Refresh()
    end, "primary")
    p.post:SetHeight(24)
    p.widgets = { on, words, from, p.advert, p.post }
    p.Fill = function(lay)
        FillInvites(lay, p)
        lay.Next()
        lay.Setting(L["Guild chat advert"], L["A line in guild chat telling people what to whisper. Saved when you press Enter or click away (Escape undoes); empty goes back to the default. Posting turns auto-invite on."], p.advert)
        p.post:ClearAllPoints()
        p.post:SetPoint("TOPLEFT", p.advert, "BOTTOMLEFT", 0, -8)
        p.post:Show()
    end
end

---------------------------------------------------------------------------
-- The rest of a raider's settings: with the Loot tab, all a guild member who doesn't run the loot has
---------------------------------------------------------------------------
local function BuildRaider()
    local p = NewPage("raider")
    p.size = SizeStepper(p)
    -- Off is the default (auto), which is off for anyone who isn't an officer.
    p.logging = Choice(p, { { "on", L["On in raids"] }, { "auto", L["Off"] } },
        function() return ns.db.logging == true and "on" or "auto" end,
        function(v) ns.RunQuietly("logging", v) end)
    p.widgets = { p.size, p.logging, InviteWidgets(p, "NoctisLootCouncilOptionsRaiderInviteWords") }
    p.breaks = BreakChoice(p)
    p.widgets[#p.widgets + 1] = p.breaks
    p.Fill = function(lay)
        if p.breaks then
            BreakSetting(lay, p.breaks)
            lay.Next()
        end
        lay.Setting(L["Window size"], L["The size of this addon's windows. Default: EllesmereUI's window scale if you use it, else 100%."], p.size)
        lay.Next()
        lay.Setting(L["Combat log in raids"], L["Keeps the game's combat log running in raids, with advanced logging, for Warcraft Logs. Officers already do; turn it on if you upload logs yourself."], p.logging)
        lay.Next()
        FillInvites(lay, p)
    end
end

-- Whether this character sees every setting: an officer, or whoever can run the loot in their
-- group right now (leader, assistant, master looter). Everyone else sees the raider's few.
function ns.SeesAllSettings()
    if ns.previewing or ns.IsGuildOfficer() then return true end
    if not (IsInGroup and IsInGroup()) then return false end
    return (UnitIsGroupLeader and UnitIsGroupLeader("player")) or (UnitIsGroupAssistant and UnitIsGroupAssistant("player"))
        or ns.IsLootMaster() or false
end

local TABS = {
    { "loot", L["Loot"], BuildLoot },
    { "raider", L["General"], BuildRaider }, -- only for those who don't see the rest
    { "council", L["Council"], BuildCouncil },
    { "rolls", L["Rolls"], BuildRolls },
    { "timers", L["Timers"], BuildTimers },
    { "windows", L["Windows"], BuildWindows },
    { "recording", L["Recording"], BuildRecording },
    { "milestones", L["Milestones"], BuildMilestones },
    { "invites", L["Invites"], BuildInvites },
}

-- Where a raider finds what an officer has on another tab.
local GENERAL = { raider = true, windows = true, recording = true, invites = true }

local refreshing, again
local function Redraw()
    local all = ns.SeesAllSettings() and true or false
    local open = all and (tab == "raider" and "windows" or tab) or not all and (GENERAL[tab] and "raider" or "loot")
    CommitTyping(pages[open]) -- a page about to be hidden keeps what was typed on it
    local after
    for _, t in ipairs(TABS) do
        local name, b = t[1], frame.tabs[t[1]]
        if name == open then b:Disable() else b:Enable() end
        b:Paint()
        local on = name == "loot" or all == (name ~= "raider")
        b:SetShown(on)
        if on then
            b:ClearAllPoints()
            b:SetPoint("LEFT", after or frame.title, "RIGHT", after and 2 or 14, 0)
            after = b
        end
    end
    local height = MIN_HEIGHT
    for name, page in pairs(pages) do
        Clear(page)
        page:SetShown(name == open)
        if name == open then
            local lay = Layout(page)
            page.Fill(lay)
            for _, w in ipairs(page.widgets or {}) do
                if not w.placed and Typing(w) then w:Hide() end -- its setting has gone from the page
            end
            height = max(height, lay.Height())
        end
    end
    frame:SetHeight(height)
    ns.FitWindow(frame)
end

-- Saving a typed box changes a setting, which asks for a redraw while one may be under way:
-- that one is done once the first has finished.
Refresh = function()
    if not frame or not frame:IsShown() then return end
    if refreshing then
        again = true
        return
    end
    refreshing = true
    local ok, err = pcall(Redraw)
    refreshing = nil
    if not ok then
        again = nil
        error(err, 0)
    end
    if again then
        again = nil
        Refresh()
    end
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilOptions", L["Noctis Loot settings"], WIDTH, MIN_HEIGHT)
    frame = f
    f.fits = true
    f.logo = f:CreateTexture(nil, "ARTWORK")
    f.logo:SetSize(22, 22)
    f.logo:SetTexture(LOGO)
    f.logo:SetPoint("LEFT", f, "TOPLEFT", 10, -ns.HEADER / 2)
    f.title:ClearAllPoints()
    f.title:SetPoint("LEFT", f.logo, "RIGHT", 6, 0)
    f.tabs = {}
    for _, t in ipairs(TABS) do
        local b = ns.Button(f, t[2], 60, function()
            tab = t[1]
            Refresh()
        end, "tab")
        FitWidth(b, t[2], 14)
        b:SetHeight(22)
        f.tabs[t[1]] = b
    end
    for _, t in ipairs(TABS) do t[3]() end
    f.foot = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    f.foot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 14)
    f.foot:SetText(L["Typed instead: /nlc help lists the commands."])
    f.credit = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    f.credit:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, 14)
    f.credit:SetJustifyH("RIGHT")
    f.credit:SetText(Credit())
    f:HookScript("OnShow", Refresh)
    f:HookScript("OnHide", function() CommitTyping() end)
end

-- Opens the settings window, on a tab if given.
function ns.ShowOptions(which)
    if not frame then CreateWindow() end
    if which and pages[which] then tab = which end
    if frame:IsShown() then Refresh() else frame:Show() end
end

function ns.OptionsFrame() return frame end

-- What's shown can change underneath: the group, the guild roster's officer notes, a setting
-- typed in chat.
local function Changed() Refresh() end
ns.On("GROUP_ROSTER_UPDATE", Changed)
ns.On("PARTY_LEADER_CHANGED", Changed)
ns.On("GUILD_ROSTER_UPDATE", Changed)
function ns.OptionsChanged() Refresh() end

ns.Command("options", function(text)
    text = (text or ""):lower()
    ns.ShowOptions(text ~= "" and text or nil) -- a tab it doesn't know opens the one last open
end, L["[loot|council|rolls|timers|windows|recording|milestones|invites]: the settings window (/nlc alone opens it too)"])
ns.Command("settings", function(text) ns.ShowOptions(text ~= "" and text:lower() or nil) end)

---------------------------------------------------------------------------
-- Options > AddOns > Noctis Loot: a page that opens this window
---------------------------------------------------------------------------
local function Register()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
    local f = CreateFrame("Frame", "NoctisLootCouncilSettingsPanel")
    f:Hide()
    local logo = f:CreateTexture(nil, "ARTWORK")
    logo:SetSize(64, 64)
    logo:SetTexture(LOGO)
    logo:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
    local title = ns.Label(f, "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 14, -6)
    title:SetText(L["Noctis Loot"])
    local text = ns.Label(f, "GameFontHighlight", ns.C.dim)
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -10)
    text:SetWidth(520)
    text:SetText(L["The council, rolls, windows and what's noted are set in the addon's own window."])
    local open = ns.Button(f, L["Open the settings"], 160, function()
        if SettingsPanel and HideUIPanel then pcall(HideUIPanel, SettingsPanel) end
        ns.ShowOptions()
    end, "primary")
    open:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -14)
    local credit = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    credit:SetPoint("TOPLEFT", open, "BOTTOMLEFT", 0, -16)
    credit:SetText(Credit())
    local cat = Settings.RegisterCanvasLayoutCategory(f, L["Noctis Loot"])
    Settings.RegisterAddOnCategory(cat)
end

ns.On("PLAYER_LOGIN", function()
    -- The settings API isn't in Forever's documentation: a failure is reported, the rest goes on.
    local ok, err = pcall(Register)
    if not ok and geterrorhandler then geterrorhandler()(err) end
end)
