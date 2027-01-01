-- Windows: our own look, our own window size, and the Gamepad UI.
--  * The look is drawn here with plain colour textures (dark panels, thin lines, flat buttons,
--    one blue accent), so every raider sees the same windows whatever UI addon they run, or
--    none. Only the lettering follows the player's UI addon: EllesmereUI's font through its
--    public skinning API, ElvUI's through its font template.
--  * Size: db.scale (0.5-3, /nlc scale), or EllesmereUI's Window Scale if it's installed, else 1.
--  * Gamepad UI (Forever's Alpha): our windows join Blizzard's focus manager, so the D-pad
--    reaches their buttons and B closes them. Undocumented internals: every name is checked.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local ipairs, select, pcall, type, tonumber, tostring = ipairs, select, pcall, type, tonumber, tostring
local floor, max, min = math.floor, math.max, math.min

---------------------------------------------------------------------------
-- Lettering
---------------------------------------------------------------------------
local skin -- EllesmereUI's skinning facade, once it hands it to us
local texts = {} -- every line of text of ours, for when it does

local function ElvFont(fs)
    local engine = _G.ElvUI
    local E = type(engine) == "table" and engine[1]
    if type(E) ~= "table" or not E.Initialized or not fs.FontTemplate then return end
    local size = fs.GetFont and select(2, fs:GetFont())
    fs:FontTemplate(nil, type(size) == "number" and size or nil)
end

function ns.SkinText(fs)
    if not fs then return end
    if skin then
        if skin.Font then pcall(skin.Font, fs) end
    else
        pcall(ElvFont, fs)
    end
    if fs.flat and fs.SetShadowColor then fs:SetShadowColor(0, 0, 0, 0) end
end

-- Dark lettering on a light ground: the font's own dark shadow would only smudge it.
function ns.FlatText(fs)
    fs.flat = true
    ns.SkinText(fs)
end

if EllesmereUI and EllesmereUI.RegisterSkin then
    EllesmereUI.RegisterSkin(ADDON, function(S)
        skin = S
        for _, fs in ipairs(texts) do ns.SkinText(fs) end
    end)
end

---------------------------------------------------------------------------
-- Size
---------------------------------------------------------------------------
local windows = {} -- every window of ours
local MIN_SCALE, MAX_SCALE = 0.5, 3

local function Clamp(scale)
    return max(MIN_SCALE, min(MAX_SCALE, floor(scale * 100 + 0.5) / 100))
end

local function EllesmereScale()
    if type(EllesmereUI) ~= "table" then return nil end
    local v = type(EllesmereUIDB) == "table" and EllesmereUIDB.panelScale
    if type(v) == "number" and v == v and v > 0 then return Clamp(v) end
    return 1
end

function ns.WindowScale() return ns.db.scale or EllesmereScale() or 1 end

-- A window placed against the screen keeps its centre where it was.
local function Rescale(f, scale)
    local old = f:GetScale() or 1
    if old == scale then return end
    local x, y = f:GetCenter()
    local _, rel = f:GetPoint()
    f:SetScale(scale)
    if type(x) == "number" and type(y) == "number" and (rel == nil or rel == UIParent) then
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x * old / scale, y * old / scale)
    end
end

-- The size a window is drawn at: as set, but no taller than the screen for one that's as tall as what
-- is in it (f.fits), so that all of it can be reached.
local function ScaleFor(f)
    local scale = ns.WindowScale()
    if not f.fits then return scale end
    local screen, height = UIParent:GetHeight(), f:GetHeight()
    local room = (type(screen) == "number" and screen > 0 and screen or 768) - 20
    return type(height) == "number" and height * scale > room and room / height or scale
end

-- After such a window's height has changed.
function ns.FitWindow(f) Rescale(f, ScaleFor(f)) end

local function ApplyScale()
    for _, f in ipairs(windows) do Rescale(f, ScaleFor(f)) end
