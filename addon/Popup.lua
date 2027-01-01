-- The raider's pop-up: when the loot master starts a roll or a council item, raiders with the
-- addon get Main spec / Off spec / Pass buttons instead of typing.
--  * A roll item: Main spec does /roll, Off spec /roll 99. The roll itself, in chat, is what
--    counts, exactly as if it were typed.
--  * An open roll: one Roll button, since everyone's roll counts the same.
--  * A council item: no roll yet. Optional tags and a note, then Main spec or Off spec sends
--    the bid (with what you wear in that slot) to the loot master and the council only; Pass takes a bid back.
-- It closes when you choose, when the loot master's addon moves on (bids closed, a roll-off, the
-- end), or when time is up. /nlc popup off turns it off for this account.
-- A council bid the loot master's addon doesn't confirm within a few seconds (1.0 on) becomes a
-- roll while bids are still open, as if bidding without the addon.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local tonumber, tostring, ipairs, concat, time, floor = tonumber, tostring, ipairs, table.concat, time, math.floor

local WIDTH, PAD = 340, 16
local INNER = WIDTH - 2 * PAD
-- From the top: the header, the item (40), what you wear, then for a council item its banner,
-- what to do, the tags and the note; the buttons, a line of small print and the time bar hang
-- from the bottom.
local Y_ITEM, Y_WEAR, Y_BODY = -ns.HEADER - 14, -ns.HEADER - 66, -ns.HEADER - 92
local BIS_H = 20 -- the line about who it's recommended for, between the item and what you wear, when there is one
local FOOT = 50 -- under the buttons: the small print and the bar
local HEIGHT = -Y_BODY + 30 + FOOT
local WON_HEIGHT = 56 -- the note for someone who's won tonight, above the buttons

local frame
local open -- { sid, id, link, kind, lm, council = { names }, ends, acks }
local tick = 0
local pending -- { sid, resp, ends }: our council bid until the loot master's addon confirms it

-- An item's link. One the client hasn't loaded is asked for, once, and is its ID until it has.
local asked = {}
local function ItemLink(id, link)
    if link and link ~= "" then return link end
    local _, l
    if C_Item and C_Item.GetItemInfo then _, l = C_Item.GetItemInfo(id) end
    if ns.Plain(l) and type(l) == "string" then return l end
    if not asked[id] and C_Item and C_Item.RequestLoadItemDataByID then
        asked[id] = true
        C_Item.RequestLoadItemDataByID(id)
    end
    return "item:" .. tostring(id)
end

-- Your own roll, as /roll does it. In a preview nothing goes to the server: the preview makes
-- the line the game would have shown.
local function Roll(high)
    if ns.previewing then return ns.PreviewRoll(high) end
    if RandomRoll then RandomRoll(1, high) end
end

local function Close()
    open = nil
    if frame then frame:Hide() end
end

local function Countdown()
    if not open or not frame:IsShown() then return end
    local left = open.ends - time()
    if left <= 0 then return Close() end
    frame.timer:SetText(ns.Clock(left))
    frame.bar:Set(left / open.total)
    tick = tick + 1
    local mine = tick
    C_Timer.After(1, function() if tick == mine then Countdown() end end)
end

