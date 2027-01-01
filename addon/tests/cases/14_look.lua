-- The windows' own look: drawn by the addon, so it's the same with any UI addon or none.

local HELM = wow.link(16866, "Helm of Might", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", leader = true }

local function popup() return NoctisLootCouncilPopup end

test("a window is our own frame: a title in capitals and a close button that closes it", function()
    start()
    wow.raid({ SEREN })
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    local f = popup()
    eq(f.title:GetText(), "NOCTIS LOOT")
    eq(f.what:GetText(), "Roll")
    assert(f:IsShown())
    f.CloseButton:Click()
    assert(not f:IsShown())
end)

test("the pop-up shows the item's icon, its slot and quality, and the time left as a clock and a bar", function()
    start()
    wow.raid({ SEREN })
    wow.equip[16866] = { "Armor", "Plate", "INVTYPE_HEAD" }
    INVTYPE_HEAD, ITEM_QUALITY4_DESC = "Head", "Epic"
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    local f = popup()
    eq(f.item:GetText(), wow.ns.ItemText(HELM))
    eq(f.icon.item, HELM)
    eq(f.sub:GetText(), "Head · Epic · Roll item")
    eq(f.timer:GetText(), "0:30")
    eq(f.bar.full:GetWidth(), 308)
    wow.wait(15)
    eq(f.timer:GetText(), "0:15")
    eq(f.bar.full:GetWidth(), 154)
    eq(f.info:GetText(), "Or type /roll (main spec) or /roll 99 (off spec).")
    -- The icon shows the item's tooltip, as its name does.
    f.icon:Run("OnEnter")
    assert(GameTooltip:IsShown())
    eq(GameTooltip.link, "item:16866::::::::60:::::::::")
    INVTYPE_HEAD, ITEM_QUALITY4_DESC = nil, nil
end)

test("what you wear in the slot is in the pop-up, with its tooltip", function()
    start()
    wow.raid({ SEREN })
    wow.equip[16866] = { "Armor", "Plate", "INVTYPE_HEAD" }
    wow.gear[1] = wow.link(12640, "Lionheart Helm", 4)
    wow.message("Seren Vale", "RAID", "S", 101, HELM, "roll", 30)
    local f = popup()
    assert(f.wearLabel:IsShown() and f.worn[1]:IsShown() and not f.worn[2]:IsShown())
    eq(f.worn[1].id, 12640)
    f.worn[1]:Run("OnEnter")
    eq(GameTooltip.link, "item:12640")
    -- A worn item the client hasn't loaded is its ID until it has, and what you ticked stays.
    wow.message("Seren Vale", "RAID", "E", 101)
    wow.gear[1] = "|cffa335ee|Hitem:12641::::::::60:::::::::|h[]|h|r"
    wow.message("Seren Vale", "RAID", "S", 103, 16866, "council", 30, "Seren Vale", "Seren Vale", HELM)
    eq(f.worn[1].text:GetText(), "item:12641")
    f.chips[1]:SetChecked(true)
    f.note:SetText("for my tank set")
    wow.itemLoads(12641, "Helm of the Unloaded", 4)
    eq(f.worn[1].text:GetText(), wow.ns.ItemText(wow.link(12641, "Helm of the Unloaded", 4)))
    assert(f.chips[1]:GetChecked())
    eq(f.note:GetText(), "for my tank set")
    -- Something that isn't worn anywhere: no line at all.
    wow.message("Seren Vale", "RAID", "E", 103)
    wow.message("Seren Vale", "RAID", "S", 102, wow.link(19999, "Odd Thing", 4), "roll", 30)
    assert(not f.wearLabel:IsShown() and not f.worn[1]:IsShown())
end)

test("item names are written without chat's square brackets; anything else is left alone", function()
    local ns = start()
    eq(ns.ItemText(HELM), "|cffa335ee|Hitem:16866::::::::60:::::::::|hHelm of Might|h|r")
    eq(ns.ItemText("item:873 [Staff of Jordan]"), "item:873 [Staff of Jordan]")
    eq(ns.ItemText(nil), nil)
    eq(ns.ItemQuality(HELM), 4)
    eq(ns.ItemQuality("|cnIQ3:|Hitem:274639::::::::60::::::::::|h[Thing]|h|r"), 3)
    eq(ns.ItemQuality(wow.SECRET), nil)
    eq(ns.Clock(75), "1:15")
    eq(ns.Clock(-3), "0:00")
end)

test("a tag is lit while it's ticked, and a button can be the one to press", function()
    local ns = start()
    local chip = ns.Chip(UIParent, "Big upgrade")
    eq(chip.label:GetText(), "Big upgrade")
    local idle = chip.fill.colour[1]
    chip:SetChecked(true)
    assert(chip:GetChecked() and chip.fill.colour[1] ~= idle, "lit")
    chip:SetChecked(false)
    eq(chip.fill.colour[1], idle)
    local pressed
    local b = ns.Button(UIParent, "Go", 60, function() pressed = true end)
    local plain = b.fill.colour[3]
    b:SetStyle("primary")
    assert(b.fill.colour[3] > plain, "the blue one")
    b:Click()
    assert(pressed)
    eq(b:GetText(), "Go")
end)