end

local hookedEllesmere
local function HookEllesmere()
    if hookedEllesmere or type(EllesmereUI) ~= "table" or type(EllesmereUI.SetPanelScale) ~= "function" then return end
    hookedEllesmere = true
    pcall(hooksecurefunc, EllesmereUI, "SetPanelScale", function()
        if ns.db.scale == nil then ApplyScale() end
    end)
end

ns.Command("scale", function(text)
    local pct = tonumber((text:gsub("%%", "")))
    if text:lower() == "default" then
        ns.db.scale = nil
        ApplyScale()
    elseif pct then
        ns.db.scale = Clamp(pct / 100)
        ApplyScale()
    end
    ns.Say(L["Window size: %d%%."]:format(floor(ns.WindowScale() * 100 + 0.5)))
end, L["[50-300|default]: the size of our windows, in %"])

---------------------------------------------------------------------------
-- Gamepad UI
---------------------------------------------------------------------------
function ns.GamepadUI()
    local style, types = C_InputInterfaceStyle, Enum and Enum.InputDeviceInterfaceType
    if not (style and style.GetCurrentStyle and types and types.Gamepad) then return false end
    return style.GetCurrentStyle() == types.Gamepad
end

local function Manager()
    local mode = _G.GamepadMode
    return type(mode) == "table" and mode.FrameControlsManager or nil
end

local function Report(ok, err)
    if not ok and geterrorhandler then geterrorhandler()(err) end
end

local function Shown(self)
    local fcm = Manager()
    if not (fcm and fcm.FrameShown and ns.GamepadUI()) or (InCombatLockdown and InCombatLockdown()) then return end
    self.gamepadTracked = true
    Report(pcall(fcm.FrameShown, fcm, self))
end

local function Hidden(self)
    if not self.gamepadTracked then return end
    self.gamepadTracked = nil
    local fcm = Manager()
    if fcm and fcm.FrameHidden then Report(pcall(fcm.FrameHidden, fcm, self)) end
end

---------------------------------------------------------------------------
-- The look
---------------------------------------------------------------------------
local C = {
    bg = { 0.066, 0.074, 0.094, 0.97 }, head = { 0.094, 0.105, 0.133, 1 }, line = { 0.175, 0.19, 0.225, 1 },
    card = { 0.094, 0.105, 0.133, 1 }, input = { 0.043, 0.047, 0.06, 1 }, raised = { 0.13, 0.14, 0.175, 1 },
    text = { 0.9, 0.91, 0.93 }, dim = { 0.6, 0.63, 0.68 }, faint = { 0.43, 0.46, 0.51 }, white = { 1, 1, 1 }, ink = { 0.1, 0.08, 0 },
    gold = { 1, 0.82, 0 }, blue = { 0.184, 0.435, 0.86, 1 }, green = { 0.49, 0.86, 0.54 }, amber = { 0.94, 0.78, 0.29 },
}
ns.C = C

-- How a panel is tinted: { fill, edge }.
local TINTS = {
    card = { C.card, C.line },
    plain = { nil, C.line },
    running = { { 0.105, 0.155, 0.225, 1 }, { 0.23, 0.36, 0.55, 1 } },
    leader = { { 0.085, 0.15, 0.105, 1 } },
    warn = { { 0.165, 0.14, 0.08, 1 }, { 0.3, 0.25, 0.12, 1 } },
    bis = { { 0.17, 0.14, 0.05, 1 }, C.gold }, -- recommended for our spec, and not had yet
    gold = { C.gold, C.gold },
    none = {},
}

local QUALITY = { [0] = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 0.12, 1, 0 }, { 0, 0.44, 0.87 }, { 0.64, 0.21, 0.93 }, { 1, 0.5, 0 } }
local QUALITY_HEX = { ["9d9d9d"] = 0, ffffff = 1, ["1eff00"] = 2, ["0070dd"] = 3, a335ee = 4, ff8000 = 5 }
local UNKNOWN_ICON = 134400 -- the question mark

