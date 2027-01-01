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
local CLOCKS = 600        -- seconds the loot master's clock may be off ours
local QUEUED = 60         -- seconds that word of an award taken back may come after what's in its place, if it's queued
local NEXT = 5            -- an award changed to somebody else has the first free second after its own (Winner.lua),
local AT_ONCE = 2         -- and is told of within this many of its being taken back,
local CHANGED = 3         -- but more than this many after what its time says
local STEPS = 500         -- how long to look for the best way to tell whose copy is whose (Pair)

local frame
local rows = {}
local tick, closing = 0, 0
local known = {}          -- [drop] = true once the window has opened for it: closed by hand, it stays closed.
                          -- Not one that's been handed out: taken back and started again, it's news
local later, fighting = false, false -- to open once the fight is over; a boss is being fought
local results = {}        -- the awards of the rolls and councils we've seen the end of, in that order: { key = ns.AwardKey, id,
                          -- link, at = when its roll ended, made = its own time, by its loot master's clock (nil: not
                          -- known), lines = its roll's lines (Lines), again = the ones taken back that its roll may
                          -- have been a new one for }. And as of the last look: src = where it's from; row = the drop
                          -- it's on, or was till it was taken back; back = true if it was; place = the drop or line
                          -- where the copy of one taken back is to be had
local decided = {}        -- [drop] = true: it has one of those

---------------------------------------------------------------------------
-- What's running
---------------------------------------------------------------------------
-- By its loot master's messages: [name key] = { sid, id, link, phase = "roll"|"tie"|"bids"|"vote"|
-- "rolloff"|"on", open, copies, total, ends|nil, untilAt, over = true once it has ended, from = who says
-- so, mine = true if that's us, late = true if we came after its start, which says how many it's for, since =
-- when it began, lines = its results' (Lines), line = the one it's shown on itself if there's no other, again = the
-- results taken back it may be a new roll for }.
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
    if (ns.ItemQuality(drop.link) or 0) >= EPIC or decided[drop] then return true end
    local run = RunFor(drop.id)
    return run ~= nil and not run.over
end

