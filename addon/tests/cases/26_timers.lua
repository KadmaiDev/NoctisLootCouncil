-- How long rolls, bids and votes take, and the reminder (Timers.lua): the loot master's to set.
local SASH = wow.link(18000, "Sash of the Unseen", 4)
local SEREN = { "Seren", "Vale", rank = "Officer", class = "PRIEST", assist = true }
local ILSA = { "Ilsa", "Marrow", rank = "Raider", class = "WARLOCK" }
local VESPERA = { "Vespera", "Ashward", rank = "Raider", class = "WARLOCK" }

local function lootMaster()
    local ns = start()
    wow.raid({ SEREN, ILSA, VESPERA })
    wow.leader = true
    wow.type("/nlc councillors Seren Vale")
    return ns
end
local function said(text) assert(wow.said():find(text, 1, true), wow.said()) end
local function notSaid(text) assert(not wow.said():find(text, 1, true), wow.said()) end

test("timers: the defaults, and nothing saved for them", function()
    local ns = start()
    eq(ns.Timer("roll"), 30)
    eq(ns.Timer("bids"), 30)
    eq(ns.Timer("vote"), 300)
    eq(ns.Timer("warning"), 10)
    clearPrinted()
    wow.type("/nlc timers")
    assert(printed():find("Rolls: 30 seconds (the default); Council bids: 30 seconds (the default); Council vote: 5 minutes (the default); Reminder: 10 seconds (the default)", 1, true), printed())
    wow.type("/nlc timers roll 30")
    eq(ns.db.timers, nil)
end)

test("/nlc timers takes seconds, minutes and m:ss, keeps within bounds, and goes back to the default", function()
    local ns = start()
    for typed, seconds in pairs({ ["45"] = 45, ["45s"] = 45, ["45 seconds"] = 45, ["2m"] = 120, ["2 minutes"] = 120, ["1:30"] = 90 }) do
        wow.type("/nlc timers vote " .. typed)
        eq(ns.Timer("vote"), seconds, typed)
    end
    clearPrinted()
    wow.type("/nlc timers roll 500")
    eq(ns.Timer("roll"), 120)
    assert(printed():find("Rolls can be from 10 seconds to 2 minutes.", 1, true), printed())
    wow.type("/nlc timers warning off")
    eq(ns.Timer("warning"), 0)
    clearPrinted()
    wow.type("/nlc timers roll soon")
    eq(ns.Timer("roll"), 120)
    assert(printed():find("That isn't a time", 1, true), printed())
    wow.type("/nlc timers roll default")
    eq(ns.Timer("roll"), 30)
    wow.type("/nlc timers default")
    eq(ns.db.timers, nil)
end)

test("timers: a damaged save is kept within bounds", function()
    local ns = start({ timers = { roll = 9999, vote = "soon", bids = 1, nonsense = 5 } })
    eq(ns.Timer("roll"), 120)
    eq(ns.Timer("vote"), 300)
    eq(ns.Timer("bids"), 10)
end)

test("timers: a roll lasts as long as set, with the reminder, and a tie the same", function()
    local ns = lootMaster()
    wow.type("/nlc timers roll 60")
    wow.type("/nlc timers warning 15")
    wow.type("/nlc start " .. SASH)
    said("/roll 99 for off spec. 1 minute.")
    eq(wow.messages("S")[1][5], "60")
    eq(NoctisLootCouncilPopup.timer:GetText(), "1:00")
    wow.wait(40)
    notSaid("left to roll")
    wow.wait(5)
    said("15 seconds left to roll for " .. SASH)
    wow.roll("Ilsa Marrow", 80)
    wow.roll("Vespera Ashward", 80)
    assert(ns.CurrentRoll())
    wow.wait(15)
    said("Roll again, 1 minute.")
    eq(wow.messages("P")[1][4], "60")
    wow.wait(59)
    assert(ns.CurrentRoll())
    wow.wait(1)
    eq(ns.CurrentRoll(), nil)
end)

test("timers: the reminder off, or no time for one, says nothing", function()
    lootMaster()
    wow.type("/nlc timers warning off")
    wow.type("/nlc start " .. SASH)
    wow.wait(30)
    notSaid("left to roll")
    lootMaster()
    wow.type("/nlc timers roll 10")
    wow.type("/nlc start " .. SASH)
    wow.wait(10)
    notSaid("left to roll")
    said("Nobody rolled")
end)

test("timers: a council's bids and vote last as long as set, and its roll-off says how long", function()
    local ns = lootMaster()
    wow.type("/nlc timers bids 45")
    wow.type("/nlc timers vote 2:30")
    wow.type("/nlc timers roll 60")
    wow.type("/nlc start " .. SASH .. " council")
    said("/roll 99 for off spec. 45 seconds.")
    eq(wow.messages("S")[1][5], "45")
    wow.roll("Ilsa Marrow", 80)
    wow.roll("Vespera Ashward", 70)
    wow.wait(35)
    said("10 seconds left to bid on " .. SASH)
    wow.wait(10)
    said("Bids closed for " .. SASH .. ": 2 main spec. The council has 2:30 minutes.")
    eq(wow.messages("P")[1][4], "150")
    wow.wait(149)
    eq(ns.CouncilSession().phase, "vote")
    wow.wait(1)
    eq(ns.CouncilSession().phase, "rolloff")
    eq(wow.messages("P")[2][3], "rolloff")
    eq(wow.messages("P")[2][4], "60")
end)

test("timers: a council member's addon follows the loot master's times, not its own", function()
    local ns = start()
    wow.raid({ SEREN, ILSA, VESPERA })
    wow.type("/nlc timers bids 180")
    wow.message("Seren Vale", "RAID", "S", 301, 18000, "council", 20, "Seren Vale", "Seren Vale,Kadmai Moonwhisper", SASH, "k")
    local s = ns.CouncilSession()
    eq(s.ends - time(), 20)
    wow.message("Seren Vale", "RAID", "P", 301, "vote", 600, "ms")
    wow.wait(599)
    eq(ns.CouncilSession().phase, "vote")
    wow.message("Seren Vale", "RAID", "P", 301, "rolloff", 120, "ms")
    wow.wait(360) -- two ties, two minutes each
    eq(ns.CouncilSession().phase, "rolloff")
    wow.wait(120)
    eq(ns.CouncilSession().phase, "done")
end)

test("timers: the settings' tab steps each one, and the preview keeps to the defaults", function()
    local ns = start()
    wow.type("/nlc options timers")
    local function shown(text)
        for _, f in ipairs(wow.frames) do
            if f.GetText and f.kind == "FontString" and f:IsVisible() and f:GetText() == text then return f end
        end
    end
    assert(shown("Council vote") and shown("Reminder") and shown("5 minutes"))
    local less, more = {}, {}
    for _, f in ipairs(wow.frames) do
        if f.kind == "Button" and f:IsVisible() and f:GetText() == "-" then less[#less + 1] = f end
        if f.kind == "Button" and f:IsVisible() and f:GetText() == "+" then more[#more + 1] = f end
    end
    more[1]:Click()
    eq(ns.db.timers.roll, 35)
    assert(shown("35 seconds"))
    less[1]:Click()
    eq(ns.db.timers, nil)
    for _ = 1, 3 do less[4]:Click() end
    eq(ns.Timer("warning"), 0)
    assert(shown("Off"))
    wow.type("/nlc timers roll 90")
    assert(shown("90 seconds"), "typed while the window is open")
    ns.previewing = true
    eq(ns.Timer("roll"), 30)
    ns.previewing = nil
end)