local function Tex(frame, layer, sub, c)
    local t = frame:CreateTexture(nil, layer, nil, sub)
    if c then t:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
    return t
end

local function Paint(frame, fill, edge)
    if fill then frame.fill:SetColorTexture(fill[1], fill[2], fill[3], fill[4] or 1) else frame.fill:SetColorTexture(0, 0, 0, 0) end
    for _, e in ipairs(frame.edges) do
        if edge then e:SetColorTexture(edge[1], edge[2], edge[3], edge[4] or 1) end
        e:SetShown(edge ~= nil)
    end
end

-- A fill and a thin edge on a frame; Paint recolours them.
local function Box(frame, fill, edge)
    frame.fill = Tex(frame, "BACKGROUND", 0)
    frame.fill:SetAllPoints(frame)
    local e = {}
    for i = 1, 4 do e[i] = Tex(frame, "BORDER") end
    e[1]:SetPoint("TOPLEFT")
    e[1]:SetPoint("TOPRIGHT")
    e[1]:SetHeight(1)
    e[2]:SetPoint("BOTTOMLEFT")
    e[2]:SetPoint("BOTTOMRIGHT")
    e[2]:SetHeight(1)
    e[3]:SetPoint("TOPLEFT")
    e[3]:SetPoint("BOTTOMLEFT")
    e[3]:SetWidth(1)
    e[4]:SetPoint("TOPRIGHT")
    e[4]:SetPoint("BOTTOMRIGHT")
    e[4]:SetWidth(1)
    frame.edges = e
    Paint(frame, fill, edge)
end

