-- Best in slot, from the class guides on Wowhead (Bis.lua): which items they call best, and for whom.
-- Shown to everyone with the addon:
--  * on item tooltips, anywhere in the game: "Best in slot: Mage (Fire), Warlock", the ones best only
--    in some fights, just below the best, and best before raids. A tier token has its pieces' specs.
--  * in the pop-up, when a roll or council item is best for your class: for your spec if that's among
--    those it's best for. In gold, there and in the raid's loot window (RaidLoot.lua), when it's your
--    spec's best and you don't have it
--  * on the loot master's window's drops, and the council's: who it's best for, and by each
--    candidate whether that's them
-- Your spec is your talents', unless you've picked which it's for (/nlc spec, or the settings): some
-- raid in a spec that isn't the one they gather for. Each character's own choice, and as many specs
-- as they like. What the council is told of your spec goes by it too.
-- /nlc bis off turns all of it off, for this account. It's the guides' opinion, on the day they were
-- gathered: it decides nothing.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, pairs, type, tonumber, tostring, concat, sort = ipairs, pairs, type, tonumber, tostring, table.concat, table.sort
local Plain = ns.Plain

-- How good an item is for a spec, best first.
local LEVELS = {
    { how = "b", label = L["Best in slot"] },
    { how = "s", label = L["Best in some fights"] },
    { how = "g", label = L["Just below the best"] },
    { how = "p", label = L["Best before raids"] },
}
local RANK = {}
for i, l in ipairs(LEVELS) do RANK[l.how] = i end

-- Each spec's talent tab, 1 to 3: the lists are in the tabs' order, with two for Feral.
local TAB, COUNT = {}, {} -- [spec number] = tab; [class] = how many specs it has
do
    local class, tab, feral
    for i, s in ipairs(ns.BIS_SPECS) do
        if s[1] ~= class then class, tab, feral = s[1], 0, nil end
        local isFeral = s[2]:find("^feral") ~= nil
        if not (isFeral and feral) then tab = tab + 1 end
        feral = isFeral
        TAB[i] = tab
        COUNT[class] = (COUNT[class] or 0) + 1
    end
end

function ns.BisOn() return not ns.db.bisOff end

-- Who an item (its ID or link) is best for: { { spec = number, class, name, tab, how, note } }, in
-- the lists' order. nil if no guide names it, or with /nlc bis off.
local parsed = {}
local function Entries(item)
    local id = type(item) == "number" and item or type(item) == "string" and ns.ItemID(item)
    local text = id and ns.BIS_ITEMS[id]
    if not text then return nil end
    if not parsed[id] then
        local list = {}
        for part in text:gmatch("[^,]+") do
            local n, how, note = part:match("^(%d+)(%a)(.*)$")
            local spec = ns.BIS_SPECS[tonumber(n)]
            list[#list + 1] = { spec = tonumber(n), class = spec[1], name = L[spec[3]], tab = TAB[tonumber(n)], how = how,
                note = note ~= "" and note or nil }
        end
        parsed[id] = list
    end
    return parsed[id]
end
function ns.Bis(item) return ns.BisOn() and Entries(item) or nil end

