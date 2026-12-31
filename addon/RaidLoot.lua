-- The raider's loot window: what has dropped, as soon as anyone with the addon opens a body
-- (Seen.lua), what is being rolled or decided right now and how long is left, and who won.
--  * An item that's best in slot for your spec (BestInSlot.lua) and that you don't have is on top, in
--    gold.
--  * It only shows things. Main spec, Off spec and Pass stay in the pop-up (Popup.lua).
--  * It opens by itself when something new drops, not in the middle of a fight, and closes a while after
--    everything has been handed out. Whoever hands out the loot has the loot master's window instead.
-- Nothing is sent for it: it reads the messages the loot master's addon sends anyway, and tonight's
-- drops and awards. /nlc drops off keeps it from opening, for this account.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, pairs, next, type, tonumber, time, floor, max, min = ipairs, pairs, next, type, tonumber, time, math.floor, math.max, math.min
local sort, concat = table.sort, table.concat

local WIDTH, PAD = 360, 12
local INNER = WIDTH - 2 * PAD
local ROWS = 8
local ROW_H, BIS_LINE, GAP = 48, 14, 6 -- a row; what a line about best in slot adds; between rows
local EPIC = 4
local LIVE = 1800         -- a drop nobody has been given yet stays this long
local DONE_FOR = 300      -- and one handed out this long
local CLOSE_AFTER = 60    -- the window closes this long after the last one is
local QUIET = 180         -- a roll or council whose loot master has gone silent, after its time was up
local NO_CLOCK = 600      -- or with no clock running

local frame
local rows = {}
local tick, closing = 0, 0
local known = {}          -- [drop] = true once the window has opened for it: closed by hand, it stays closed.
                          -- Not one that's been handed out: taken back and started again, it's news
local later, fighting = false, false -- to open once the fight is over; a boss is being fought
local extras = {}         -- items the loot master started that aren't among tonight's drops: { extra = true, id, link, n, at,
                          -- had = the copies of that item on the list that aren't this line's, src = the drop its
                          -- awards said they're of (nil: not known; one line never stands for both kinds, or for
                          -- two drops) }
local won = {}            -- [drop or extra] = true: started, and somebody has won it (it may be taken back again)
local results = {}        -- [ns.AwardKey] = the item's link: the awards of the rolls and councils we've seen the end of
local unplaced = {}       -- [ns.AwardKey] = the extra without a src that has a copy for it
local guessed = {}        -- [ns.AwardKey] = true: it has a drop's row, but nobody has said it's of that drop

---------------------------------------------------------------------------
-- What's running
---------------------------------------------------------------------------
-- By its loot master's messages: [name key] = { sid, id, link, phase = "roll"|"tie"|"bids"|"vote"|
-- "rolloff"|"on", open, copies, total, ends|nil, untilAt, over = true once it has ended, from = who says
-- so, mine = true if that's us,
-- row = its drop or extra, lines = the extras it has given to, given = { [extra] = true }; and if it
-- started with an extra, first = that one, before = how many winners that had, free = its copies without one,
-- more = the copies added to it for this, until somebody has won }.
local running = {}

local function Clock(r, seconds)
    r.total, r.ends = seconds, seconds and time() + seconds
    r.untilAt = time() + (seconds and seconds + QUIET or NO_CLOCK)
end

local function Still(r, key)
    if time() <= r.untilAt and (ns.previewing or r.mine or ns.GroupMember(r.from)) then return true end
    running[key] = nil
end

-- What's running for this item, if anything.
local function RunFor(id)
    for key, r in pairs(running) do
        if Still(r, key) and r.id == id then return r end
    end
end

---------------------------------------------------------------------------
-- What to show
---------------------------------------------------------------------------
-- Epics, and anything else once the loot master starts it, until its winner has been seen.
local function Listed(drop)
    return (ns.ItemQuality(drop.link) or 0) >= EPIC or won[drop] or RunFor(drop.id) ~= nil
end

