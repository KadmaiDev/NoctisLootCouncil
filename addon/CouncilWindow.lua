-- The council window: what the council sees while it decides a council item (the mockup's
-- "What the council sees"). Main-spec bids are the candidates; under each, the tags and note
-- from their pop-up, and whether a guide recommends the item for them. Columns: what they wear now
-- (both rings, both trinkets), their gear score and how many recommended pieces they have, unless the loot master has those off, what they've won before
-- tonight (from this addon's own loot log) and the votes. Once voting starts, a line under each
-- candidate says who voted for them and why, as the votes come in, whether or not you've voted
-- yourself. Off-spec bids are listed below.
-- Opens on the loot master's addon and each council member's when an item starts.
--
-- Council members tick why (the rules' reasons, at least one, posted in the loot log) and vote
-- with the row's button (again to take it back; for several candidates if the loot master allows
-- it, /nlc multivote); the loot master also
-- has Award (with a reason, required), Roll off between the most-voted, Close bids / Count
-- votes now, and Call off.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, pairs, time, floor, ceil, concat, type, tostring, select = ipairs, pairs, time, math.floor, math.ceil, table.concat, type, tostring, select

local WIDTH, HEIGHT = 940, 640                  -- with ROWS rows of ROW_H
local PAD = 16
local ROWS = 8
local ROW_H = 40
local VOTE_H = 54                               -- a row's from the vote on, with the line of who voted for them.
                                                -- All at once, so no Vote button moves as votes come in
local TABLE_Y = -ns.HEADER - 96                 -- the candidates' table, from the window's top
local COLS = { name = 10, wears = 190, earlier = 574, votes = 736, button = 772 } -- from the table's left
local NUMBER_W = 46                             -- the gear score's column and the recommended count's, left of
                                                -- `earlier`, each only when it's shown; what they wear has the rest
local BIS_H = 18                                -- the line saying who it's recommended for, when there is one
local BIS_MOST = 140                            -- and the most letters that fit in it

local frame, rows = nil, {}
local tick = 0
local page, pageSid = 1, nil -- more than ROWS candidates: which ROWS are shown

local function Me() return ns.NameKey(ns.PlayerName()) end

-- A worn item as the game writes it (its link: the name in its quality's colour). One the client
-- hasn't loaded is asked for, once, and shows as its ID until it has.
local asked = {}
local function ItemName(id)
    if not id or id == 0 then return L["nothing"] end
    local GetInfo = C_Item and C_Item.GetItemInfo
    local name, link
    if GetInfo then name, link = GetInfo(id) end
    if ns.Plain(link) and type(link) == "string" then return link end
    if ns.Plain(name) and type(name) == "string" then return name end
    if not asked[id] and C_Item and C_Item.RequestLoadItemDataByID then
        asked[id] = true
        pcall(C_Item.RequestLoadItemDataByID, id)
    end
    return "item:" .. id
end

-- What a candidate has won before tonight, from our own loot log: "2 items, last 4 days ago".
function ns.EarlierLoot(key)
    local since, n, last = ns.NightStart(), 0, nil
    for _, e in ipairs(ns.db.log) do
        if e.at < since and ns.NameKey(e.who) == key and ns.CountsAsWin(e) then
            n = n + 1
            last = e.at
        end
    end
    if n == 0 then return L["none yet"] end
    local days = floor((time() - last) / 86400)
    local ago = days == 0 and L["today"] or days == 1 and L["yesterday"] or L["%d days ago"]:format(days)
    return (n == 1 and L["1 item, %s"] or L["%d items, last %s"]):format(n == 1 and ago or n, ago)
end

-- The candidates with the most votes (all candidates if nobody has voted).
local function MostVoted(s)
    local counts = ns.Tally(s)
    local best, keys = 0, {}
    for key, c in pairs(counts) do
        if c > best then best, keys = c, { key } elseif c == best then keys[#keys + 1] = key end
    end
    if best == 0 then keys = ns.CouncilPool(s) end
    table.sort(keys)
    return keys
end

local function PhaseText(s)
    if s.phase == "done" then
        return s.winner and L["Awarded to %s."]:format(s.winner) or L["Finished."]
    elseif s.phase == "rolloff" then
        return L["Roll-off running."]
    end
    if s.phase == "vote" and not s.ends and not s.settles then return L["The loot master decides: award it, or roll off."] end
    if s.phase == "vote" and s.settles then
        local at = s.ends and s.ends < s.settles and s.ends or s.settles -- the vote's own end may come first
        return L["All votes in: counted in %s unless one changes"]:format(ns.Clock(at - time()))
    end
    local left = s.ends and s.ends - time() or 0
    if left < 0 then left = 0 end
    local clock = ("%d:%02d"):format(floor(left / 60), left % 60)
    return s.phase == "bids" and L["Bids close in %s"]:format(clock) or L["Votes close in %s, then the top candidates roll off"]:format(clock)
end

local function CouncilLine(s)
    local parts = {}
    for _, name in ipairs(s.council) do
        local key = ns.NameKey(name)
        local state
        if not ns.CanVote(s, key) then state = L["sits out: a candidate"]
        elseif s.votes[key] then state = L["voted"]
        else state = L["not yet"] end
        parts[#parts + 1] = (key == Me() and L["%s (you)"]:format(name) or name) .. " · " .. state
    end
    return L["Council: %s"]:format(concat(parts, "   "))
end

-- A council member as the votes' line has them: "You", or their first name (the whole name if
-- another on the council shares it), in their class's colour.
local function Voter(s, v)
    if v.key == Me() then return L["You"] end
    local first = v.name:match("^%S+") or v.name
    for _, name in ipairs(s.council) do
        if ns.NameKey(name) ~= v.key and name:match("^%S+") == first then first = v.name end
    end
    local m = ns.GroupMember(v.name)
    return ns.ClassName(m and m.unit, first, m and m.class)
end

-- "Seren: biggest upgrade, less loot so far   Doran: class fit": who voted for a candidate and why.
local function VotersLine(s, votes)
    local parts = {}
    for i, v in ipairs(votes) do parts[i] = L["%s: %s"]:format(Voter(s, v), concat(v.why, ", ")) end
    return concat(parts, "   ")
end

-- The same under the mouse, a line each, for when they don't all fit.
local function VotersTip(self)
    local s, tip, b = ns.CouncilSession(), GameTooltip, self.row.bid
    local votes = s and b and ns.VotesFor(s, b.key) or {}
    if not tip or #votes == 0 then return end
    local gold, dim = ns.C.gold, ns.C.dim
    tip:SetOwner(self, "ANCHOR_RIGHT")
    tip:AddLine(L["Votes for %s"]:format(b.name), gold[1], gold[2], gold[3])
    for _, v in ipairs(votes) do
        tip:AddDoubleLine(Voter(s, v), concat(v.why, ", "), 1, 1, 1, dim[1], dim[2], dim[3])
    end
    tip:Show()
end

-- A candidate's gear score or recommended count under the mouse: what it is.
local function NumberTip(self, title, text)
    local tip = GameTooltip
    if not tip then return end
    local gold, dim = ns.C.gold, ns.C.dim
    tip:SetOwner(self, "ANCHOR_RIGHT")
    tip:AddLine(title, gold[1], gold[2], gold[3])
    tip:AddLine(text, dim[1], dim[2], dim[3], true)
    tip:Show()
end
local function ScoreTip(self)
    local b = self.row.bid
    if b and b.score then NumberTip(self, L["Gear score %s"]:format(ns.ScoreText(b.score)), L["The average item level of everything they have on."]) end
end
local function CountTip(self)
    local b = self.row.bid
    if b and b.have then
        NumberTip(self, L["Recommended pieces: %d"]:format(b.have), L["How many of the pieces they have on are recommended for their spec by Wowhead's guides (%s)."]:format(ns.BIS_DATE))
    end
end

-- The columns for this session: the gear score, the recommended count, both or neither, and what's
-- left for what they wear now.
local function Columns(scores, counts)
    local shape = (scores and "g" or "") .. (counts and "c" or "")
    if frame.shape == shape then return end
    frame.shape = shape
    local x = COLS.earlier
    local function Put(on, name)
        if on then x = x - NUMBER_W end
        frame[name .. "Head"]:SetShown(on)
        frame[name .. "Head"]:ClearAllPoints()
        frame[name .. "Head"]:SetPoint("LEFT", frame.table, "TOPLEFT", x, -13)
        for _, row in ipairs(rows) do
            row[name]:ClearAllPoints()
            row[name]:SetPoint("TOPLEFT", row, "TOPLEFT", x - 1, -6)
            row[name .. "Tip"]:ClearAllPoints()
            row[name .. "Tip"]:SetPoint("TOPLEFT", row, "TOPLEFT", x - 1, -4)
        end
    end
    Put(counts, "have")
    Put(scores, "score")
    frame.wearsW = x - COLS.wears - 10
end

-- The council's line and the table, lower when there's a line about who it's recommended for above them.
local function Place(down)
    if frame.down == down then return end
    frame.down = down
    frame.council:ClearAllPoints()
    frame.council:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -ns.HEADER - 66 - down)
    frame.table:ClearAllPoints()
    frame.table:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, TABLE_Y - down)
end

local function Refresh()
    if not frame or not frame:IsShown() then return end
    local s = ns.CouncilSession()
    if not s then return frame:Hide() end
    local item = s.id and ns.db.items[s.id]
    frame.item:SetText(ns.ItemText(s.link))
    frame.icon:SetItem(s.link:find("|Hitem:") and s.link or s.id)
    frame.priority:SetText(item and item.note or "")
    frame.phase:SetText(PhaseText(s))
    frame.council:SetText(CouncilLine(s))
    -- Who it's recommended for, by any guide that's shown: there's no room to say whose. The item's
    -- tooltip does, and has the rest.
    local best = ns.BisLines(s.id or s.link, { p = true }, true)[1]
    local text = best and L["%s for %s"]:format(best[1], best[2]) or ""
    -- Too long with the specs (half the raid's, for some rings): just the classes.
    if #(text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) > BIS_MOST then
        text = L["%s for %s"]:format(best[1], ns.BisClasses(s.id or s.link))
    end
    frame.bis:SetText(text)
    Place(best and BIS_H or 0)
    Columns(s.scores or false, s.counts and ns.BisOn() or false)
    local counts = ns.Tally(s)
    local me = Me()
    local voting = s.phase == "vote" and ns.CanVote(s, me)
    local lm = s.mine and s.phase == "vote"
    local list, offSpec = {}, {}
    for _, b in ipairs(ns.Candidates(s)) do
        if ns.IsCandidate(s, b.key) then list[#list + 1] = b else offSpec[#offSpec + 1] = b end
    end
    if pageSid ~= s.sid then
        page, pageSid = 1, s.sid
        frame.reason:SetText("") -- the last item's reason isn't this one's (the window may have stayed open)
    end
    local pages = math.max(1, ceil(#list / ROWS))
    if page > pages then page = pages end
    local first = (page - 1) * ROWS
    local shown = math.max(3, math.min(ROWS, #list - first))
    local rowH = s.phase == "bids" and ROW_H or VOTE_H
    frame.table:SetHeight(27 + shown * rowH)
    frame:SetHeight(HEIGHT - ROWS * ROW_H + shown * rowH + frame.down)
    for i = 1, ROWS do
        local row, b = rows[i], list[first + i]
        row.bid = b
        row:SetHeight(rowH)
        row:SetShown(b ~= nil)
        if b then
            -- By name, not the unit the bid came from: raid slots move, and people leave.
            local now = ns.GroupMember(b.name)
            row.name:SetText(ns.ClassName(now and now.unit, b.name, b.class) .. (b.trial and " · " .. L["trial"] or "")
                .. (not now and " · " .. L["left the group"] or ""))
            -- What they wear in the item's slot (two for rings, trinkets and one-handers), each
            -- with the game's tooltip under the mouse.
            local gear = b.gear or {}
            local n = math.min(#gear, #row.worn)
            local w = n > 1 and floor((frame.wearsW - 6) / 2) or frame.wearsW
            for i, cell in ipairs(row.worn) do
                cell:SetShown(i <= n)
                if i <= n then
                    cell.id = gear[i]
                    cell:SetWidth(w)
                    cell:ClearAllPoints()
                    cell:SetPoint("TOPLEFT", row, "TOPLEFT", COLS.wears - 1 + (i - 1) * (w + 6), -6)
                    cell.text:SetText(ns.ItemText(ItemName(gear[i])))
                end
            end
            row.wears:SetText(n == 0 and "-" or "")
            row.score:SetText(s.scores and (b.score and ns.ScoreText(b.score) or "-") or "")
            row.scoreTip:SetShown(s.scores and b.score ~= nil or false)
            local counted = s.counts and ns.BisOn()
            row.have:SetText(counted and tostring(b.have or "-") or "")
            row.haveTip:SetShown(counted and b.have ~= nil or false)
            row.earlier:SetText(ns.EarlierLoot(b.key))
            row.votes:SetText(tostring(counts[b.key] or 0))
            local mine = ns.VotedFor(s, me, b.key)
            row.vote:SetText(mine and (ns.VoteConfirmed(s) and L["Voted"] or L["Sent"]) or L["Vote"])
            row.vote:SetStyle(mine and "primary" or nil)
            row.vote:SetShown(voting)
            row.award:SetShown(lm)
            local said = {}
            if b.tags and #b.tags > 0 then said[#said + 1] = concat(b.tags, ", ") end
            if b.note then said[#said + 1] = '"' .. b.note .. '"' end
            if #said == 0 and b.roll then
                said[1] = (s.worn and s.worn[b.key] and L["rolled %d"] or L["no addon: rolled %d"]):format(b.roll)
            end
            local class = b.class
            if now and now.unit and UnitClass then class = select(2, UnitClass(now.unit)) end
            local mark = ns.BisMark(s.id or s.link, ns.Plain(class) and class or nil, b.tab)
            if mark then table.insert(said, 1, ("|cffffd100%s|r"):format(mark)) end
            row.said:SetText(#said > 0 and concat(said, "  ") or L["no note"])
            local votes = s.phase ~= "bids" and ns.VotesFor(s, b.key) or {}
            row.voters:SetText(VotersLine(s, votes))
            row.votersTip:SetShown(#votes > 0)
        end
    end
    local os = {}
    for _, b in ipairs(offSpec) do os[#os + 1] = b.name .. (b.roll and " (" .. b.roll .. ")" or "") end
    frame.offSpec:SetText(#os > 0 and L["Off spec, not candidates: %s"]:format(concat(os, ", ")) or "")
    if #list > ROWS then
        frame.more:SetText(L["Candidates %d-%d of %d"]:format(first + 1, math.min(first + ROWS, #list), #list))
    else
        frame.more:SetText("")
    end
    frame.prev:SetShown(#list > ROWS)
    frame.prev:SetEnabled(page > 1)
    frame.nextPage:SetShown(#list > ROWS)
    frame.nextPage:SetEnabled(page < pages)
    frame.whyLabel:SetShown(voting)
    frame.whyLabel:SetText(s.multi and L["Why you vote (at least one; posted in the loot log with the winner). You can vote for more than one."]
        or L["Why you vote (at least one; posted in the loot log with the winner)"])
    for _, c in ipairs(frame.why) do
        c:SetShown(voting)
        c:SetChecked(s.myWhy and s.myWhy[c.key] or false)
    end
    local owner = s.mine and s.phase ~= "done" and s.phase ~= "rolloff"
    frame.reason:SetShown(lm)
    frame.reasonLabel:SetShown(lm)
    frame.rolloff:SetShown(lm)
    if lm then
        local keys = MostVoted(s)
        local names = {}
        for _, key in ipairs(keys) do names[#names + 1] = s.bids[key].name:match("^%S+") end
        frame.rolloff:SetText(L["Roll off: %s"]:format(concat(names, ", ")))
        frame.rolloff:SetEnabled(#keys >= 2)
        frame.rolloff.keys = keys
    end
    frame.next:SetShown(owner)
    frame.next:SetText(s.phase == "bids" and L["Close bids now"] or L["Count votes now"])
    frame.cancel:SetShown(owner)
end
ns.CouncilChanged = Refresh

local function Countdown()
    if not frame or not frame:IsShown() then return end
    Refresh()
    tick = tick + 1
    local mine = tick
    C_Timer.After(1, function() if tick == mine then Countdown() end end)
end

local function Row(i, tbl)
    local f = CreateFrame("Frame", nil, tbl)
    f:SetSize(WIDTH - 2 * PAD - 2, ROW_H)
    if i == 1 then
        f:SetPoint("TOPLEFT", tbl, "TOPLEFT", 1, -27)
    else
        f:SetPoint("TOPLEFT", rows[i - 1], "BOTTOMLEFT") -- the rows' height changes when the vote starts
    end
    if i > 1 then ns.Rule(f, 0) end
    local function Cell(x, w, template, colour)
        local fs = ns.Label(f, template, colour)
        fs:SetPoint("TOPLEFT", f, "TOPLEFT", x - 1, -6)
        fs:SetWidth(w)
        fs:SetWordWrap(false)
        return fs
    end
    f.name = Cell(COLS.name, 172, "GameFontNormal", ns.C.text)
    f.wears = Cell(COLS.wears, 100, nil, ns.C.dim)
    f.worn = {}
    for i = 1, 2 do
        local cell = CreateFrame("Frame", nil, f)
        cell:SetSize(100, 14) -- placed and sized as it's filled in
        cell:EnableMouse(true)
        cell.text = ns.Label(cell)
        cell.text:SetAllPoints(cell)
        cell.text:SetWordWrap(false)
        cell:SetScript("OnEnter", function(self) ns.ItemTip(self, self.id) end)
        cell:SetScript("OnLeave", ns.HideTip)
        f.worn[i] = cell
    end
    -- Two numbers about all they wear, each with what it is under the mouse (Columns places them).
    local function Number(name, tip)
        f[name] = Cell(COLS.earlier, NUMBER_W - 6)
        local over = CreateFrame("Frame", nil, f)
        over.row = f
        over:SetSize(NUMBER_W - 6, 16)
        over:EnableMouse(true)
        if over.SetMouseClickEnabled then over:SetMouseClickEnabled(false) end
        over:SetScript("OnEnter", tip)
        over:SetScript("OnLeave", ns.HideTip)
        f[name .. "Tip"] = over
    end
    Number("score", ScoreTip)
    Number("have", CountTip)
    f.earlier = Cell(COLS.earlier, 154, nil, ns.C.dim)
    f.votes = Cell(COLS.votes, 30, "GameFontNormal", ns.C.white)
    f.said = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.said:SetPoint("TOPLEFT", f, "TOPLEFT", COLS.name - 1, -23)
    f.said:SetWidth(COLS.button - COLS.name - 12)
    f.said:SetWordWrap(false)
    f.voters = ns.Label(f, "GameFontHighlightSmall", ns.C.text)
    f.voters:SetPoint("TOPLEFT", f, "TOPLEFT", COLS.name - 1, -37)
    f.voters:SetWidth(COLS.button - COLS.name - 12)
    f.voters:SetWordWrap(false)
    f.votersTip = CreateFrame("Frame", nil, f)
    f.votersTip.row = f
    f.votersTip:SetAllPoints(f.voters)
    f.votersTip:EnableMouse(true)
    if f.votersTip.SetMouseClickEnabled then f.votersTip:SetMouseClickEnabled(false) end -- clicks go through, to drag the window
    f.votersTip:SetScript("OnEnter", VotersTip)
    f.votersTip:SetScript("OnLeave", ns.HideTip)
    f.vote = ns.Button(f, L["Vote"], 60, function()
        local s = ns.CouncilSession()
        if not s or not f.bid then return end
        ns.ToggleVote(f.bid.key)
    end)
    f.vote:SetPoint("LEFT", f, "LEFT", COLS.button - 1, 0)
    f.award = ns.Button(f, L["Award"], 64, function()
        if not f.bid then return end
        local reason = frame.reason:GetText() or ""
        if not reason:find("%S") then
            ns.Say(L["Give a reason first: it's posted in the loot log."])
            frame.reason:SetFocus()
            return
        end
        ns.CouncilAward(f.bid.key, reason)
    end)
    f.award:SetPoint("LEFT", f.vote, "RIGHT", 4, 0)
    return f
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilCouncil", L["Loot council"], WIDTH, HEIGHT)
    frame = f
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "TOP", 0, -64) -- by its top: it grows downwards with the candidates
    -- The item, its priority, and how long is left.
    f.icon = ns.ItemIcon(f, 40)
    f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -ns.HEADER - 14)
    f.item = ns.Label(f, "GameFontNormalLarge")
    f.item:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 10, -4)
    f.item:SetWidth(WIDTH - 2 * PAD - 50 - 290)
    f.item:SetWordWrap(false)
    f.itemTip = ns.TipOver(f.item, f, function()
        local s = ns.CouncilSession()
        return s and (s.link:find("|Hitem:") and s.link or s.id)
    end)
    f.priority = ns.Label(f, "GameFontHighlightSmall", ns.C.amber)
    f.priority:SetPoint("TOPLEFT", f.item, "BOTTOMLEFT", 0, -5)
    f.phase = ns.Label(f, "GameFontHighlightSmall", ns.C.gold)
    f.phase:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PAD, -ns.HEADER - 20)
    f.phase:SetWidth(300)
    f.phase:SetJustifyH("RIGHT")
    f.phase:SetWordWrap(false)
    f.bis = ns.Label(f, "GameFontHighlightSmall", ns.C.gold)
    f.bis:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -ns.HEADER - 64)
    f.bis:SetWidth(WIDTH - 2 * PAD)
    f.bis:SetWordWrap(false)
    f.bisTip = ns.TipOver(f.bis, f, function()
        local s = ns.CouncilSession()
        return s and (s.link:find("|Hitem:") and s.link or s.id)
    end)
    f.council = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.council:SetWidth(WIDTH - 2 * PAD)
    -- The candidates.
    local tbl = ns.Panel(f)
    tbl:SetSize(WIDTH - 2 * PAD, 27 + ROWS * ROW_H)
    f.table = tbl
    Place(0)
    local heads = { { COLS.name, L["CANDIDATE"] }, { COLS.wears, L["WEARS NOW"] },
        { COLS.earlier, L["GEAR"], "scoreHead" }, { COLS.earlier, L["GUIDE"], "haveHead" }, { COLS.earlier, L["BEFORE TONIGHT"] }, { COLS.votes, L["VOTES"] } }
    for _, h in ipairs(heads) do
        local fs = ns.Label(tbl, "GameFontDisableSmall", ns.C.faint)
        fs:SetPoint("LEFT", tbl, "TOPLEFT", h[1], -13)
        fs:SetText(h[2])
        if h[3] then f[h[3]] = fs end
    end
    ns.Rule(tbl, -26)
    for i = 1, ROWS do rows[i] = Row(i, tbl) end
    f.offSpec = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.offSpec:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 2, -10)
    f.offSpec:SetWidth(WIDTH - 2 * PAD - 350)
    f.offSpec:SetWordWrap(false)
    -- More candidates than rows: a page at a time, so every one can be voted for.
    f.nextPage = ns.Button(f, L["Next >"], 80, function() page = page + 1 Refresh() end)
    f.nextPage:SetHeight(20)
    f.nextPage:SetPoint("TOPRIGHT", tbl, "BOTTOMRIGHT", 0, -6)
    f.prev = ns.Button(f, L["< Previous"], 80, function() page = page - 1 Refresh() end)
    f.prev:SetHeight(20)
    f.prev:SetPoint("RIGHT", f.nextPage, "LEFT", -4, 0)
    f.more = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.more:SetPoint("RIGHT", f.prev, "LEFT", -10, 0)
    -- Why a council member votes: ticked before or after voting.
    f.whyLabel = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.whyLabel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 114)
    f.why = {}
    for i, r in ipairs(ns.VOTE_REASONS) do
        local c = ns.Chip(f, r.label)
        c.key = r.key
        c:SetScript("OnClick", function(self) ns.SetVoteReason(self.key, self:GetChecked()) end)
        f.why[i] = c
    end
    local x = PAD
    for _, c in ipairs(f.why) do
        c:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", x, 82)
        x = x + c:GetWidth() + 6
    end
    -- The loot master's controls.
    f.reasonLabel = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.reasonLabel:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 50)
    f.reasonLabel:SetText(L["Reason for the award, posted in the loot log (required)"])
    local reason = ns.Input(f, "NoctisLootCouncilCouncilReason", 330)
    reason:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 16)
    reason:SetMaxLetters(120)
    f.reason = reason
    f.rolloff = ns.Button(f, L["Roll off"], 160, function(self)
        if self.keys then ns.CouncilRollOff(self.keys) end
    end)
    f.rolloff:SetHeight(26)
    f.rolloff:SetPoint("LEFT", reason, "RIGHT", 10, 0)
    f.next = ns.Button(f, L["Count votes now"], 120, function() ns.StopCouncil() end, "primary")
    f.next:SetHeight(26)
    f.next:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD - 86, 16)
    f.cancel = ns.Button(f, L["Call off"], 80, function() ns.CancelCouncil() end, "ghost")
    f.cancel:SetHeight(26)
    f.cancel:SetPoint("LEFT", f.next, "RIGHT", 6, 0)
    f.footer = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    f.footer:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, 50)
    f.footer:SetText(L["Votes are private to the council."])
    f:HookScript("OnShow", function()
        reason:SetText("")
        Countdown()
    end)
    f:HookScript("OnHide", function() tick = tick + 1 end)
end

function ns.ShowCouncilWindow()
    if not frame then CreateWindow() end
    if frame:IsShown() then Refresh() else frame:Show() end
end

ns.Command("councilwindow", function()
    if not ns.CouncilSession() then
        ns.Say(L["No council item running."])
        return
    end
    ns.ShowCouncilWindow()
end, L["open the council window again"])
