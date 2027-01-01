-- Recommended items, from the class guides on Wowhead and Icy Veins (Bis.lua): which items they name for
-- which specs. Said as one thing, "Recommended for Mage (Fire), Warlock", whether a guide calls the item
-- best, best in some fights (the note says which) or just below the best: what's best changes with the
-- fight, the rest of someone's gear and every patch, and nobody should pass on an upgrade over it. Only
-- what's named for gearing up before raids is kept apart. (It was "best in slot" up to 1.9, and still is
-- in these names.) Each player's own choice whose is shown: one's, both's (the default) or none. With
-- both, a guide is named only when the other doesn't recommend the item to that spec. Shown to everyone
-- with the addon:
--  * on item tooltips, anywhere in the game. A tier token has its pieces' specs.
--  * in the pop-up, when a roll or council item is recommended for your class: for your spec if that's
--    among them. In gold, there and in the raid's loot window (RaidLoot.lua), when it's for your spec and
--    you don't have it
--  * on the loot master's window's drops, and the council's: who it's recommended for, and by each
--    candidate whether that's them
-- Your spec is your talents', unless you've picked which it's for (/nlc spec, or the settings): some
-- raid in a spec that isn't the one they gather for. Each character's own choice, and as many specs
-- as they like. What the council is told of your spec goes by it too.
-- /nlc recommended wowhead, icy, both or none, for this account. How many recommended pieces someone wears
-- is counted by Wowhead's list for everyone, whatever they've picked: the council compares those (Gear.lua).
-- It's the guides' opinion, on the day they were gathered: it decides nothing.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, pairs, type, tonumber, tostring, concat, sort = ipairs, pairs, type, tonumber, tostring, table.concat, table.sort
local Plain = ns.Plain

-- What's said of an item for a spec: recommended, or only before raids.
local LEVELS = {
    { how = "r", label = L["Recommended"] },
    { how = "p", label = L["Recommended before raids"] },
}
local RANK = {}
for i, l in ipairs(LEVELS) do RANK[l.how] = i end
-- How the lists have it, best first (Bis.lua). Never shown: only for which of our own specs a bid is for.
local ORDER = { b = 1, s = 2, g = 3, p = 4 }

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

-- Whose is shown: "wowhead", "icy", "both" or "none".
local function Chosen() return ns.db.bisGuide or "both" end
function ns.BisGuide() return ns.BisOn() and Chosen() or "none" end

-- Each guide's name, its list and that list's date.
local GUIDES = {
    wowhead = { "Wowhead", ns.BIS_ITEMS, ns.BIS_DATE },
    icy = { "Icy Veins", ns.BIS_ICY, ns.BIS_ICY_DATE },
}

-- One guide's word on an item ID: { { spec = number, class, name, tab, how, order, note } }, by spec
-- number; empty if it doesn't name it.
local function Read(id, guide)
    local list = {}
    for part in (GUIDES[guide][2][id] or ""):gmatch("[^,]+") do
        local n, how, note = part:match("^(%d+)(%a)(.*)$")
        local spec = ns.BIS_SPECS[tonumber(n)]
        list[#list + 1] = { spec = tonumber(n), class = spec[1], name = L[spec[3]], tab = TAB[tonumber(n)],
            how = how == "p" and "p" or "r", order = ORDER[how], note = note ~= "" and L[note] or nil }
    end
    return list
end