-- What you'd send: the tags ticked and the note.
local function Tags()
    local list = {}
    for i, chip in ipairs(frame.chips) do
        if chip:GetChecked() then list[#list + 1] = ns.BID_TAGS[i] end
    end
    return concat(list, ",")
end

-- Our unconfirmed council bid is no longer worth a roll: its bids closed, another item started,
-- or we left. Said if it was a bid (not a pass), so the raider can whisper the loot master.
local function DropPending()
    local p = pending
    pending = nil
    if p and p.resp ~= "pass" and not p.quiet then
        ns.Say(L["The loot master's addon didn't confirm your bid before bids closed: whisper the loot master."])
    end
end

local function Choose(resp)
    local o = open
    if not o then return end
    if o.kind == "roll" then
        if resp ~= "pass" then Roll(resp == "ms" and 100 or 99) end
    else
        local note = (frame.note:GetText() or ""):sub(1, ns.NOTE_MAX)
        local names = { o.lm }
        for _, n in ipairs(o.council) do names[#names + 1] = n end
        -- Waiting for the loot master's addon to confirm it, from before it's sent: our own (as
        -- the loot master) is confirmed while it's being sent.
        local p = o.acks and C_Timer and C_Timer.After and { sid = o.sid, resp = resp, ends = o.ends, lm = o.lm } or nil
        pending = p
        -- The empty field is where 0.1.0 sent an upgrade %, kept so its council windows still read the rest.
        -- With what we wear, and our gear score and recommended count if the loot master shows the
        -- council those (Gear.lua). A pass says nothing but that.
        local missed
        if resp == "pass" then
            missed = ns.SendTo(names, "B", o.sid, resp, "", "", "", "")
        else
            missed = ns.SendTo(names, "B", o.sid, resp, Tags(), note, "", ns.MyGear(o.link, o.want))
            if not missed then ns.GearSent(o.sid) end
        end
        if missed and pending == p then pending = nil end
        -- Not everyone got it privately: a roll is a bid everyone's addon reads, without the
        -- tags and note (kept private), as if bidding without the addon.
        if missed and resp ~= "pass" then
            ns.Say(L["Couldn't send your bid privately to %s, so it's a roll instead (no tags or note)."]:format(concat(missed, ", ")))
            Roll(resp == "ms" and 100 or 99)
        elseif missed then
            ns.Say(L["Couldn't send your pass to %s."]:format(concat(missed, ", ")))
        elseif p and pending == p then
            -- Sent: the loot master's addon says when it has it. If it doesn't, a roll while
            -- bids are still open (a pass needs nothing).
            C_Timer.After(ns.CONFIRM or 5, function()
                if pending ~= p then return end
                pending = nil
                if resp == "pass" then
                    ns.Say(L["The loot master's addon didn't confirm your pass. Whisper them if you'd bid before."])
                elseif time() < p.ends then
                    ns.Say(L["The loot master's addon didn't confirm your bid, so it's a roll instead (no tags or note)."])
                    Roll(resp == "ms" and 100 or 99)
                else
                    ns.Say(L["The loot master's addon didn't confirm your bid, and bids have closed: whisper the loot master."])
                end
            end)
        end
    end
    Close()
end

-- What you wear in the item's slots, each with its tooltip: "You wear [Amulet of the Moon]".
local function ShowWorn(link)
    local ids = {}
    for id in ns.WornIDs(link):gmatch("%d+") do ids[#ids + 1] = tonumber(id) end
    local f = frame
    f.wearLabel:SetShown(#ids > 0)
    local x = (f.wearLabel:GetStringWidth() or 0) + 6
    local w = #ids > 1 and floor((INNER - x - 6) / 2) or INNER - x
    for i, cell in ipairs(f.worn) do
        local id = ids[i]
        cell:SetShown(id ~= nil)
        if id then
            cell.id = id
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + x + (i - 1) * (w + 6), Y_WEAR - f.down)
            cell:SetWidth(w)
            cell.text:SetText(id == 0 and L["nothing"] or ns.ItemText(ItemLink(id)))
        end
    end
end

-- Everything under the item, `down` lower than usual. Returns the tags' rows.
local function Place(f, down)
    f.down = down
    local function At(widget, y)
        widget:ClearAllPoints()
        widget:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, y - down)
    end
    At(f.wearLabel, Y_WEAR)
    At(f.won, Y_BODY)
    At(f.banner, Y_BODY)
    At(f.chipsLabel, Y_BODY - 76)
    local rows = ns.FlowChips(f.chips, f, PAD, Y_BODY - 94 - down, INNER)
    At(f.note, Y_BODY - 94 - rows * 30 - 2)
    return rows
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilPopup", L["Noctis Loot"], WIDTH, HEIGHT)
    frame = f
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "TOP", 0, -180)
    -- The header: what it is and the time left.
    f.timer = ns.Label(f, "GameFontNormalSmall", ns.C.gold)
    f.timer:SetPoint("RIGHT", f.CloseButton, "LEFT", -4, 0)
    f.what = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.what:SetPoint("RIGHT", f.timer, "LEFT", -8, 0)
    -- The item.
    f.icon = ns.ItemIcon(f, 40)
    f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, Y_ITEM)
    f.item = ns.Label(f, "GameFontNormal")
    f.item:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 10, -5)
    f.item:SetWidth(INNER - 50)
    f.item:SetWordWrap(false)
    f.itemTip = ns.TipOver(f.item, f, function() return open and (open.link:find("|Hitem:") and open.link or open.id) end)
    f.sub = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.sub:SetPoint("TOPLEFT", f.item, "BOTTOMLEFT", 0, -5)
    f.sub:SetWidth(INNER - 50)
    f.sub:SetWordWrap(false)
    f.bis = ns.Label(f, "GameFontHighlightSmall")
    f.bis:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, Y_WEAR)
    f.bis:SetWidth(INNER)
    f.bis:SetWordWrap(false)
    f.gold = ns.GoldFrame(f)
    f.wearLabel = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.wearLabel:SetText(L["You wear"])
    f.worn = {}
    for i = 1, 2 do
        local cell = CreateFrame("Frame", nil, f)
        cell:SetSize(100, 12)
        cell:EnableMouse(true)
        cell.text = ns.Label(cell, "GameFontHighlightSmall")
        cell.text:SetAllPoints(cell)
        cell.text:SetWordWrap(false)
        cell:SetScript("OnEnter", function(self) ns.ItemTip(self, self.id) end)
        cell:SetScript("OnLeave", ns.HideTip)
        f.worn[i] = cell
    end
    -- A roll for a raider who's won a main-spec item tonight: they can still roll, after others.
    f.won = ns.Panel(f, "running")
    f.won:SetSize(INNER, WON_HEIGHT)
    f.won.text = ns.Label(f.won, "GameFontHighlightSmall")
    f.won.text:SetPoint("TOPLEFT", f.won, "TOPLEFT", 10, -8)
    f.won.text:SetWidth(INNER - 20)
    f.won.text:SetJustifyH("LEFT")
    -- A council item: its banner, what to do, the tags and a note.
    f.banner = ns.Panel(f, "warn")
    f.banner:SetSize(INNER, 28)
    f.banner.text = ns.Label(f.banner, "GameFontHighlightSmall", ns.C.amber)
    f.banner.text:SetPoint("LEFT", f.banner, "LEFT", 10, 0)
    f.banner.text:SetPoint("RIGHT", f.banner, "RIGHT", -10, 0)
    f.banner.text:SetWordWrap(false)
    f.how = ns.Label(f, "GameFontHighlightSmall")
    f.how:SetPoint("TOPLEFT", f.banner, "BOTTOMLEFT", 0, -10)
    f.how:SetWidth(INNER)
    f.how:SetText(L["Say whether you want it. The council decides; nobody rolls unless it ends in a roll-off."])
    f.chipsLabel = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.chipsLabel:SetText(L["For the council (optional; shown if you win)"])
    f.chips = {}
    for i, tag in ipairs(ns.BID_TAGS) do f.chips[i] = ns.Chip(f, tag) end
    f.note = ns.Input(f, "NoctisLootCouncilPopupNote", INNER, L["Anything else, e.g. last piece of my set"])
    f.note:SetMaxLetters(ns.NOTE_MAX)
    local rows = Place(f, 0)
    f.councilHeight = -(Y_BODY - 94 - rows * 30 - 2) + 26 + 12 + 30 + FOOT
    -- The answer.
    local w = floor((INNER - 12) / 3)
    f.ms = ns.Button(f, L["Main spec"], w, function() Choose("ms") end, "primary")
    f.os = ns.Button(f, L["Off spec"], w, function() Choose("os") end)
    f.pass = ns.Button(f, L["Pass"], w, function() Choose("pass") end, "ghost")
    f.third, f.half = w, floor((INNER - 6) / 2)
    f.ms:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, FOOT)
    f.os:SetPoint("LEFT", f.ms, "RIGHT", 6, 0)
    for _, b in ipairs({ f.ms, f.os, f.pass }) do b:SetHeight(30) end
    f.info = ns.Label(f, "GameFontDisableSmall", ns.C.faint)
    f.info:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 27)
    f.info:SetWidth(INNER)
    f.info:SetWordWrap(false)
    f.bar = ns.Bar(f, INNER)
    f.bar:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 14)
    -- Closed by its cross or Escape: that's it for this item (a typed /roll still counts). Hidden
    -- with the whole interface, it's still open, and its clock starts again when it's back.
    f:HookScript("OnHide", function(self)
        tick = tick + 1
        if not self:IsShown() then open = nil end
    end)
    f:HookScript("OnShow", function() if open then Countdown() end end)
