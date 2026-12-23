-- The raid check's window: a line for each buff, flasks, food and durability, with who is missing it. It
-- follows the raid while it's open (every 2 seconds), and keeps what it last saw during a fight,
-- when the game hides buffs. Opens with /nlc raidcheck, the button in the loot master's window, or
-- a ready check: ours, or anyone's if that's chosen.
local ns = NoctisLootCouncilNS -- the loot addon's, which this one needs
if not ns then return end
local L = ns.L

local ipairs, type, concat, max, ceil = ipairs, type, table.concat, math.max, math.ceil

local WIDTH, PAD, EVERY = 660, 16, 2
local NAMES_X, TELL_W, FROM_W = 220, 90, 150
local NAMES_W = WIDTH - NAMES_X - TELL_W - 2 * PAD - 12

local frame, rows, last, tick = nil, {}, nil, 0

local function TextHeight(fs, width)
    local h = fs.GetStringHeight and fs:GetStringHeight()
    if type(h) == "number" and h > 0 then return h end
    return max(1, ceil((fs:GetStringWidth() or 0) / width)) * 13
end

local WHY = { offline = L["offline"], dead = L["dead"], far = L["too far away"], hidden = L["hidden by the game"] }

local function Row(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, frame)
    row:SetWidth(WIDTH - 2)
    row.rule = ns.Rule(row, 0)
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

-- Who needs a repair, and whose addon hasn't said (the first few by name).
local MOST_UNKNOWN = 8
local function Worn(line)
    local names, unknown = {}, {}
    for i, m in ipairs(line.missing) do names[i] = ("%s %s"):format(ns.ClassName(m.unit, m.name, m.class), line.detail[m]) end
    for i, m in ipairs(line.unknown) do
        if i <= MOST_UNKNOWN then unknown[i] = ns.ClassName(m.unit, m.name, m.class) end
    end
    local out = #names > 0 and concat(names, ", ") or L["Nobody needs a repair"]
    if #unknown == 0 then return #names > 0 and out or nil, false end
    local text = concat(unknown, ", ")
    if #line.unknown > MOST_UNKNOWN then text = L["%s and %d more"]:format(text, #line.unknown - MOST_UNKNOWN) end
    return out .. "\n" .. L["No answer from: %s"]:format(text), true
end

local function Names(line)
    if line.key == "repair" then return Worn(line) end
    local names, soon = {}, {}
    for i, m in ipairs(line.missing) do names[i] = ns.ClassName(m.unit, m.name, m.class) end
    if line.jobs and #line.jobs > 1 then -- several paladins give it: whose each one is
        names = {}
        for _, job in ipairs(line.jobs) do
            local theirs = {}
            for i, m in ipairs(job.missing) do theirs[i] = ns.ClassName(m.unit, m.name, m.class) end
            if #theirs > 0 then names[#names + 1] = L["%s: %s"]:format(First(job.by), concat(theirs, ", ")) end
        end
        names = { concat(names, "; ") ~= "" and concat(names, "; ") or nil }
    end
    for i, s in ipairs(line.soon) do
        soon[i] = L["%s (%d min)"]:format(ns.ClassName(s[1].unit, s[1].name, s[1].class), s[2])
    end
    local out = #names > 0 and concat(names, ", ") or nil
    if #soon > 0 then
        local text = L["Running out: %s"]:format(concat(soon, ", "))
        out = out and out .. "\n" .. text or text
    end
    return out, #soon > 0 and #names > 0
end

local function Fill()
    local f = frame
    local now = ns.RaidCheck()
    if now then last = now end
    for _, row in ipairs(rows) do row:Hide() end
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
    f:HookScript("OnHide", function() tick = tick + 1 end)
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
