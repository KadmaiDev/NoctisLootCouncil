-- The loot master's window (the mockup's "What the loot master sees"): tonight's drops on the
-- left, each with its decision and state and a button to start it; the running roll on the
-- right, with each roll, its kind and why it's placed there. Other tabs show the item list as
-- text, and the loot log, where the winner can be changed (Winner.lua). Opens on its own when the loot master loots a boss (or anything
-- worth recording); /nlc show opens it any time.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, pairs, time, floor, max, concat, type, date, tostring = ipairs, pairs, time, math.floor, math.max, table.concat, type, date, tostring

local WIDTH, HEIGHT = 1140, 524
local DROP_ROWS, ROLL_ROWS = 8, 10
local PAD = 14
local LEFT_W = 590                         -- the drops' cards
local RIGHT_X = PAD + LEFT_W + 16          -- where the running roll starts
local RIGHT_W = WIDTH - RIGHT_X - PAD
local ROW_H = 22                           -- a line of the roll's table
local BIS_W = 240                          -- the most room a drop's flag of who it's recommended for takes

local frame
local dropRows, rollRows = {}, {}
local pickRows = {}                        -- the picker's names
-- nil, or what's being picked: { drop = drop|nil } who disenchants; { looter = true } the master looter;
-- { threshold = true } the loot threshold; { award = an entry of the log, kind = what it's to count as,
-- from = the tab to go back to } who gets an item instead
local picking
local LOG_ROWS, LOG_H = 16, 26             -- the loot log's lines on a page
local logRows, logFirst = {}, 0            -- how many newer ones are above the page
local tab = "drops"
local tick = 0
local CLOCKS = 24 * 3600                   -- the oldest award taken from another PC (Share.lua)

-- Is the player the one handing out loot? Master looter if the game says so, else the
-- group's leader. Forever's Master Loot API is to be checked on launch night.
function ns.IsLootMaster()
    if C_PartyInfo and C_PartyInfo.GetLootMethod then
        -- Forever: method, masterLootPartyID (0 = us), masterLooterRaidID (raidN in a raid).
        local ok, method, partyIndex, raidIndex = pcall(C_PartyInfo.GetLootMethod)
        local master = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter
        if ok and ns.Plain(method) and master and method == master then
            if ns.Plain(raidIndex) and type(raidIndex) == "number" and IsInRaid and IsInRaid() then
                local me = ns.NameKey(ns.PlayerName())
                return me ~= nil and ns.NameKey(ns.PlayerName("raid" .. raidIndex)) == me
            end
            return ns.Plain(partyIndex) and partyIndex == 0 or false
        end
    end
    return UnitIsGroupLeader and UnitIsGroupLeader("player") and true or false
end

