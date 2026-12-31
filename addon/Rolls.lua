-- Rolls: the loot master starts a roll for an item, the raid rolls, and the addon picks the
-- winner by the guild's rules and announces it. It runs on the loot master's client from chat
-- alone (the announcement in raid chat, the rolls as the system lines everyone sees), so it
-- works for raiders without the addon and if the game blocks addon messages.
--
-- One round, the kind of roll told apart by its range: /roll (1-100) is main spec, /roll 99
-- (1-99) off spec. The order is the rules' tiers, so one round gives the same winner as
-- rolling each tier in turn:
--   1. main spec, no main-spec win tonight
--   2. main spec, already won one tonight ("second main spec")
--   3. off spec
-- Within a tier a member beats a trial (trials win only if no member rolled in that tier),
-- then the highest roll wins. A tie for first is re-rolled by those tied, in their tier.
-- An open roll (/nlc start <item> open, for a mount, a pet or anything the rules aren't meant for)
-- has no tiers and no trials: everyone's one roll counts the same, the highest wins, and the win
-- (how = "open") doesn't count as a main-spec one.
-- Several copies of an item can go in one roll (/nlc copies on, or /nlc start <item> x2): the order is
-- the same and the best rolls win one each, as many as there are. Only a tie for the last of them is
-- rolled again. A council's roll-off is always for one.
-- Each player's first roll counts. Rolls outside a round, or of other ranges, don't.
-- The second tier is the guild's rule and on by default; /nlc secondms off puts everyone's main
-- spec in one tier (the loot master's choice, for this account).
-- Tiers, trial ranks and who is still in the group are worked out again whenever the standings
-- are, so an award or undo that arrives during the round (Share.lua), a rank the game reads late
-- or a raider leaving counts at the end.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local time, tonumber, tostring, type, ipairs, pairs = time, tonumber, tostring, type, ipairs, pairs
local sort, concat = table.sort, table.concat
local min, max = math.min, math.max
local Plain = ns.Plain

local NIGHT = 12 * 3600  -- a win counts as tonight's for this long (or until /nlc newnight)
local MS, OS = 100, 99   -- the top of each kind of roll

local HOW = { "ms", "ms2", "os" }
local function TierName(tier)
    return tier == 1 and L["main spec"] or tier == 2 and L["second main spec"] or L["off spec"]
end

local CHAT_MAX = 255     -- the longest line raid chat takes
local COPIES_MAX = 10    -- the most of an item one roll is for

-- The roll running now: { link, id, sid, round, seconds = how long a round lasts, warning = when the
-- reminder comes (Timers.lua), tied = { [key] = true }|nil, rolls = { [key] = entry },
-- only = { [key] = true }|nil (a roll-off: only these count, all as equals), open = true|nil (an
-- open roll: anyone, all as equals), copies = how many of the item it's for, onAward, onTie,
-- onNobody, onCancel = fn|nil (ns.StartRoll) }
local current
local others = {} -- other loot masters' items (below)
local token = 0  -- each round's timer checks it's still the round it was started for
local sessions = 0

-- A number for each roll or council session, so raiders' addons can tell them apart.
function ns.NewSession()
    sessions = sessions + 1
    return time() % 1000000 * 100 + sessions % 100
end

---------------------------------------------------------------------------
-- Tonight's wins and trials
---------------------------------------------------------------------------
-- Tonight's awards are those in the last NIGHT seconds and since /nlc newnight.
local function Tonight()
    local since = time() - NIGHT
    if ns.db.night and ns.db.night > since then since = ns.db.night end
    return since
end
ns.NightStart = Tonight

-- True for an award that counts as a win: not an off-spec one, an open roll's, nor an item handed
-- to the disenchanter.
function ns.CountsAsWin(e)
    return e.how ~= "os" and e.how ~= "de" and e.how ~= "open"
end

-- The guild's rule: a main-spec win tonight puts later main-spec rolls in the second tier.
function ns.SecondMainRule() return not ns.db.secondMainOff end

-- True if this player (a NameKey) won a main-spec item tonight.
function ns.WonTonight(key)
    local since, log = Tonight(), ns.db.log
    for i = #log, 1, -1 do
        local e = log[i]
        if e.at < since then return false end
        if ns.CountsAsWin(e) and ns.NameKey(e.who) == key then return true, e end
    end
    return false
end

-- Whether this unit has one of the guild's trial ranks (by default, any rank with "trial" in
-- its name): true, false, or nil when the game can't say yet (a guild or rank not loaded, or
-- secret). Only our own guild's ranks count; someone in no guild, or another, isn't a trial.
function ns.TrialState(unit)
    if not unit or not GetGuildInfo then return false end
    local mine = GetGuildInfo("player")
    if issecretvalue(mine) then return nil end
    if mine == nil then
        if IsInGuild and IsInGuild() then return nil end -- ours isn't loaded yet
        return false
    end
    local guild, rank = GetGuildInfo(unit)
    if issecretvalue(guild) or issecretvalue(rank) then return nil end
    if guild == nil then return nil end -- no guild, or not loaded yet: can't tell which
    if guild ~= mine then return false end
    if type(rank) ~= "string" then return nil end
    return ns.IsTrialRank(rank)