-- Who has what, where no award says so: a loot master without the addon hands things out without a word,
-- but loot chat tells who received them (Discovery.lua). The loot master holding it isn't handing it out.
-- Each line of chat is one copy. One that an award accounts for says nothing more: one of these drops', one of
-- a drop that isn't here (spare), or one taken back, by what was received while it stood. The rest go to the
-- oldest drops with a copy left. drop -> { { who, at }, ... }.
local function Received(drops, handed, spare)
    local out, pool, from = {}, {}, nil
    for _, drop in ipairs(drops) do
        out[drop], pool[drop.id] = {}, {}
        if not from or drop.at < from then from = drop.at end
    end
    if not from then return out end
    local _, master = ns.MasterLooter()
    master = ns.NameKey(master or "")
    local got = ns.db.got
    local start = #got + 1
    while start > 1 and got[start - 1].at >= from - 5 do start = start - 1 end
    for i = start, #got do
        local g, key = got[i], ns.NameKey(got[i].who)
        if pool[g.id] and key ~= master then
            local lines = pool[g.id]
            lines[#lines + 1] = { who = g.who, at = g.at, key = key }
        end
    end
    local function Accounted(id, who, since, till)
        local lines, key = pool[id] or {}, ns.NameKey(who)
        for i, g in ipairs(lines) do
            if g.key == key and g.at >= since - 5 and (not till or g.at <= till) then table.remove(lines, i) return end
        end
    end
    for _, drop in ipairs(drops) do
        for _, e in ipairs(handed[drop] or {}) do Accounted(drop.id, e.who, drop.at) end
    end
    for _, e in ipairs(spare) do
        if e.raid and ns.InRaid(e.raid) then Accounted(e.id, e.who, e.src and e.src.at or e.heard or e.at) end
    end
    for _, e in ipairs(ns.TakenBack()) do Accounted(e.id, e.who, e.since, e.till) end
    for _, drop in ipairs(drops) do
        local lines, left, i = pool[drop.id], drop.n - #(handed[drop] or {}), 1
        while left > 0 and i <= #lines do
            if lines[i].at >= drop.at - 5 then
                out[drop][#out[drop] + 1] = table.remove(lines, i)
                left = left - 1
            else
                i = i + 1
            end
        end
    end
    return out
end

-- How many copies of an item are among this raid's drops.
local function Dropped(id)
    local n = 0
    for _, drop in ipairs(ns.tonight) do
        if drop.id == id and ns.ThisRaids(drop) then n = n + drop.n end
    end
    return n
end

-- This raid's newest row of an item, or of the drop an award was said to be of.
local function RowOf(id, src)
    local e = { id = id, src = src, raid = ns.ThisRaid() }
    for i = #ns.tonight, 1, -1 do
        local drop = ns.tonight[i]
        if drop.id == id and ns.ThisRaids(drop) and (not src or ns.IsFrom(e, drop)) then return drop end
    end
end

-- The awards of the items that weren't among the drops, from those that fit no drop: extra -> { award, ... },
-- and those that fit none of these either.
-- They go by the awards as they stand, so one changed or taken back is here as well.
local function IsExtras(e, x)
    if x.id ~= e.id or not ns.MayBeOf(e, ns.ThisRaid()) then return false end
    if e.src then return x.src ~= nil and ns.IsFrom(e, x.src) end -- else of some other drop, perhaps from before we came
    return not x.src and (e.heard or e.at) >= x.at - 5
end
local function Winners(spare)
    local out = {}
    for _, x in ipairs(extras) do out[x] = {} end
    local rest = {}
    local function Place(e)
        local line
        for _, x in ipairs(extras) do
            if #out[x] < x.n and IsExtras(e, x) then
                line = x
                break
            end
        end
        local to = line and out[line] or rest
        to[#to + 1] = e
    end
    -- First those we've seen the end of: another that has come before its own mustn't have their place.
    for _, e in ipairs(spare) do if results[ns.AwardKey(e)] then Place(e) end end
    for _, e in ipairs(spare) do if not results[ns.AwardKey(e)] then Place(e) end end
    return out, rest
end

-- An extra goes when its drop has been reported after all, and what's known of the one goes for the other; or
-- when it was called off. One whose awards said which drop they're of waits for that very one: the same item
-- may be on another body too. One of which that isn't known gives up a copy for each that's new on the list. An
-- award no row has room for keeps its line in any case. Returns their awards, as Winners does.
local function Reconcile(handed, spare)
    local function Line(e, link)
        local src = e.src and { id = e.id, enc = e.src.enc, body = e.src.body, at = e.src.at, killed = e.src.killed }
        local x = { id = e.id, link = link, n = 0, at = e.heard or e.at, had = Dropped(e.id), src = src, extra = true }
        extras[#extras + 1], won[x] = x, true
        return x
    end
    -- First, an award that didn't say which drop it was of may have been told since: its copy goes with it.
    local function Told(e)
        local x = e.src and unplaced[ns.AwardKey(e)]
        if not x or x.gone then return end
        x.n = max(0, x.n - 1)
        local line
        for _, y in ipairs(extras) do if y.src and y.id == e.id and ns.IsFrom(e, y.src) then line = y break end end
        line = line or Line(e, x.link)
        line.n = line.n + 1
    end
    -- And an award with a row that was told to be of another drop needs a line, but there's no copy more for that:
    -- the one on its row now is what somebody else had a line for, whether they've gone there (and left their copy
    -- behind) or it was taken back from them. left = how many such there may be of each item's.
    local left = {}
    local function Left(e) left[e.id] = (left[e.id] or 0) + 1 end
    if next(unplaced) or next(guessed) then
        for _, drop in ipairs(ns.tonight) do
            for _, e in ipairs(handed[drop] or {}) do
                Told(e)
                if not e.src and unplaced[ns.AwardKey(e)] then Left(e) end
            end
        end
        for _, e in ipairs(spare) do
            Told(e)
            if e.src and guessed[ns.AwardKey(e)] then Left(e) end
        end
    end
    local wins, rest = Winners(spare)
    local function Gone(i, drop)
        local x = table.remove(extras, i)
        x.gone = true
        if not drop then return end
        won[drop] = won[drop] or won[x]
        for _, r in pairs(running) do if r.row == x then r.row = drop end end
    end
    for i = #extras, 1, -1 do
        local x = extras[i]
        local drop = x.src and RowOf(x.id, x.src)
        if drop then
            local more = #wins[x]
            for _, other in ipairs(extras) do -- that drop is no other line's
                if other.id == x.id and not other.src then other.had = other.had + min(x.n - more, drop.n) end
            end
            x.n = more
            if more == 0 then Gone(i, drop) end
        end
    end
    for i = #extras, 1, -1 do
        local x = extras[i]
        local new = x.src and 0 or Dropped(x.id) - x.had
        if new > 0 then
            x.n, x.had = won[x] and max(#wins[x], x.n - new) or 0, x.had + new
            if x.n == 0 then Gone(i, RowOf(x.id)) end
        elseif x.n == 0 or not won[x] and not RunFor(x.id) then
            Gone(i)
        end
    end
    -- One we've seen the end of has a line, though it had a drop's row until another award turned out to be of
    -- that drop, or more were given out than anybody has reported.
    for _, e in ipairs(rest) do
        local link = results[ns.AwardKey(e)]
        if link and ns.MayBeOf(e, ns.ThisRaid()) then
            for i = #extras, 1, -1 do
                local x = extras[i]
                if x.id == e.id and not x.src and (left[e.id] or 0) > 0 and x.n > #wins[x] then
                    x.n, left[e.id] = x.n - 1, left[e.id] - 1
                    if x.n == 0 then Gone(i) end
                    break
                end
            end
            local x = Line(e, link)
            x.n, wins[x] = 1, { e }
        end
    end
    wipe(unplaced)
    wipe(guessed)
    for _, drop in ipairs(ns.tonight) do
        for _, e in ipairs(handed[drop] or {}) do if not e.src then guessed[ns.AwardKey(e)] = true end end
    end
    for _, x in ipairs(extras) do
        for _, e in ipairs(x.src and {} or wins[x]) do
            local key = ns.AwardKey(e)
            if results[key] then unplaced[key] = x end -- (one whose end is still to come gets its copy then: Give)
        end
    end
    return wins
end

local function WinnerText(e)
    local how = e.how and " · " .. ns.HowText(e.how) .. (e.roll and " " .. e.roll or "") or ""
    if ns.NameKey(e.who) == ns.NameKey(ns.PlayerName()) then return L["You won it"] .. how, true end
    return e.who .. how, false
end

-- The lines, in the order they're shown: { drop, run, got = awards, done = when it was, bis, names }.
local function List()
    local out, now = {}, time()
    local handed, spare = ns.HandedOut(extras[1] and extras[1].at)
    local shown = {}
    local function Add(drop, got)
        local run = #got < drop.n and RunFor(drop.id) or nil
        if run and run.over then run = nil end -- only waiting for the rest of its winners' names
        if run and shown[run] then run = nil end -- two of the same item from two bosses: the older one
        if run then shown[run] = true end
        local done
        if #got >= drop.n and not run then
            done = 0
            for _, e in ipairs(got) do
                local at = e.heard or e.at
                if at > done then done = at end
            end
            if now - done > DONE_FOR then return end
        elseif not run and now - drop.at > LIVE then
            return
        end
        local bis, names = ns.BisWanted(drop.id)
        out[#out + 1] = { drop = drop, run = run, got = got, done = done, bis = bis, names = names, place = #out }
    end
    local wins = Reconcile(handed, spare)
    local drops = {}
    for _, drop in ipairs(ns.tonight) do
        if ns.ThisRaids(drop) and Listed(drop) then drops[#drops + 1] = drop end
    end
    local received = Received(drops, handed, spare)
    for _, drop in ipairs(drops) do
        local got = {}
        for _, e in ipairs(handed[drop] or {}) do got[#got + 1] = e end
        for _, g in ipairs(received[drop]) do got[#got + 1] = g end
        Add(drop, got)
    end
    for i = #extras, 1, -1 do Add(extras[i], wins[extras[i]]) end
    local function Rank(r)
        if r.done then return 4 end
        return r.bis == "bis" and 1 or r.run and 2 or 3
    end
    sort(out, function(a, b)
        local x, y = Rank(a), Rank(b)
        if x ~= y then return x < y end
        return a.place < b.place
    end)
    return out
end

local function Undecided(list)
    for _, r in ipairs(list) do if not r.done then return true end end
    return false
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local PHASES = {
    roll = L["Rolling now"], open = L["Open roll now"], tie = L["Rolling again after a tie"], bids = L["Council: taking bids"],
    vote = L["The council is voting"], rolloff = L["Council: roll-off now"], on = L["Being decided now"],
}

-- What a line says about its item, and its colour.
local function StateOf(r)
    local run, got, drop = r.run, r.got, r.drop
    if run then
        local text = PHASES[run.open and run.phase == "roll" and "open" or run.phase]
        if run.copies then text = L["%s · top %d win"]:format(text, run.copies) end
        local left = run.ends and run.ends - time()
        if left and left > 0 then text = L["%s · %s left"]:format(text, ns.Clock(left)) end
        return text, ns.C.white
    end
    if #got > 0 then
        local texts, mine = {}, false
        for i, e in ipairs(got) do
            local text, us = WinnerText(e)
            texts[i], mine = text, mine or us
        end
        local text = concat(texts, "; ")
        if #got < drop.n then text = L["%d of %d handed out · %s"]:format(#got, drop.n, text) end
        return text, mine and ns.C.green or ns.C.dim
    end
    return L["Waiting for the loot master"], ns.C.dim
end

local BEST = {
    bis = L["Best in slot for %s"], some = L["Best in some fights: %s"], have = L["Best in slot for %s: you have it"],
}

local function CreateRow(i)
    local row = ns.Panel(frame)
    row:SetSize(INNER, ROW_H)
    row.icon = ns.ItemIcon(row, 30)
    row.icon:SetPoint("LEFT", row, "LEFT", 7, 0)
    row.item = ns.Label(row, "GameFontNormal")
    row.item:SetPoint("TOPLEFT", row, "TOPLEFT", 46, -7)
    row.item:SetWordWrap(false)
    row.itemTip = ns.TipOver(row.item, row, function() return row.drop and row.drop.link end)
    row.best = ns.Label(row, "GameFontHighlightSmall", ns.C.gold)
    row.best:SetPoint("TOPLEFT", row, "TOPLEFT", 46, -25)
    row.best:SetWordWrap(false)
    row.state = ns.Label(row, "GameFontHighlightSmall", ns.C.dim)
    row.state:SetWordWrap(false)
    row.tag = ns.Panel(row, "gold")
    row.tag:SetSize(62, 18)
    row.tag:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.tag.label = ns.Label(row.tag, "GameFontHighlightSmall", ns.C.ink)
    row.tag.label:SetPoint("CENTER", row.tag, "CENTER", 0, 0)
    row.tag.label:SetText(L["YOUR BiS"])
    ns.FlatText(row.tag.label)
    row.gold = ns.GoldFrame(row)
    row.bar = ns.Bar(row, INNER - 2)
    row.bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 1, 1)
    rows[i] = row
    return row
end

local function Place()
    local at, scale = ns.db.raidLootAt, frame:GetScale() or 1
    frame:ClearAllPoints()
    if at then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", at.x / scale, at.y / scale)
    else
        frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -230)
    end
end

local function Fill(list)
    local boss, mixed = nil, false
    for i, r in ipairs(list) do
        if i > 1 and r.drop.boss ~= boss then mixed = true end
        boss = r.drop.boss
    end
    frame.title:SetText((boss and not mixed and L["Loot"] .. " · " .. boss or L["Loot"]):upper())
    local y = -ns.HEADER - 10
    for i = 1, ROWS do
        local r, row = list[i], rows[i]
        if r then
            row = row or CreateRow(i)
            local drop = r.drop
            local gold = r.bis == "bis" and not r.done
            local h = ROW_H + (r.bis and BIS_LINE or 0)
            local w = INNER - 54 - (gold and 68 or 0)
            row.drop = drop
            row:SetHeight(h)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
            row.icon:SetItem(drop.link)
            row.item:SetText(ns.ItemText(drop.link) .. (drop.n > 1 and " ×" .. drop.n or ""))
            row.item:SetWidth(w)
            row.best:SetText(r.bis and BEST[r.bis]:format(r.names) or "")
            row.best:SetWidth(w)
            local b = (r.bis == "have" or r.done) and ns.C.dim or ns.C.gold
            row.best:SetTextColor(b[1], b[2], b[3])
            local text, c = StateOf(r)
            row.state:SetText(text)
            row.state:SetTextColor(c[1], c[2], c[3])
            row.state:SetWidth(w)
            row.state:ClearAllPoints()
            row.state:SetPoint("TOPLEFT", row, "TOPLEFT", 46, -25 - (r.bis and BIS_LINE or 0))
            row:Tint(gold and "bis" or r.run and "running" or "card")
            row:SetAlpha(r.done and c ~= ns.C.green and 0.6 or 1)
            row.tag:SetShown(gold)
            row.gold:SetShown(gold)
            local left = r.run and r.run.ends and r.run.ends - time()
            row.bar:SetShown(left ~= nil and left > 0)
            -- Inside the gold frame the time is a white line, clear of the frame's own.
            row.bar:SetLook(gold and INNER - 16 or INNER - 2, gold and ns.C.white or ns.C.gold)
            row.bar:ClearAllPoints()
            row.bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", gold and 8 or 1, gold and 5 or 1)
            if left and left > 0 then row.bar:Set(left / r.run.total) end
            row:Show()
            y = y - h - GAP
        elseif row then
            row.drop = nil
            row:Hide()
        end
    end
    frame.empty:SetShown(#list == 0)
    if #list == 0 then y = y - 24 end
    frame.hint:SetText(#list > ROWS and L["And %d more."]:format(#list - ROWS) or L["Hover an item for its stats."])
    frame:SetHeight(-y + 24)
end

local Refresh

-- Nothing left to decide: closed after a while, unless something new comes.
local function CloseSoon()
    closing = closing + 1
    local mine = closing
    C_Timer.After(CLOSE_AFTER, function()
        if closing ~= mine or not frame:IsShown() then return end
        if not Undecided(List()) then frame:Hide() end
    end)
end

local ticking = false
local function Countdown(list)
    for _, r in ipairs(list) do
        if r.run and not ticking then
            local mine = tick
            ticking = true
            C_Timer.After(1, function()
                if tick ~= mine then return end -- hidden since
                ticking = false
                Refresh()
            end)
            return
        end
    end
end

function Refresh()
    if not frame or not frame:IsShown() then
        -- Its own lines are kept up all the same: they go by what comes one thing after another.
        if extras[1] or next(results) then Reconcile(ns.HandedOut(extras[1] and extras[1].at)) end
        return
    end
    local list = List()
    for _, r in ipairs(list) do if r.done then known[r.drop] = nil end end
    Fill(list)
    Countdown(list)
    if Undecided(list) then
        closing, frame.over = closing + 1, nil
    elseif (#list > 0 or frame.byItself) and not frame.over then
        frame.over = true
        CloseSoon()
    end
end

local function CreateWindow()
    frame = ns.Window("NoctisLootCouncilRaidLoot", L["Loot"], WIDTH, 120, true)
    frame:SetFrameStrata("MEDIUM") -- the pop-up goes over it
    frame.title:SetWidth(WIDTH - 50)
    frame.title:SetWordWrap(false)
    frame.empty = ns.Label(frame, "GameFontHighlightSmall", ns.C.dim)
    frame.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD + 2, -ns.HEADER - 14)
    frame.empty:SetText(L["No drops waiting."])
    frame.hint = ns.Label(frame, "GameFontDisableSmall", ns.C.faint)
    frame.hint:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD + 2, 9)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local x, y, scale = self:GetLeft(), self:GetTop(), self:GetScale() or 1
        if type(x) == "number" and type(y) == "number" then ns.db.raidLootAt = { x = x * scale, y = y * scale } end
    end)
    frame:HookScript("OnShow", function()
        frame.over = nil
        Place()
        Refresh()
    end)
    frame:HookScript("OnHide", function() tick, closing, ticking = tick + 1, closing + 1, false end)
end

local function Busy() return not ns.previewing and (fighting or InCombatLockdown and InCombatLockdown()) end

local function Open()
    if Busy() then
        later = true
        return
    end
    later = false
    if not frame then CreateWindow() end
    if frame:IsShown() then return Refresh() end
    frame.byItself = true
    frame:Show()
end

local function InGroup() return ns.previewing or IsInGroup and IsInGroup() end

function ns.RaidLootOn() return not ns.db.raidLootOff end

-- Whether we're one to open it for: not whoever hands out the loot, with a window of their own.
local function Ours()
    if ns.previewing then return ns.PreviewView() == "raider" end
    return ns.RaidLootOn() and InGroup() and not ns.IsLootMaster()
end

-- Opens it if there's anything it hasn't been opened for yet.
local function Want()
    if not ns.db then return end
    if not Ours() then return Refresh() end
    local new = false
    for _, r in ipairs(List()) do
        if not r.done and not known[r.drop] then known[r.drop], new = true, true end
    end
    if new then Open() else Refresh() end
end

-- Someone has reported a drop (Seen.lua), new to us or not.
function ns.DropShown() Want() end

-- Once the game has let us look at a body ourselves (Discovery.lua has, before this).
ns.On("LOOT_OPENED", Want)

---------------------------------------------------------------------------
-- The loot master's messages
---------------------------------------------------------------------------
local function Extra(r, n)
    local x = { id = r.id, link = r.link, n = n, at = time(), had = Dropped(r.id), extra = true }
    extras[#extras + 1] = x
    return x
end

-- What it's shown as: its drop, or for one that hasn't been reported, a line of its own (the same one if
-- it's started again after its winner was taken back).
local function RowFor(r)
    r.lines, r.given = {}, {}
    r.row = ns.OpenDrop(r.id)
    if r.row then return end
    local _, spare = ns.HandedOut(extras[1] and extras[1].at)
    local wins = Winners(spare)
    for _, x in ipairs(extras) do
        if x.id == r.id and #wins[x] < x.n then
            r.row, r.first, r.before, r.free = x, x, #wins[x], x.n - #wins[x]
            r.more = max(0, (r.copies or 1) - r.free)
            x.n = x.n + r.more
            return
        end
    end
    r.row = Extra(r, r.copies or 1)
    r.first, r.before, r.free, r.more = r.row, 0, 0, r.row.n
end

-- The line an award of this roll or council goes on. Only its end says which body it was on, if it does, and that
-- needn't be the one we took it for; nor need two winners of one roll have theirs from the same.
local function LineOf(r, src, key)
    for drop, got in pairs((ns.HandedOut())) do
        for _, e in ipairs(got) do if ns.AwardKey(e) == key then return drop end end
    end
    local e = { id = r.id, src = src, raid = ns.ThisRaid() }
    local function Suits(line)
        if line.gone then return false end
        if line.src then return src ~= nil and ns.IsFrom(e, line.src) end
        return not src or line == r.first and r.before == 0 and not r.given[line]
    end
    if r.row.extra and Suits(r.row) then return r.row end
    for _, line in ipairs(r.lines) do if Suits(line) then return line end end
    return Extra(r, 0)
end

-- Someone has won one.
local function Give(r, who, id, at, src)
    id, at = tonumber(id), tonumber(at)
    local key = id and at and ns.AwardKey({ id = id, who = who, at = at }) or ns.NamedWinner(r.id, who, r.since)
    results[key] = r.link
    if r.more then r.first.n, r.more = max(0, r.first.n - r.more), nil end -- it gets a copy a winner instead
    local x = LineOf(r, src, key)
    won[x], r.row = true, x
    if not x.extra then return end -- a drop's row
    if not r.given[x] then r.lines[#r.lines + 1], r.given[x] = x, true end
    -- Not one of those it has given already, though that may have been taken back or turned up on the list since.
    if x == r.first and r.free > 0 then r.free = r.free - 1 else x.n = x.n + 1 end
    if src and not x.src then src.id, x.src = x.id, src end
    if not x.src then unplaced[key] = x end
end

local function Start(m, r)
    r.from, r.mine, r.since = m.name, m.unit == "player" or nil, time()
    RowFor(r)
    running[m.key] = r
    Want()
end

local function Number(text, default)
    local n = tonumber(text)
    return n and n > 0 and n < 3600 and n or default
end

ns.OnMessage("S", function(m, sid, a, kind, seconds, d, e, f)
    sid = tonumber(sid)
    if not sid or not ns.db or not ns.MayRunLoot(m.unit) then return end
    local r
    if kind == "roll" then
        local copies = tonumber(e)
        r = { sid = sid, id = ns.ItemID(a), link = a, phase = "roll", open = d == "open" or nil,
            copies = copies and copies > 1 and copies < 100 and copies or nil }
    elseif kind == "council" and ns.NameKey(d) == m.key then
        local id = tonumber(a)
        local item = id and ns.db.items[id]
        r = { sid = sid, id = id, link = f and f ~= "" and f or item and item.link or "item:" .. tostring(a), phase = "bids" }
    end
    if not r or not r.id then return end
    Clock(r, Number(seconds, 30))
    Start(m, r)
end)

ns.OnMessage("P", function(m, sid, phase, seconds)
    local r = running[m.key]
    if not r or r.sid ~= tonumber(sid) or not PHASES[phase] then return end
    r.phase = phase
    Clock(r, Number(seconds, phase ~= "vote" and 30 or nil))
    Refresh()
end)

-- Still on it, as said now and then with no clock running, and when someone comes in or reloads.
ns.OnMessage("H", function(m, sid, id, left)
    sid, id = tonumber(sid), tonumber(id)
    if not sid or not id or not ns.db or not ns.MayRunLoot(m.unit) then return end
    local r = running[m.key]
    if r and r.sid == sid then
        r.untilAt = time() + (tonumber(left) or 0) + NO_CLOCK
        return
    end
    local item = ns.db.items[id]
    r = { sid = sid, id = id, link = item and item.link or "item:" .. id, phase = "on" }
    Clock(r, Number(left))
    Start(m, r)
end)

ns.OnMessage("E", function(m, sid, winner, id, at, enc, body, age, since)
    local r = running[m.key]
    if not r or r.sid ~= tonumber(sid) then return end
    if not ns.MayRunLoot(m.unit) then winner = nil end -- not any more: it's over, and nobody has won
    if winner and winner ~= "" then
        Give(r, winner, id, at, ns.SourceOf(enc, body, age, since))
    end
    -- A roll for several says each of its winners: over once the last of them has.
    r.untilAt, r.over = time() + 1, true
    if not (r.copies and winner and winner ~= "") then running[m.key] = nil end
    Refresh()
    if C_Timer and C_Timer.After then C_Timer.After(2, Refresh) end
end)

---------------------------------------------------------------------------
-- When things change
---------------------------------------------------------------------------
local dropsChanged = ns.DropsChanged
ns.DropsChanged = function()
    dropsChanged()
    Refresh()
end

ns.On("GET_ITEM_INFO_RECEIVED", function() -- names and qualities the client hadn't loaded
    if frame and frame:IsShown() then Refresh() end
end)

ns.On("ENCOUNTER_START", function()
    fighting = true
    if frame and frame:IsShown() then
        later = Undecided(List())
        frame:Hide()
    end
end)

local function After()
    if not later or Busy() then return end
    later = false
    if Ours() and Undecided(List()) then Open() end
end
ns.On("ENCOUNTER_END", function()
    fighting = false
    After()
end)
ns.On("PLAYER_REGEN_ENABLED", After)
ns.On("PLAYER_ENTERING_WORLD", function() fighting = false end)

ns.On("GROUP_ROSTER_UPDATE", function()
    if InGroup() then return end
    wipe(running)
    wipe(extras)
    wipe(won)
    wipe(results)
    wipe(unplaced)
    wipe(guessed)
    later = false
    if frame then frame:Hide() end
end)

-- Forgets what it knows of (the preview starting, ending or going to another view).
function ns.DropRaidLoot()
    wipe(running)
    wipe(extras)
    wipe(won)
    wipe(results)
    wipe(unplaced)
    wipe(guessed)
    later = false
    if frame then frame:Hide() end
end

ns.Command("drops", function(text)
    text = text:lower()
    if text == "show" then
        if not frame then CreateWindow() end
        frame.byItself = nil -- then it's open until it's closed, or what's on it has been handed out
        frame:Show()
        return
    end
    if text == "off" then
        ns.db.raidLootOff, later = true, false
        if frame then frame:Hide() end
    elseif text == "on" then
        ns.db.raidLootOff = nil
    end
    ns.OptionsChanged()
    ns.Say(ns.RaidLootOn()
        and L["The raid's loot window opens when someone with the addon loots a boss: what dropped, what's being rolled and who won. Not if you're the loot master, who has a window of their own. /nlc drops off keeps it closed, /nlc drops show opens it now."]
        or L["The raid's loot window stays closed. /nlc drops show opens it once, /nlc drops on lets it open by itself."])
end, L["[show|on|off]: the raid's loot window: what dropped, what's being rolled and who won"])
