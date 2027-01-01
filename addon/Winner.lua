-- Changing who got an item after it was awarded: the winner passed it on, or it was logged for the
-- wrong one. It matters for more than the log: a main-spec win tonight puts someone's next main-spec
-- rolls second (ns.WonTonight, Rolls.lua), so the win has to go with the item. What the award counts
-- as (main spec, off spec...) can be changed too, for the same reason.
--
-- A change is the old award taken back and a new one made, as /nlc undo and a new roll would: that's
-- what the other addons in the raid (Share.lua) and the bot already understand. The new one keeps the
-- old one's place in the night: a second later, so it's no reuse of the one taken back (the bot would
-- skip it), and still in that raid if it's changed the day after.
--
-- From the loot master's window (its Loot log tab, or Change winner on a drop that's done), or
-- /nlc winner.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, time, type, tonumber, abs, sort = ipairs, time, type, tonumber, math.abs, table.sort
local Plain = ns.Plain

local NIGHT = 12 * 3600 -- as Rolls.lua's
local MOST = 42         -- names the window has room for

-- What an award counts as: "ms" is a main-spec win, however it was decided (a roll or the council).
ns.AWARD_KINDS = { { "ms", L["Main spec"] }, { "os", L["Off spec"] }, { "open", L["Open roll"] }, { "de", L["Disenchant"] } }
local KIND = { ms = "ms", os = "os", open = "open", de = "de", disenchant = "de" } -- as typed
function ns.AwardKind(e) return ns.CountsAsWin(e) and "ms" or e.how end

-- In a group it's for those who run the loot: the others' addons take changes from nobody else. On
-- our own (after the raid) it's our own log, which the companion app sends on.
function ns.MayChangeAwards()
    return ns.previewing or not (IsInGroup and IsInGroup()) or ns.RunsLoot("player")
end

local function Allowed()
    if ns.MayChangeAwards() then return true end
    ns.Say(L["Only the raid's leader, its assistants and the master looter can change who won an item."])
    return false
end