end

-- Whether a guild rank's name is one of the trial ranks (/nlc trials, or by default any with
-- "trial" in its name).
function ns.IsTrialRank(rank)
    rank = rank:lower()
    if not ns.db.trialRanks then return rank:find("trial", 1, true) ~= nil end
    for _, r in ipairs(ns.db.trialRanks) do
        if r:lower() == rank then return true end
    end
    return false
end

-- True if this unit is known to have a trial rank.
function ns.IsTrial(unit) return ns.TrialState(unit) == true end

---------------------------------------------------------------------------
-- A roll
---------------------------------------------------------------------------
-- Ranks two rolls: still in the group, tier, then member before trial, then each round's roll
-- (none = -1).
local function Before(a, b, rounds)
    if (a.gone or false) ~= (b.gone or false) then return not a.gone end
    if a.tier ~= b.tier then return a.tier < b.tier end
    if a.trial ~= b.trial then return not a.trial end
    for i = 1, rounds do
        local x, y = a.r[i] or -1, b.r[i] or -1
        if x ~= y then return x > y end
    end
    return false
end

-- Brings a roll up to date: the raider's unit now (raid slots move), whether they're still in
-- the group, their trial rank if it wasn't known, and the tier from the loot log as it is now.
local function Update(r, e)
    local m = ns.GroupMember(e.name)
    e.gone = not m or nil
    if m then
        e.unit = m.unit or e.unit
        if e.trialUnknown then
            local t = m.trial or ns.TrialState(m.unit)
            if t ~= nil then e.trial, e.trialUnknown = t, nil end
        end
    end
    if not r.only and not r.open then
        e.tier = e.os and 3 or ((ns.SecondMainRule() and ns.WonTonight(e.key)) and 2 or 1)
    end
end