end

-- Recommended, if a guide says so for our class: gold for our own spec, with a gold frame round the
-- window if we don't have it. Everything below moves for the line, so the window's height goes with it.
local function ShowBest(o)
    local f = frame
    local bis, ours = ns.BisForMe(o.id or o.link)
    local want = ns.BisWanted(o.id or o.link)
    if want == "have" then bis, ours = L["%s: you have it"]:format(bis), false end
    local c = ours and ns.C.gold or ns.C.dim
    f.gold:SetShown(want == "want")
    f.bis:SetText(bis or "")
    f.bis:SetTextColor(c[1], c[2], c[3])
    Place(f, bis and BIS_H or 0)
    f:SetHeight((o.kind == "council" and f.councilHeight or HEIGHT + (f.won:IsShown() and WON_HEIGHT + 12 or 0)) + f.down)
    ShowWorn(o.link)
end

-- The specs items are recommended for have changed (BestInSlot.lua), or what we have. What's been filled in stays.
function ns.PopupChanged()
    if open and frame then ShowBest(open) end
end
ns.On("BAG_UPDATE_DELAYED", function() ns.PopupChanged() end)

local function Show(o)
    if not frame then CreateWindow() end
    open = o
    local f = frame
    local council = o.kind == "council"
    -- Won a main-spec item tonight (from the awards this addon has: its own and, since 0.1.8,
    -- those shared in the raid), with the loot master's rule on.
    local _, won = ns.WonTonight(ns.NameKey(ns.PlayerName()))
    won = not council and o.second and won
    if won then
        f.won.text:SetText(L["You've won %s tonight. You can still roll main spec: those who haven't won one yet come first."]:format(ns.ItemText(won.link or "")))
    end
    f.won:SetShown(won and true or false)
    ShowBest(o)
    local what = council and L["Council item"] or o.open and L["Open roll"] or L["Roll"]
    f.what:SetText(o.copies and L["%s · top %d win"]:format(what, o.copies) or what)
    f.ms:SetText(o.open and L["Roll"] or L["Main spec"])
    f.os:SetShown(not o.open)
    for _, b in ipairs({ f.ms, f.pass }) do b:SetWidth(o.open and f.half or f.third) end
    f.pass:ClearAllPoints()
    f.pass:SetPoint("LEFT", o.open and f.ms or f.os, "RIGHT", 6, 0)
    f.item:SetText(ns.ItemText(o.link) .. (o.copies and " ×" .. o.copies or ""))
    f.icon:SetItem(o.link:find("|Hitem:") and o.link or o.id)
    f.sub:SetText(ns.ItemLine(o.link:find("|Hitem:") and o.link or o.id, council and L["Council item"] or o.open and L["Open roll"] or L["Roll item"]))
    local known = ns.db.items[o.id or ns.ItemID(o.link) or 0]
    f.banner.text:SetText(L["Council item"] .. (council and known and known.note and " · " .. known.note or ""))
    local sees = { L["your gear"] }
    if council and o.want.scores then sees[#sees + 1] = L["gear score"] end
    if council and o.want.counts then sees[#sees + 1] = L["recommended pieces"] end
    f.info:SetText(council and L["Also sent: %s."]:format(concat(sees, ", "))
        or o.open and L["Highest roll wins. It isn't a main-spec win."] or L["Or type /roll (main spec) or /roll 99 (off spec)."])
    f.banner:SetShown(council)
    f.how:SetShown(council)
    f.chipsLabel:SetShown(council)
    for _, chip in ipairs(f.chips) do
        chip:SetChecked(false)
        chip:SetShown(council)
    end
    f.note:SetText("")
    f.note:SetShown(council)
    f:Show()
    Countdown()
end

ns.OnMessage("S", function(m, sid, a, b, c, d, e, f, g, _, i)
    if not ns.MayRunLoot(m.unit) then return end
    if pending and tonumber(sid) ~= pending.sid then DropPending() end -- another item now
    if ns.db.popupOff then return end
    -- A roll:    sid, link, "roll", seconds, "2" when the second main spec rule is on (1.0) or
    --            "open" for an open roll (1.3), how many of them it's for if more than one (1.6)
    -- A council: sid, itemID, "council", seconds, loot master, council names, link (may be missing),
    --            "k", "m", "g" (Council.lua's StartFields)
    -- A council's bids go to the loot master it names, so that must be who sent it.
    if b == "council" and ns.NameKey(d) ~= m.key then return end
    local o
    if b == "roll" then
        o = { sid = tonumber(sid), link = a, kind = "roll", total = tonumber(c) or 30, council = {}, second = d == "2", open = d == "open" }
        local copies = tonumber(e)
        if copies and copies > 1 and copies < 100 then o.copies = copies end
    elseif b == "council" then
        local names = {}
        for n in (e or ""):gmatch("[^,]+") do names[#names + 1] = n end
        o = { sid = tonumber(sid), id = tonumber(a), kind = "council", total = tonumber(c) or 30, lm = d, council = names,
            acks = g == "k" or nil, want = ns.WantedGear(i) }
        o.link = ItemLink(o.id, f)
    end
    if o and o.sid then
        if o.total <= 0 then o.total = 30 end
        o.ends = time() + o.total
        o.from = m.key
        Show(o)
    end
end)

-- The loot master's addon has moved on: bids closed (P), or it's over (E).
local function MovedOn(m, sid)
    if pending and tonumber(sid) == pending.sid and m.key == ns.NameKey(pending.lm or "") then DropPending() end
    if open and tonumber(sid) == open.sid and m.key == open.from then Close() end
end
ns.OnMessage("E", MovedOn)
ns.OnMessage("P", MovedOn)

-- The loot master's addon has our council bid.
ns.OnMessage("K", function(m, sid, kind)
    if pending and kind == "B" and tonumber(sid) == pending.sid and m.key == ns.NameKey(pending.lm or "") then pending = nil end
end)

-- An item the client hadn't loaded, once it has: what you wear, and a council item's own link.
ns.On("GET_ITEM_INFO_RECEIVED", function(id)
    if not open then return end
    if frame then
        for _, cell in ipairs(frame.worn) do
            if cell:IsShown() and cell.id == id then cell.text:SetText(ns.ItemText(ItemLink(id))) end
        end
    end
    if not open.id or open.id ~= id or not open.link:find("^item:") then return end
    open.link = ItemLink(open.id)
    if frame then
        frame.item:SetText(ns.ItemText(open.link))
        frame.icon:SetItem(open.link)
        frame.sub:SetText(ns.ItemLine(open.link, L["Council item"]))
    end
end)

function ns.PopupOpen() return open end
-- Closes it and forgets an unconfirmed bid (the preview starting or ending).
function ns.PopupClose()
    if pending then pending.quiet = true end
    DropPending()
    Close()
end

-- Out of the group: nothing to roll for.
ns.On("GROUP_ROSTER_UPDATE", function()
    if pending and not (IsInGroup and IsInGroup()) then
        pending.quiet = true
        DropPending()
    end
end)
function ns.PopupChoose(resp) Choose(resp) end

ns.Command("popup", function(text)
    text = text:lower()
    if text == "off" then ns.db.popupOff = true elseif text == "on" then ns.db.popupOff = nil end
    ns.Say(ns.db.popupOff and L["The loot pop-up is off."] or L["The loot pop-up is on."])
end, L["on|off: the Main spec / Off spec / Pass pop-up"])
