-- The loot master is asked who disenchants tonight, once a raid night, with last time's ticked.

local VESPERA = { "Vespera", "Ashward", class = "MAGE" }
local BRAN = { "Bran", "Holloway", class = "WARLOCK" }

local function prompt() return NoctisLootCouncilDisenchanter end
local function asked() return prompt() ~= nil and prompt():IsShown() end
local function chip(name)
    for _, f in ipairs(wow.frames) do
        if f.kind == "CheckButton" and f.who == name and f:IsVisible() and f.parent == prompt() then return f end
    end
end

-- Logs in as the leader (the loot master without Master Loot), then joins a raid in a raid instance.
local function arrive(saved, members)
    local ns = start(saved)
    wow.leader = true
    wow.raid(members or { VESPERA, BRAN })
    wow.fire("GROUP_ROSTER_UPDATE")
    return ns
end

test("the loot master is asked on arriving, with last time's disenchanter ticked: one click keeps them", function()
    local ns = arrive({ disenchanter = "Vespera Ashward" })
    assert(not asked(), "a moment after arriving, once the names have loaded")
    wow.wait(3)
    assert(asked())
    assert(chip("Vespera Ashward"):GetChecked())
    assert(not chip("Bran Holloway"):GetChecked())
    assert(prompt().last:GetText():find("Last time: Vespera Ashward, ticked already.", 1, true))
    eq(prompt().ok:GetText(), "Keep Vespera Ashward")
    prompt().ok:Click()
    assert(not asked())
    eq(ns.db.disenchanter, "Vespera Ashward")
    assert(printed():find("Disenchanter tonight: Vespera Ashward.", 1, true), printed())
    -- Not again tonight: another loading screen, a change in the group.
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked())
    -- The next night, yes.
    wow.type("/nlc newnight")
    wow.wait(1)
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.wait(3)
    assert(asked())
end)

test("someone else picked, or nobody tonight", function()
    local ns = arrive({ disenchanter = "Vespera Ashward" })
    wow.wait(3)
    chip("Bran Holloway"):Click()
    assert(chip("Bran Holloway"):GetChecked() and not chip("Vespera Ashward"):GetChecked(), "one at a time")
    eq(prompt().ok:GetText(), "Bran Holloway disenchants")
    prompt().ok:Click()
    eq(ns.db.disenchanter, "Bran Holloway")
    ns.AskDisenchanter()
    prompt().none:Click()
    eq(ns.db.disenchanter, nil)
    assert(printed():find("No disenchanter tonight.", 1, true))
end)

test("last time's disenchanter not in the group: said, and someone is picked", function()
    local ns = arrive({ disenchanter = "Odo Fenwick" })
    wow.wait(3)
    assert(asked())
    assert(prompt().last:GetText():find("Last time: Odo Fenwick, who isn't in the group (yet).", 1, true))
    eq(prompt().ok:GetText(), "Pick someone")
    eq(prompt().ok:IsEnabled(), false)
    chip("Vespera Ashward"):Click()
    eq(prompt().ok:IsEnabled(), true)
    prompt().ok:Click()
    eq(ns.db.disenchanter, "Vespera Ashward")
end)

test("closing it leaves the disenchanter as it was, and it isn't asked again tonight", function()
    local ns = arrive({ disenchanter = "Vespera Ashward" })
    wow.wait(3)
    chip("Bran Holloway"):Click()
    prompt():Hide()
    eq(ns.db.disenchanter, "Vespera Ashward")
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.wait(5)
    assert(not asked())
end)

test("not asked: someone else is the loot master, outside a raid instance, set already tonight, or during a fight", function()
    -- Not the loot master.
    local ns = start()
    wow.raid({ VESPERA, BRAN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked())
    -- A raid group in a city.
    ns = start()
    wow.instance = { "Orgrimmar", "none", 0, "", 0, 0, false, 1 }
    wow.leader = true
    wow.raid({ VESPERA, BRAN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked())
    -- Entering the raid then: asked.
    wow.instance = { "Molten Core", "raid", 9, "40 Player", 40, 0, false, 409 }
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.wait(3)
    assert(asked())
    -- Set already tonight (the settings, the loot master's window or a command).
    ns = start()
    wow.type("/nlc disenchanter Bran Holloway")
    wow.leader = true
    wow.raid({ VESPERA, BRAN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked())
    -- During a fight: once it ends.
    ns = arrive()
    InCombatLockdown = function() return true end
    wow.wait(3)
    assert(not asked())
    InCombatLockdown = function() return false end
    wow.fire("PLAYER_REGEN_ENABLED")
    wow.wait(3)
    InCombatLockdown = nil
    assert(asked())
end)