local function Standings(r)
    local list = {}
    for _, e in pairs(r.rolls) do
        Update(r, e)
        list[#list + 1] = e
    end
    sort(list, function(a, b)
        if Before(a, b, r.round) then return true end
        if Before(b, a, r.round) then return false end
        return a.key < b.key
    end)
    return list
end

-- What a roll counts as: "main spec", "roll-off", "open roll".
local function Kind(e, r)
    return r.only and L["roll-off"] or r.open and L["open roll"] or TierName(e.tier)
end

local function Describe(e, r)
    local parts = { Kind(e, r) }
    if e.trial then parts[#parts + 1] = L["trial"] end
    return concat(parts, ", ")
end

local Finish

-- Tells the loot window something changed.
local function Changed()
    if ns.RollChanged then ns.RollChanged() end
end

local function Schedule(r)
    token = token + 1
    local mine = token
    r.ends = time() + r.seconds
    Changed()
    if C_Timer and C_Timer.After then
        local at, left = ns.Reminder(r.seconds, r.warning)
        if r.round == 1 and at then
            C_Timer.After(at, function()
                if current == r and token == mine then
                    ns.Announce(L["%s left to roll for %s."]:format(ns.Span(left), r.link))
                end
            end)
        end
        C_Timer.After(r.seconds, function()
            if current == r and token == mine then Finish() end
        end)
    end
end

local function Done(r, awards)
    if current == r then current = nil end
    -- Told to the group: pop-ups close, and other loot masters' addons may start the next item. With
    -- each award if there are any: they follow by themselves (Share.lua), and until one has come that
    -- copy is taken.
    if r.sid then
        for _, award in ipairs(awards or {}) do ns.Broadcast("E", r.sid, award.who, award.id, award.at) end
        if not awards or #awards == 0 then ns.Broadcast("E", r.sid, "") end
    end
    Changed()
end

-- A line naming people. Too long for one chat line (a roll-off between a 40-man raid's
-- bidders), it's the head, then the names over as many lines as they need.
local function AnnounceNames(full, head, names)
    if #full <= CHAT_MAX then return ns.Announce(full) end
    ns.Announce(head)
    local line = ""
    for _, name in ipairs(names) do
        local longer = line == "" and name or line .. ", " .. name
        if #longer > CHAT_MAX then
            ns.Announce(line)
            line = name
        else
            line = longer
        end
    end
    if line ~= "" then ns.Announce(line) end
end

-- Adds an award to the loot log, with what the export and the bot want to know: the
-- winner's class, the raid and the boss. drop is the drop it was for (the loot master's window,
-- or the oldest of tonight's with a copy left): its boss, else the boss killed last.
function ns.LogAward(award, unit, drop)
    local named = drop ~= nil
    drop = drop or (ns.OpenDrop and ns.OpenDrop(award.id))
    if unit and UnitClass then
        local _, class = UnitClass(unit)
        if Plain(class) and type(class) == "string" then award.class = class end
    end
    local name, instanceType = GetInstanceInfo()
    if Plain(name) and Plain(instanceType) and instanceType ~= "none" and type(name) == "string" then award.inst = name end
    -- The drop's guild, since the raid may have changed since; not one left over from an earlier raid.
    award.guild = drop and (named or ns.ThisRaids(drop)) and drop.guild or ns.RaidGuild()
    award.raid = drop and drop.raid or ns.ThisRaid()
    if drop then
        award.boss, award.drop = drop.boss, drop.at
    else
        award.boss = ns.RecentBoss()
    end
    -- The bot tells awards apart by who, item and time, so no two share a second (two copies
    -- disenchanted at once), and none reuses an award's taken back with /nlc undo (the bot
    -- would skip it as undone). Each comes after the last, which keeps the log in time order.
    local log = ns.db.log
    local at, last = time(), log[#log]
    if last and last.at >= at then at = last.at + 1 end
    for _, u in ipairs(ns.db.undone) do
        if u.at and u.at >= at then at = u.at + 1 end
    end
    -- Nor another loot master's, still on its way (their clock may be ahead): the same item to the
    -- same player, two copies to one disenchanter.
    while ns.AwardPromised(award.id, award.who, at) do at = at + 1 end
    award.at = at
    log[#log + 1] = award
    ns.ShareAward(award)
    return award
end

-- How many rolled main spec and off spec (first rolls only).
local function Wanted(r)
    local ms, os = 0, 0
    for _, e in pairs(r.rolls) do
        if e.tier == 3 then os = os + 1 else ms = ms + 1 end
    end
    return ms, os
end

-- Why a higher main-spec roll didn't win: said in raid chat after the winner, for those who come
-- second only because they've won a main-spec item tonight. First rolls are compared, the ones
-- everybody made (the winner's last may be a re-roll). winners and list (the standings) are best first;
-- with several winners it's the last of them on main spec who came before a higher roll.
local function SayPassedOver(winners, list)
    local top, won, over = nil, {}, {}
    for _, e in ipairs(winners) do
        won[e] = true
        if e.tier == 1 then top = e end
    end
    if not top then return end
    for _, e in ipairs(list) do
        if e.tier == 2 and not won[e] and e.r[1] > top.r[1] then over[#over + 1] = e end
    end
    if #over == 0 then return end
    if #over == 1 then
        ns.Announce(L["%s rolled %d but has already won a main-spec item tonight, so %s goes first."]:format(over[1].name, over[1].r[1], top.name))
        return
    end
    local names = {}
    for i, e in ipairs(over) do names[i] = ("%s (%d)"):format(e.name, e.r[1]) end
    local head = L["%s goes first: these higher rolls have already won a main-spec item tonight:"]:format(top.name)
    AnnounceNames(head .. " " .. concat(names, ", "), head, names)
end

-- Gives the winners one each. Returns the awards, in the same order.
local function Award(r, winners, list)
    if r.onAward then -- the council says what became of it
        local e = winners[1]
        r.onAward(e, e.r[#e.r])
        return
    end
    local ms, os
    if not r.open then ms, os = Wanted(r) end
    local awards = {}
    for i, e in ipairs(winners) do
        awards[i] = ns.LogAward({ id = r.id, link = r.link, who = e.name, how = r.open and "open" or HOW[e.tier], roll = e.r[#e.r], nms = ms, nos = os }, e.unit, r.drop)
        ns.Announce(L["%s wins %s (%s, %d)."]:format(e.name, r.link, Describe(e, r), e.r[#e.r]))
    end
    SayPassedOver(winners, list)
    return awards
end

-- Who has to roll again, going by this many rounds (fresh standings, those in the group): everyone
-- level with whoever is in the last place that wins, if the next place is level with it too. nil if
-- it's clear who wins. And how many come before them, who win whatever they roll.
local function Tied(r, list, rounds)
    local last, next = list[r.copies], list[r.copies + 1]
    if not next or next.gone or Before(last, next, rounds) then return nil end
    local out, before = {}, 0
    for _, e in ipairs(list) do
        if Before(e, last, rounds) then before = before + 1
        elseif not e.gone and not Before(last, e, rounds) then out[e.key] = true end
    end
    return out, before
end

local function SameSet(a, b)
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

-- Ends the round: the winners (one, unless it's for several copies), a tie to re-roll, or nobody.
Finish = function()
    local r = current
    if not r then return end
    local list = Standings(r)
    -- A tie being re-rolled whose players aren't level any more (an award or undo arrived, or
    -- one of them left): it starts again from everyone's first roll.
    if r.tied and not SameSet(Tied(r, list, r.round - 1) or {}, r.tied) then
        for _, e in pairs(r.rolls) do e.r = { e.r[1] } end
        r.round, r.tied = 1, nil
        ns.Announce(L["The standings for %s changed during the re-roll, so the first rolls decide again."]:format(r.link))
        return Finish()
    end
    for i, e in ipairs(list) do
        local rolls = {}
        for n, v in ipairs(e.r) do rolls[n] = tostring(v) end
        if #rolls == 0 then rolls[1] = "-" end
        print(("  %d. %s %s · %s%s"):format(i, e.name, concat(rolls, " / "), Describe(e, r), e.gone and " · " .. L["left the group"] or ""))
    end
    -- Someone who left the group can't be handed it: their roll no longer counts.
    local gone = {}
    while #list > 0 and list[#list].gone do
        gone[#gone + 1] = table.remove(list).name
    end
    if #gone > 0 then
        ns.Say(L["Not counted, no longer in the group: %s."]:format(concat(gone, ", ")))
    end
    if #list == 0 then
        Done(r)
        ns.Announce(L["Nobody rolled for %s."]:format(r.link))
        if r.onNobody then r.onNobody() end
        return
    end
    local tied, before = Tied(r, list, r.round)
    -- A tie, and none of those tied rolled again: those before them win, the rest is the loot master's.
    local undecided = tied and r.round > 1 and not list[r.copies].r[r.round]
    if not tied or undecided then
        local winners, won = {}, {}
        for i = 1, undecided and before or min(r.copies, #list) do
            winners[i], won[list[i]] = list[i], true
        end
        for _, w in ipairs(winners) do
            -- A rank the game never gave: counted as a member, which the loot master should know
            -- when someone who may be a member rolled in the same tier and won none (named if the
            -- game says so).
            if w.trialUnknown and not r.only then
                local sure, maybe
                for _, e in ipairs(list) do
                    if not won[e] and e.tier == w.tier and not e.trial then
                        if e.trialUnknown then maybe = maybe or e else sure = sure or e end
                    end
                end
                if sure then
                    ns.Say(L["Couldn't read %s's guild rank, so they rolled as a member; if they're a trial, %s would win instead."]:format(w.name, sure.name))
                elseif maybe then
                    ns.Say(L["Couldn't read the guild ranks, so %s rolled as a member; if they're a trial, someone else may have won instead."]:format(w.name))
                end
            end
        end
        current = nil
        Done(r, #winners > 0 and Award(r, winners, list) or nil)
        if undecided then
            ns.Announce(L["Nobody re-rolled for %s; the loot master decides."]:format(r.link))
            if r.onCancel then r.onCancel() end
        elseif #winners < r.copies then
            ns.Announce(L["Nobody else rolled for %s: %d left over."]:format(r.link, r.copies - #winners))
        end
        return
    end
    r.round, r.tied = r.round + 1, tied
    local sure, names = {}, {}
    for i, e in ipairs(list) do
        if i <= before then sure[#sure + 1] = e.name end
        if tied[e.key] then names[#names + 1] = e.name end
    end
    -- Several copies: those who came before the tie have theirs, once it's settled.
    if before > 0 then
        AnnounceNames(L["Getting one %s already: %s."]:format(r.link, concat(sure, ", ")), L["Getting one %s already:"]:format(r.link), sure)
    end
    AnnounceNames(L["Tie for %s: %s. Roll again, %s."]:format(r.link, concat(names, ", "), ns.Span(r.seconds)),
        L["Tie for %s. Roll again if you're named below, %s:"]:format(r.link, ns.Span(r.seconds)), names)
    -- Still going, for the others' addons, which stop waiting after a while. A council's roll-off is
    -- under the council's number there (nobody was told this roll's own), so the council says it.
    if r.onTie then r.onTie(r.seconds) elseif r.sid then ns.Broadcast("P", r.sid, "tie", r.seconds) end
    Schedule(r)
end

local function OnRoll(m, roll, low, high)
    local r = current
    if not r then return end
    if r.only and not r.only[m.key] then return end
    if low ~= 1 or (high ~= MS and high ~= OS) then
        ns.Say(L["Ignored %s's roll of %d (%d-%d): only /roll (main spec) and /roll 99 (off spec) count."]:format(m.name, roll, low or 0, high or 0))
        r.ignored = r.ignored or {}
        r.ignored[#r.ignored + 1] = { name = m.name, roll = roll, low = low, high = high }
        return
    end
    local e = r.rolls[m.key]
    if r.tied then
        if not r.tied[m.key] or not e or e.r[r.round] then return end
        e.r[r.round] = roll
        for key in pairs(r.tied) do
            if not r.rolls[key].r[r.round] then return end
        end
        Finish() -- everyone tied has rolled again
        return
    end
    if e then return end -- the first roll counts
    -- A roll-off or an open roll: everyone rolls as an equal. /roll 99 counts too: it's what the
    -- Off spec button of an older addon's pop-up does.
    if r.only or r.open then
        r.rolls[m.key] = { name = m.name, key = m.key, unit = m.unit, class = m.class, tier = 1, trial = false, r = { roll } }
        return
    end
    local trial = m.trial
    if trial == nil then trial = ns.TrialState(m.unit) end
    e = { name = m.name, key = m.key, unit = m.unit, class = m.class, os = high == OS, trial = trial or false,
        trialUnknown = trial == nil or nil, r = { roll } }
    r.rolls[m.key] = e
    Update(r, e)
end

-- A roll line from chat, "%s rolls %d (%d-%d)" in the client's own words, as the group
-- member who rolled, the roll and its range; nil for anything else.
local ROLL
function ns.ParseRoll(text)
    if not Plain(text) or type(text) ~= "string" then return nil end
    ROLL = ROLL or ns.ChatPattern(RANDOM_ROLL_RESULT)
    if not ROLL then return nil end
    local who, roll, low, high = text:match(ROLL)
    roll, low, high = tonumber(roll), tonumber(low), tonumber(high)
    local m = who and roll and ns.GroupMember(who)
    if m then return m, roll, low, high end
end

ns.On("CHAT_MSG_SYSTEM", function(text)
    if not current then return end
    local m, roll, low, high = ns.ParseRoll(text)
    if m then
        OnRoll(m, roll, low, high)
        Changed()
    end
end)

function ns.CurrentRoll() return current end

-- Forgets the running roll without a word (the preview ending).
function ns.DropRoll()
    current, token, others = nil, token + 1, {}
    Changed()
end

-- The running roll's standings, best first, each with its kind of roll and why it's placed
-- there: { name, roll, kind, why }.
function ns.RollStandings()
    local r = current
    if not r then return {} end
    local out = {}
    for i, e in ipairs(Standings(r)) do
        local why
        if e.gone then why = L["left the group"]
        elseif i <= r.copies then why = L["leading"]
        elseif e.trial then why = L["trial: after members"]
        elseif e.tier == 2 then why = L["won a main-spec item tonight"]
        elseif e.tier == 3 then why = L["/roll 99"] end
        out[#out + 1] = { name = e.name, roll = e.r[#e.r], kind = Kind(e, r), why = why or "",
            unit = e.unit, class = e.class }
    end
    return out
end

-- Starts a roll. opts: only = { key = true }, names = { names } and onAward = fn(entry, roll)
-- for a council roll-off; onTie = fn(seconds), as each re-roll starts; onNobody = fn; onCancel = fn,
-- if it's called off or a tie is never re-rolled; seconds and warning = how long a round lasts and
-- when the reminder comes, if not as set now; open = true for an open roll; copies = how many of the
-- item it's for (1 unless given); drop = the drop it's for. Returns false if a roll is already
-- running, ours or another loot master's.
function ns.StartRoll(id, link, opts)
    if current or ns.OtherLoot() then return false end
    opts = opts or {}
    local seconds = opts.seconds or ns.Timer("roll")
    local span = ns.Span(seconds)
    local copies = opts.only and 1 or max(1, min(COPIES_MAX, opts.copies or 1))
    -- Raiders' pop-ups say how many, from 1.6 on.
    local several = copies > 1 and copies or nil
    local function Start(flag)
        if several then ns.Broadcast("S", current.sid, link, "roll", seconds, flag, several)
        else ns.Broadcast("S", current.sid, link, "roll", seconds, flag) end
    end
    current = { id = id, link = link, round = 1, seconds = seconds, rolls = {}, sid = ns.NewSession(), only = opts.only, open = opts.open,
        warning = opts.warning or ns.Timer("warning"), copies = copies,
        onAward = opts.onAward, onTie = opts.onTie, onNobody = opts.onNobody, onCancel = opts.onCancel, drop = opts.drop }
    if opts.only then
        AnnounceNames(L["Roll-off for %s between %s: /roll. %s."]:format(link, concat(opts.names, ", "), span),
            L["Roll-off for %s: /roll if you're named below, %s:"]:format(link, span), opts.names)
    elseif opts.open then
        ns.Announce(several and L["Open roll for %d of %s: /roll, the top %d win one each. Everyone counts the same, and it isn't a main-spec win. %s."]:format(several, link, several, span)
            or L["Open roll for %s: /roll, the highest wins. Everyone counts the same, and it isn't a main-spec win. %s."]:format(link, span), true)
        Start("open")
    else
        ns.Announce(several and L["Roll for %d of %s: /roll for main spec, /roll 99 for off spec. The top %d win one each. %s."]:format(several, link, several, span)
            or L["Roll for %s: /roll for main spec, /roll 99 for off spec. %s."]:format(link, span), true)
        -- The 5th field says the second main spec rule is on, so raiders who've won tonight are told.
        Start(ns.SecondMainRule() and "2" or "")
    end
    Schedule(current)
    return true
end

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
-- An item from a command's text: any shift-clicked item link, or a listed item's ID or name.
local function ItemFrom(text)
    local link = text:match("|c.-|Hitem:.-|h|r")
    if link then return ns.ItemID(link), link end
    local id, item = ns.FindItem(text)
    if item then return id, item.link end
end

---------------------------------------------------------------------------
-- Another loot master's item
---------------------------------------------------------------------------
-- What other leaders and assistants have running, from their messages, so two never take the same
-- rolls for different items: [name key] = { sid, name, id, link, untilAt }. One ends with its
-- loot master's E, by a time limit (a lost E), or with them leaving the group. A council that
-- waits for its loot master with no clock says so every STILL seconds (H, Council.lua), and so
-- does whatever is running when someone comes in or reloads.
local HOLD_ROLL = 180          -- a roll with a tie or two
local HOLD_BIDS = 60           -- after a council's bids should have closed
local HOLD_VOTE = 60           -- after a vote should have ended
local HOLD_ROLLOFF = 180

-- Two started at the same moment: each had begun before the other's message came. Everyone's rolls
-- would count for both, so both are called off, each by its own loot master's addon (which needs no
-- agreement on who was first, and leaves no rolls meant for one item counting for the other). A
-- council past its bids takes no rolls, so it goes on.
local function Clash(m, link)
    local s = ns.CouncilSession and ns.CouncilSession()
    local mine = current and current.link or (s and s.mine and s.phase == "bids" and s.link)
    if not mine then return end
    ns.Say(L["%s started %s while you had %s running."]:format(m.name, link, mine))
    ns.Announce(L["Two items are running at once, so rolls could count for both: start %s again in a moment."]:format(mine))
    if not current then return ns.CancelCouncil() end
    ns.Announce((current.only and L["Roll-off for %s called off."] or L["Roll for %s called off."]):format(mine))
    ns.CallOffRoll()
end

-- atLeast: never sooner than it was to end already.
local function Hold(m, sid, seconds, link, id, atLeast)
    if ns.previewing or m.unit == "player" or m.key == ns.NameKey(ns.PlayerName()) or not ns.MayRunLoot(m.unit) then return end
    sid = tonumber(sid)
    if not sid then return end
    local o = others[m.key]
    if o and o.sid == sid then
        local untilAt = time() + seconds
        if not atLeast or untilAt > o.untilAt then o.untilAt = untilAt end
    elseif link then
        others[m.key] = { sid = sid, name = m.name, id = id, link = link, untilAt = time() + seconds }
        return true
    end
end

ns.OnMessage("S", function(m, sid, a, kind, seconds, _, _, link)
    seconds = tonumber(seconds) or 30
    local item = tonumber(a) and ns.db.items[tonumber(a)]
    if kind == "roll" then
        link = a
        if Hold(m, sid, seconds + HOLD_ROLL, link, ns.ItemID(link)) then Clash(m, link) end
    elseif kind == "council" then
        link = (link and link ~= "" and link) or (item and item.link) or ("item:" .. tostring(a))
        if Hold(m, sid, seconds + HOLD_BIDS, link, tonumber(a)) then Clash(m, link) end
    end
end)

ns.OnMessage("P", function(m, sid, phase, seconds)
    seconds = tonumber(seconds)
    if phase == "vote" then Hold(m, sid, (seconds or 300) + HOLD_VOTE)
    elseif phase == "rolloff" or phase == "tie" then Hold(m, sid, (seconds or 30) + HOLD_ROLLOFF) end
end)

-- Still on it: H sid, itemID, the seconds its step has left ("" with no clock). News to us if we
-- came in, or reloaded, since it started.
ns.OnMessage("H", function(m, sid, id, left)
    id = tonumber(id)
    if not id then return end
    local item = ns.db.items[id]
    Hold(m, sid, (tonumber(left) or 0) + HOLD_ROLL, item and item.link or "item:" .. id, id, true)
end)

ns.OnMessage("E", function(m, sid)
    local o = others[m.key]
    if o and o.sid == tonumber(sid) then others[m.key] = nil end
end)

-- What another loot master is running now, if anything: this item, if one is given.
function ns.OtherLoot(id)
    local found
    for key, o in pairs(others) do
        if time() > o.untilAt or not ns.GroupMember(o.name) then
            others[key] = nil
        elseif id == nil or o.id == id then
            found = o
        end
    end
    return found
end

-- Tells the group what we're running. Its item goes along, for whoever missed the start.
function ns.StillOn()
    local s = ns.CouncilSession and ns.CouncilSession()
    if not (s and s.mine and s.phase ~= "done") then s = nil end
    local sid, id = s and s.sid or current and current.sid, s and s.id or current and current.id
    if not sid or not id or ns.previewing then return end
    local ends = (s or current).ends
    ns.Broadcast("H", sid, id, ends and ends > time() and ends - time() or "")
end

-- Someone's addon has just loaded (its hello, Share.lua): told once for all who come in together.
local telling
ns.OnMessage("LH", function(m)
    if telling or m.unit == "player" or not (C_Timer and C_Timer.After) then return end
    telling = true
    C_Timer.After(2, function()
        telling = nil
        ns.StillOn()
    end)
end)

-- Starts the item's lane: an open roll if `how` is "open", the council for a council item (or any not
-- marked as a roll item, with /nlc councilall on) unless it's "roll", else a roll. Returns false if something is already running: a roll, or a council (whose bids are
-- rolls too, so a second item's rolls would be taken as bids on it), ours or another loot
-- master's. drop is the drop it's for, when the loot master's window knows. copies: how many of them
-- a roll is for; if not given, one, or with /nlc copies on as many of the drop as are left.
function ns.StartItem(id, link, how, drop, copies)
    if current then
        ns.Say(L["Already rolling for %s. /nlc stop ends it now, /nlc cancel calls it off."]:format(current.link))
        return false
    end
    local s = ns.CouncilSession and ns.CouncilSession()
    if s and s.phase ~= "done" and (s.mine or not (ns.CouncilStale and ns.CouncilStale(s))) then
        ns.Say(s.mine and L["The council is still on %s. /nlc stop moves it on, /nlc cancel calls it off."]:format(s.link)
            or L["%s's council is still on %s: wait for it to end."]:format(s.lm, s.link))
        return false
    end
    local o = ns.OtherLoot()
    if o then
        ns.Say(L["%s is running %s: wait for it to end, so the rolls aren't taken for both."]:format(o.name, o.link))
        return false
    end
    local item = id and ns.db.items[id]
    if how ~= "roll" and how ~= "open" and (how == "council" or ns.IsCouncilItem(item)) then
        if copies and copies > 1 then ns.Say(L["The council decides one at a time, so this is for one %s."]:format(link)) end
        return ns.StartCouncil(id, link, drop)
    end
    if not copies and ns.db.rollCopies then
        local from = drop or (ns.OpenDrop and ns.OpenDrop(id))
        copies = from and ns.CopiesLeft(from)
    end
    return ns.StartRoll(id, link, { drop = drop, open = how == "open" or nil, copies = copies })
end

ns.Command("start", function(text)
    -- What follows the item, in either order: its lane, and how many of them.
    local how, copies
    for _ = 1, 2 do
        local rest, word = text:match("^(.-)%s+(%w+)%s*$")
        local n = word and tonumber(word:match("^[xX](%d+)$"))
        if not how and (word == "roll" or word == "council" or word == "open") then how, text = word, rest
        elseif not copies and n then copies, text = n, rest end
    end
    local id, link = ItemFrom(text)
    if not link then
        ns.Say(L["Roll for what? Shift-click the item, or use a listed item's ID or name."])
        return
    end
    ns.StartItem(id, link, how, nil, copies)
end, L["<item> [roll|council|open] [x2]: start its roll, or the council for a council item; open: one roll each, no main or off spec; x2: two of them in one roll, the top two win"])

ns.Command("copies", function(text)
    text = text:lower()
    if text == "on" then ns.db.rollCopies = true elseif text == "off" then ns.db.rollCopies = nil end
    if ns.DropsChanged then ns.DropsChanged() end
    ns.Say(ns.db.rollCopies
        and L["Several of the same item go in one roll, and the top rolls win one each, as many as there are. Council items still go one at a time. /nlc copies off gives each its own roll."]
        or L["Several of the same item each have their own roll. /nlc copies on puts them in one, for the top rolls to win one each; for once, /nlc start <item> x2."])
end, L["on|off: whether several of the same item go in one roll, the top rolls winning one each (off by default: a roll for each)"])

ns.Command("stop", function()
    if current then return Finish() end
    if ns.StopCouncil and ns.StopCouncil() then return end
    ns.Say(L["No roll running."])
end, L["end the roll (or the council's bids or vote) now"])

-- Ends the running roll with no winner.
function ns.CallOffRoll()
    local r = current
    if not r then return end
    Done(r)
    if r.onCancel then r.onCancel() end
end

ns.Command("cancel", function()
    if not current then
        if ns.CancelCouncil and ns.CancelCouncil() then return end
        ns.Say(L["No roll running."])
        return
    end
    local r = current
    ns.Announce(r.only and L["Roll-off for %s called off."]:format(r.link) or L["Roll for %s called off."]:format(r.link))
    ns.CallOffRoll()
end, L["call off the roll or the council"])

ns.Command("wins", function()
    local since, lines = Tonight(), {}
    for _, e in ipairs(ns.db.log) do
        if ns.CountsAsWin(e) and e.at >= since then
            lines[#lines + 1] = ("  %s · %s"):format(e.who, e.link or "?")
        end
    end
    if #lines == 0 then ns.Say(L["No main-spec wins tonight."]) return end
    ns.Say(ns.SecondMainRule() and L["main-spec wins tonight (they roll second main spec):"]
        or L["main-spec wins tonight (second main spec is off: /nlc secondms on):"])
    for _, line in ipairs(lines) do print(line) end
end, L["tonight's main-spec wins"])

ns.Command("newnight", function()
    ns.db.night = time()
    ns.Say(L["New raid night: earlier wins no longer count."])
end, L["start a new raid night (wins reset after 12 hours anyway)"])

-- Takes an award (an entry of the log) out of it. False if it's not there any more.
function ns.TakeBackAward(e)
    local log = ns.db.log
    for i = #log, 1, -1 do
        if log[i] == e then
            table.remove(log, i)
            -- The bot may have the award from an earlier upload: the next one tells it to take it back.
            if e.id then
                local undone = ns.db.undone
                undone[#undone + 1] = { id = e.id, who = e.who, at = e.at }
                ns.ShareUndo(e)
            end
            return true
        end
    end
    return false
end

ns.Command("undo", function()
    -- Our own last award: one another loot master made is theirs to take back.
    local log = ns.db.log
    local n = #log
    while n > 0 and log[n].by do n = n - 1 end
    local e = log[n]
    if not e then
        ns.Say(#log > 0 and L["Nothing of yours to undo: %s gave out the last item."]:format(log[#log].by) or L["Nothing to undo."])
        return
    end
    ns.TakeBackAward(e)
    ns.Say(L["Removed: %s won %s."]:format(e.who, e.link or "?"))
    if ns.RollChanged then ns.RollChanged() end
end, L["remove your last award (it no longer counts as a win)"])

ns.Command("secondms", function(text)
    text = text:lower()
    if text == "off" then ns.db.secondMainOff = true elseif text == "on" then ns.db.secondMainOff = nil end
    ns.Say(ns.SecondMainRule()
        and L["Second main spec is on (the guild's rule): a main-spec win tonight puts your next main-spec rolls after those who haven't won one."]
        or L["Second main spec is off: every main-spec roll counts the same, wins tonight or not. /nlc secondms on puts the rule back."])
end, L["on|off: whether a main-spec win tonight puts later main-spec rolls second (on: the guild's rule)"])

ns.Command("raidwarning", function(text)
    text = text:lower()
    if text == "on" then ns.db.raidWarning = true elseif text == "off" then ns.db.raidWarning = nil end
    ns.Say(ns.db.raidWarning
        and L["Items you start are given as a raid warning, while you lead the raid or are an assistant in it (in raid chat otherwise). The rest stays in raid chat. /nlc raidwarning off goes back to raid chat."]
        or L["Items you start are announced in raid chat. /nlc raidwarning on gives them as a raid warning, in the middle of everyone's screen."])
end, L["on|off: whether each roll or council item you start is a raid warning (off by default: raid chat)"])

-- An item nobody wants goes to the guild's disenchanter: logged (how = "de") so the log shows
-- where it went, and never counted as a win. The loot master still hands it over.
function ns.Disenchant(id, link, drop)
    local name = ns.db.disenchanter
    if not name then
        ns.Say(L["No disenchanter set: /nlc disenchanter First Last."])
        return
    end
    local s = ns.CouncilSession and ns.CouncilSession()
    if (current and current.id == id) or (s and s.id == id and s.phase ~= "done") then
        ns.Say(L["%s is still being decided: call it off first."]:format(link))
        return
    end
    local o = ns.OtherLoot(id)
    if o then
        ns.Say(L["%s is running %s: wait for it to end."]:format(o.name, link))
        return
    end
    -- Another loot master may have handed it out since the button was shown (or the name picked).
    if drop and ns.CopiesLeft and ns.CopiesLeft(drop) == 0 then
        ns.Say(L["%s has already been handed out."]:format(link))
        return
    end
    local m = ns.GroupMember(name)
    if not m then
        ns.Say(L["%s isn't in the group: set another disenchanter with /nlc disenchanter."]:format(name))
        return
    end
    local award = ns.LogAward({ id = id, link = link, who = m.name, how = "de" }, m.unit, drop)
    -- At once, as a roll's end does: the award itself may be queued. (No session: 0.)
    ns.Broadcast("E", 0, award.who, award.id, award.at)
    ns.Announce(L["%s goes to %s to disenchant."]:format(link, m.name))
    if ns.RollChanged then ns.RollChanged() end
    return true
end

ns.Command("disenchanter", function(text)
    if text:lower() == "none" then
        ns.db.disenchanter = nil
    elseif text ~= "" then
        ns.db.disenchanter = text:match("^%s*(.-)%s*$")
    end
    if text ~= "" and ns.DisenchanterAnswered then ns.DisenchanterAnswered() end -- not asked again tonight
    if ns.db.disenchanter then
        ns.Say(L["Disenchanter: %s. The loot master's window has a Disenchant button on each drop."]:format(ns.db.disenchanter))
    else
        ns.Say(L["No disenchanter set."])
    end
    if ns.DropsChanged then ns.DropsChanged() end
end, L["[First Last|none]: who disenchants items nobody wants (logged, never a win)"])

ns.Command("trials", function(text)
    if text:lower() == "default" then
        ns.db.trialRanks = nil
    elseif text ~= "" then
        local ranks = {}
        for rank in text:gmatch("[^,]+") do
            rank = rank:match("^%s*(.-)%s*$")
            if rank ~= "" then ranks[#ranks + 1] = rank end
        end
        ns.db.trialRanks = ranks
    end
    if ns.db.trialRanks then
        ns.Say(L["Trial ranks: %s."]:format(concat(ns.db.trialRanks, ", ")))
    else
        ns.Say(L["Trial ranks: any guild rank with \"trial\" in its name."])
    end
end, L["[rank, rank]: the guild ranks that are trials (default: any with \"trial\" in the name)"])