-- Both guides' together: for each spec the better of the two, with the guide's name if it's that
-- one's word only. Where they agree, a note (what it's for) counts only if neither recommends it
-- without one.
local function Merge(id)
    local list, by = Read(id, "wowhead"), {}
    for _, e in ipairs(list) do by[e.spec], e.guide = e, GUIDES.wowhead[1] end
    for _, e in ipairs(Read(id, "icy")) do
        local old = by[e.spec]
        if old and old.how == e.how then
            old.guide = nil
            if e.order < old.order then old.order = e.order end
            if not e.note then old.note = nil end
        elseif not old or RANK[e.how] < RANK[old.how] then
            e.guide = GUIDES.icy[1]
            if old then
                for i, o in ipairs(list) do if o == old then list[i] = e end end
            else
                list[#list + 1] = e
            end
        end
    end
    sort(list, function(a, b) return a.spec < b.spec end)
    return list
end

-- Who an item (its ID or link) is recommended for, by the guide given ("wowhead", "icy" or "both"), else by
-- the one picked: entries as above, with guide = its name for what only one of the two says. nil if it's
-- in none. For anything others are told or compare, always give the guide.
local parsed = { wowhead = {}, icy = {}, both = {} }
local function Entries(item, guide)
    local id = type(item) == "number" and item or type(item) == "string" and ns.ItemID(item)
    if not id or not (ns.BIS_ITEMS[id] or ns.BIS_ICY[id]) then return nil end
    guide = guide or Chosen()
    local done = parsed[guide]
    if not done[id] then done[id] = guide == "both" and Merge(id) or Read(id, guide) end
    return #done[id] > 0 and done[id] or nil
end
function ns.Bis(item) return ns.BisOn() and Entries(item) or nil end

-- Which of these items (IDs) are recommended for a spec, by class and talent tab: their IDs. Both
-- kinds of Feral share a tab: the one with more. By Wowhead's list unless another is given: the council
-- compares these, so they can't hang on what each raider has picked.
function ns.BisAmong(ids, class, tab, guide)
    local best = {}
    for i, s in ipairs(ns.BIS_SPECS) do
        if s[1] == class and TAB[i] == tab then
            local these = {}
            for _, id in ipairs(ids) do
                for _, e in ipairs(Entries(id, guide or "wowhead") or {}) do
                    if e.spec == i and e.how == "r" then these[#these + 1] = id break end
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

-- The ones items are recommended for: { [spec number] = true }, and whether they were picked. Not picked,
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

-- "Recommended", or "Recommended on Icy Veins" when only that guide says so.
local function Label(how, guide)
    local label = LEVELS[RANK[how]].label
    return guide and L["%s on %s"]:format(label, guide) or label
end

-- An item's lines: { { label, names, how } }, said as "label for names", what both guides say before
-- what one does; the levels to leave out can be given ({ p = true }). short: a line a level, whoever says
-- so. Empty if there's nothing to say.
function ns.BisLines(item, without, short)
    local list, out = ns.Bis(item), {}
    for _, level in ipairs(list and LEVELS or {}) do
        for _, guide in ipairs(short and { "any" } or { false, GUIDES.wowhead[1], GUIDES.icy[1] }) do
            local these = {}
            for _, e in ipairs(list) do
                if e.how == level.how and (short or (e.guide or false) == guide) then these[#these + 1] = e end
            end
            if #these > 0 and not (without and without[level.how]) then
                out[#out + 1] = { Label(level.how, not short and guide or nil), Names(these), level.how }
            end
        end
    end
    return out
end

-- The classes an item is recommended for, where there's little room: "Mage, Warlock"; nil if none.
function ns.BisClasses(item)
    local out, seen = {}, {}
    for _, e in ipairs(ns.Bis(item) or {}) do
        if e.how == "r" and not seen[e.class] then
            seen[e.class] = true
            out[#out + 1] = ClassLabel(e.class)
        end
    end
    return #out > 0 and concat(out, ", ") or nil
end

-- The best of an item's entries that pass: { entry, ... }, all recommended, or all for before raids; nil
-- if none does.
local function Best(list, passes)
    local best
    for _, e in ipairs(list or {}) do
        if passes(e) then
            if not best or RANK[e.how] < RANK[best[1].how] then best = {} end
            if #best == 0 or e.how == best[1].how then best[#best + 1] = e end
        end
    end
    return best
end

-- The specs of these entries: "Fire, Frost", and the guide if it's only one's word, the same for all.
-- If it isn't the same, each says its own: "Fire, Frost on Icy Veins". short: without the notes ("for
-- threat"), where there's little room.
local function Said(list, short)
    local guide, same, names = list[1].guide, true, {}
    for _, e in ipairs(list) do same = same and e.guide == guide end
    for i, e in ipairs(list) do
        local name = e.note and not short and e.name .. " " .. e.note or e.name
        names[i] = not same and e.guide and L["%s on %s"]:format(name, e.guide) or name
    end
    return concat(names, ", "), same and guide or nil
end

-- What an item is to someone: their class, and their talent tab if it's known. Returns how (r, or p
-- before raids), the specs it's that for, whether the spec is known to be theirs, and the guide if it's
-- only one's word; nil if it's nothing to them. Without their talents it's for their class, with the
-- specs named.
function ns.BisFor(item, class, tab)
    local best = Best(ns.Bis(item), function(e) return e.class == class and (tab == nil or e.tab == tab) end)
    if not best then return nil end
    local names, guide = Said(best)
    return best[1].how, names, tab ~= nil, guide
end

-- An item's best entries for our own specs, by what we're shown, or by the guide given whatever that is;
-- nil if it's nothing to them.
local function ForUs(item, guide)
    local ours = ns.BisSpecs()
    local list
    if guide then list = Entries(item, guide) else list = ns.Bis(item) end
    return ours and Best(list, function(e) return ours[e.spec] end)
end

-- How many of an item we have: worn, in our bags or in the bank (as it was when last opened).
local function Have(id)
    local count = C_Item and C_Item.GetItemCount or GetItemCount
    local n = count and count(id, true)
    return Plain(n) and type(n) == "number" and n or 0
end

-- Of an item's best entries for our specs, those of the specs that don't have it yet; nil if we have it.
-- A tier token is had by a spec that has one of the pieces it's traded for: one recommended to that very
-- spec, another spec's is no use to it. By the guide the entries are from, if one was given for them.
local function Lacking(item, best, guide)
    local id = type(item) == "number" and item or ns.ItemID(item)
    if not id or Have(id) > 0 then return nil end
    local without = {}
    for _, e in ipairs(best) do
        local has = false
        for _, piece in ipairs(ns.TOKEN_PIECES[id] or {}) do
            for _, p in ipairs(Entries(piece, guide) or {}) do
                has = has or p.spec == e.spec and RANK[p.how] <= RANK[e.how] and Have(piece) > 0
            end
        end
        if not has then without[#without + 1] = e end
    end
    return #without > 0 and without or nil
end

-- What an item is to us, for the pop-up, and whether it's recommended for our own spec: "Recommended for
-- your spec (Fire)", "Recommended on Icy Veins (Fire)" when only one guide says so, or for another of our
-- class's specs. nil if it's nothing to our class.
function ns.BisForMe(item)
    local class = MyClass()
    if not class then return nil end
    if ns.previewing and ns.BisOn() and ns.PreviewBis(item) then
        local _, names = ns.BisWanted(item)
        return L["%s for your spec (%s)"]:format(Label("r"), names), true
    end
    local best = ForUs(item)
    if best then
        local how = best[1].how
        local names, guide = Said(Lacking(item, best) or best)
        return (guide and "%s (%s)" or L["%s for your spec (%s)"]):format(Label(how, guide), names), how == "r"
    end
    local how, names, _, guide = ns.BisFor(item, class)
    if how then return L["%s for %s (%s)"]:format(Label(how, guide), ClassLabel(class), names), false end
end

-- What an item is to our own specs, for the gold: "want" if it's recommended for one that doesn't have it,
-- "have" if they do; nil otherwise. And the specs' names, of those still without it, if any is, and the
-- guide if it's only one's word. For the raid's loot window, so they're short.
function ns.BisWanted(item)
    if ns.previewing and ns.BisOn() and ns.PreviewBis(item) then
        local specs = ns.MySpecs()
        return "want", specs[1] and SpecNames(ns.BisSpecs() or { [specs[1].spec] = true }) or L["your spec"]
    end
    local best = ForUs(item)
    if not best or best[1].how ~= "r" then return nil end
    local lacking = Lacking(item, best)
    return lacking and "want" or "have", Said(lacking or best, true)
end

-- The talent tab the council is told is ours: the spec this item is best for by the list's own order, of
-- those we picked (one that hasn't got it yet, if any), else the talents' if it's one of them, else the first we picked; the talents'
-- if we haven't. By Wowhead's list, as the count that goes with it is, or Icy Veins' for an item Wowhead
-- doesn't give any of them: never by whose we're shown, or that would change what the council sees.
function ns.MyTab(item)
    local ours, picked = ns.BisSpecs()
    local tab = ns.TalentTab()
    if not picked then return tab end
    for _, guide in ipairs({ "wowhead", "icy" }) do
        local best = ForUs(item, guide)
        if best then
            best = Lacking(item, best, guide) or best
            local top = best[1]
            for _, e in ipairs(best) do if e.order < top.order then top = e end end
            return top.tab
        end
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

-- The same about a candidate, for the council: "Recommended (Fire)".
function ns.BisMark(item, class, tab)
    local how, names, known, guide = ns.BisFor(item, class, tab)
    if not how or how == "p" then return nil end
    return (known and "%s (%s)" or L["%s for %s"]):format(Label(how, guide), names)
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
        local c = l[3] == "r" and gold or dim
        tip:AddLine(L["%s for %s"]:format(l[1], l[2]), c[1], c[2], c[3], true)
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
    ns.Say(picked and L["Items are recommended for %s, as you picked, whatever your talents are. The council is told that too when you bid. /nlc spec auto goes by your talents again."]:format(SpecNames(specs))
        or specs and L["Items are recommended for your talents' spec: %s. /nlc spec <name> picks another, or several with commas."]:format(SpecNames(specs))
        or L["Your talents can't be read, so items are recommended for your class. /nlc spec <name> picks a spec, or several with commas: %s."]:format(concat(names, ", ")))
end, L["[auto|name, name]: the spec items are recommended for: your talents' (auto), or the ones you name"])

-- What each word picks; "on" is back to what was picked before it was turned off.
local WORDS = { wowhead = "wowhead", icy = "icy", ["icy veins"] = "icy", icyveins = "icy", both = "both", none = "none", off = "none", on = "on" }

local function Recommended(text)
    local pick = WORDS[text:lower()]
    if pick or text == "" then
        if pick == "none" then
            ns.db.bisOff = true
        elseif pick then
            ns.db.bisOff = nil
            if pick == "both" then ns.db.bisGuide = nil elseif pick ~= "on" then ns.db.bisGuide = pick end
        end
        ns.BisChanged()
        local guide, w, i = ns.BisGuide(), GUIDES.wowhead, GUIDES.icy
        ns.Say(guide == "none" and L["Recommended items aren't marked. /nlc recommended both, wowhead or icy marks them."]
            or guide == "both" and L["Recommended items are marked on tooltips, the loot pop-up and the loot windows, from the class guides on %s (%s) and %s (%s). It says which when only one of them recommends an item. /nlc recommended wowhead or icy goes by one guide, /nlc recommended none marks nothing, /nlc recommended <item> looks one up."]:format(w[1], w[3], i[1], i[3])
            or L["Recommended items are marked on tooltips, the loot pop-up and the loot windows, from the class guides on %s (%s). /nlc recommended both goes by both guides, /nlc recommended none marks nothing, /nlc recommended <item> looks one up."]:format(GUIDES[guide][1], GUIDES[guide][3]))
        local have = guide ~= "none" and ns.BisWorn("player", nil, guide)
        if have then
            local names = {}
            for i, id in ipairs(have) do names[i] = LinkOf(id) end
            ns.Say(L["Recommended for your spec that you're wearing: %d%s"]:format(#have, #have > 0 and " (" .. concat(names, ", ") .. ")" or ""))
        end
        return
    end
    local id = ns.ItemID(text) or tonumber(text)
    if not id then id = ns.FindItem(text) end
    local lines = id and ns.BisLines(id) or {}
    if #lines == 0 then
        local guide = ns.BisGuide()
        ns.Say(guide == "none" and L["Recommended items aren't marked. /nlc recommended both, wowhead or icy marks them."]
            or guide == "both" and L["No guide names that item (shift-click it, or type its ID). It can still be an upgrade for you: the guides don't know what you wear."]
            or L["%s doesn't name that item (shift-click it, or type its ID). /nlc recommended both looks in both guides."]:format(GUIDES[guide][1]))
        return
    end
    for _, l in ipairs(lines) do ns.Say(L["%s for %s"]:format(l[1], l[2])) end
end
ns.Command("recommended", Recommended, L["[both|wowhead|icy|none|item]: whose guides' recommended items are marked on tooltips and in the loot windows, or who an item is recommended for"])
ns.Command("bis", Recommended) -- as it was called up to 1.9