---------------------------------------------------------------------------
-- What each drop is doing
---------------------------------------------------------------------------
-- Tonight's awards matched to tonight's drops copy by copy: an award made from a drop's row
-- goes to that drop (award.drop is its time); any other (a command, or another loot master's,
-- shared) to the oldest drop of that item, looted before it, with a copy left, from the boss
-- it names if one has. So a drop of two copies stays open after the first is handed out.
-- Before it by our clock: a shared award's own time is by its loot master's, which may be behind.
-- And in the raid it was made in (award.raid); where that isn't known, this raid's drops come first.
-- drop -> { award, ... }, and a list of those that fit none: since is how far back to look for them,
-- when there may be no drops at all.
local function Handed(since)
    local out, list, log, spare = {}, ns.tonight, ns.db.log, {}
    for _, drop in ipairs(list) do out[drop] = {} end
    if #list == 0 and not since then return out, spare end
    local first, start = since, #log + 1
    for _, drop in ipairs(list) do
        local at = ns.ThereSince(drop)
        if not first or at < first then first = at end
    end
    while start > 1 and log[start - 1].at >= first - CLOCKS do start = start - 1 end
    local loose = {}
    for i = start, #log do
        local e, placed = log[i], false
        if e.drop then
            for _, drop in ipairs(list) do
                local got = out[drop]
                if drop.id == e.id and drop.at == e.drop and #got < drop.n then
                    got[#got + 1], placed = e, true
                    break
                end
            end
        end
        if not placed and e.id then loose[#loose + 1] = e end -- (an early version noted no ID: it's of nothing here)
    end
    -- And what another loot master has just given out, its award still on the way.
    for _, e in ipairs(ns.PromisedAwards()) do loose[#loose + 1] = e end
    -- In the order they were made by our clock (the log is in order of their own times): the first
    -- may only fit the oldest drop, so a later one mustn't take it.
    local order = {}
    for i, e in ipairs(loose) do order[e] = i end
    table.sort(loose, function(a, b)
        local x, y = a.heard or a.at, b.heard or b.at
        if x ~= y then return x < y end
        return order[a] < order[b]
    end)
    -- Where we've been told which drop it's of, it's of that one or of none here: those whose body is known
    -- first, as one of which we only know the boss, or when it dropped, may be of either of two. It's of a drop we know
    -- as much of (ns.SourceFit) before one it only may be of, and of those as good, the one seen at the nearest time.
    for pass = 1, 2 do
        for _, e in ipairs(loose) do
            if e.src and (e.src.body ~= nil) == (pass == 1) then
                local best, fit, off
                for _, drop in ipairs(list) do
                    if #out[drop] < drop.n and ns.IsFrom(e, drop) then
                        local how, apart = ns.SourceFit(e.src, drop), e.src.at and math.abs(ns.SeenAt(e.src) - ns.SeenAt(drop)) or 0
                        if not best or how < fit or how == fit and apart < off then best, fit, off = drop, how, apart end
                    end
                end
                local got = best and out[best] or spare
                got[#got + 1] = e
            end
        end
    end
    local function Fits(e, ours)
        local best
        for _, drop in ipairs(list) do
            if drop.id == e.id and ns.ThereSince(drop) <= (e.heard or e.at) and #out[drop] < drop.n
                and ns.MayBeOf(e, drop.raid) and (not ours or ns.ThisRaids(drop)) then
                if e.boss and drop.boss == e.boss then return drop end
                best = best or drop
            end
        end
        return best
    end
    for _, e in ipairs(loose) do
        if not e.src then
            local best = Fits(e, true) or Fits(e)
            local got = best and out[best] or spare
            got[#got + 1] = e
        end
    end
    return out, spare
end

ns.HandedOut = Handed

-- How many copies of one of tonight's drops nobody has been given yet.
function ns.CopiesLeft(drop)
    local got = Handed()[drop]
    return got and drop.n - #got or drop.n
end

-- The oldest of tonight's drops of this item with a copy left: what an award from a command
-- (not a drop's row) is taken to be for. In a group, of this raid's.
function ns.OpenDrop(id)
    if not id then return nil end
    local handed, any = Handed(), not (IsInGroup and IsInGroup())
    for _, drop in ipairs(ns.tonight) do
        if drop.id == id and #handed[drop] < drop.n and (any or ns.ThisRaids(drop)) then return drop end
    end
end

local HOW = { ms = L["main spec"], ms2 = L["second main spec"], os = L["off spec"], council = L["council"],
    open = L["open roll"], de = L["disenchanted"] }

function ns.HowText(how) return HOW[how] or how end

-- "Vespera Ashward, main spec 40", "Bran Holloway, disenchanted".
local function AwardText(e)
    if not e.how then return e.who end -- how isn't known until the award comes
    return ("%s, %s"):format(e.who, ns.HowText(e.how) .. (e.roll and " " .. e.roll or ""))
end

-- "Council item · Warlock priority", "Rolling, 0:18", "Done · Bran Holloway, off spec 64"...
-- handed is Handed()'s result (worked out here if not given).
function ns.DropState(drop, handed)
    local item = ns.db.items[drop.id] or {}
    local r = ns.CurrentRoll()
    if r and r.id == drop.id then
        local left = r.ends and r.ends - time() or 0
        return L["Rolling, %d:%02d"]:format(floor(left / 60), left % 60), "running"
    end
    local s = ns.CouncilSession()
    if s and s.id == drop.id and s.phase ~= "done" then
        return s.phase == "bids" and L["Council: taking bids"] or s.phase == "vote" and L["Council: voting"] or L["Council: roll-off"], "running"
    end
    local got = (handed or Handed())[drop] or {}
    if #got > 0 and #got >= drop.n then
        local texts = {}
        for i, e in ipairs(got) do texts[i] = AwardText(e) end
        return L["Done · %s"]:format(concat(texts, "; ")), "done"
    end
    local prefix = #got > 0 and L["%d of %d handed out · %s"]:format(#got, drop.n, AwardText(got[#got])) .. " · " or ""
    -- On a body someone else opened and we haven't (Seen.lua).
    local by = ns.SeenBy(drop)
    if by then prefix = prefix .. L["Seen by %s only"]:format(by) .. " · " end
    if ns.IsCouncilItem(item) then
        return prefix .. L["Council item"] .. (item.note and " · " .. item.note or ""), "council"
    elseif item.handling == "roll" then
        return prefix .. L["Roll item"] .. (item.note and " · " .. item.note or ""), "roll"
    end
    return prefix .. (drop.new and L["New · first time seen, so it's rolled"] or L["Not decided · rolled"]), "roll"
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local Refresh, Settled

local function DecisionsLine()
    local council, roll = 0, 0
    for _, item in pairs(ns.db.items) do
        if item.handling == "council" then council = council + 1 elseif item.handling == "roll" then roll = roll + 1 end
    end
    if ns.CouncilAll() then
        return roll > 0 and L["Every item goes to the council, except %d marked as roll items"]:format(roll) or L["Every item goes to the council"]
    end
    if ns.db.decisionsAt then
        return L["Decisions from %s · %d council, %d roll"]:format(date("%d %b, %H:%M", ns.db.decisionsAt), council, roll)
    end
    return L["No decisions from Discord yet · %d council, %d roll"]:format(council, roll)
end

local PICK_COLS, PICK_H = 3, 25
local PICK_W = floor((LEFT_W - 4 * (PICK_COLS - 1)) / PICK_COLS)

local function Pick(name, quality)
    if picking and picking.threshold then
        picking = nil
        ns.SetLootThreshold(quality) -- straight from the click, as the master looter
        return Refresh()
    end
    if picking and picking.looter then
        picking = nil
        ns.SetMasterLooter(name) -- straight from the click: the game takes it from nothing else
        return Refresh()
    end
    if picking and picking.award then
        local p = picking
        picking, tab = nil, p.from
        if name then ns.ChangeAward(p.award, name, p.kind) else ns.AwardToNobody(p.award) end
        return Refresh()
    end
    local drop = picking and picking.drop
    picking = nil
    ns.db.disenchanter = name
    if ns.DisenchanterAnswered then ns.DisenchanterAnswered() end -- not asked again tonight
    if name and drop then ns.Disenchant(drop.id, drop.link, drop) end
    Refresh()
end

-- Opens the picker on who gets this item instead.
local function PickWinner(e)
    picking = { award = e, kind = ns.AwardKind(e), from = tab }
    tab = "drops"
    Refresh()
end

local function InLog(e)
    for _, x in ipairs(ns.db.log) do if x == e then return true end end
    return false
end

-- Who disenchants what nobody wants: the group's names in place of the drops. Opened by the
-- button over the drops, or by Disenchant when nobody is set or they aren't in the group (the
-- item then goes to whoever is picked).
local function RefreshPicker()
    local name = ns.db.disenchanter
    local now = name and ns.GroupMember(name)
    frame.disenchanter:SetText(name and L["Disenchanter: %s"]:format(now and now.name or name) or L["Set a disenchanter"])
    -- The group's leader also has who is master looter, and from which quality items go to them.
    local leads = ns.MaySetLoot()
    local threshold = leads and SetLootThreshold and ns.ShownThreshold() or nil
    if picking and (picking.looter and not leads or picking.threshold and not threshold) then picking = nil end -- no longer the leader
    if picking and picking.award and not (InLog(picking.award) and ns.MayChangeAwards()) then picking = nil end -- taken back meanwhile
    local looter, quality, award = picking and picking.looter, picking and picking.threshold, picking and picking.award
    local on, master = ns.MasterLooter()
    frame.looter:SetText(on and L["Master looter: %s"]:format(master or "?") or L["Set a master looter"])
    frame.looter:SetStyle(on and "ghost" or nil)
    frame.looter:SetShown(leads and not picking)
    frame.threshold:SetShown(threshold ~= nil and not picking) -- in the heading's place: there's no room for both
    if threshold then frame.threshold:SetText(L["Threshold: %s"]:format(ns.QualityText(threshold))) end
    frame.dropsHead:SetShown(threshold == nil or picking ~= nil)
    frame.disenchanter:SetShown(not picking)
    frame.picker:SetShown(picking ~= nil)
    frame.dropsHead:SetText(not picking and (leads and L["DROPS"] or L["TONIGHT'S DROPS"])
        or award and L["WHO GETS IT INSTEAD?"] or looter and L["WHO IS MASTER LOOTER?"] or quality and L["WHAT IS THE LOOT THRESHOLD?"] or L["WHO DISENCHANTS WHAT NOBODY WANTS?"])
    if not picking then return end
    if looter then name, now = master, master and ns.GroupMember(master) end
    if award then name, now = nil, { key = ns.NameKey(award.who) } end
    for _, c in ipairs(frame.kinds) do
        c:SetShown(award ~= nil)
        c:SetChecked(award ~= nil and picking.kind == c.key)
    end
    frame.pickFor:SetText(award and L["%s went to %s (%s). Tick what it counts as, then pick who gets it."]:format(ns.ItemText(award.link or "?"), award.who, ns.HowText(award.how))
        or looter and L["Items at or above the loot threshold go to them, to hand out."]
        or quality and (on and L["Items of this quality and up go to the master looter, to hand out."]
            or L["Items of this quality and up go to the master looter, or are rolled for in group loot."])
        or picking.drop and L["%s goes to whoever you pick, and so does the next item nobody wants."]:format(ns.ItemText(picking.drop.link))
        or L["Everyone in your group. Items go to them with the Disenchant button on a drop."])
    local list = quality and ns.THRESHOLDS or award and ns.AwardPeople(award) or ns.GroupMembers()
    for i = 1, max(#list, #pickRows) do
        local b, m = pickRows[i], list[i]
        if not b then
            b = ns.Button(frame.picker, "", PICK_W, function(self) Pick(self.who, self.quality) end)
            b:SetHeight(PICK_H - 3)
            b:SetPoint("TOPLEFT", frame.picker, "TOPLEFT", ((i - 1) % PICK_COLS) * (PICK_W + 4), -26 - floor((i - 1) / PICK_COLS) * PICK_H)
            pickRows[i] = b
        end
        b:SetShown(m ~= nil)
        b.who, b.quality = nil, nil
        if m and quality then
            b.quality = m
            b:SetText(L["%s and up"]:format(ns.QualityText(m)))
            b:SetStyle(m == threshold and "primary" or nil)
        elseif m then
            b.who = m.name
            b:SetText(ns.ClassName(m.unit, m.name, m.class))
            b:SetStyle(now and now.key == m.key and "primary" or nil)
        end
    end
    frame.pickNobody:SetText(award and L["Nobody"] or looter and L["Back to group loot"] or L["No disenchanter"])
    frame.pickNobody:SetShown(award ~= nil or looter and on or not looter and not quality and name ~= nil)
end

-- Whether any of a drop's awards has come: another loot master's is known to have been made before.
Settled = function(got)
    for _, e in ipairs(got) do if e.how then return true end end
    return false
end

local function RefreshDrops()
    RefreshPicker()
    if picking then
        for _, row in ipairs(dropRows) do row:Hide() end
        frame.empty:Hide()
        return
    end
    local list, handed = ns.tonight, Handed()
    local first = #list > DROP_ROWS and #list - DROP_ROWS + 1 or 1 -- the newest drops
    for i = 1, DROP_ROWS do
        local row, drop = dropRows[i], list[first + i - 1]
        row.drop = drop
        row:SetShown(drop ~= nil)
        if drop then
            local state, kind = ns.DropState(drop, handed)
            local link = ns.ItemText(drop.link) .. (drop.n > 1 and " ×" .. drop.n or "")
            row.item:SetText(link)
            row.icon:SetItem(drop.link)
            row.state:SetText((drop.boss and drop.boss .. " · " or "") .. state)
            -- A flag for the classes a guide recommends it for; the item's tooltip has their specs.
            local bis = ns.BisClasses(drop.id)
            row.bis:SetText(bis and L["For: %s"]:format(bis) or "")
            local w = bis and math.min(row.bis:GetStringWidth() or 0, BIS_W) or 0
            row.bis:SetWidth(bis and w + 1 or 1)
            row.state:SetWidth(LEFT_W - 58 - (bis and w + 12 or 0))
            local idle = kind ~= "running" and kind ~= "done"
            row.start:SetShown(idle)
            row.other:SetShown(idle)
            row.open:SetShown(idle)
            row.de:SetShown(idle)
            -- /nlc copies on: a roll is for all that are left of it.
            local left = ns.db.rollCopies and drop.n - #handed[drop] or 1
            local roll = left > 1 and L["Roll ×%d"]:format(left) or L["Roll"]
            row.start:SetText(kind == "council" and L["Council"] or roll)
            row.other:SetText(kind == "council" and (left > 1 and roll or L["Roll instead"]) or L["Council instead"])
            row.open:SetText(left > 1 and L["Open ×%d"]:format(left) or L["Open roll"])
            row.kind = kind
            row.change:SetShown(kind == "done" and ns.MayChangeAwards() and Settled(handed[drop]))
            -- The one that's running stands out; what's been handed out steps back.
            row:Tint(kind == "running" and "running" or "card")
            row:SetAlpha(kind == "done" and 0.6 or 1)
            local c = kind == "running" and ns.C.gold or (kind == "council" or kind ~= "done" and ns.SeenBy(drop)) and ns.C.amber or ns.C.dim
            row.state:SetTextColor(c[1], c[2], c[3])
        end
    end
    frame.empty:SetShown(#list == 0)
end

local function RefreshRoll()
    local r = ns.CurrentRoll()
    local s = ns.CouncilSession()
    local council = s and s.phase ~= "done" and s.phase ~= "rolloff" and s.mine
    local link = r and r.link or council and s.link
    local copies = r and r.copies or 1
    frame.rollItem:SetText(link and ns.ItemText(link) .. (copies > 1 and " ×" .. copies or "") or L["Nothing running"])
    frame.rollIcon:SetShown(link and true or false)
    frame.rollIcon:SetItem(link or nil)
    frame.rollItem:ClearAllPoints()
    if link then
        frame.rollItem:SetPoint("TOPLEFT", frame.rollIcon, "TOPRIGHT", 10, -4)
        frame.rollSub:SetText(ns.ItemLine(link, r and (r.only and L["Roll-off"] or r.open and L["Open roll"] or L["Rolling"]) or L["With the council"]))
    else
        frame.rollItem:SetPoint("TOPLEFT", frame.rollIcon, "TOPLEFT", 0, -4)
        frame.rollSub:SetText(L["Start an item on the left, or it starts when you type /nlc start."])
    end
    if r then
        frame.rollTime:SetText(ns.Clock(r.ends and r.ends - time() or 0))
    else
        frame.rollTime:SetText("")
    end
    frame.endNow:SetShown(r ~= nil)
    frame.toCouncil:SetShown(r ~= nil and not r.only)
    frame.callOff:SetShown(r ~= nil)
    frame.openCouncil:SetShown(council and true or false)
    local standings = ns.RollStandings()
    for i = 1, ROLL_ROWS do
        local row, e = rollRows[i], standings[i]
        row:SetShown(e ~= nil)
        if e then
            row.n:SetText(tostring(i))
            row.name:SetText(ns.ClassName(e.unit, e.name, e.class))
            row.roll:SetText(tostring(e.roll or "-"))
            row.kind:SetText(e.kind)
            row.why:SetText(e.why)
        end
    end
    frame.table:SetShown(r ~= nil)
    frame.noRolls:SetShown(r ~= nil and #standings == 0)
    local ignored = {}
    for _, g in ipairs(r and r.ignored or {}) do
        ignored[#ignored + 1] = L["%s rolled %d (%d-%d)"]:format(g.name, g.roll, g.low or 0, g.high or 0)
    end
    frame.ignored:SetText(#ignored > 0 and L["Ignored: %s. Only /roll and /roll 99 count."]:format(concat(ignored, "; ")) or "")
    local leader = r and standings[1]
    local leaders = {}
    for i = 1, copies do leaders[i] = standings[i] and standings[i].name end
    frame.leader:SetText(#leaders > 1 and L["When the time is up: %s win one each, announced in raid chat and logged."]:format(concat(leaders, ", "))
        or leader and L["When the time is up: %s wins, announced in raid chat and logged."]:format(leader.name) or "")
    frame.foot:SetShown(leader and true or false)
end

-- How many in the raid have the addon: who gets the pop-up on a council item.
local function AddonsLine()
    if not (IsInRaid and IsInRaid()) or not ns.AddonCount then return "" end
    if not ns.AskedWho() then ns.AskWho() end -- once a raid: the answers refresh the window
    local have, all = ns.AddonCount()
    return L["Addon: %d of %d (/nlc who)"]:format(have, all)
end

-- The loot log, newest first, a page at a time.
local function RefreshLog()
    local log = ns.db.log
    logFirst = max(0, math.min(logFirst, #log - LOG_ROWS))
    local may, since = ns.MayChangeAwards(), ns.NightStart()
    for i = 1, LOG_ROWS do
        local row, e = logRows[i], log[#log - logFirst - i + 1]
        row.award = e
        row:SetShown(e ~= nil)
        if e then
            row.when:SetText(date("%d %b %H:%M", e.at))
            row.who:SetText(ns.ClassName(nil, e.who, e.class))
            row.item:SetText(ns.ItemText(e.link or "?"))
            row.how:SetText(ns.HowText(e.how) .. (e.roll and " " .. e.roll or "") .. (e.note and " · " .. e.note or ""))
            local win = e.at >= since and ns.CountsAsWin(e) -- those that count for the next rolls
            local c = win and ns.C.gold or ns.C.dim
            row.how:SetTextColor(c[1], c[2], c[3])
            row.change:SetShown(may)
        end
    end
    frame.logEmpty:SetShown(#log == 0)
    frame.newer:SetShown(logFirst > 0)
    frame.older:SetShown(logFirst + LOG_ROWS < #log)
    frame.logHint:SetText(#log == 0 and "" or ns.SecondMainRule() and L["In gold: tonight's main-spec wins, which put their winner's next main-spec rolls second."]
        or L["In gold: tonight's main-spec wins."])
end

Refresh = function()
    if not frame or not frame:IsShown() then return end
    frame.decisions:SetText(DecisionsLine())
    frame.addons:SetText(AddonsLine())
    for name, b in pairs(frame.tabs) do
        b:SetEnabled(name ~= tab)
        b:Paint()
    end
    local drops = tab == "drops"
    frame.dropsPane:SetShown(drops)
    frame.text.scroll:SetShown(tab == "items")
    frame.logPane:SetShown(tab == "log")
    if drops then
        frame.hint:SetText(ns.CouncilAll() and L["Council for every item is on (Settings, Council). Open roll: no main or off spec."]
            or L["Council or roll is the officers' vote; you can change it here. Open roll: no main or off spec."])
        RefreshDrops()
        RefreshRoll()
    elseif tab == "items" then
        local lines = ns.LootLines()
        frame.text:Fill(#lines > 0 and concat(lines, "\n") or L["No raid drops seen yet."])
    else
        RefreshLog()
    end
end
ns.RollChanged = Refresh
ns.DropsChanged = Refresh
local councilChanged = ns.CouncilChanged -- the council window's
ns.CouncilChanged = function()
    if councilChanged then councilChanged() end
    Refresh()
end

local function Countdown()
    if not frame or not frame:IsShown() then return end
    if tab == "drops" then
        RefreshDrops()
        RefreshRoll()
    end
    tick = tick + 1
    local mine = tick
    C_Timer.After(1, function() if tick == mine then Countdown() end end)
end

local function Cell(parent, x, w, template, colour)
    local fs = ns.Label(parent, template, colour)
    fs:SetPoint("LEFT", parent, "LEFT", x, 0)
    fs:SetWidth(w)
    fs:SetWordWrap(false)
    return fs
end

local function CreateWindow()
    local f = ns.Window("NoctisLootCouncilLoot", L["Noctis Loot Council"], WIDTH, HEIGHT)
    frame = f
    -- The header: the tabs after the title, the decisions' date at the right.
    f.tabs = {}
    local tabs = { { "drops", L["Drops"], 60 }, { "items", L["Item list"], 76 }, { "log", L["Loot log"], 76 } }
    local after = f.title
    for i, t in ipairs(tabs) do
        local b = ns.Button(f, t[2], t[3], function()
            tab, logFirst = t[1], 0
            if picking and picking.award then picking = nil end
            Refresh()
        end, "tab")
        b:SetHeight(22)
        b:SetPoint("LEFT", after, "RIGHT", i == 1 and 18 or 4, 0)
        f.tabs[t[1]] = b
        after = b
    end
    f.settings = ns.Button(f, L["Settings"], 64, function() ns.ShowOptions() end, "bare")
    f.settings:SetHeight(22)
    f.settings:SetPoint("RIGHT", f.CloseButton, "LEFT", -4, 0)
    f.decisions = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    if ns.ShowRaidCheck then -- the raid tools, an addon of their own, are on
        f.raidCheck = ns.Button(f, L["Raid check"], 76, function() ns.ShowRaidCheck() end, "bare")
        f.raidCheck:SetHeight(22)
        f.raidCheck:SetPoint("RIGHT", f.settings, "LEFT", -2, 0)
    end
    f.decisions:SetPoint("RIGHT", f.raidCheck or f.settings, "LEFT", -10, 0)
    f.addons = ns.Label(f, "GameFontHighlightSmall", ns.C.dim)
    f.addons:SetPoint("RIGHT", f.decisions, "LEFT", -16, 0)

    -- Text tabs.
    f.text = ns.CopyBox(f, "NoctisLootCouncilLootText", WIDTH - 56)
    f.text.scroll:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + 4, -ns.HEADER - 12)
    f.text.scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -34, 14)

    -- The loot log.
    local lp = CreateFrame("Frame", nil, f)
    lp:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -ns.HEADER)
    lp:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    f.logPane = lp
    local lw = WIDTH - 2 * PAD
    local at = { when = 10, who = 114, item = 278, how = 540 }
    for _, h in ipairs({ { at.when, L["WHEN"] }, { at.who, L["WINNER"] }, { at.item, L["ITEM"] }, { at.how, L["HOW"] } }) do
        local fs = ns.Label(lp, "GameFontDisableSmall", ns.C.faint)
        fs:SetPoint("LEFT", lp, "TOPLEFT", PAD + h[1], -18)
        fs:SetText(h[2])
    end
    for i = 1, LOG_ROWS do
        local row = ns.Panel(lp, "none")
        row:SetSize(lw, LOG_H)
        row:SetPoint("TOPLEFT", lp, "TOPLEFT", PAD, -30 - (i - 1) * LOG_H)
        ns.Rule(row, 0)
        row.when = Cell(row, at.when, at.who - at.when - 8, "GameFontHighlightSmall", ns.C.dim)
        row.who = Cell(row, at.who, at.item - at.who - 8)
        row.item = Cell(row, at.item, at.how - at.item - 8)
        row.how = Cell(row, at.how, lw - at.how - 90, "GameFontHighlightSmall", ns.C.dim)
        row.itemTip = ns.TipOver(row.item, row, function() return row.award and row.award.link end)
        row.change = ns.Button(row, L["Change"], 70, function() if row.award then PickWinner(row.award) end end, "ghost")
        row.change:SetHeight(20)
        row.change:SetPoint("RIGHT", row, "RIGHT", -6, 0)
        logRows[i] = row
    end
    f.logEmpty = ns.Label(lp, nil, ns.C.dim)
    f.logEmpty:SetPoint("TOPLEFT", lp, "TOPLEFT", PAD + 10, -38)
    f.logEmpty:SetText(L["The loot log is empty."])
    f.logHint = ns.Label(lp, "GameFontDisableSmall", ns.C.faint)
    f.logHint:SetPoint("BOTTOMLEFT", lp, "BOTTOMLEFT", PAD + 10, 18)
    f.older = ns.Button(lp, L["Older"], 70, function()
        logFirst = logFirst + LOG_ROWS
        Refresh()
    end)
    f.older:SetPoint("BOTTOMRIGHT", lp, "BOTTOMRIGHT", -PAD - 6, 12)
    f.newer = ns.Button(lp, L["Newer"], 70, function()
        logFirst = logFirst - LOG_ROWS
        Refresh()
    end)
    f.newer:SetPoint("RIGHT", f.older, "LEFT", -6, 0)

    -- Drops: the list on the left, a card each.
    local pane = CreateFrame("Frame", nil, f)
    pane:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -ns.HEADER)
    pane:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    f.dropsPane = pane
    local head = ns.Label(pane, "GameFontDisableSmall", ns.C.faint)
    head:SetPoint("TOPLEFT", pane, "TOPLEFT", PAD + 2, -13)
    f.dropsHead = head
    f.disenchanter = ns.Button(pane, "", 230, function()
        picking = {}
        Refresh()
    end, "ghost")
    f.disenchanter:SetHeight(20)
    f.disenchanter:SetPoint("TOPRIGHT", pane, "TOPLEFT", PAD + LEFT_W, -7)
    f.looter = ns.Button(pane, "", 210, function()
        picking = { looter = true }
        Refresh()
    end, "ghost")
    f.looter:SetHeight(20)
    f.looter:SetPoint("RIGHT", f.disenchanter, "LEFT", -6, 0)
    f.threshold = ns.Button(pane, "", 138, function()
        picking = { threshold = true }
        Refresh()
    end, "ghost")
    f.threshold:SetHeight(20)
    f.threshold:SetPoint("RIGHT", f.looter, "LEFT", -6, 0)
    f.picker = CreateFrame("Frame", nil, pane)
    f.picker:SetPoint("TOPLEFT", pane, "TOPLEFT", PAD, -32)
    f.picker:SetSize(LEFT_W, HEIGHT - ns.HEADER - 32 - 40)
    f.pickFor = ns.Label(f.picker, "GameFontHighlightSmall", ns.C.dim)
    f.pickFor:SetPoint("TOPLEFT", f.picker, "TOPLEFT", 2, -4)
    f.pickFor:SetWidth(LEFT_W - 4)
    f.pickFor:SetWordWrap(false)
    local cancel = ns.Button(f.picker, L["Cancel"], 80, function()
        if picking and picking.award then tab = picking.from end
        picking = nil
        Refresh()
    end, "ghost")
    cancel:SetPoint("BOTTOMRIGHT", f.picker, "BOTTOMRIGHT", 0, 0)
    f.pickNobody = ns.Button(f.picker, L["No disenchanter"], 130, function() Pick(nil) end, "ghost")
    f.pickNobody:SetPoint("RIGHT", cancel, "LEFT", -6, 0)
    f.kinds = {} -- what a changed award counts as
    for i, k in ipairs(ns.AWARD_KINDS) do
        local c = ns.Chip(f.picker, k[2])
        c.key = k[1]
        c:SetScript("OnClick", function()
            if picking then picking.kind = k[1] end
            Refresh()
        end)
        if i == 1 then c:SetPoint("BOTTOMLEFT", f.picker, "BOTTOMLEFT", 0, 0) else c:SetPoint("LEFT", f.kinds[i - 1], "RIGHT", 6, 0) end
        f.kinds[i] = c
    end
    f.empty = ns.Label(pane, nil, ns.C.dim)
    f.empty:SetPoint("TOPLEFT", pane, "TOPLEFT", PAD + 2, -38)
    f.empty:SetText(L["No drops looted yet tonight."])
    for i = 1, DROP_ROWS do
        local row = ns.Panel(pane)
        row:SetSize(LEFT_W, 48)
        row:SetPoint("TOPLEFT", pane, "TOPLEFT", PAD, -32 - (i - 1) * 52)
        row.icon = ns.ItemIcon(row, 32)
        row.icon:SetPoint("LEFT", row, "LEFT", 8, 0)
        row.de = ns.Button(row, L["Disenchant"], 76, function()
            local drop, who = row.drop, ns.db.disenchanter
            if not drop then return end
            if who and ns.GroupMember(who) then return ns.Disenchant(drop.id, drop.link, drop) end
            picking = { drop = drop }
            Refresh()
        end, "ghost")
        row.de:SetHeight(22)
        row.de:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -6)
        row.other = ns.Button(row, L["Council instead"], 100, function()
            if row.drop then ns.StartItem(row.drop.id, row.drop.link, row.kind == "council" and "roll" or "council", row.drop) end
        end)
        row.other:SetHeight(22)
        row.other:SetPoint("RIGHT", row.de, "LEFT", -4, 0)
        -- A mount, a pet, a toy: everyone's roll counts the same, and it isn't a main-spec win.
        row.open = ns.Button(row, L["Open roll"], 76, function()
            if row.drop then ns.StartItem(row.drop.id, row.drop.link, "open", row.drop) end
        end)
        row.open:SetHeight(22)
        row.open:SetPoint("RIGHT", row.other, "LEFT", -4, 0)
        row.start = ns.Button(row, L["Roll"], 64, function()
            if row.drop then ns.StartItem(row.drop.id, row.drop.link, row.kind == "council" and "council" or "roll", row.drop) end
        end, "primary")
        row.start:SetHeight(22)
        row.start:SetPoint("RIGHT", row.open, "LEFT", -4, 0)
        -- In the others' place once it's handed out. With several copies the log says which.
        row.change = ns.Button(row, L["Change winner"], 110, function()
            local got = row.drop and Handed()[row.drop] or {}
            if #got == 1 and got[1].how then return PickWinner(got[1]) end
            tab, logFirst = "log", 0
            Refresh()
        end)
        row.change:SetHeight(22)
        row.change:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -6)
        row.item = ns.Label(row, "GameFontNormal")
        row.item:SetPoint("TOPLEFT", row, "TOPLEFT", 50, -9)
        row.item:SetWidth(LEFT_W - 50 - 344)
        row.item:SetWordWrap(false)
        row.itemTip = ns.TipOver(row.item, row, function() return row.drop and row.drop.link end)
        row.state = ns.Label(row, "GameFontHighlightSmall", ns.C.dim)
        row.state:SetPoint("TOPLEFT", row, "TOPLEFT", 50, -29)
        row.state:SetWidth(LEFT_W - 58)
        row.state:SetWordWrap(false)
        row.bis = ns.Label(row, "GameFontHighlightSmall", ns.C.gold)
        row.bis:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -29)
        row.bis:SetJustifyH("RIGHT")
        row.bis:SetWordWrap(false)
        dropRows[i] = row
    end
    local hint = ns.Label(pane, "GameFontDisableSmall", ns.C.faint)
    hint:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", PAD + 2, 14)
    hint:SetWidth(LEFT_W)
    f.hint = hint
    local split = pane:CreateTexture(nil, "BORDER")
    split:SetColorTexture(ns.C.line[1], ns.C.line[2], ns.C.line[3], 1)
    split:SetPoint("TOPLEFT", pane, "TOPLEFT", RIGHT_X - 8, 0)
    split:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", RIGHT_X - 8, 1)
    split:SetWidth(1)

    -- The running roll on the right: the item, the time left, what you can do, the rolls.
    local x = RIGHT_X + 6
    local w = RIGHT_W - 6
    f.rollIcon = ns.ItemIcon(pane, 40)
    f.rollIcon:SetPoint("TOPLEFT", pane, "TOPLEFT", x, -14)
    f.rollItem = ns.Label(pane, "GameFontNormalLarge")
    f.rollItem:SetPoint("TOPLEFT", f.rollIcon, "TOPRIGHT", 10, -4)
    f.rollItem:SetWidth(w - 50 - 70)
    f.rollItem:SetWordWrap(false)
    f.rollTip = ns.TipOver(f.rollItem, pane, function()
        local r, s = ns.CurrentRoll(), ns.CouncilSession()
        return r and r.link or s and s.phase ~= "done" and s.link
    end)
    f.rollSub = ns.Label(pane, "GameFontHighlightSmall", ns.C.dim)
    f.rollSub:SetPoint("TOPLEFT", f.rollItem, "BOTTOMLEFT", 0, -5)
    f.rollTime = ns.Label(pane, "GameFontNormalHuge", ns.C.gold)
    f.rollTime:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -PAD, -22)
    f.endNow = ns.Button(pane, L["End now"], 90, function() SlashCmdList.NOCTISLOOTCOUNCIL("stop") end, "primary")
    f.endNow:SetPoint("TOPLEFT", pane, "TOPLEFT", x, -66)
    f.toCouncil = ns.Button(pane, L["Make it council"], 120, function()
        local r = ns.CurrentRoll()
        if not r then return end
        local id, link, drop = r.id, r.link, r.drop
        SlashCmdList.NOCTISLOOTCOUNCIL("cancel")
        ns.StartItem(id, link, "council", drop)
    end)
    f.toCouncil:SetPoint("LEFT", f.endNow, "RIGHT", 6, 0)
    f.callOff = ns.Button(pane, L["Call off"], 80, function() SlashCmdList.NOCTISLOOTCOUNCIL("cancel") end, "ghost")
    f.callOff:SetPoint("LEFT", f.toCouncil, "RIGHT", 6, 0)
    f.openCouncil = ns.Button(pane, L["Open the council window"], 180, function() ns.ShowCouncilWindow() end, "primary")
    f.openCouncil:SetPoint("TOPLEFT", pane, "TOPLEFT", x, -66)
    -- The rolls, best first.
    local tbl = ns.Panel(pane)
    tbl:SetPoint("TOPLEFT", pane, "TOPLEFT", x, -102)
    tbl:SetSize(w, 26 + ROLL_ROWS * ROW_H + 1)
    f.table = tbl
    local cols = { n = 10, name = 36, roll = 168, kind = 208, why = 328 }
    local heads = { { cols.n, "#" }, { cols.name, L["PLAYER"] }, { cols.roll, L["ROLL"] }, { cols.kind, L["ROLLS AS"] }, { cols.why, L["WHY HERE"] } }
    for _, h in ipairs(heads) do
        local fs = ns.Label(tbl, "GameFontDisableSmall", ns.C.faint)
        fs:SetPoint("LEFT", tbl, "TOPLEFT", h[1], -13)
        fs:SetText(h[2])
    end
    ns.Rule(tbl, -26)
    for i = 1, ROLL_ROWS do
        local row = ns.Panel(tbl, i == 1 and "leader" or "none")
        row:SetSize(w - 2, ROW_H)
        row:SetPoint("TOPLEFT", tbl, "TOPLEFT", 1, -27 - (i - 1) * ROW_H)
        if i > 1 then ns.Rule(row, 0) end
        row.n = Cell(row, cols.n - 1, 20, nil, i == 1 and ns.C.green or ns.C.dim)
        row.name = Cell(row, cols.name - 1, 126)
        row.roll = Cell(row, cols.roll - 1, 36, "GameFontNormal", ns.C.white)
        row.kind = Cell(row, cols.kind - 1, 118)
        row.why = Cell(row, cols.why - 1, w - cols.why - 8, "GameFontHighlightSmall", ns.C.dim)
        rollRows[i] = row
    end
    f.noRolls = ns.Label(tbl, nil, ns.C.dim)
    f.noRolls:SetPoint("TOPLEFT", tbl, "TOPLEFT", 10, -36)
    f.noRolls:SetText(L["Nobody has rolled yet."])
    f.ignored = ns.Label(pane, "GameFontHighlightSmall", ns.C.dim)
    f.ignored:SetPoint("TOPLEFT", tbl, "BOTTOMLEFT", 2, -8)
    f.ignored:SetWidth(w - 4)
    f.foot = ns.Panel(pane)
    f.foot:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", x, 14)
    f.foot:SetSize(w, 34)
    f.leader = ns.Label(f.foot, "GameFontHighlightSmall")
    f.leader:SetPoint("LEFT", f.foot, "LEFT", 10, 0)
    f.leader:SetPoint("RIGHT", f.foot, "RIGHT", -10, 0)
    f:HookScript("OnShow", function()
        Refresh()
        Countdown()
    end)
    f:HookScript("OnHide", function()
        tick = tick + 1
        picking = nil
    end)
end

function ns.ShowLootWindow(which)
    if not frame then CreateWindow() end
    if which then
        tab, logFirst = which, 0
        if picking and picking.award then picking = nil end
    end
    if frame:IsShown() then Refresh() else frame:Show() end
end

-- Opens it on the group's names, to pick who disenchants (the settings' button in a big raid).
function ns.PickDisenchanter()
    picking = {}
    ns.ShowLootWindow("drops")
end

-- Opens by itself when the loot master loots something worth recording, or someone else in the raid
-- reports a drop (Seen.lua): that not in the middle of a fight, but after it.
local function Looted()
    if frame and frame:IsShown() then return end
    if ns.IsLootMaster() and not ns.db.autoOpenOff then ns.ShowLootWindow("drops") end
end
local seen, reported = 0, false
ns.On("LOOT_OPENED", function()
    if ns.looted > seen then
        seen = ns.looted
        Looted()
    end
end)
function ns.DropReported()
    reported = InCombatLockdown and InCombatLockdown() and true or false
    if not reported then Looted() end
end
ns.On("PLAYER_REGEN_ENABLED", function()
    if not reported then return end
    reported = false
    Looted()
end)

ns.Command("show", function(text)
    text = text:lower()
    ns.ShowLootWindow(text == "items" and "items" or text == "log" and "log" or "drops")
end, L["[items|log]: open the loot master's window"])

ns.Command("autoopen", function(text)
    text = text:lower()
    if text == "off" then ns.db.autoOpenOff = true elseif text == "on" then ns.db.autoOpenOff = nil end
    ns.Say(ns.db.autoOpenOff and L["The loot window won't open by itself."] or L["The loot window opens by itself when you, or someone else with the addon, loot a boss while you're loot master."])
end, L["on|off: open the loot master's window when a boss is looted"])
