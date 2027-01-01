-- The loot council, for council items. The loot master starts it (/nlc start, or the loot
-- window's button); then:
--   1. Bids, 30 seconds (these times are the loot master's to change: Timers.lua). Raiders with the addon get the pop-up: Main spec / Off spec / Pass,
--      optional tags (Long-term upgrade, Big upgrade, Sidegrade, Situational) and a note; their bid and what
--      they wear in that slot go to the loot master and the council only.
--      Raiders without the addon bid by rolling: /roll main spec, /roll 99 off spec.
--   2. The council votes, 5 minutes at most (the loot master's clock). One vote each,
--      changeable, with at least one reason from the rules (class fit, biggest upgrade, less
--      loot so far, reliability, effort); a council member who's a candidate sits out (their
--      own loot). It ends early once everyone who can vote has. With /nlc multivote on (the loot
--      master's setting, off by default) each may vote for several candidates, all for the same
--      reasons; it then ends early once everyone has voted and nobody has changed a vote for
--      10 seconds, so there's time for a second one.
--   3. A clear winner (most votes) gets it, with the votes and their voters' reasons as the
--      reason in the loot log ("council vote, 2 of 3: biggest upgrade"). A tie, or no votes,
--      goes to a roll-off between the top candidates. The loot master can also award any
--      candidate from the window, with a reason.
-- Shortcuts (the rules): one main-spec bid gets it without a vote; no main-spec bids and
-- some off-spec ones roll off between those; no bids at all, and the loot master
-- disenchants or banks it.
--
-- The council: everyone in the raid with [LC] in their officer note (read by the loot master's
-- addon, which only an officer's can), unless /nlc councillors names it for this character;
-- nobody, and the loot master decides alone. Only those in the group sit on it. It's sent with
-- each item. Each council member's addon keeps the same session from the messages, to show the
-- window; only the loot master's decides, and it says so for each bid and vote it takes (K), so
-- a raider or councillor whose message didn't get there knows in time to roll or whisper.
--
-- The loot master's addon tells the group each step (S bids, P vote / rolloff, E the end), so
-- pop-ups close when bids do, council members' windows follow, and another loot master's addon
-- doesn't start a second item. A council member's copy of a session whose loot master left, or
-- whose next step never came, ends by itself.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local time, tonumber, tostring, type, ipairs, pairs, concat, sort = time, tonumber, tostring, type, ipairs, pairs, table.concat, table.sort

local SETTLE = 10      -- with several votes each: how long after the last change the votes are counted early
local CONFIRM = 5      -- seconds to wait for the loot master's addon to take a bid or vote
local LATE = 60        -- how long past its time a council member's copy of a step waits for the next
local ROLLOFF_HOLD = 90 -- the same for a roll-off, after its time three times over (it may tie twice)
local ROLLOFF = 30     -- how long one lasts when the loot master's addon doesn't say
local NO_CLOCK = 300   -- how long a vote with no clock is waited for before its loot master says it's still on
local STILL = 120      -- how often a council with no clock says it's still going
ns.CONFIRM = CONFIRM
ns.BID_TAGS = { L["Long-term upgrade"], L["Big upgrade"], L["Sidegrade"], L["Situational"] }
ns.NOTE_MAX = 60
-- Why a council member votes as they do: the rules' criteria, in the rules' order. The key
-- goes in the vote message, the text in the loot log.
ns.VOTE_REASONS = {
    { key = "fit", label = L["Class fit"], text = L["class fit"] },
    { key = "upgrade", label = L["Biggest upgrade"], text = L["biggest upgrade"] },
    { key = "loot", label = L["Less loot so far"], text = L["less loot so far"] },
    { key = "reliable", label = L["Reliability"], text = L["reliability"] },
    { key = "effort", label = L["Effort"], text = L["effort"] },
}
local REASON = {} -- key -> position in VOTE_REASONS
for i, r in ipairs(ns.VOTE_REASONS) do REASON[r.key] = i end

-- { sid, id, link, lm = name, council = { names }, voters = { [key] = true }, bids = { [key] = bid },
--   multi = true if each may vote for several, votes = { [voterKey] = candidateKey, or with multi
--   several with commas (ns.VotedFor) }, settles = when votes that are all in are counted, why = { [voterKey] = { reason keys } }, myWhy = { [reason
--   key] = true } (this player's ticks), phase = "bids"|"vote"|"rolloff"|"done", mine = true on
--   the loot master's addon, ends = time() the phase ends, winner, pool = "ms"|"os" (whose bids
--   are the candidates: main spec, or off spec when nobody bid main spec), drop (the drop it's
--   for), acks = true if the loot master's addon confirms (1.0 on), sent = the number of our
--   last vote message, confirmed = the number of the last one it confirmed, expires = when a
--   council member's copy gives up waiting, times = { bids, vote, roll, warning }: the loot master's
--   clocks (Timers.lua) as they were when it started }
-- bid = { name, key, unit, resp = "ms"|"os", tags, note, gear = { itemIDs }, score = their gear
--   score, tab = their talent tab, have = how many recommended pieces they wear, roll }
-- s.scores, s.counts = true if the council is shown gear scores and recommended counts (the loot
--   master's settings); s.worn = { [key] = { gear, score, tab, have } }, as their addons said it, which
--   can come before the roll that is their bid
local session
local token = 0

local Retire, Expires

-- The session, if any. A council member's copy that has gone quiet (its loot master left, or
-- its next step is long overdue) is ended first, so nothing waits on it: the windows, /nlc
-- start, Disenchant.
function ns.CouncilSession()
    if session and ns.CouncilStale and ns.CouncilStale(session) then Retire(session) end
    return session
end

-- Forgets the session without a word (the preview ending).
function ns.DropCouncil()
    session, token = nil, token + 1
    if ns.CouncilChanged then ns.CouncilChanged() end
end

local function Changed()
    if ns.CouncilChanged then ns.CouncilChanged() end
end

local function Me() return ns.NameKey(ns.PlayerName()) end

-- The loot master and every council member: who bids and votes are sent to.
local function Recipients(s)
    local list, seen = {}, {}
    for _, name in ipairs({ s.lm, unpack(s.council) }) do
        local key = ns.NameKey(name)
        if key and not seen[key] then
            seen[key] = true
            list[#list + 1] = name
        end
    end
    return list
end
function ns.CouncilRecipients() return session and Recipients(session) end

-- Is this bidder a candidate? Main-spec bidders, or off-spec ones when nobody bid main spec.
function ns.IsCandidate(s, key)
    local b = key and s.bids[key]
    return b ~= nil and b.resp == (s.pool or "ms")
end

-- Can this council member vote on this item? Not if they bid main spec on it, nor if they're a
-- candidate for it (off spec, when nobody bid main spec).
function ns.CanVote(s, key)
    if not s.voters[key] then return false end
    local bid = s.bids[key]
    return not (bid and (bid.resp == "ms" or ns.IsCandidate(s, key)))
end

function ns.Candidates(s)
    local list = {}
    for _, b in pairs(s.bids) do list[#list + 1] = b end
    sort(list, function(a, b)
        if a.resp ~= b.resp then return a.resp == "ms" end
        return a.key < b.key
    end)
    return list
end

local function Split(text)
    local list = {}
    for part in (text or ""):gmatch("[^,]+") do list[#list + 1] = part end
    return list
end

-- Has this council member voted for this candidate (among others, perhaps)?
function ns.VotedFor(s, voter, cand)
    for _, key in ipairs(Split(s.votes[voter])) do
        if key == cand then return true end
    end
    return false
end

-- Votes per candidate key, and how many council members have voted (not how many votes).
function ns.Tally(s)
    local counts, n = {}, 0
    for voter, cands in pairs(s.votes) do
        local voted = false
        for _, cand in ipairs(ns.CanVote(s, voter) and Split(cands) or {}) do
            if ns.IsCandidate(s, cand) then
                counts[cand] = (counts[cand] or 0) + 1
                voted = true
            end
        end
        if voted then n = n + 1 end
    end
    return counts, n
end

-- Who has voted for a candidate, in the council's order, each with their reasons' texts:
-- { { key, name, why = { "biggest upgrade", ... } } }.
function ns.VotesFor(s, cand)
    local list, seen = {}, {}
    for _, name in ipairs(s.council) do
        local key = ns.NameKey(name)
        if key and not seen[key] and ns.VotedFor(s, key, cand) and ns.CanVote(s, key) then
            local why = {}
            for i, reason in ipairs(s.why[key] or {}) do why[i] = ns.VOTE_REASONS[REASON[reason]].text end
            list[#list + 1] = { key = key, name = name, why = why }
        end
        if key then seen[key] = true end
    end
    return list
end

local function Eligible(s)
    local n = 0
    for key in pairs(s.voters) do
        if ns.CanVote(s, key) then n = n + 1 end
    end
    return n
end

---------------------------------------------------------------------------
-- Bids
---------------------------------------------------------------------------
-- Item IDs from a message, "12618,0".
local function GearIDs(text)
    local ids = {}
    for _, id in ipairs(Split(text)) do ids[#ids + 1] = tonumber(id) end
    return ids
end

-- What a bidder wears, their score, their talent tab and their recommended pieces: what's known
-- already stays.
local function AddWorn(s, b, gear, score, tab, have)
    if gear and #gear > 0 then b.gear = b.gear and #b.gear > 0 and b.gear or gear end
    if s.scores and score and score > 0 then b.score = b.score or score end
    if tab and tab >= 1 and tab <= 3 then b.tab = b.tab or tab end
    if s.counts and have and have >= 0 and have <= 19 then b.have = b.have or have end
end

-- A bidder whose addon hasn't said all of it (they have none, or an older one): our own addon has a
-- look at them, once theirs has had a moment to.
local LOOK = 2
local function LookAt(s, key)
    local item = s.link:find("|Hitem:") and s.link or "item:" .. tostring(s.id)
    local function Missing()
        local b = session == s and s.phase ~= "done" and s.bids[key]
        local gear = b and (not b.gear or #b.gear == 0) and ns.ItemSlots(item)
        return b and (gear or (s.scores and not b.score) or (s.counts and not b.have)) and b or nil
    end
    s.looks = s.looks or {}
    if s.looks[key] or not Missing() or not (C_Timer and C_Timer.After) then return end
    s.looks[key] = true
    C_Timer.After(LOOK, function()
        local b = Missing()
        if not b then s.looks[key] = nil return end
        ns.LookAt(b.name, item, s,
            function() return Missing() == nil end,
            function(ids, score, tab, have)
                local now = Missing()
                if not now then return end
                AddWorn(s, now, ids and GearIDs(ids), score, tab, have)
                Changed()
            end,
            function()
                local now = Missing()
                return now and now.tab
            end)
    end)
end

local function AddBid(m, resp, tags, note, gear, roll)
    local s = session
    if resp == "pass" then
        s.bids[m.key] = nil
    else
        local b = s.bids[m.key] or { name = m.name, key = m.key, unit = m.unit }
        b.resp = resp
        b.tags = tags or b.tags
        b.note = note or b.note
        b.gear = gear and #gear > 0 and gear or b.gear or gear
        local worn = s.worn and s.worn[m.key]
        if worn then AddWorn(s, b, worn.gear, worn.score, worn.tab, worn.have) end
        b.roll = roll or b.roll
        b.trial = m.trial or (m.unit and ns.IsTrial(m.unit)) or false
        b.class = m.class -- a sample raider's, in the preview (the window asks the game for a unit's)
        s.bids[m.key] = b
        LookAt(s, m.key)
    end
    Changed()
end

-- The loot master's addon says it has taken a bid or vote: K sid, "B"|"V", what it took.
-- A vote carries its own number, sent back with its K, so each change is confirmed by its own.
local function Confirm(s, m, kind, value, seq)
    if s.mine then ns.SendTo({ m.name }, "K", s.sid, kind, value or "", seq or "") end
end

-- The two left out: 0.1.0's upgrade %, and how many best in slot pieces they wear by 1.5 to 1.9, which
-- left out what the guides have just below that, so it can't be set beside what 1.10 on counts.
ns.OnMessage("B", function(m, sid, resp, tags, note, _, gear, score, tab, _, have)
    local s = session
    if not s or tonumber(sid) ~= s.sid or s.phase ~= "bids" then return end
    if resp ~= "ms" and resp ~= "os" and resp ~= "pass" then return end
    note = note and note:sub(1, ns.NOTE_MAX) or nil
    -- What's after the gear is 1.5's, the count 1.10's: an older addon doesn't send it, so we look for
    -- ourselves.
    s.worn = s.worn or {}
    s.worn[m.key] = { score = tonumber(score), tab = tonumber(tab), have = tonumber(have) }
    AddBid(m, resp, Split(tags), note ~= "" and note or nil, GearIDs(gear))
    Confirm(s, m, "B", resp)
end)

-- A raider rolled for it instead of using the pop-up: their addon says what they wear (G sid, worn
-- IDs, score, talent tab, "", recommended pieces), before or after their roll is seen here.
ns.OnMessage("G", function(m, sid, gear, score, tab, _, have)
    local s = session
    if not s or tonumber(sid) ~= s.sid or s.phase == "done" then return end
    s.worn = s.worn or {}
    local worn = { gear = GearIDs(gear), score = tonumber(score), tab = tonumber(tab), have = tonumber(have) }
    s.worn[m.key] = worn
    local b = s.bids[m.key]
    if not b then return end
    AddWorn(s, b, worn.gear, worn.score, worn.tab, worn.have)
    Changed()
end)

-- Is this a council member's copy of a session that has gone quiet: its loot master has left
-- the group, or its next step is long overdue (a lost message, or they went offline)?
function ns.CouncilStale(s)
    if not s or s.mine or s.phase == "done" then return false end
    return time() > (s.expires or 0) or (not ns.previewing and not ns.GroupMember(s.lm))
end

-- Raiders without the addon bid by rolling; a roll from someone who bid with the pop-up is
-- kept with their bid. A council member's copy stops at its bids' time (the loot master's
-- addon decides when they close; another item's rolls mustn't be taken for this one).
ns.On("CHAT_MSG_SYSTEM", function(text)
    local s = session
    if not s or s.phase ~= "bids" then return end
    if not s.mine and time() > (s.ends or 0) + CONFIRM then return end
    local m, roll, low, high = ns.ParseRoll(text)
    if not m or low ~= 1 or (high ~= 100 and high ~= 99) then return end
    local b = s.bids[m.key]
    if b then
        b.roll = b.roll or roll
        Changed()
    else
        AddBid(m, high == 100 and "ms" or "os", nil, nil, nil, roll)
    end
end)

---------------------------------------------------------------------------
-- Votes
---------------------------------------------------------------------------
local Tally

-- Known reason keys from a message, once each, in the rules' order.
local function Reasons(text)
    local keys, seen = {}, {}
    for _, key in ipairs(Split(text)) do
        if REASON[key] and not seen[key] then
            seen[key] = true
            keys[#keys + 1] = key
        end
    end
    sort(keys, function(a, b) return REASON[a] < REASON[b] end)
    return keys
end

-- Once everyone who can has voted, the votes are counted: at once, or with several votes each when
-- none has changed for SETTLE seconds. A council member's copy keeps the time too, for its window.
local function AllIn(s)
    local _, n = ns.Tally(s)
    local all = n >= Eligible(s)
    if not s.multi then
        Changed()
        if s.mine and all then Tally(false) end
        return
    end
    s.settles = all and time() + SETTLE or nil
    s.settling = (s.settling or 0) + 1
    local mine = s.settling
    Changed()
    if s.mine and all and C_Timer and C_Timer.After then
        C_Timer.After(SETTLE, function()
            if session == s and s.phase == "vote" and s.settles and s.settling == mine then Tally(false) end
        end)
    end
end

ns.OnMessage("V", function(m, sid, cand, why, seq)
    local s = session
    if not s or tonumber(sid) ~= s.sid or s.phase ~= "vote" or not ns.CanVote(s, m.key) then return end
    -- Whispers may arrive out of order: one older than the newest taken from them is ignored
    -- (addons before 1.0 number none).
    seq = tonumber(seq)
    s.seqs = s.seqs or {}
    if seq and s.seqs[m.key] and seq <= s.seqs[m.key] then return end
    -- Only for a candidate (an off-spec bidder isn't one while there are main-spec bids), and for
    -- one of them unless the loot master allows several.
    local picked, valid, seen = s.multi and Split(cand) or { cand }, {}, {}
    for _, key in ipairs(picked) do
        if ns.IsCandidate(s, key) and not seen[key] then
            seen[key] = true
            valid[#valid + 1] = key
        end
    end
    if cand ~= "" and #valid == 0 then
        if s.mine then ns.Say(L["%s voted for someone who isn't a candidate, so it doesn't count."]:format(m.name)) end
        return
    end
    -- A vote needs a reason from the rules (an older addon, or a made-up message, may send none).
    local reasons = cand ~= "" and Reasons(why) or nil
    if reasons and #reasons == 0 then
        if s.mine then ns.Say(L["%s's vote has no reason, so it doesn't count: they may need to update the addon."]:format(m.name)) end
        return
    end
    s.votes[m.key] = cand ~= "" and concat(valid, ",") or nil
    s.why[m.key] = reasons
    if seq then s.seqs[m.key] = seq end
    Confirm(s, m, "V", cand, seq)
    AllIn(s)
end)

-- This player's ticked reasons, in the rules' order.
local function MyWhy(s)
    local keys = {}
    for _, r in ipairs(ns.VOTE_REASONS) do
        if s.myWhy and s.myWhy[r.key] then keys[#keys + 1] = r.key end
    end
    return keys
end

-- Votes are never sent raid-wide: if a whisper fails, the council member is told. One that
-- didn't reach the loot master isn't shown as cast (Comms.lua's SendTo doesn't deliver it to
-- ourselves either), so the same click tries again.
-- Sends our vote (cand nil takes it back), numbered.
local function SendVote(s, cand, why)
    local seq = (s.sent or 0) + 1
    if #ns.Encode("V", s.sid, cand or "", cand and concat(why, ",") or "", seq) > 255 then
        ns.Say(L["That's more candidates than one vote can hold, so your last change isn't sent: take one back first."])
        return false
    end
    s.sent = seq
    local missed = ns.SendTo(Recipients(s), "V", s.sid, cand or "", cand and concat(why, ",") or "", seq)
    if missed then
        ns.Say(L["Couldn't send your vote privately to %s. Whisper the loot master your vote and why; they can award it with /nlc award."]:format(concat(missed, ", ")))
        if ns.NameKey(missed[1]) == ns.NameKey(s.lm) then return false end
    end
    -- The loot master's addon says when it has this one; if it doesn't in a few seconds, the
    -- vote may not count, and the council member is told while there's time to whisper.
    if s.acks and not s.mine and C_Timer and C_Timer.After then
        C_Timer.After(CONFIRM, function()
            if session == s and s.phase == "vote" and s.sent == seq and s.confirmed ~= seq then
                ns.Say(L["The loot master's addon hasn't confirmed your vote. Whisper them your vote and why, in case it didn't get there."])
                Changed()
            end
        end)
    end
    return true
end

-- Has the loot master's addon taken our last vote message? (Before 1.0 it never says.)
function ns.VoteConfirmed(s)
    if not s.acks or s.mine or not s.sent then return true end
    return s.confirmed == s.sent
end

-- This council member's vote (nil takes it back; with several votes allowed, every candidate
-- they vote for, with commas). A vote needs at least one reason ticked.
function ns.Vote(candKey)
    local s = session
    if not s or s.phase ~= "vote" or ns.CouncilStale(s) then return false end
    local why = MyWhy(s)
    if candKey and #why == 0 then
        ns.Say(L["Tick at least one reason first: it's posted in the loot log."])
        return false
    end
    return SendVote(s, candKey, why)
end

-- A click on a candidate: votes for them, or takes that vote back. With several votes allowed the
-- others stay, else it's instead of the last.
function ns.ToggleVote(candKey)
    local s = session
    if not s then return false end
    local me = Me()
    local had = ns.VotedFor(s, me, candKey)
    if not s.multi then return ns.Vote(not had and candKey or nil) end
    local keys = {}
    for _, key in ipairs(Split(s.votes[me])) do
        if key ~= candKey then keys[#keys + 1] = key end
    end
    if not had then keys[#keys + 1] = candKey end
    sort(keys)
    return ns.Vote(#keys > 0 and concat(keys, ",") or nil)
end

-- Ticks or unticks a reason; a vote already cast is sent again with the new reasons.
function ns.SetVoteReason(key, on)
    local s = session
    if not s or not REASON[key] then return end
    s.myWhy = s.myWhy or {}
    s.myWhy[key] = on or nil
    local cand = s.phase == "vote" and s.votes[Me()]
    if cand and #MyWhy(s) > 0 then
        SendVote(s, cand, MyWhy(s))
    end
    Changed()
end

-- "council vote, 2 of 3: biggest upgrade, less loot so far": the reasons given by at least
-- half of those who voted for the winner, the most given first.
local function VoteReason(s, cand, best, n)
    local count, keys = {}, {}
    for voter in pairs(s.votes) do
        if ns.VotedFor(s, voter, cand) and ns.CanVote(s, voter) then
            for _, key in ipairs(s.why[voter] or {}) do count[key] = (count[key] or 0) + 1 end
        end
    end
    for key, c in pairs(count) do
        if c * 2 >= best then keys[#keys + 1] = key end
    end
    sort(keys, function(a, b)
        if count[a] ~= count[b] then return count[a] > count[b] end
        return REASON[a] < REASON[b]
    end)
    local text = L["council vote, %d of %d"]:format(best, n)
    if #keys == 0 then return text end
    local words = {}
    for i, key in ipairs(keys) do words[i] = ns.VOTE_REASONS[REASON[key]].text end
    return text .. ": " .. concat(words, ", ")
end

---------------------------------------------------------------------------
-- The loot master's side
---------------------------------------------------------------------------
local function After(seconds, fn)
    token = token + 1
    local mine, s = token, session
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds, function()
            if session == s and token == mine then fn() end
        end)
    end
end

-- A new step: its time, and every timer of the step before is void (After's token).
local function Phase(s, phase, seconds)
    s.phase = phase
    s.ends = seconds and time() + seconds or nil
    s.settles = nil
    token = token + 1
    Changed()
end

local function End(s, award)
    s.winner = award and award.who
    Phase(s, "done")
    if award then ns.SayAward(s.sid, award) else ns.Broadcast("E", s.sid, "") end
end

local function Wanted(s)
    local ms, os = 0, 0
    for _, b in pairs(s.bids) do
        if b.resp == "ms" then ms = ms + 1 else os = os + 1 end
    end
    return ms, os
end

-- Awards it to a candidate with a reason (their tags and note are added to the log's). An
-- off-spec roll-off's roll goes in the log too, as a roll item's does.
-- Back to the vote with no clock, for the loot master to award it from the window (or /nlc
-- award), roll off again, or call it off. Council members' windows follow.
-- It may take the loot master a while: the others' addons are told it's still going, or they'd
-- take it for over (and hand the item out).
local function BackToVote(s)
    Phase(s, "vote")
    ns.Broadcast("P", s.sid, "vote", "", s.pool or "ms")
    local function Still()
        ns.StillOn()
        After(STILL, Still)
    end
    After(STILL, Still)
end

function ns.CouncilAward(candKey, reason, roll)
    local s = session
    if not s or not s.mine or s.phase == "done" then return false end
    local b = s.bids[candKey]
    if not b then return false end
    if s.phase ~= "rolloff" and not ns.IsCandidate(s, candKey) then
        ns.Say(L["%s bid off spec, so isn't a candidate while there are main-spec bids."]:format(b.name))
        return false
    end
    -- Someone who has left the group can't be handed it: the loot master decides again.
    local now = ns.GroupMember(b.name)
    if not now then
        ns.Say(L["%s isn't in the group any more, so %s isn't awarded. Award it to someone else, roll off, or /nlc cancel."]:format(b.name, s.link))
        if s.phase == "rolloff" then BackToVote(s) end
        return false
    end
    reason = reason and reason:match("^%s*(.-)%s*$") or ""
    if reason == "" then reason = L["council decision"] end
    local bid = {}
    if b.tags and #b.tags > 0 then bid[#bid + 1] = concat(b.tags, ", ") end
    if b.note then bid[#bid + 1] = '"' .. b.note .. '"' end
    local note = #bid > 0 and reason .. "; " .. L["bid: %s"]:format(concat(bid, " ")) or reason
    local ms, os = Wanted(s)
    local award = ns.LogAward({ id = s.id, link = s.link, who = b.name, how = b.resp == "os" and "os" or "council",
        roll = b.resp == "os" and roll or nil, note = note, nms = ms, nos = os, tags = b.tags and #b.tags > 0 and concat(b.tags, ", ") or nil },
        now.unit or b.unit, s.drop)
    ns.Announce(L["%s wins %s (council: %s)."]:format(b.name, s.link, reason))
    End(s, award)
    return true
end

-- A roll-off between these candidates; with one, it's theirs (single is the reason), with none
-- nobody wants it.
local function RollOff(s, keys, reasonFmt, single)
    if #keys == 0 then
        ns.Announce(L["Nobody wants %s: the loot master disenchants or banks it."]:format(s.link))
        return End(s)
    end
    if #keys == 1 then return ns.CouncilAward(keys[1], single or L["council decision"]) end
    local only, names = {}, {}
    for _, key in ipairs(keys) do
        only[key] = true
        names[#names + 1] = s.bids[key].name
    end
    sort(names)
    Phase(s, "rolloff")
    -- Pop-ups close and council members stop voting; said again at each tie, or their copies (and
    -- other loot masters' addons) would take a long roll-off for over.
    local function Rolling(seconds) ns.Broadcast("P", s.sid, "rolloff", seconds, s.pool or "ms") end
    local ok = ns.StartRoll(s.id, s.link, { only = only, names = names, drop = s.drop,
        seconds = s.times.roll, warning = s.times.warning, onTie = Rolling,
        onAward = function(e, roll) ns.CouncilAward(e.key, reasonFmt:format(roll), roll) end,
        onNobody = function() End(s) end,
        -- Called off, or a tie nobody re-rolled.
        onCancel = function()
            if session ~= s or s.phase ~= "rolloff" then return end
            BackToVote(s)
            ns.Say(L["The roll-off for %s is off. Award it from the council window (or /nlc award), roll off again, or /nlc cancel."]:format(s.link))
        end })
    if ok then
        Rolling(s.times.roll)
    else
        ns.Say(L["Another item's roll is running: when it's over, roll off again or award %s from the council window."]:format(s.link))
        BackToVote(s)
    end
end

-- The candidates' keys, sorted.
local function PoolKeys(s)
    local keys = {}
    for _, b in ipairs(ns.Candidates(s)) do
        if ns.IsCandidate(s, b.key) then keys[#keys + 1] = b.key end
    end
    sort(keys)
    return keys
end
ns.CouncilPool = PoolKeys

Tally = function(timeUp)
    local s = session
    if not s or s.phase ~= "vote" then return end
    local counts, n = ns.Tally(s)
    local top, best, tied = nil, 0, {}
    for key, c in pairs(counts) do
        if c > best then top, best, tied = key, c, { key } elseif c == best then tied[#tied + 1] = key end
    end
    if top and #tied == 1 then
        -- They've left, and the vote's clock has run out: the loot master decides.
        if not ns.CouncilAward(top, VoteReason(s, top, best, n)) and timeUp then BackToVote(s) end
        return
    end
    if not timeUp and n < Eligible(s) then return end
    if #tied == 0 then tied = PoolKeys(s) end -- nobody voted: every candidate rolls
    sort(tied)
    if #tied > 1 then ns.Announce(L["The council is split on %s."]:format(s.link)) end
    RollOff(s, tied, L["roll-off after a split vote, %d"], L["the only candidate"])
    if timeUp and s.phase == "vote" then BackToVote(s) end -- the only candidate has left
end

local function CloseBids()
    local s = session
    if not s or s.phase ~= "bids" then return end
    local ms, os = {}, {}
    for key, b in pairs(s.bids) do
        if b.resp == "ms" then ms[#ms + 1] = key else os[#os + 1] = key end
    end
    sort(ms)
    sort(os)
    if #ms == 1 then
        s.pool = "ms"
        Phase(s, "vote")
        if ns.CouncilAward(ms[1], L["the only main-spec bid"]) then return end
        return BackToVote(s) -- they've left: the loot master decides
    end
    if #ms == 0 and #os > 0 then
        s.pool = "os"
        if #os > 1 then ns.Announce(L["No main-spec bids for %s; off spec rolls."]:format(s.link)) end
        Phase(s, "vote")
        RollOff(s, os, L["off-spec roll, %d"], L["the only off-spec bid"])
        if s.phase == "vote" then BackToVote(s) end -- the one off-spec bidder has left
        return
    end
    if #ms == 0 then
        ns.Announce(L["Nobody wants %s: the loot master disenchants or banks it."]:format(s.link))
        return End(s)
    end
    s.pool = "ms"
    local seconds = s.times.vote
    Phase(s, "vote", seconds)
    ns.Announce(L["Bids closed for %s: %d main spec. The council has %s."]:format(s.link, #ms, ns.Span(seconds)))
    ns.Broadcast("P", s.sid, "vote", seconds, "ms") -- nothing private: the vote has started
    After(seconds, function() Tally(true) end)
end

---------------------------------------------------------------------------
-- Who is on the council
---------------------------------------------------------------------------
ns.COUNCIL_TAG = "[LC]"

-- The guild roster, asked of the server (it answers with GUILD_ROSTER_UPDATE); the notes are read
-- from what the client has.
local function AskRoster()
    if ns.previewing or not ns.IsGuildOfficer() then return end
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end
end

-- Everyone whose officer note has the tag (in any case), by name, sorted: those in the group,
-- or everyone in the guild with all = true. nil if this character can't read officer notes.
function ns.TaggedCouncil(all)
    if ns.previewing or not ns.IsGuildOfficer() or not GetNumGuildMembers or not GetGuildRosterInfo then return nil end
    local out, tag = {}, ns.COUNCIL_TAG:upper()
    for i = 1, ns.Typed(GetNumGuildMembers(), "number") or 0 do
        local name, _, _, _, _, _, _, note = GetGuildRosterInfo(i)
        name, note = ns.CleanName(name), ns.Typed(note, "string")
        if name and note and note:upper():find(tag, 1, true) then
            if all then
                out[#out + 1] = name
            else
                local m = ns.GroupMember(name)
                if m then out[#out + 1] = m.name end
            end
        end
    end
    sort(out)
    return out
end

-- This character's /nlc councillors list, if it has one (each character its own: an alt in
-- another guild, or not an officer, mustn't use the main's).
local function SetCouncil()
    local key = Me()
    local list = key and ns.db.councils and ns.db.councils[key]
    return type(list) == "table" and #list > 0 and list or nil
end

-- The council for the next item, and where it came from: "set" (/nlc councillors), "notes",
-- "nobody" (no tag in the group) or "unread" (not an officer). Empty unless set or noted.
function ns.Council()
    local set = {}
    for _, name in ipairs(SetCouncil() or {}) do set[#set + 1] = name end
    if #set > 0 then return set, "set" end
    local tagged = ns.TaggedCouncil()
    if tagged == nil then return {}, "unread" end
    return tagged, #tagged > 0 and "notes" or "nobody"
end

-- /nlc councilall: this character's items go to the council unless they're marked as roll items. Its
-- own to each character, as one in another guild may raid by other rules. Off: only council items do.
function ns.CouncilAll()
    local key = Me()
    return key ~= nil and type(ns.db.councilAll) == "table" and ns.db.councilAll[key] == true
end

-- Whether an item (from ns.db.items; nil if it isn't listed) goes to the council when we start it.
function ns.IsCouncilItem(item)
    local handling = item and item.handling
    return handling == "council" or handling ~= "roll" and ns.CouncilAll()
end

-- Joining a raid as an officer: the roster is asked for, so the notes are there for the first item.
-- A council member's copy of a session ends when its loot master leaves, or we do.
local wasInRaid
ns.On("GROUP_ROSTER_UPDATE", function()
    local now = IsInRaid and IsInRaid() and true or false
    if now and not wasInRaid then AskRoster() end
    wasInRaid = now
    local s = session
    if s and not s.mine and s.phase ~= "done" and not ns.GroupMember(s.lm) then
        Phase(s, "done")
        ns.Say(L["%s isn't in the group any more, so their council on %s is over."]:format(s.lm, s.link))
    end
end)

-- The 1.0 betas kept one /nlc councillors list for the whole account: it becomes the list of the
-- character who logs in first.
ns.On("PLAYER_LOGIN", function()
    local old, key = ns.db.council, Me()
    if type(old) ~= "table" or not key then return end
    ns.db.council = nil
    if #old == 0 then return end
    ns.db.councils = ns.db.councils or {}
    if not ns.db.councils[key] then
        ns.db.councils[key] = old
        ns.Say(L["Your /nlc councillors list is now for %s only: each character has its own."]:format(ns.PlayerName()))
    end
end)

-- The session start's fields: the link is left empty if the message would be too long (raiders'
-- addons look the item up by its ID then); "k" after it says this addon confirms each bid and vote it
-- takes, "m" after that that each may vote for several candidates (1.4 on; an older council member's
-- window goes on allowing one), and after that what the council is shown of the candidates' gear, so
-- raiders' addons send theirs: "g" gear scores, "c" recommended counts (1.5 on; with a council
-- so long that even that has no room, ours looks for itself). nil if it doesn't fit in one message.
local function StartFields(s)
    local shown = (s.scores and "g" or "") .. (s.counts and "c" or "")
    local function Fields(link, want)
        local f = { s.sid, s.id or "", "council", s.times.bids, s.lm, concat(s.council, ","), link, "k" }
        if s.multi or want ~= "" then f[#f + 1] = s.multi and "m" or "" end
        if want ~= "" then f[#f + 1] = want end
        return f
    end
    for _, f in ipairs({ Fields(s.link, shown), Fields("", shown), Fields("", "") }) do
        if #ns.Encode("S", unpack(f)) <= 255 then return f end
    end
end

function ns.StartCouncil(id, link, drop)
    if session and session.phase ~= "done" and (session.mine or not ns.CouncilStale(session)) then
        ns.Say(L["The council is still on %s. /nlc stop moves it on, /nlc cancel calls it off."]:format(session.link))
        return false
    end
    local me = ns.PlayerName()
    local named, from = ns.Council()
    if from == "unread" then
        ns.Say(L["No council set (/nlc councillors), and only officers can read the officer notes, so you decide alone."])
    elseif from == "nobody" then
        ns.Say(L["Nobody in the raid has %s in their officer note, so you decide alone."]:format(ns.COUNCIL_TAG))
    end
    -- Only those in the group: they're who bids are whispered to and who vote.
    local council, away = {}, {}
    for _, name in ipairs(named) do
        local m = ns.GroupMember(name)
        if m then council[#council + 1] = m.name else away[#away + 1] = name end
    end
    if #away > 0 then
        ns.Say(L["Not in the group, so not on the council for this item: %s."]:format(concat(away, ", ")))
    end
    if #council == 0 then council[1] = me end
    AskRoster() -- for the next item: notes changed since are read then
    local voters = {}
    for _, name in ipairs(council) do voters[ns.NameKey(name)] = true end
    local s = { sid = ns.NewSession(), id = id, link = link, lm = me, council = council, voters = voters,
        bids = {}, votes = {}, why = {}, mine = true, drop = drop, acks = true, multi = ns.db.multiVote,
        scores = ns.GearScoresOn() or nil, counts = ns.BisCountsOn() or nil,
        times = { bids = ns.Timer("bids"), vote = ns.Timer("vote"), roll = ns.Timer("roll"), warning = ns.Timer("warning") } }
    local start = StartFields(s)
    if not start then -- before a word is said of it: nobody's addon would hear of the item
        ns.Say(L["That's more council members (%d) than one message can name, so %s isn't started. Name fewer: /nlc councillors."]:format(#council, link))
        return false
    end
    session = s
    local seconds = s.times.bids
    Phase(s, "bids", seconds)
    ns.Announce(L["Council item: %s. Use the pop-up, or /roll for main spec, /roll 99 for off spec. %s."]:format(link, ns.Span(seconds)), true)
    ns.Broadcast("S", unpack(start))
    local at, left = ns.Reminder(seconds, s.times.warning)
    if at then
        After(at, function()
            if s.phase == "bids" then ns.Announce(L["%s left to bid on %s."]:format(ns.Span(left), link)) end
        end)
    end
    -- Its own timer token: the warning's would replace it.
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds, function()
            if session == s and s.phase == "bids" then CloseBids() end
        end)
    end
    if ns.ShowCouncilWindow then ns.ShowCouncilWindow() end
    return true
end

function ns.StopCouncil()
    local s = session
    if not s or not s.mine or s.phase == "done" or s.phase == "rolloff" then return false end
    if s.phase == "bids" then CloseBids() else Tally(true) end
    return true
end

function ns.CancelCouncil()
    local s = session
    if not s or not s.mine or s.phase == "done" or s.phase == "rolloff" then return false end
    ns.Announce(L["Council for %s called off."]:format(s.link))
    End(s)
    return true
end

-- Starts a roll-off between these candidates from the window.
function ns.CouncilRollOff(keys)
    local s = session
    if not s or not s.mine or s.phase ~= "vote" or #keys < 2 then return false end
    for _, key in ipairs(keys) do
        if not ns.IsCandidate(s, key) then return false end
    end
    sort(keys)
    RollOff(s, keys, L["roll-off, %d"])
    return true
end

---------------------------------------------------------------------------
-- A council member's side: the session from the loot master's messages
---------------------------------------------------------------------------
-- A council member's copy waits this long for the next step, then ends by itself.
Expires = function(s, seconds)
    s.expires = time() + seconds
    if C_Timer and C_Timer.After then
        C_Timer.After(seconds + 1, function() ns.CouncilSession() end)
    end
end

Retire = function(s)
    s.phase, s.ends = "done", nil
    token = token + 1
    ns.Say(L["Nothing more from %s about %s, so the council on it is over here."]:format(s.lm, s.link))
    Changed()
end
ns.OnMessage("S", function(m, sid, id, kind, seconds, lm, council, link, acks, multi, want)
    if kind ~= "council" then return end
    -- Only from the loot master it names, who must be able to run the loot.
    if ns.NameKey(lm) ~= m.key or not ns.MayRunLoot(m.unit) then return end
    sid, id = tonumber(sid), tonumber(id)
    if not sid or (session and session.sid == sid) then return end
    -- An open session is only replaced by its own loot master moving on to the next item, or
    -- once it has gone quiet.
    if session and session.phase ~= "done" and not ns.CouncilStale(session)
        and (session.mine or ns.NameKey(session.lm) ~= m.key) then return end
    local names = Split(council)
    local me, voters, member = Me(), {}, false
    for _, name in ipairs(names) do
        voters[ns.NameKey(name)] = true
        if ns.NameKey(name) == me then member = true end
    end
    if not member or ns.NameKey(lm) == me then return end
    local item = id and ns.db.items[id]
    session = { sid = sid, id = id, link = link and link ~= "" and link or (item and item.link) or ("item:" .. tostring(id)),
        lm = lm, council = names, voters = voters, bids = {}, votes = {}, why = {}, acks = acks == "k" or nil,
        multi = multi == "m" or nil, scores = ns.WantedGear(want).scores or nil, counts = ns.WantedGear(want).counts or nil }
    seconds = tonumber(seconds) or 30
    Expires(session, seconds + LATE) -- first: showing the window asks whether it has gone quiet
    Phase(session, "bids", seconds)
    if ns.ShowCouncilWindow then ns.ShowCouncilWindow() end
end)

-- The loot master's addon moves on: to the vote (with its time, or none: the loot master
-- decides), or a roll-off (no votes while it runs); with who the candidates are (main or off
-- spec bidders).
ns.OnMessage("P", function(m, sid, phase, seconds, pool)
    local s = session
    if not s or s.mine or tonumber(sid) ~= s.sid or m.key ~= ns.NameKey(s.lm) then return end
    seconds = tonumber(seconds)
    if pool == "ms" or pool == "os" then s.pool = pool end
    if phase == "vote" then
        Expires(s, (seconds or NO_CLOCK) + LATE)
        Phase(s, "vote", seconds)
    elseif phase == "rolloff" then
        Expires(s, (seconds or ROLLOFF) * 3 + ROLLOFF_HOLD)
        Phase(s, "rolloff")
    end
end)

-- Still on it (a council waiting for its loot master, with no clock).
ns.OnMessage("H", function(m, sid, _, left)
    local s = session
    if not s or s.mine or s.phase == "done" or tonumber(sid) ~= s.sid or m.key ~= ns.NameKey(s.lm) then return end
    local hold = (tonumber(left) or 0) + ROLLOFF * 3 + ROLLOFF_HOLD
    if time() + hold > (s.expires or 0) then Expires(s, hold) end
end)

-- The loot master's addon has taken our vote message with this number.
ns.OnMessage("K", function(m, sid, kind, value, seq)
    local s = session
    if not s or tonumber(sid) ~= s.sid or kind ~= "V" or m.key ~= ns.NameKey(s.lm) then return end
    seq = tonumber(seq)
    if seq and seq > (s.confirmed or 0) then s.confirmed = seq end
    Changed()
end)

ns.OnMessage("E", function(m, sid, winner)
    local s = session
    if not s or s.mine or tonumber(sid) ~= s.sid or m.key ~= ns.NameKey(s.lm) then return end
    s.winner = winner ~= "" and winner or nil
    Phase(s, "done")
end)

---------------------------------------------------------------------------
-- Commands
---------------------------------------------------------------------------
ns.Command("multivote", function(text)
    text = text:lower()
    if text == "on" then ns.db.multiVote = true elseif text == "off" then ns.db.multiVote = nil end
    ns.Say(ns.db.multiVote
        and L["Council members may vote for more than one candidate on items you run (from the next one on). The most votes still wins. /nlc multivote off goes back to one each."]
        or L["Council members have one vote each, for one candidate, on items you run (from the next one on). /nlc multivote on lets them vote for several."])
end, L["on|off: whether council members may vote for more than one candidate, on items you run (off by default)"])

ns.Command("councilall", function(text)
    text = text:lower()
    local key = Me()
    if (text == "on" or text == "off") and key then
        ns.db.councilAll = type(ns.db.councilAll) == "table" and ns.db.councilAll or {}
        ns.db.councilAll[key] = text == "on" or nil
        if next(ns.db.councilAll) == nil then ns.db.councilAll = nil end
        if ns.DropsChanged then ns.DropsChanged() end
    end
    ns.Say(ns.CouncilAll()
        and L["Every item you run goes to the council, except those marked as roll items (/nlc roll). On this character only. /nlc councilall off: only council items do."]
        or L["Only council items go to the council; everything else is rolled. /nlc councilall on sends every item you run on this character to the council."])
end, L["on|off: every item you run goes to the council unless it's marked as a roll item (off by default, each character's own)"])

ns.Command("councillors", function(text)
    local key = Me()
    if text:lower() == "none" then
        if ns.db.councils and key then ns.db.councils[key] = nil end
    elseif text ~= "" and key then
        local list = {}
        for name in text:gmatch("[^,]+") do
            name = name:match("^%s*(.-)%s*$")
            if name ~= "" then list[#list + 1] = name end
        end
        ns.db.councils = ns.db.councils or {}
        ns.db.councils[key] = list
    end
    AskRoster()
    local council, from = ns.Council()
    local inGroup = IsInGroup and IsInGroup()
    if from == "set" then
        ns.Say(L["Council: %s. (Set here; /nlc councillors none goes back to the officer notes.)"]:format(concat(council, ", ")))
    elseif from == "unread" then
        ns.Say(L["Council: officers' notes with %s, which only officers can read. Without them, the loot master decides council items alone."]:format(ns.COUNCIL_TAG))
    elseif inGroup then
        ns.Say(from == "notes" and L["Council, from officer notes with %s: %s."]:format(ns.COUNCIL_TAG, concat(council, ", "))
            or L["Nobody in your group has %s in their officer note: the loot master decides council items alone."]:format(ns.COUNCIL_TAG))
    else
        local all = ns.TaggedCouncil(true) or {}
        ns.Say(#all > 0 and L["%s in officer notes: %s. Those in the raid are the council."]:format(ns.COUNCIL_TAG, concat(all, ", "))
            or L["Nobody in the guild has %s in their officer note yet: put it in the note of each council member."]:format(ns.COUNCIL_TAG))
    end
end, L["[First Last, First Last, ...|none]: who votes on council items, instead of the officer notes' [LC]"])

ns.Command("award", function(text)
    local s = session
    if not s or not s.mine or s.phase ~= "vote" then
        ns.Say(L["No council vote running."])
        return
    end
    local name, reason = text:match("^([^,]+),?%s*(.*)$")
    local key = name and ns.NameKey(name)
    if not key or not ns.IsCandidate(s, key) then
        ns.Say(L["Not a candidate: %s."]:format(name or ""))
        return
    end
    ns.CouncilAward(key, reason)
end, L["<First Last>[, reason]: award the council item to a candidate"])