-- Who has what, where no award says so: a loot master without the addon hands things out without a word,
-- but loot chat tells who received them (Discovery.lua). The loot master holding it isn't handing it out.
-- Each line of chat is one copy. One that an award accounts for says nothing more: one of these drops', one of
-- a drop that isn't here (spare), or one taken back, by what was received while it stood. The rest go to the
-- oldest drops with a copy left. drop -> { { who, at }, ... }.
local function Received(drops, handed, spare)
    local out, pool, there, from = {}, {}, {}, nil
    for _, drop in ipairs(drops) do
        local at = ns.ThereSince(drop)
        out[drop], pool[drop.id], there[drop] = {}, {}, at
        if not from or at < from then from = at end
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
        for _, e in ipairs(handed[drop] or {}) do Accounted(drop.id, e.who, there[drop]) end
    end
    for _, e in ipairs(spare) do
        if e.raid and ns.InRaid(e.raid) then Accounted(e.id, e.who, e.src and e.src.at or e.heard or e.at) end
    end
    for _, e in ipairs(ns.TakenBack()) do Accounted(e.id, e.who, e.since, e.till) end
    for _, drop in ipairs(drops) do
        local lines, left, i = pool[drop.id], drop.n - #(handed[drop] or {}), 1
        while left > 0 and i <= #lines do
            if lines[i].at >= there[drop] - 5 then
                out[drop][#out[drop] + 1] = table.remove(lines, i)
                left = left - 1
            else
                i = i + 1
            end
        end
    end
    return out
end

-- Where an award is from, if that says which body: the boss alone, or the time, may be true of two.
local function Placed(src) return src and src.body and src or nil end

-- Whether what we know of where an award is from can be true of this drop, a row or the like.
local function CanBe(id, src, drop)
    return ns.IsFrom({ id = id, src = src, raid = ns.ThisRaid(), at = time() }, drop)
end
-- And of where another award of that item is from.
local function Agree(id, a, b)
    return not a or not b or CanBe(id, a, { id = id, raid = ns.ThisRaid(), enc = b.enc, body = b.body, at = ns.SeenAt(b), killed = b.killed })
end

-- Who has had the copies of an item that were taken back (most = how many of those there are) since. takers = those
-- who may have: { id, src, row = the drop it's on, from = the results taken back it can be the next award of, how =
-- { [each of those] = how likely that is, from 1 }, or nil if all are as good, res = the result it is itself, if it's
-- one }. First those that aren't, who were given one without a roll: a roll's winner has a line in any case. Of them
-- first the likeliest. Then the results, in their order. Each has one copy at most, and each copy goes to one of
-- them; and as all that's said of one copy's awards must be true of one drop, what's known of one goes for those
-- after it (of). Of all the ways, the first of those that leave the fewest copies, and of these the fewest that no
-- drop on the list has room for (Without(used, of) = how many). Counted(id, src) = whether that drop is on the list,
-- where its copies are counted: if it isn't, somebody on another drop's row doesn't have it.
-- Returns { [taker] = result }, and of = { [result] = where it's from }.
local function Pair(takers, most, Counted, Without)
    local best, bestOf, count, without, steps = {}, {}, -1, 0, 0
    local takes, used, of = {}, {}, {}
    local function Try(i, n)
        steps = steps + 1
        local reach = min(n + #takers - i + 1, most)
        if reach < count or reach == count and without == 0 or count >= 0 and steps > STEPS then return end
        local t = takers[i]
        if not t then
            local these = Without(used, of)
            if n == count and these >= without then return end
            count, without, best, bestOf = n, these, {}, {}
            for k, v in pairs(takes) do best[k] = v end
            for k, v in pairs(of) do bestOf[k] = v end
            return
        end
        local own, heir = Placed(t.src), t.res and used[t.res] -- (whoever has had its own copy since, if it was taken back)
        for pass = 1, 9 do -- first one that's known to be of the same drop, then one that may be; the likeliest first
            for _, old in ipairs(t.from) do
                local src = of[old] or old.src
                local how = t.how and t.how[old] or 1
                local rank = own and src and (src.body or src.killed) and how or 2 * how + (t.src and src and 2 or 3)
                if not used[old] and rank == pass and Agree(t.id, t.src, src) and (not heir or Agree(t.id, heir.src, own or src))
                    and (not t.row or not Placed(src) or CanBe(t.id, src, t.row) or Counted(t.id, src)) then
                    used[old], takes[t] = t, old
                    if t.res then of[t.res] = own or Placed(src) or t.src or src end
                    Try(i + 1, n + 1)
                    used[old], takes[t] = nil, nil
                    if t.res then of[t.res] = nil end
                end
            end
        end
        Try(i + 1, n)
    end
    Try(1, 0)
    return best, bestOf
end

-- What the loot master's rolls and councils tell of that's on no drop's row: a line each. They're worked out anew
-- every time, from the results and from the awards and drops as they stand, so nothing depends on what came first:
--  * An award is on a drop's row (ns.HandedOut), or if it fits none, on a line. Those of one roll share one, by
--    the drop they're from, and those of which that isn't known.
--  * The copy of one taken back is to be had again, unless somebody has won or been given it since (Pair). It's on
--    the row of its drop, or if we don't know that, on any with a copy nobody has, as that may be it; and if there's
--    none, on a line. Not if all that was on its drop is known to be somebody's.
--  * What's running is on a row with a copy left, or on a line with one, or else on a line of its own.
-- Returns { { extra = true, id, link, src, at, n, got = { award, ... } }, ... } and what ns.HandedOut does.
local function Lines()
    local handed, spare = ns.HandedOut(results[1] and results[1].at)
    local raid, out, listed = ns.ThisRaid(), {}, {}
    local function List(x)
        if not listed[x] then listed[x], out[#out + 1], x.n, x.got = true, x, 0, {} end
        return x
    end
    local function Line(res, src)
        src = Placed(src)
        local line
        for _, x in ipairs(res.lines) do
            if (src ~= nil) == (x.src ~= nil) and Agree(res.id, src, x.src) then line = x break end
        end
        if not line then
            line = { extra = true, id = res.id, link = res.link, src = src, at = time() }
            res.lines[#res.lines + 1] = line
        end
        List(line).n = line.n + 1
        return line
    end

    -- Of each row: free = copies nobody has, room = those nobody is known to have (an award may only be taken to be
    -- of this one). others = the awards that were made without a roll.
    local awards, rowOf, free, room, others, announced = {}, {}, {}, {}, {}, {}
    for _, res in ipairs(results) do announced[res.key] = true end
    local function Award(e, drop)
        local key = ns.AwardKey(e)
        awards[key], rowOf[key] = e, drop
        if not announced[key] and ns.MayBeOf(e, raid) then others[#others + 1] = { e = e, id = e.id, src = e.src, row = drop, from = {} } end
    end
    for _, e in ipairs(spare) do Award(e) end
    for _, drop in ipairs(ns.tonight) do
        local got = handed[drop] or {}
        if ns.ThisRaids(drop) then free[drop], room[drop] = drop.n - #got, drop.n end
        for _, e in ipairs(got) do
            Award(e, drop)
            if room[drop] and Placed(e.src) then room[drop] = room[drop] - 1 end
        end
    end

    -- The awards.
    wipe(decided)
    local backs, takers = {}, {} -- by item: how many were taken back, and who may have them now
    for _, res in ipairs(results) do
        local e = awards[res.key]
        res.place, res.back = nil, e == nil
        if e then
            res.src, res.row = e.src, rowOf[res.key]
            if e.by then res.made = e.at end
            if res.row then
                decided[res.row] = true
            elseif ns.MayBeOf(e, raid) then
                local got = Line(res, e.src).got
                got[#got + 1] = e
            end
        end
        if res.back then backs[res.id], takers[res.id] = (backs[res.id] or 0) + 1, {} end
    end
    -- Whether this award, made without a roll, may be of the copy that was taken back from that result: 1 = it's the
    -- very next one, as when a winner is changed; 2 = it was told of after that was; 3 = it may have been, if we've
    -- heard of that late; nil = no, it stood before. (Of one we only have from its loot master's log we've just its
    -- own time.) And when that was taken back.
    -- An award in another's place has the time of that one, by its loot master's clock, however much later it's told,
    -- and so has one in the place of that: one given out on its own a few seconds after the roll has nearly the same,
    -- but was told of then.
    local function After(e, res)
        local gone, first, queued = ns.TakenBackAt(res.key)
        local made, told = ns.MadeAt(e), e.heard or e.at
        first = first or res.made
        local following = made and first and made > first and made <= first + NEXT
        local moved = following and told - made > res.at - first + CHANGED
        local ours = not e.key and not e.by
        if e.by and not e.heard then return following and 1 or made >= (first or res.at - CLOCKS) and 3 or nil, gone end
        if ours and ns.InsteadOf(e, res.key) then return 1, gone end
        if not gone then return told >= res.at - 5 and (moved and 1 or 3) or nil end
        if moved and (queued or told >= gone) or following and told >= gone and told <= gone + AT_ONCE then return 1, gone end
        return told >= gone and 2 or queued and told >= gone - QUEUED and 3 or nil, gone
    end
    local function Taker(t) if t.from[1] then table.insert(takers[t.id], t) end end
    if next(backs) then
        for _, t in ipairs(others) do
            t.how, t.best, t.near = {}, 0, 0
            local gone, made = {}, ns.MadeAt(t.e) or 0
            for _, res in ipairs(results) do
                if res.back and res.id == t.id then
                    local how, at = After(t.e, res)
                    if how then
                        -- Of those as likely, the one that was taken back last.
                        local n = #t.from
                        while n > 0 and gone[t.from[n]] < (at or 0) do n = n - 1 end
                        table.insert(t.from, n + 1, res)
                        gone[res], t.how[res] = at or 0, how
                        if t.best == 0 or how < t.best then t.best = how end
                        -- (Of two that may be the very next one, it's the one made first.)
                        local after = how == 1 and made - (select(2, ns.TakenBackAt(res.key)) or res.made or made) or 0
                        if after > 0 and (t.near == 0 or after < t.near) then t.near = after end
                    end
                end
            end
        end
        for i, t in ipairs(others) do t.nr, t.told, t.seen = i, t.e.heard or t.e.at, t.row and Listed(t.row) and 1 or 0 end
        -- The likeliest, and of those as likely whoever wouldn't be on any line otherwise, then who was given one first.
        table.sort(others, function(a, b)
            if a.best ~= b.best then return a.best < b.best end
            if a.near ~= b.near then return a.near < b.near end
            if a.seen ~= b.seen then return a.seen < b.seen end
            if a.told ~= b.told then return a.told < b.told end
            return a.nr < b.nr
        end)
        for _, t in ipairs(others) do Taker(t) end
        for _, res in ipairs(results) do
            if res.again[1] then
                local t = { res = res, id = res.id, src = res.src, row = not res.back and res.row or nil, from = {} }
                for _, old in ipairs(res.again) do if old.back then t.from[#t.from + 1] = old end end
                Taker(t)
            end
        end
    end
    local function Counted(id, src)
        for _, drop in ipairs(ns.tonight) do if drop.id == id and free[drop] and CanBe(id, src, drop) then return true end end
        return false
    end
    -- Of those taken back that nobody has had since, if these have been: those we know only the time or the boss of, by
    -- which they're of a drop on the list all of which is known to be somebody's.
    local function Without(id, used, of)
        local n = 0
        for _, res in ipairs(results) do
            local src = res.back and res.id == id and not used[res] and (of[res] or res.src)
            if src and not Placed(src) then
                local known, has = false, false
                for _, drop in ipairs(ns.tonight) do
                    if drop.id == id and free[drop] and CanBe(id, src, drop) then known, has = true, has or room[drop] > 0 end
                end
                if known and not has then n = n + 1 end
            end
        end
        return n
    end
    local taken, from = {}, {}
    for id, list in pairs(takers) do
        local takes, of = Pair(list, backs[id], Counted, function(used, of) return Without(id, used, of) end)
        for res, src in pairs(of) do from[res] = src end
        for _, t in ipairs(list) do
            local old = takes[t]
            if old then taken[old] = true end
            if old and t.e and t.row then
                decided[t.row] = true
            elseif old and t.e then
                local got = Line(old, Placed(t.src) or of[old] or old.src).got
                got[#got + 1] = t.e
            end
        end
    end

    -- Those taken back that nobody has had since: first the ones whose body is known, then those we know the time or
    -- the boss of, since any row will do for the rest.
    local function Back(res, src)
        local placed = Placed(src)
        local own, any, known, taken -- own: a row that can be its drop's, or the one it had
        for _, drop in ipairs(ns.tonight) do
            if drop.id == res.id and free[drop] then
                local is = drop == res.row
                if src then is = CanBe(res.id, src, drop) end
                if is and src then known, taken = true, room[drop] > 0 and drop or taken end
                if free[drop] > 0 then
                    any = any or drop
                    if is and (not own or drop == res.row) then own = drop end
                end
            end
        end
        if placed and known and not taken then return end
        taken = own or taken
        if taken then room[taken] = room[taken] - 1 end
        -- Somebody may have its row who is only taken to be of it: their own is another one, then.
        local on = own or (taken or not src) and any
        if on then
            free[on], decided[on], res.place = free[on] - 1, true, on
        else
            res.place = Line(res, src)
        end
    end
    for pass = 1, 3 do
        for _, res in ipairs(results) do
            local src = from[res] or res.src
            if res.back and not taken[res] and (Placed(src) and 1 or src and 2 or 3) == pass then Back(res, src) end
        end
    end

    -- What's running.
    for key, r in pairs(running) do
        if Still(r, key) and not r.over then
            local on
            for _, drop in ipairs(ns.tonight) do
                if drop.id == r.id and free[drop] and #handed[drop] < drop.n then on = drop break end
            end
            for _, x in ipairs(on and {} or out) do if x.id == r.id and #x.got < x.n then on = x break end end
            if not on then on = List(r.line) end
            if on.extra then on.n = max(on.n, #on.got + (r.copies or 1)) end
        end
    end
    return out, handed, spare
end

local function WinnerText(e)
    local how = e.how and " · " .. ns.HowText(e.how) .. (e.roll and " " .. e.roll or "") or ""
    if ns.NameKey(e.who) == ns.NameKey(ns.PlayerName()) then return L["You won it"] .. how, true end
    return e.who .. how, false
end

-- The lines, in the order they're shown: { drop, run, got = awards, done = when it was, bis, names, guide }.
local function List()
    local out, now = {}, time()
    local lines, handed, spare = Lines()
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
        local bis, names, guide = ns.BisWanted(drop.id)
        out[#out + 1] = { drop = drop, run = run, got = got, done = done, bis = bis, names = names, guide = guide, place = #out }
    end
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
    for i = #lines, 1, -1 do Add(lines[i], lines[i].got) end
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
            row.best:SetText(r.bis and BEST[r.bis]:format(r.names) .. (r.guide and " · " .. r.guide or "") or "")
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
        if results[1] then Lines() end -- where each of them is, as of now: it may be taken back next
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
local function Start(m, r)
    r.from, r.mine, r.since = m.name, m.unit == "player" or nil, time()
    -- It may be a new roll for one that was taken back: first those where this is shown, and last those that
    -- another roll is taken to have been for, as that may turn out to be off another body.
    local lines, on, rest, spoken = Lines(), ns.OpenDrop(r.id), {}, {}
    for _, x in ipairs(on and {} or lines) do if x.id == r.id and #x.got < x.n then on = x break end end
    r.again = {}
    for _, res in ipairs(results) do
        if res.id == r.id and res.back then
            local to = not res.place and spoken or res.place == on and r.again or rest
            to[#to + 1] = res
        end
    end
    r.lines = on and on.extra and r.again[1] and r.again[1].lines or {}
    for _, res in ipairs(rest) do r.again[#r.again + 1] = res end
    for _, res in ipairs(spoken) do r.again[#r.again + 1] = res end
    for _, x in ipairs(r.lines) do if not x.src then r.line = x end end
    if not r.line then
        r.line = { extra = true, id = r.id, link = r.link, at = time() }
        r.lines[#r.lines + 1] = r.line
    end
    running[m.key] = r
    Want()
end

-- Someone has won one. An older addon doesn't say which award that is.
local function Won(r, who, id, at)
    id, at = tonumber(id), tonumber(at)
    local key = id and at and ns.AwardKey({ id = id, who = who, at = at }) or ns.NamedWinner(r.id, who, r.since)
    for _, res in ipairs(results) do if res.key == key then return end end
    results[#results + 1] = { key = key, id = r.id, link = r.link, at = time(), made = at, lines = r.lines, again = r.again }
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
    r = { sid = sid, id = id, link = item and item.link or "item:" .. id, phase = "on", late = true }
    Clock(r, Number(left))
    Start(m, r)
end)

ns.OnMessage("E", function(m, sid, winner, id, at)
    local r = running[m.key]
    if not r or r.sid ~= tonumber(sid) then return end
    if not ns.MayRunLoot(m.unit) then winner = nil end -- not any more: it's over, and nobody has won
    if winner and winner ~= "" then
        Won(r, winner, id, at)
    end
    -- A roll for several says each of its winners: over once the last of them has.
    r.untilAt, r.over = time() + 1, true
    if not ((r.copies or r.late) and winner and winner ~= "") then running[m.key] = nil end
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

-- Names and qualities the client hadn't loaded; and what's in gold may be in our bags by now.
for _, event in ipairs({ "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED" }) do
    ns.On(event, function() if frame and frame:IsShown() then Refresh() end end)
end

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
    wipe(results)
    wipe(decided)
    later = false
    if frame then frame:Hide() end
end)

-- Forgets what it knows of (the preview starting, ending or going to another view).
function ns.DropRaidLoot()
    wipe(running)
    wipe(results)
    wipe(decided)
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