-- Who an award can go to: the group, then whoever else got something that night (they may have left
-- since, or the raid be over). { name, key, unit|nil, class|nil }
function ns.AwardPeople(e)
    local out, seen, more = {}, {}, {}
    for _, m in ipairs(ns.GroupMembers()) do
        out[#out + 1], seen[m.key] = m, true
    end
    for _, list in ipairs({ ns.db.log, ns.db.got or {} }) do
        for _, x in ipairs(list) do
            local key = ns.NameKey(x.who)
            if key and not seen[key] and abs(x.at - e.at) <= NIGHT then
                seen[key], more[#more + 1] = true, { name = x.who, key = key, class = x.class }
            end
        end
    end
    sort(more, function(a, b) return a.name < b.name end)
    for _, m in ipairs(more) do
        if #out < MOST then out[#out + 1] = m end
    end
    return out
end

-- A typed name: one of those (a first name will do if only one has it), or a guild member by their
-- full name. nil if it's nobody known, so a slip of the pen doesn't become a winner.
local function Person(name, e)
    local m = ns.GroupMember(name)
    if m then return m end
    local key = ns.NameKey(name)
    if not key then return nil end
    local first, firsts = nil, 0
    for _, p in ipairs(ns.AwardPeople(e)) do
        if p.key == key then return p end
        if p.key:match("^%S+") == key then first, firsts = p, firsts + 1 end
    end
    if firsts == 1 then return first end
    if ns.previewing or not (GetNumGuildMembers and GetGuildRosterInfo) then return nil end
    for i = 1, GetNumGuildMembers() or 0 do
        local member, _, _, _, _, _, _, _, _, _, class = GetGuildRosterInfo(i)
        if Plain(member) and type(member) == "string" then
            member = ns.CleanName and ns.CleanName(member) or member
            if ns.NameKey(member) == key then
                return { name = member, key = key, class = Plain(class) and type(class) == "string" and class or nil }
            end
        end
    end
end

-- Had they a main-spec win that night before this time?
local function WonBefore(key, at)
    local since = at - NIGHT
    if ns.db.night and ns.db.night > since and ns.db.night <= at then since = ns.db.night end
    for _, e in ipairs(ns.db.log) do
        if e.at >= since and e.at < at and ns.CountsAsWin(e) and ns.NameKey(e.who) == key then return true end
    end
    return false
end

-- The first second after the old award's that no award of this item has, or had (the addons tell
-- each other of awards by item and time alone).
local function FreeTime(e, who)
    local at, taken = e.at, true
    while taken do
        at, taken = at + 1, false
        for _, list in ipairs({ ns.db.log, ns.db.undone }) do
            for _, x in ipairs(list) do taken = taken or x.id == e.id and x.at == at end
        end
        taken = taken or ns.AwardPromised(e.id, who, at)
    end
    return at
end

-- The raid is told of a change to tonight's loot, as it was of the award; anything older is only ours.
local function Tell(e, text)
    if e.at >= ns.NightStart() then ns.Announce(text) else ns.Say(text) end
end

local function Changed()
    if ns.CouncilChanged then ns.CouncilChanged() end -- the council's window (who has won before) and the loot master's
    if ns.DropsChanged then ns.DropsChanged() end -- and the raiders', which an assistant has
end

-- Which award one we've made has taken the place of, since we logged in: by that the raiders' window (RaidLoot.lua)
-- knows whose copy it is. key = an ns.AwardKey; true if it's that one, or one that had its place before.
local instead = {} -- [ns.AwardKey of the new one] = the old one's
function ns.InsteadOf(e, key)
    local was = instead[ns.AwardKey(e)]
    for _ = 1, 100 do -- (each change is of one before it, but let's not trust that)
        if not was or was == key then break end
        was = instead[was]
    end
    return was ~= nil and was == key
end

-- Gives an award to someone else, or has it count as something else (kind: one of AWARD_KINDS; as it
-- was if not given). Returns the new award.
function ns.ChangeAward(e, name, kind)
    if not Allowed() then return end
    local p = Person(name, e)
    if not p then
        ns.Say(L["Nobody called %s in your group, in that night's loot or in the guild: use their full name."]:format(name))
        return
    end
    local was = ns.AwardKind(e)
    kind = kind or was
    local same = p.key == ns.NameKey(e.who)
    if same and kind == was then
        ns.Say(L["%s already has %s, as %s."]:format(e.who, e.link or "?", ns.HowText(e.how)))
        return
    end
    if not ns.TakeBackAward(e) then return end -- gone since the window showed it
    local new = { id = e.id, link = e.link, who = p.name, class = p.class, inst = e.inst, boss = e.boss,
        drop = e.drop, was = e.was, heard = e.heard, guild = e.guild, raid = e.raid, src = e.src }
    if p.unit and UnitClass then
        local _, class = UnitClass(p.unit)
        if Plain(class) and type(class) == "string" then new.class = class end
    end
    new.at = FreeTime(e, p.name)
    if kind ~= "ms" then new.how = kind
    elseif e.how == "council" then new.how = "council"
    else new.how = ns.SecondMainRule() and WonBefore(p.key, new.at) and "ms2" or "ms" end
    if same then
        new.class, new.roll, new.note, new.tags = new.class or e.class, e.roll, e.note, e.tags
    else -- the roll, the votes and the bid were the other one's
        new.note = L["changed by the loot master, was %s"]:format(e.who)
    end
    -- How many wanted it; not that nobody else did, as somebody clearly has.
    if same or (e.nms or 0) + (e.nos or 0) > 1 then new.nms, new.nos = e.nms, e.nos end
    local log = ns.db.log
    local n = #log
    while n > 0 and log[n].at > new.at do n = n - 1 end -- the log is in time order
    table.insert(log, n + 1, new)
    if new.id then instead[ns.AwardKey(new)] = ns.AwardKey(e) end -- (an early version noted no ID)
    -- At once, as for any award (Rolls.lua): the two above are queued, and until they've gone another
    -- loot master's window would have the item free to hand out.
    if new.id and new.at >= ns.NightStart() then ns.SayAward(0, new) end
    ns.ShareAward(new)
    Tell(new, same and L["%s's %s counts as %s."]:format(new.who, new.link or "?", ns.HowText(new.how))
        or L["%s goes to %s (%s), not %s."]:format(new.link or "?", new.who, ns.HowText(new.how), e.who))
    Changed()
    return new
end

-- Takes an award back altogether: nobody has it, and its drop can be rolled for again.
function ns.AwardToNobody(e)
    if not Allowed() or not ns.TakeBackAward(e) then return false end
    Tell(e, L["%s no longer goes to %s."]:format(e.link or "?", e.who))
    Changed()
    return true
end

-- The newest award of the item the text starts with (a link or an item ID), or of all if it starts
-- with none; and the rest of the text.
local function AwardFrom(text)
    local id, rest
    local from, to = text:find("|c.-|Hitem:.-|h|r")
    if from then id, rest = ns.ItemID(text:sub(from, to)), text:sub(to + 1)
    else id, rest = text:match("^(%d+)%s+(.+)$") end
    id = tonumber(id)
    for i = #ns.db.log, 1, -1 do
        if not id or ns.db.log[i].id == id then return ns.db.log[i], rest or text end
    end
end

ns.Command("winner", function(text)
    if text == "" then return ns.ShowLootWindow("log") end
    if not Allowed() then return end
    local e, rest = AwardFrom(text)
    if not e then
        ns.Say(#ns.db.log == 0 and L["The loot log is empty."] or L["That item isn't in the loot log."])
        return
    end
    local name, word = rest:match("^%s*(.-)%s*,%s*(%a+)%s*$")
    local kind = word and KIND[word:lower()]
    name = name or rest:match("^%s*(.-)%s*$")
    if name == "" or word and not kind then
        ns.Say(L["Who won it? /nlc winner <item> First Last, and if it should count as something else: , ms or , os (or open, disenchant)."])
        return
    end
    if name:lower() == "nobody" then return ns.AwardToNobody(e) end
    ns.ChangeAward(e, name, kind)
end, L["[item] <First Last|nobody>[, ms|os|open|disenchant]: change who won an item (your last one if you name none), and with it whose main-spec win it is; alone: open the loot log"])
