-- The leader is asked who is master looter: when the group becomes a raid, and when loot is set
-- to a master looter by something else.

local VESPERA = { "Vespera", "Ashward", class = "MAGE" }
local BRAN = { "Bran", "Holloway", class = "WARLOCK" }

local function prompt() return NoctisLootCouncilMasterLooter end
local function asked() return prompt() ~= nil and prompt():IsShown() end
local function chip(name)
    for _, f in ipairs(wow.frames) do
        if f.kind == "CheckButton" and f.who == name and f:IsVisible() and f.parent == prompt() then return f end
    end
end

-- Leading (or not) a party, well after logging in.
local function party(leader)
    local ns = start()
    wow.leader = leader
    wow.raid({ VESPERA, BRAN })
    wow.inRaid = false
    wow.fire("PLAYER_ENTERING_WORLD", true, false)
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(11)
    assert(not asked())
    return ns
end
local function convert()
    wow.inRaid = true
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(1)
end

test("the leader making the party a raid is asked who is master looter, themselves ticked", function()
    party(true)
    convert()
    assert(asked())
    eq(prompt().ask:GetText(), "Your group is a raid now. Who is master looter?")
    assert(chip("Kadmai Moonwhisper"):GetChecked())
    eq(#wow.lootAsked, 0, "nothing without a click")
    chip("Vespera Ashward"):Click()
    eq(prompt().ok:GetText(), "Set Vespera Ashward")
    prompt().ok:Click()
    assert(not asked())
    eq(wow.lootAsked[1][2], "Vespera Ashward")
    wow.wait(5)
    assert(printed():find("Master looter: Vespera Ashward.", 1, true), printed())
    assert(not asked(), "our own change isn't asked about")
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked(), "nor every time someone joins")
end)

test("loot left as it is: nothing set, and not asked again in that raid", function()
    party(true)
    convert()
    eq(prompt().none:GetText(), "Leave loot as it is")
    prompt().none:Click()
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked())
    eq(#wow.lootAsked, 0)
end)

test("loot set to a master looter by a script: the leader is asked who, with the one set ticked", function()
    party(true)
    convert()
    prompt().none:Click()
    wow.wait(10)
    wow.masterLooter = { raid = 2 }
    wow.fire("PARTY_LOOT_METHOD_CHANGED")
    wow.wait(1)
    assert(asked())
    eq(prompt().ask:GetText(), "Loot is set to a master looter. Who should it be?")
    assert(chip("Vespera Ashward"):GetChecked())
    eq(prompt().ok:GetText(), "Keep Vespera Ashward")
    prompt().ok:Click()
    eq(#wow.lootAsked, 0, "it's them already")
    assert(not asked())
end)

test("nobody but the leader is asked, and the question goes when the lead does", function()
    party(false)
    convert()
    wow.masterLooter = { raid = 2 }
    wow.fire("PARTY_LOOT_METHOD_CHANGED")
    wow.wait(5)
    assert(not asked())

    party(true)
    convert()
    assert(asked())
    wow.leader = false
    wow.fire("PARTY_LEADER_CHANGED")
    assert(not asked())
end)

test("logging in or reloading as a raid's leader asks nothing", function()
    start()
    wow.leader = true
    wow.fire("PLAYER_ENTERING_WORLD", false, true)
    wow.raid({ VESPERA, BRAN }) -- the game tells of the raid a moment later
    wow.masterLooter = { raid = 1 }
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.fire("PARTY_LOOT_METHOD_CHANGED")
    wow.wait(20)
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not asked())
end)

test("made a raid during a fight: asked once it's over", function()
    party(true)
    InCombatLockdown = function() return true end
    convert()
    assert(not asked())
    InCombatLockdown = nil
    wow.fire("PLAYER_REGEN_ENABLED")
    assert(asked())
end)

test("made a raid inside the raid: one question at a time, then who disenchants", function()
    local ns = party(true)
    local real = GetInstanceInfo
    GetInstanceInfo = function() return "Hyjal Summit", "raid" end
    convert()
    wow.wait(5)
    assert(asked())
    assert(not (NoctisLootCouncilDisenchanter and NoctisLootCouncilDisenchanter:IsShown()))
    prompt().ok:Click() -- ourselves
    wow.wait(4)
    assert(NoctisLootCouncilDisenchanter:IsShown())
    assert(ns.IsLootMaster())
    GetInstanceInfo = real
end)

