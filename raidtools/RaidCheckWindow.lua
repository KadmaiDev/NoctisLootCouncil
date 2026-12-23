-- The raid check's window: a line for each buff, flasks, food and durability, with who is missing it. It
-- follows the raid while it's open (every 2 seconds), and keeps what it last saw during a fight,
-- when the game hides buffs. Opens with /nlc raidcheck, the button in the loot master's window, or
-- a ready check: ours, or anyone's if that's chosen.
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end
local L = ns.L

local ipairs, type, concat, max, ceil, floor = ipairs, type, table.concat, math.max, math.ceil, math.floor

local WIDTH, PAD, EVERY = 660, 16, 2
local NAMES_X, TELL_W, FROM_W = 220, 90, 150
local NAMES_W = WIDTH - NAMES_X - TELL_W - 2 * PAD - 12

local frame, rows, last, tick = nil, {}, nil, 0
local over -- the row under the mouse

local function Left()
    if not over then return end
    over.lit:Hide()
    over = nil
    ns.HideTip()
end

local function TextHeight(fs, width)
    local h = fs.GetStringHeight and fs:GetStringHeight()
    if type(h) == "number" and h > 0 then return h end
    return max(1, ceil((fs:GetStringWidth() or 0) / width)) * 13
end

local WHY = { offline = L["offline"], dead = L["dead"], far = L["too far away"], hidden = L["hidden by the game"] }

local Tip -- (row): the line's names, one to a line, beside the window