-- Which of these items (IDs) are best in slot for a spec, by class and talent tab: their IDs. Both
-- kinds of Feral share a tab: the one with more. For the council, so /nlc bis off changes nothing.
function ns.BisAmong(ids, class, tab)
    local best = {}
    for i, s in ipairs(ns.BIS_SPECS) do
        if s[1] == class and TAB[i] == tab then
            local these = {}
            for _, id in ipairs(ids) do
                for _, e in ipairs(Entries(id) or {}) do
                    if e.spec == i and e.how == "b" then these[#these + 1] = id break end
                end
            end
            if #these > #best then best = these end
        end
    end
    return best
end

local function ClassLabel(class)
    local names = LOCALIZED_CLASS_NAMES_MALE
    local name = names and names[class] or class:sub(1, 1) .. class:sub(2):lower()
    return ns.ClassName(nil, name, class)
end

local function MyClass()
    if not UnitClass then return nil end
    local _, class = UnitClass("player")
    return Plain(class) and class or nil
end

---------------------------------------------------------------------------
-- Which specs are ours
---------------------------------------------------------------------------
-- Our class's specs: { { spec = number, key, name, tab } }.
function ns.MySpecs()
    local class, out = MyClass(), {}
    for i, s in ipairs(ns.BIS_SPECS) do
        if s[1] == class then out[#out + 1] = { spec = i, key = s[2], name = L[s[3]], tab = TAB[i] } end
    end
    return out
end

-- The ones best in slot is for: { [spec number] = true }, and whether they were picked. Not picked,
-- they're the talents' (both kinds of Feral); nil if those can't be told either.
function ns.BisSpecs()
    local me, picked, any = ns.NameKey(ns.PlayerName()), {}, false
    local wanted = {}
    for _, key in ipairs(me and ns.db.bisSpecs and ns.db.bisSpecs[me] or {}) do wanted[key] = true end
    local specs = ns.MySpecs()
    for _, s in ipairs(specs) do
        if wanted[s.key] then picked[s.spec], any = true, true end
    end
    if any then return picked, true end
    local tab = ns.TalentTab()
    if not tab then return nil, false end
    for _, s in ipairs(specs) do
        if s.tab == tab then picked[s.spec] = true end
    end
    return picked, false
end

-- Picks them, by their keys; none is back to the talents'.
function ns.SetBisSpecs(keys)
    local me = ns.NameKey(ns.PlayerName())
    if not me then return end
    ns.db.bisSpecs = ns.db.bisSpecs or {}
    ns.db.bisSpecs[me] = #keys > 0 and keys or nil
    if next(ns.db.bisSpecs) == nil then ns.db.bisSpecs = nil end
    ns.BisChanged()
end

-- What's in gold may be something else now: everything that shows it is drawn again.
function ns.BisChanged()
    for _, changed in ipairs({ ns.OptionsChanged, ns.DropsChanged, ns.CouncilChanged, ns.PopupChanged }) do changed() end
end

-- "Fire, Frost": the names of what BisSpecs gave.
local function SpecNames(specs)
    local names = {}
    for _, s in ipairs(ns.MySpecs()) do
        if specs[s.spec] then names[#names + 1] = s.name end
    end
    return concat(names, ", ")
end

-- "Mage (Fire, Frost), Warlock": the classes these entries are for, ours first, with their specs
-- unless it's all of them.
local function Names(list)
    local order, by, mine = {}, {}, MyClass()
    for _, e in ipairs(list) do
        if not by[e.class] then
            by[e.class] = { class = e.class, n = 0 }
            order[#order + 1] = by[e.class]
        end
        local c = by[e.class]
        c.n = c.n + 1
        c.noted = c.noted or e.note ~= nil
        c[#c + 1] = e.note and e.name .. " " .. e.note or e.name
        if e.class == mine and order[1] ~= c then
            for i, o in ipairs(order) do if o == c then table.remove(order, i) break end end
            table.insert(order, 1, c)
        end
    end
    local out = {}
    for i, c in ipairs(order) do
        out[i] = ClassLabel(c.class) .. ((c.n < COUNT[c.class] or c.noted) and " (" .. concat(c, ", ") .. ")" or "")
    end
    return concat(out, ", ")
end

-- An item's lines, best first: { { label, names, how } }; the levels to leave out can be given
-- ({ p = true }). Empty if there's nothing to say.
function ns.BisLines(item, without)
    local list, out = ns.Bis(item), {}
    for _, level in ipairs(list and LEVELS or {}) do
        local these = {}
        for _, e in ipairs(list) do
            if e.how == level.how then these[#these + 1] = e end
        end
        if #these > 0 and not (without and without[level.how]) then
            out[#out + 1] = { level.label, Names(these), level.how }
        end
    end
    return out
end

-- The classes an item is best for, or best for in some fights, for a flag with little room:
-- "Mage, Warlock"; nil if none.
function ns.BisClasses(item)
    local out, seen = {}, {}
    for _, e in ipairs(ns.Bis(item) or {}) do
        if (e.how == "b" or e.how == "s") and not seen[e.class] then
            seen[e.class] = true
            out[#out + 1] = ClassLabel(e.class)
        end
    end
    return #out > 0 and concat(out, ", ") or nil
end

-- How good an item is for someone: their class, and their talent tab if it's known. Returns how
-- (b, s, g or p), the specs it's that for, and whether the spec is known to be theirs; nil if it's
-- nothing to them. Without their talents it's their class's best, with the specs named.
function ns.BisFor(item, class, tab)
    local best, names, known = nil, {}, tab ~= nil
    for _, e in ipairs(ns.Bis(item) or {}) do
        if e.class == class and (tab == nil or e.tab == tab) then
            if not best or RANK[e.how] < RANK[best] then best, names = e.how, {} end
            if e.how == best then names[#names + 1] = e.note and e.name .. " " .. e.note or e.name end
        end
    end
    if best then return best, concat(names, ", "), known end
end

local function Label(how) return LEVELS[RANK[how]].label end

-- How good an item is for our own specs: how, their names, and the talent tab of the first; nil if it's
-- nothing to them. always: with /nlc bis off too, for the council.
local function ForUs(item, always)
    local ours = ns.BisSpecs()
    if not ours then return nil end
    local best, names, tab = nil, {}, nil
    for _, e in ipairs(always and Entries(item) or ns.Bis(item) or {}) do
        if ours[e.spec] then
            if not best or RANK[e.how] < RANK[best] then best, names, tab = e.how, {}, e.tab end
            if e.how == best then names[#names + 1] = e.note and e.name .. " " .. e.note or e.name end
        end
    end
    if best then return best, concat(names, ", "), tab end
end

-- What an item is to us, for the pop-up, and whether it's our own spec's best: "Best in slot for
-- your spec (Fire)", or for another of our class's specs. nil if it's nothing to our class.
function ns.BisForMe(item)
    local class = MyClass()
    if not class then return nil end
    if ns.previewing and ns.BisOn() and ns.PreviewBis(item) then
        local _, names = ns.BisWanted(item)
        return L["%s for your spec (%s)"]:format(Label("b"), names), true
    end
    local how, names = ForUs(item)
    if how then
        local _, wanting = ns.BisWanted(item)
        return L["%s for your spec (%s)"]:format(Label(how), wanting or names), how == "b" or how == "s"
    end
    how, names = ns.BisFor(item, class)
    if how then return L["%s for %s (%s)"]:format(Label(how), ClassLabel(class), names), false end
end

-- How many of an item we have: worn, in our bags or in the bank (as it was when last opened).
local function Have(id)
    local count = C_Item and C_Item.GetItemCount or GetItemCount
    local n = count and count(id, true)
    return Plain(n) and type(n) == "number" and n or 0
end

-- The names of our specs an item is that good for and that don't have it yet, and the talent tab of the first; nil if we have it. A tier
-- token is had by a spec that has one of the pieces it's traded for: one as good for that very spec,
-- another spec's is no use to it.
local function Lacking(item, how)
    local id = type(item) == "number" and item or ns.ItemID(item)
    if not id or Have(id) > 0 then return nil end
    local pieces, names, tab = ns.TOKEN_PIECES[id] or {}, {}, nil
    for _, e in ipairs(Entries(id) or {}) do
        if e.how == how and (ns.BisSpecs() or {})[e.spec] then
            local has = false
            for _, piece in ipairs(pieces) do
                for _, p in ipairs(Entries(piece) or {}) do
                    has = has or p.spec == e.spec and RANK[p.how] <= RANK[how] and Have(piece) > 0
                end
            end
            if not has then
                names[#names + 1] = e.note and e.name .. " " .. e.note or e.name
                tab = tab or e.tab
            end
        end
    end
    if #names > 0 then return concat(names, ", "), tab end
end

-- What an item is to our own specs, for the gold: "bis" if it's their best and we don't have it, "some"
-- if that's in some fights only, "have" if it's either and we do; nil otherwise. And the specs' names: of
-- those still without it, if any is.
function ns.BisWanted(item)
    if ns.previewing and ns.BisOn() and ns.PreviewBis(item) then
        local specs = ns.MySpecs()
        return "bis", specs[1] and SpecNames(ns.BisSpecs() or { [specs[1].spec] = true }) or L["your spec"]
    end
    local how, names = ForUs(item)
    if how ~= "b" and how ~= "s" then return nil end
    local lacking = Lacking(item, how)
    return not lacking and "have" or how == "b" and "bis" or "some", lacking or names
end

-- The talent tab the council is told is ours: the spec this item is best for, of those we picked (one that
-- hasn't got it yet, if any), else the talents' if it's one of them, else the first we picked; the talents'
-- if we haven't.
function ns.MyTab(item)
    local ours, picked = ns.BisSpecs()
    local tab = ns.TalentTab()
    if not picked then return tab end
    local how, _, best = ForUs(item, true)
    if best then
        local _, lacking = Lacking(item, how)
        return lacking or best
    end
    local first
    for _, s in ipairs(ns.MySpecs()) do
        if ours[s.spec] then
            if s.tab == tab then return tab end
            first = first or s.tab
        end
    end
    return first
end

-- The same about a candidate, for the council: "Best in slot (Fire)".
function ns.BisMark(item, class, tab)
    local how, names, known = ns.BisFor(item, class, tab)
    if not how or how == "p" then return nil end
    return known and ("%s (%s)"):format(Label(how), names) or L["%s for %s"]:format(Label(how), names), how
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
local gold, dim = ns.C.gold, ns.C.dim

local function AddLines(tip, id)
    local lines = ns.db and ns.BisLines(id) or {}
    if #lines == 0 then return end
    tip:AddLine(" ")
    for _, l in ipairs(lines) do
        local c = (l[3] == "b" or l[3] == "s") and gold or dim
        tip:AddLine(("%s: %s"):format(l[1], l[2]), c[1], c[2], c[3], true)
    end
end

-- The item a tooltip shows, from the data the game built it with.
local function OnItem(tip, data)
    if tip ~= GameTooltip and tip ~= ItemRefTooltip then return end
    if tip.IsForbidden and tip:IsForbidden() then return end
    if not Plain(data) or type(data) ~= "table" then return end
    local id = data.id
    if Plain(id) and type(id) == "number" then AddLines(tip, id) end
end

ns.On("PLAYER_LOGIN", function()
    local kinds = Enum and Enum.TooltipDataType
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and kinds and kinds.Item then
        TooltipDataProcessor.AddTooltipPostCall(kinds.Item, OnItem)
    end
end)

-- An item's link, or its ID until the client has loaded it.
local function LinkOf(id)
    local _, link
    if C_Item and C_Item.GetItemInfo then _, link = C_Item.GetItemInfo(id) end
    return Plain(link) and link or "item:" .. id
end

-- The specs a text names, by their names or the start of one: "holy, prot". nil and the word that
-- names none of ours.
local function SpecsNamed(text)
    local keys = {}
    for word in text:gmatch("[^,]+") do
        word = word:match("^%s*(.-)%s*$"):lower()
        local found
        for _, s in ipairs(ns.MySpecs()) do
            if word ~= "" and (s.key:sub(1, #word) == word or s.name:lower():sub(1, #word) == word) then
                keys[#keys + 1], found = s.key, true
            end
        end
        if not found then return nil, word end
    end
    return keys
end

ns.Command("spec", function(text)
    local names = {}
    for i, s in ipairs(ns.MySpecs()) do names[i] = s.name end
    if text ~= "" then
        local keys, unknown = {}, nil
        if text:lower() ~= "auto" then keys, unknown = SpecsNamed(text) end
        if not keys then
            ns.Say(L["No spec of yours is called %s. Yours are: %s."]:format(unknown, concat(names, ", ")))
            return
        end
        ns.SetBisSpecs(keys)
    end
    local specs, picked = ns.BisSpecs()
    ns.Say(picked and L["Best in slot is for %s, as you picked, whatever your talents are. The council is told that too when you bid. /nlc spec auto goes by your talents again."]:format(SpecNames(specs))
        or specs and L["Best in slot is for your talents' spec: %s. /nlc spec <name> picks another, or several with commas."]:format(SpecNames(specs))
        or L["Your talents can't be read, so best in slot is for your class. /nlc spec <name> picks a spec, or several with commas: %s."]:format(concat(names, ", ")))
end, L["[auto|name, name]: the spec best in slot is for: your talents' (auto), or the ones you name"])

ns.Command("bis", function(text)
    local word = text:lower()
    if word == "on" or word == "off" or word == "" then
        if word == "off" then ns.db.bisOff = true elseif word == "on" then ns.db.bisOff = nil end
        ns.BisChanged()
        ns.Say(ns.BisOn() and L["Best in slot is shown on item tooltips, the loot pop-up and the loot windows, from Wowhead's class guides (%s). /nlc bis off hides it; /nlc bis <item> looks one up."]:format(ns.BIS_DATE)
            or L["Best in slot is hidden. /nlc bis on shows it."])
        local have = ns.BisOn() and ns.BisWorn("player")
        if have then
            local names = {}
            for i, id in ipairs(have) do names[i] = LinkOf(id) end
            ns.Say(L["Best in slot for your spec that you're wearing: %d%s"]:format(#have, #have > 0 and " (" .. concat(names, ", ") .. ")" or ""))
        end
        return
    end
    local id = ns.ItemID(text) or tonumber(text)
    if not id then id = ns.FindItem(text) end
    local lines = id and ns.BisLines(id) or {}
    if #lines == 0 then
        ns.Say(ns.BisOn() and L["No guide names that item (shift-click it, or type its ID)."] or L["Best in slot is hidden. /nlc bis on shows it."])
        return
    end
    for _, l in ipairs(lines) do ns.Say(("%s: %s"):format(l[1], l[2])) end
end, L["[on|off|item]: whether best in slot is shown on tooltips and in the loot windows, or who an item is best for"])