test("back to group loot is only said when it is: not on free for all, an unreadable answer or a group that's gone", function()
    local function off(change)
        party(true)
        convert()
        prompt().none:Click()
        change()
        clearPrinted()
        wow.type("/nlc masterlooter off")
        wow.wait(3)
        return printed()
    end
    local said, script = "Back to group loot.", "/run C_PartyInfo.SetLootMethod(Enum.LootMethod.Group)"
    local text = off(function() end)
    assert(text:find(said, 1, true), text)
    eq(C_PartyInfo.GetLootMethod(), Enum.LootMethod.Group)
    text = off(function() wow.lootRefused = true end)
    eq(C_PartyInfo.GetLootMethod(), Enum.LootMethod.Freeforall)
    assert(not text:find(said, 1, true) and text:find(script, 1, true), text)
    text = off(function() wow.lootUnreadable = true end)
    assert(not text:find(said, 1, true) and text:find("check it before you pull", 1, true), text)

    party(true)
    convert()
    prompt().none:Click()
    clearPrinted()
    wow.type("/nlc masterlooter off")
    wow.group = {}
    wow.inRaid = false
    wow.wait(3)
    assert(not printed():find("loot", 1, true), printed())
end)

local function quality(name)
    for _, f in ipairs(wow.frames) do
        if f.kind == "CheckButton" and f.parent == prompt() and f:IsVisible() and plain(f.label:GetText()) == name then return f end
    end
end

test("the question also has the loot threshold, set by its own click", function()
    party(true)
    convert()
    assert(quality("Uncommon"):GetChecked() and not quality("Epic"):GetChecked())
    clearPrinted()
    quality("Epic"):Click()
    eq(#wow.thresholdAsked, 1)
    eq(wow.thresholdAsked[1], 4)
    eq(#wow.lootAsked, 0)
    assert(asked(), "still asking who")
    assert(quality("Epic"):GetChecked() and not quality("Uncommon"):GetChecked())
    wow.wait(2)
    assert(quality("Epic"):GetChecked())
    assert(plain(printed()):find("Loot threshold: Epic and up.", 1, true), printed())
    prompt().ok:Click()
    wow.wait(5)
    eq(wow.lootAsked[1][2], "Kadmai Moonwhisper")
    eq(#wow.thresholdAsked, 1)
    eq(GetLootThreshold(), 4)
end)

test("a threshold the game refuses goes back to what it is, with the script to type", function()
    party(true)
    convert()
    wow.lootRefused = true
    clearPrinted()
    quality("Rare"):Click()
    wow.wait(2)
    assert(quality("Uncommon"):GetChecked() and not quality("Rare"):GetChecked())
    assert(plain(printed()):find("it's Uncommon). Try it in chat: /run SetLootThreshold(3)", 1, true), printed())
end)

test("/nlc threshold: says it, sets it by name, colour or number, and only for the leader", function()
    party(true)
    clearPrinted()
    wow.type("/nlc threshold")
    assert(plain(printed()):find("Loot threshold: Uncommon and up.", 1, true), printed())
    wow.type("/nlc threshold Epic")
    wow.type("/nlc threshold blue") -- changed our mind: only the last one is told
    clearPrinted()
    wow.wait(3)
    eq(GetLootThreshold(), 3)
    local text = plain(printed())
    assert(text:find("Loot threshold: Rare and up.", 1, true) and not text:find("Epic", 1, true), text)
    wow.type("/nlc threshold 3")
    eq(#wow.thresholdAsked, 2, "it's that already")
    wow.type("/nlc threshold 4")
    eq(wow.thresholdAsked[3], 4)
    wow.wait(3)
    clearPrinted()
    wow.type("/nlc threshold legendary")
    assert(printed():find("Type /nlc threshold uncommon, rare or epic.", 1, true), printed())
    wow.leader = false
    wow.type("/nlc threshold rare")
    assert(printed():find("Only the group's leader can set the loot threshold.", 1, true), printed())
    eq(#wow.thresholdAsked, 3)
    wow.lootUnreadable = true
    wow.type("/nlc threshold")
    assert(printed():find("The game doesn't say what the loot threshold is.", 1, true), printed())
end)

test("a client without the threshold's functions: no chips, no button, and the command says so", function()
    local get, set = GetLootThreshold, SetLootThreshold
    party(true)
    GetLootThreshold, SetLootThreshold = nil, nil
    convert()
    assert(asked() and not quality("Epic") and not prompt().from:IsShown())
    wow.type("/nlc threshold epic")
    assert(printed():find("doesn't let addons set the loot threshold", 1, true), printed())
    GetLootThreshold, SetLootThreshold = get, set
end)