-- A line of text. colour is one of ns.C's (the font's own if not given).
function ns.Label(parent, template, colour)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    fs:SetJustifyH("LEFT")
    if colour then fs:SetTextColor(colour[1], colour[2], colour[3]) end
    texts[#texts + 1] = fs
    ns.SkinText(fs)
    return fs
end

-- A thin line across a frame, `y` below its top (or above its bottom, from "BOTTOM").
function ns.Rule(parent, y, from)
    local t = Tex(parent, "BORDER", nil, C.line)
    from = from or "TOP"
    t:SetPoint(from .. "LEFT", parent, from .. "LEFT", 0, y or 0)
    t:SetPoint(from .. "RIGHT", parent, from .. "RIGHT", 0, y or 0)
    t:SetHeight(1)
    return t
end

-- A panel inside a window: a card, a table, a banner. panel:Tint(name) changes how it's tinted
-- ("card", "plain", "running", "leader", "warn", "bis", "gold", "none").
function ns.Panel(parent, tint)
    local p = CreateFrame("Frame", nil, parent)
    local t = TINTS[tint or "card"]
    Box(p, t[1], t[2])
    function p:Tint(name)
        local to = TINTS[name] or TINTS.card
        Paint(self, to[1], to[2])
    end
    return p
end

-- A gold frame round a panel or a window, for what shouldn't be missed: a solid line, and a fainter one
-- outside it. Hidden until it's shown.
function ns.GoldFrame(f)
    local g = CreateFrame("Frame", nil, f)
    g:SetAllPoints(f)
    for ring = 1, 2 do
        local alpha = ring == 1 and 1 or 0.35
        for _, e in ipairs({ { "TOPLEFT", "TOPRIGHT", 0, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", 0, -1 }, { "TOPLEFT", "BOTTOMLEFT", -1, 0 }, { "TOPRIGHT", "BOTTOMRIGHT", 1, 0 } }) do
            local t = Tex(g, "OVERLAY", nil, { C.gold[1], C.gold[2], C.gold[3], alpha })
            local x, y = e[3] * ring, e[4] * ring
            if y ~= 0 then
                t:SetPoint(e[1], g, e[1], -ring, y)
                t:SetPoint(e[2], g, e[2], ring, y)
                t:SetHeight(1)
            else
                t:SetPoint(e[1], g, e[1], x, 0)
                t:SetPoint(e[2], g, e[2], x, 0)
                t:SetWidth(1)
            end
        end
    end
    g:Hide()
    return g
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
-- fill, over (under the mouse), edge, text; a tab that's switched off is the one that's open.
local STYLES = {
    normal = { fill = C.raised, over = { 0.175, 0.19, 0.235, 1 }, edge = { 0.24, 0.26, 0.31, 1 }, text = C.text },
    primary = { fill = C.blue, over = { 0.25, 0.5, 0.93, 1 }, edge = { 0.3, 0.53, 0.93, 1 }, text = C.white },
    ghost = { over = C.raised, edge = C.line, text = C.dim },
    tab = { over = C.raised, text = C.dim, open = { 0.15, 0.165, 0.2, 1 } },
    bare = { text = C.dim, overText = C.white },
}

local function PaintButton(b)
    local s = STYLES[b.style] or STYLES.normal
    local fill, text, alpha = s.fill, s.text, 1
    if not b:IsEnabled() then
        if s.open then fill, text = s.open, C.white else alpha = 0.4 end
    elseif b.over then
        fill, text = s.over or fill, s.overText or text
    end
    Paint(b, fill, s.edge)
    b.fs:SetTextColor(text[1], text[2], text[3])
    for _, stroke in ipairs(b.cross or {}) do stroke:SetColorTexture(text[1], text[2], text[3], 1) end
    b:SetAlpha(alpha)
end

local function Over(b)
    b.over = true
    PaintButton(b)
end

local function Out(b)
    b.over = nil
    PaintButton(b)
end

-- style: nil (dark), "primary" (the blue one: what you'd usually press), "ghost" (outline only),
-- "tab", "bare" (just its text). b:SetStyle(name) changes it, b:Paint() redraws it after it's
-- switched on or off.
function ns.Button(parent, text, width, onClick, style)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 100, 24)
    Box(b)
    b.fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.fs:SetPoint("CENTER", b, "CENTER", 0, 0)
    texts[#texts + 1] = b.fs
    ns.SkinText(b.fs)
    b:SetFontString(b.fs)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", Over)
    b:SetScript("OnLeave", Out)
    b:SetScript("OnEnable", PaintButton)
    b:SetScript("OnDisable", PaintButton)
    b.style = style
    b.Paint = PaintButton
    function b:SetStyle(name)
        if self.style == name then return end
        self.style = name
        PaintButton(self)
    end
    PaintButton(b)
    return b
end

-- A tag to tick (the pop-up's "Big upgrade", the council's reasons): a CheckButton, with its text in
-- .label. Lit while ticked.
local function PaintChip(c)
    if c:GetChecked() then
        Paint(c, { 0.13, 0.24, 0.44, 1 }, { 0.3, 0.53, 0.93, 1 })
        c.label:SetTextColor(1, 1, 1)
    else
        Paint(c, c.over and C.raised or nil, { 0.24, 0.26, 0.31, 1 })
        c.label:SetTextColor(C.text[1], C.text[2], C.text[3])
    end
end

function ns.Chip(parent, text)
    local c = CreateFrame("CheckButton", nil, parent)
    Box(c)
    c.label = ns.Label(c, "GameFontHighlightSmall")
    c.label:SetPoint("CENTER", c, "CENTER", 0, 0)
    c.label:SetText(text)
    local w = c.label:GetStringWidth()
    c:SetSize((type(w) == "number" and w > 0 and floor(w + 0.5) or 60) + 22, 24)
    -- The game ticks it on a click; the look follows, however it was ticked.
    local set = c.SetChecked
    function c:SetChecked(on)
        set(self, on)
        PaintChip(self)
    end
    c:SetScript("PostClick", PaintChip)
    c:SetScript("OnEnter", function(self)
        self.over = true
        PaintChip(self)
    end)
    c:SetScript("OnLeave", function(self)
        self.over = nil
        PaintChip(self)
    end)
    PaintChip(c)
    return c
end

-- Chips in a row from (x, y) on their parent, wrapping at `width`. Returns the rows used.
function ns.FlowChips(chips, parent, x, y, width)
    local cx, row = 0, 0
    for _, c in ipairs(chips) do
        local w = c:GetWidth()
        if cx > 0 and cx + w > width then cx, row = 0, row + 1 end
        c:ClearAllPoints()
        c:SetPoint("TOPLEFT", parent, "TOPLEFT", x + cx, y - row * 30)
        cx = cx + w + 6
    end
    return row + 1
end

-- A one-line box to type in. hint is shown while it's empty.
function ns.Input(parent, name, width, hint)
    local e = CreateFrame("EditBox", name, parent)
    e:SetSize(width, 26)
    e:SetAutoFocus(false)
    e:SetFontObject("ChatFontNormal")
    e:SetTextInsets(8, 8, 0, 0)
    Box(e, C.input, C.line)
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEditFocusGained", function(self) Paint(self, C.input, C.blue) end)
    e:SetScript("OnEditFocusLost", function(self) Paint(self, C.input, C.line) end)
    if hint then
        e.hint = ns.Label(e, "GameFontDisableSmall", C.faint)
        e.hint:SetPoint("LEFT", e, "LEFT", 8, 0)
        e.hint:SetText(hint)
        e:SetScript("OnTextChanged", function(self) self.hint:SetShown((self:GetText() or "") == "") end)
    end
    return e
end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
-- The game's own tooltip for an item (a link, or an item ID) beside a frame: its stats, as
-- anywhere else in the game.
function ns.ItemTip(owner, item)
    if not GameTooltip or not ns.Plain(item) then return end
    local link = type(item) == "number" and item > 0 and "item:" .. item or type(item) == "string" and item:match("item:[%-%d:]+")
    if not link then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if pcall(GameTooltip.SetHyperlink, GameTooltip, link) then GameTooltip:Show() else GameTooltip:Hide() end
end

function ns.HideTip()
    if GameTooltip then GameTooltip:Hide() end
end

-- Makes a line of text that names an item show that item's tooltip under the mouse. item() gives
-- the link or ID at that moment.
function ns.TipOver(label, parent, item)
    local hit = CreateFrame("Frame", nil, parent)
    hit:SetAllPoints(label)
    hit:EnableMouse(true)
    hit:SetScript("OnEnter", function(self) ns.ItemTip(self, item()) end)
    hit:SetScript("OnLeave", ns.HideTip)
    return hit
end

local function ItemID(item)
    if type(item) == "number" then return item > 0 and item or nil end
    return type(item) == "string" and tonumber(item:match("item:(%d+)")) or nil
end

-- An item as our windows write it: its link's name in its quality's colour, without the square
-- brackets chat puts round it.
function ns.ItemText(link)
    if type(link) ~= "string" then return link end
    return (link:gsub("|h%[(.-)%]|h", "|h%1|h"))
end

-- An item's quality: from its link's colour, else what the game or our list says.
function ns.ItemQuality(item)
    if not ns.Plain(item) then return nil end
    if type(item) == "string" then
        local q = tonumber(item:match("|cnIQ(%d):")) or QUALITY_HEX[(item:match("|cff(%x%x%x%x%x%x)") or ""):lower()]
        if q then return q end
    end
    local id = ItemID(item)
    if not id then return nil end
    local q = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
    if ns.Plain(q) and type(q) == "number" then return q end
    local known = ns.db and ns.db.items[id]
    return known and known.q or nil
end

-- "Epic" in the game's word and colour for that quality.
function ns.QualityText(q)
    local name, c = _G["ITEM_QUALITY" .. q .. "_DESC"], QUALITY[q]
    if type(name) ~= "string" then name = tostring(q) end
    if not c then return name end
    return ("|cff%02x%02x%02x%s|r"):format(c[1] * 255 + 0.5, c[2] * 255 + 0.5, c[3] * 255 + 0.5, name)
end

-- "Neck · Epic · Roll item": an item's slot and quality in the game's words, then `extra`.
function ns.ItemLine(item, extra)
    local parts = {}
    local id = ItemID(ns.Plain(item) and item or nil)
    if id and C_Item and C_Item.GetItemInfoInstant then
        local _, _, _, loc = C_Item.GetItemInfoInstant(id)
        local slot = ns.Plain(loc) and type(loc) == "string" and loc ~= "" and _G[loc]
        if type(slot) == "string" and slot ~= "" then parts[#parts + 1] = slot end
    end
    local q = ns.ItemQuality(item)
    local name = q and _G["ITEM_QUALITY" .. q .. "_DESC"]
    if type(name) == "string" then parts[#parts + 1] = name end
    if extra and extra ~= "" then parts[#parts + 1] = extra end
    return table.concat(parts, " · ")
end

-- An item's icon in a frame edged in its quality's colour, with its tooltip under the mouse.
-- icon:SetItem(link or ID); nil empties it.
function ns.ItemIcon(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    Box(f, C.input, C.line)
    f.tex = f:CreateTexture(nil, "ARTWORK")
    f.tex:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    f.tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
    f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self) ns.ItemTip(self, self.item) end)
    f:SetScript("OnLeave", ns.HideTip)
    function f:SetItem(item)
        self.item = item
        local id = ItemID(ns.Plain(item) and item or nil)
        local icon = id and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
        self.tex:SetTexture(ns.Plain(icon) and icon or UNKNOWN_ICON)
        self.tex:SetShown(id ~= nil)
        local c = id and QUALITY[ns.ItemQuality(item) or -1]
        Paint(self, C.input, c or C.line)
    end
    return f
end

-- A name in its class's colour. unit if the game knows them, else the class (the preview's).
function ns.ClassName(unit, name, class)
    local _
    if unit and UnitClass then _, class = UnitClass(unit) end
    local c = ns.Plain(class) and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if c and c.colorStr then return "|c" .. c.colorStr .. name .. "|r" end
    return name
end

-- "0:24"
function ns.Clock(seconds)
    if seconds < 0 then seconds = 0 end
    return ("%d:%02d"):format(floor(seconds / 60), seconds % 60)
end

-- The time left as a bar that empties. bar:Set(0..1), a step each time it's called.
function ns.Bar(parent, width)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width, 3)
    f.track = Tex(f, "BACKGROUND", 0, C.line)
    f.track:SetAllPoints(f)
    f.full = Tex(f, "ARTWORK", nil, C.gold)
    f.full:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    f.full:SetHeight(3)
    function f:SetLook(w, colour)
        width = w
        self:SetWidth(w)
        self.full:SetColorTexture(colour[1], colour[2], colour[3], 1)
    end
    function f:Set(part)
        part = max(0, min(1, part))
        self.full:SetShown(part > 0)
        self.full:SetWidth(max(1, width * part))
    end
    f:Set(1)
    return f
end

---------------------------------------------------------------------------
-- Windows
---------------------------------------------------------------------------
local HEADER = 30
ns.HEADER = HEADER

-- The close button: a cross drawn with two thin strokes, so it needs no font or art.
local function CloseButton(f)
    local b = ns.Button(f, "", 22, function() f:Hide() end, "bare")
    b:SetHeight(22)
    b.cross = {}
    for i = 1, 2 do
        local stroke = b:CreateTexture(nil, "ARTWORK")
        stroke:SetSize(12, 1.5)
        stroke:SetPoint("CENTER", b, "CENTER", 0, 0)
        stroke:SetRotation(math.rad(i == 1 and 45 or -45))
        b.cross[i] = stroke
    end
    b:Paint()
    return b
end

-- A movable window: a header strip with its title (f.title) and a close button, then the
-- window's own things from ns.HEADER down. Escape and the Gamepad UI's B close it. Starts
-- hidden. Set its OnShow/OnHide with HookScript.
function ns.Window(name, title, width, height, passive)
    local f = CreateFrame("Frame", name, UIParent)
    f:SetSize(width, height)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    Box(f, C.bg, C.line)
    local head = Tex(f, "BACKGROUND", 1, C.head)
    head:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    head:SetHeight(HEADER - 1)
    ns.Rule(f, -HEADER)
    f.title = ns.Label(f, "GameFontNormalSmall", C.gold)
    f.title:SetPoint("LEFT", f, "TOPLEFT", 14, -HEADER / 2)
    f.title:SetText(title:upper())
    f.CloseButton = CloseButton(f)
    f.CloseButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
    if UISpecialFrames and not passive then UISpecialFrames[#UISpecialFrames + 1] = name end
    f:Hide()
    f.SmartNavigationCloseHandler = function(self)
        self:Hide()
        return true
    end
    f:HookScript("OnShow", function(self)
        self:Raise()
        HookEllesmere()
        Rescale(self, ScaleFor(self))
        if not passive then Shown(self) end
    end)
    f:HookScript("OnHide", Hidden)
    f:SetScale(ns.WindowScale())
    windows[#windows + 1] = f
    return f
end

-- A scrolling, read-only text box for copying: what it shows is put back if typed over,
-- and it's selected whenever it gets focus. Returns the box; box:Fill(text) sets it.
function ns.CopyBox(parent, name, width)
    local okScroll, s = pcall(CreateFrame, "ScrollFrame", name .. "Scroll", parent, "UIPanelScrollFrameTemplate")
    if not okScroll then s = CreateFrame("ScrollFrame", name .. "Scroll", parent) end
    local b = CreateFrame("EditBox", name, s)
    b:SetMultiLine(true)
    b:SetAutoFocus(false)
    b:SetFontObject("ChatFontNormal")
    b:SetWidth(width)
    b:SetScript("OnTextChanged", function(self, userInput)
        if userInput and self.text then
            self:SetText(self.text)
            self:HighlightText()
        end
    end)
    b:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    b:SetScript("OnEscapePressed", function() parent:Hide() end)
    s:SetScrollChild(b)
    s:EnableMouse(true)
    s:SetScript("OnMouseDown", function() b:SetFocus() end)
    b.scroll = s
    function b:Fill(text)
        self.text = text
        self:SetText(text)
        self:SetFocus()
        self:HighlightText()
        if s.SetVerticalScroll then s:SetVerticalScroll(0) end
    end
    return b
end

-- The group's names as chips to pick one from, `chosen` ticked; pick(name) on a click (nil when
-- unticked). `chips` keeps them for the next time. Returns how many rows they take.
function ns.PersonChips(f, chips, list, chosen, x, y, width, pick)
    for _, c in ipairs(chips) do c:Hide() end
    local shown = {}
    for i, m in ipairs(list) do
        local c = chips[i]
        if not c then
            c = ns.Chip(f, "")
            c:SetScript("OnClick", function(self) pick(self:GetChecked() and self.who or nil) end)
            chips[i] = c
        end
        c.who = m.name
        c.label:SetText(ns.ClassName(m.unit, m.name, m.class))
        local w = c.label:GetStringWidth()
        if type(w) ~= "number" or w <= 0 then w = #m.name * 6 end
        c:SetSize(math.floor(w + 22.5), 24)
        c:SetChecked(chosen ~= nil and ns.NameKey(chosen) == m.key)
        c:Show()
        shown[i] = c
    end
    return #shown > 0 and ns.FlowChips(shown, f, x, y, width) or 0
end
