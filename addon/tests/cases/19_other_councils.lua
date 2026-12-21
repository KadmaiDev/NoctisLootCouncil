-- Simple Loot Council (EllesmereUI's) switched on in a Noctis raid: the player is told, once a
-- raid, what to do about it.

local VESPERA = { "Vespera", "Ashward", class = "MAGE" }
local BRAN = { "Bran", "Holloway", class = "WARLOCK" }

-- Its global as the game would have it: switched on (on), the player its loot master (leads),
-- taking part (joined), passing rolls (funnel). Its callbacks are kept to fire them.
local function other(state)
    local fired = {}
    local slc = {
        Loot = { handling = state.on or nil, funnelArmed = state.funnel or nil },
        PlayerIsMasterLooter = function() return state.leads == true end,
        Callbacks = { Register = function(self, event, fn) fired[event] = fn end },
        fired = fired,
    }
    function slc.Loot:GetDecision() return state.joined end
    return slc
end

local function arrive(slc, opts)
    opts = opts or {}
    local ns = start()
    SimpleLootCouncil = slc
    wow.fire("PLAYER_LOGIN") -- its callbacks are there by now
    wow.leader = opts.leader or false
    local leader = opts.leaderGuild ~= nil and { "Ilsa", "Marrow", guild = opts.leaderGuild, leader = true }
        or (not opts.leader and { "Ilsa", "Marrow", leader = true }) or nil
    local members = { VESPERA, BRAN }
    if leader then members[#members + 1] = leader end
    wow.raid(members)
    clearPrinted()
    wow.fire("GROUP_ROSTER_UPDATE")
    return ns
end

local function says(text) return printed():find(text, 1, true) ~= nil end

test("another council: its loot master is told how to switch it off, once a raid", function()
    local slc = other({ on = true, leads = true })
    arrive(slc, { leader = true })
    assert(not says("Simple Loot Council"), "a moment after arriving, once it has asked")
    wow.wait(4)
    assert(says("switched on for this raid, by you"), printed())
    assert(says("/slc off switches it off"), printed())
    clearPrinted()
    wow.fire("READY_CHECK", "Kadmai Moonwhisper", 30)
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(not says("Simple Loot Council"), "once a raid: " .. printed())
    -- Leaving the raid and coming back is another raid.
    wow.group, wow.inRaid = {}, false
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.raid({ VESPERA, BRAN })
    wow.fire("GROUP_ROSTER_UPDATE")
    wow.wait(5)
    assert(says("by you"), printed())
end)

test("another council: the raid leader with it only installed is told to say no when asked", function()
    arrive(other({ leads = true }), { leader = true })
    wow.wait(4)
    assert(says("You have Simple Loot Council turned on in your AddOns"), printed())
    assert(says("say no"), printed())
end)

test("another council: raiders hear when it's switched on, and what it does if they joined", function()
    local slc = other({})
    arrive(slc)
    wow.wait(5)
    eq(printed(), "", "installed but asleep: nothing to say")
    -- Its loot master switches it on: its own callback says so.
    slc.Loot.handling = true
    slc.fired.HandlingChanged(true)
    wow.wait(4)
    assert(says("has been switched on in this raid"), printed())
    assert(says("if it asks whether you'll take part, say no"), printed())

    local joined = other({ on = true, joined = true, funnel = true })
    arrive(joined)
    wow.wait(4)
    assert(says("you said you'd take part, so it passes your loot rolls"), printed())
    assert(says("ask the raid leader to type /slc off"), printed())
end)

test("another council: not a word without it, in another guild's raid, or in the preview", function()
    arrive(nil)
    wow.wait(5)
    eq(printed(), "", "not installed")

    arrive(other({ on = true }), { leaderGuild = "Some Other Guild" })
    wow.wait(5)
    eq(printed(), "", "another guild's raid uses it as it likes")

    local ns = arrive(other({ on = true }))
    ns.previewing = true
    wow.wait(5)
    ns.previewing = nil
    eq(printed(), "", "the preview")
end)

test("another council: a change on its side only silences this", function()
    local slc = other({ on = true })
    slc.PlayerIsMasterLooter = function() error("changed") end
    slc.Loot.GetDecision = "not a function"
    arrive(slc)
    wow.wait(4)
    assert(says("has been switched on in this raid"), printed())
    arrive({ Loot = "not a table" })
    wow.wait(5)
    eq(printed(), "")
end)