local function Row(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetWidth(WIDTH - 2)
    row.rule = ns.Rule(row, 0)
    row.lit = row:CreateTexture(nil, "BACKGROUND")
    row.lit:SetAllPoints(row)
    row.lit:SetColorTexture(1, 1, 1, 0.05)
    row.lit:Hide()
    row:EnableMouse(true)
    if row.SetMouseClickEnabled then row:SetMouseClickEnabled(false) end -- clicks go through, to drag the window
    row:SetScript("OnEnter", function(self)
        Left() -- the row before, should its OnLeave come later
        over = self
        self.lit:Show()
        Tip(self)
    end)
    row:SetScript("OnLeave", function(self) if over == self then Left() end end)
    row.label = ns.Label(row, "GameFontHighlight")
    row.label:SetPoint("TOPLEFT", row, "TOPLEFT", PAD, -9)
    row.label:SetWidth(FROM_W)
    row.label:SetWordWrap(false)
    row.from = ns.Label(row, "GameFontHighlightSmall", ns.C.dim) -- who gives it
    row.from:SetPoint("TOPLEFT", row, "TOPLEFT", PAD, -26)
    row.from:SetWidth(FROM_W)
    row.count = ns.Label(row, "GameFontNormal")
    row.count:SetPoint("TOPLEFT", row, "TOPLEFT", PAD + 154, -9)
    row.count:SetWidth(46)
    row.names = ns.Label(row, "GameFontHighlightSmall")
    row.names:SetPoint("TOPLEFT", row, "TOPLEFT", NAMES_X, -10)
    row.names:SetWidth(NAMES_W)
    row.tell = ns.Button(row, L["Tell the raid"], TELL_W, function()
        if row.line then ns.TellRaidCheck(row.line) end
    end, "ghost")
    row.tell:SetHeight(22)
    row.tell:SetPoint("TOPRIGHT", row, "TOPRIGHT", -PAD, -5)
    rows[i] = row
    return row
end

-- A giver by first name, in their class's colour.
local function First(m) return ns.ClassName(m.unit, m.name:match("^%S+") or m.name, m.class) end

-- Names, each by `write`: all of them up to `most`, else the first few and how many more, so the window
-- fits the screen with a whole raid missing everything ("Tell the raid" names everyone).
local MOST = 8
local function Some(list, most, write)
    local shown, out = #list > most and most - 2 or #list, {}
    for i = 1, shown do out[i] = write(list[i]) end
    local text = concat(out, ", ")
    return shown < #list and L["%s and %d more"]:format(text, #list - shown) or text
end

local function Name(m) return ns.ClassName(m.unit, m.name, m.class) end

-- Who needs a repair, and whose addon hasn't said.
local function Worn(line)
    local names = #line.missing > 0 and Some(line.missing, MOST, function(m) return ("%s %s"):format(Name(m), line.detail[m]) end)
    if #line.unknown == 0 then return names or nil, false end
    return (names or L["Nobody needs a repair"]) .. "\n" .. L["No answer from: %s"]:format(Some(line.unknown, MOST, Name)), true
end

local function Names(line)
    if line.key == "repair" then return Worn(line) end
    local out = #line.missing > 0 and Some(line.missing, MOST, Name) or nil
    if out and line.jobs and #line.jobs > 1 then -- several paladins give it: whose each one is
        local names = {}
        for _, job in ipairs(line.jobs) do
            if #job.missing > 0 then
                names[#names + 1] = L["%s: %s"]:format(First(job.by), Some(job.missing, max(3, floor(MOST / #line.jobs)), Name))
            end
        end
        out = concat(names, "; ")
    end
    if #line.soon == 0 then return out, false end
    local text = L["Running out: %s"]:format(Some(line.soon, MOST, function(s) return L["%s (%d min)"]:format(Name(s[1]), s[2]) end))
    return out and out .. "\n" .. text or text, out ~= nil
end

function Tip(row)
    local tip, line = GameTooltip, row.line
    if not tip or not line then return end
    local gold, white, dim = ns.C.gold, ns.C.white, ns.C.dim
    tip:SetOwner(row, "ANCHOR_NONE")
    tip:ClearAllPoints()
    tip:SetPoint("TOPLEFT", row, "TOPRIGHT", 6, 0)
    tip:AddDoubleLine(row.label:GetText(), ("%d/%d"):format(line.have, line.want), white[1], white[2], white[3], gold[1], gold[2], gold[3])
    local any
    local function List(head, list, write)
        if #list == 0 then return end
        any = true
        tip:AddLine(" ")
        tip:AddLine(("%s (%d)"):format(head, #list), gold[1], gold[2], gold[3])
        for _, e in ipairs(list) do
            local name, more = write(e)
            if more then
                tip:AddDoubleLine(name, more, 1, 1, 1, dim[1], dim[2], dim[3])
            else
                tip:AddLine(name, 1, 1, 1)
            end
        end
    end
    local function Worn(m) return Name(m), line.detail[m] end
    if line.key == "repair" then
        List(L["Needs a repair"], line.missing, Worn)
        List(L["No answer"], line.unknown, Name)
        List(L["Fine"], line.fine, Worn)
    else
        if line.jobs then -- by whose job it is
            for _, job in ipairs(line.jobs) do List(L["Missing, from %s"]:format(First(job.by)), job.missing, Name) end
        else
            List(line.each > 1 and L["Fewer than %d"]:format(line.each) or L["Missing"], line.missing, Name)
        end
        List(L["Running out"], line.soon, function(s) return Name(s[1]), L["%d min"]:format(s[2]) end)
    end
    if not any then tip:AddLine(L["Everyone has it"], dim[1], dim[2], dim[3]) end
    tip:Show()
end

local function Fill()
    local f = frame
    local now = ns.RaidCheck()
    if now then last = now end
    local y = -ns.HEADER - 34
    if not last then
        f.state:SetText(L["Buffs can't be read during a fight. This fills in when it ends."])
    elseif now then
        f.state:SetText(L["%d checked. Only buffs someone in the group can give are listed."]:format(now.checked))
    else
        f.state:SetText(L["In a fight, when buffs can't be read: this is how it was at %s."]:format(date("%H:%M", last.at)))
    end
    for i, line in ipairs(last and last.lines or {}) do
        local row = Row(i)
        row.line = line
        row.label:SetText(line.each > 1 and L["%s (%d each)"]:format(line.label, line.each) or line.label)
        row.count:SetText(("%d/%d"):format(line.have, line.want))
        local c = #line.missing == 0 and ns.C.green or ns.C.gold
        row.count:SetTextColor(c[1], c[2], c[3])
        local names, both = Names(line)
        row.names:SetText(names or line.key == "repair" and L["Nobody needs a repair"] or L["Everyone has it"])
        c = names and ns.C.white or ns.C.dim
        row.names:SetTextColor(c[1], c[2], c[3])
        row.tell:SetShown(#line.missing > 0)
        local from = {}
        for n, m in ipairs(line.from or {}) do from[n] = First(m) end
        row.from:SetText(concat(from, ", "))
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", f, "TOPLEFT", 1, y)
        local h = max(32, TextHeight(row.names, NAMES_W) + (both and 13 or 0) + 20, #from > 0 and 26 + TextHeight(row.from, FROM_W) + 7 or 0)
        row:SetHeight(h)
        row:Show()
        y = y - h
    end
    -- Only those left over are hidden: hiding the one under the mouse would lose its names.
    for i = (last and #last.lines or 0) + 1, #rows do
        if rows[i] == over then Left() end
        rows[i]:Hide()
    end
    if over then Tip(over) end
    local away = {}
    for i, m in ipairs(last and last.away or {}) do
        away[i] = ("%s (%s)"):format(ns.ClassName(m.unit, m.name, m.class), WHY[m.why] or "?")
    end
    local notes = {}
    if #away > 0 then notes[1] = L["Not checked: %s"]:format(concat(away, ", ")) end
    local silent = {}
    for i, m in ipairs(last and last.silent or {}) do silent[i] = ns.ClassName(m.unit, m.name, m.class) end
    if #silent > 0 then
        notes[#notes + 1] = L["No assignments known from: %s (PallyPower or Oathkeeper shares them)"]:format(concat(silent, ", "))
    end
    f.away:SetText(concat(notes, "\n"))
    f.away:ClearAllPoints()
    f.away:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y - 10)
    f:SetHeight(-y + 10 + (#notes > 0 and TextHeight(f.away, WIDTH - 2 * PAD) + (#notes - 1) * 13 + 12 or 4))
end

local function Follow()
    if not frame:IsShown() then return end
    if not ns.BuffsHidden() then ns.AskDurability() end
    Fill()
    tick = tick + 1
    local mine = tick
    C_Timer.After(EVERY, function() if tick == mine then Follow() end end)
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilRaidCheck", L["Raid check"], WIDTH, 300)
    frame = f
    f.state = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.state:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -ns.HEADER - 12)
    f.state:SetWidth(WIDTH - 2 * PAD)
    f.away = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.away:SetWidth(WIDTH - 2 * PAD)
    f:HookScript("OnHide", function()
        tick = tick + 1
        Left()
    end)
end

function ns.ShowRaidCheck()
    if not frame then CreateWindow() end
    if not frame:IsShown() then last = nil end -- an old check says nothing about now
    if not ns.previewing then ns.AskBlessings() end
    frame:Show()
    Follow()
end

-- A ready check: the moment to look. Ours alone, unless any is chosen.
ns.On("READY_CHECK", function(who)
    if ns.previewing or ns.db.raidCheckOff or ns.BuffsHidden() then return end
    local me = ns.NameKey(ns.PlayerName())
    if ns.db.raidCheckAny or me and ns.NameKey(who) == me then ns.ShowRaidCheck() end
end)
