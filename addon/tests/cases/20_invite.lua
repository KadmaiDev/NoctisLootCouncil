-- Auto-invite: a whisper with "inv" or "invite" in it gets a group invite, once it's on.

local VESPERA = { "Vespera", "Ashward", class = "MAGE" }

local function says(text) return printed():find(text, 1, true) ~= nil end

local function on(saved)
    local ns = start(saved)
    wow.type("/nlc autoinvite on")
    clearPrinted()
    return ns
end

test("auto-invite: off until turned on, then 'inv' or 'invite' anywhere in a whisper invites", function()
    local ns = start()
    wow.whisper("Bran Holloway", "inv")
    eq(#wow.invited, 0, "off by default")

    wow.type("/nlc autoinvite on")
    assert(says("Auto-invite is on for Kadmai Moonwhisper: a whisper with inv, invite in it gets an invite, from anyone."), printed())
    eq(ns.db.autoInvite["kadmai moonwhisper"], true, "on for this character")
    wow.whisper("Bran Holloway", "inv")
    eq(wow.invited[1], "Bran Holloway")
    assert(says("Invited Bran Holloway (whispered 'inv')."), printed())
    wow.whisper("Seren Vale", "hey can I get an INVITE please?")
    eq(wow.invited[2], "Seren Vale")
    wow.whisper("Doran Pike", "inv?")
    eq(wow.invited[3], "Doran Pike")
    -- Only the whole word: these ask for nothing.
    for _, text in ipairs({ "my inventory is full", "invited you to the guild?", "hello", "" }) do
        wow.whisper("Ilsa Marrow", text)
    end
    eq(#wow.invited, 3)
end)

test("auto-invite: once for someone asking twice, not ourselves, not someone with us already", function()
    on()
    wow.whisper("Bran Holloway", "inv")
    wow.whisper("Bran Holloway", "inv pls")
    eq(#wow.invited, 1, "asked twice in a row")
    wow.wait(11)
    wow.whisper("Bran Holloway", "inv")
    eq(#wow.invited, 2, "asked again later: the first invite may have been missed")
    wow.whisper("Kadmai Moonwhisper", "inv")
    eq(#wow.invited, 2, "ourselves")
    wow.leader = true
    wow.raid({ VESPERA })
    wow.whisper("Vespera Ashward", "inv")
    eq(#wow.invited, 2, "already in the group")
end)

test("auto-invite: the words are the account's to change; per character on", function()
    local ns = on()
    wow.type("/nlc autoinvite words raid inv, 123, Raid Inv")
    eq(#ns.db.inviteWords, 2, "the same phrase once")
    wow.whisper("Bran Holloway", "inv")
    eq(#wow.invited, 0, "inv on its own isn't a word now")
    wow.whisper("Bran Holloway", "Raid inv please")
    eq(wow.invited[1], "Bran Holloway")
    wow.whisper("Seren Vale", "123")
    eq(wow.invited[2], "Seren Vale")
    wow.type("/nlc autoinvite words default")
    eq(ns.db.inviteWords, nil)

    -- Another character on the account: off for it until it turns it on.
    local saved = ns.db
    local alt = start(saved)
    wow.player = { "Vespera", "Ashward", guild = "Noctis", rank = "Officer", class = "MAGE" } -- the load sets Kadmai
    clearPrinted()
    assert(not alt.AutoInviteOn())
    wow.whisper("Bran Holloway", "inv")
    eq(#wow.invited, 0)
end)

test("auto-invite: a reminder at login while it's on; off stops it", function()
    local ns = on()
    local saved = ns.db
    start(saved)
    assert(says("Auto-invite is on for Kadmai Moonwhisper"), printed())
    assert(says("/nlc autoinvite off stops it."), printed())
    wow.type("/nlc autoinvite off")
    assert(says("Auto-invite is off."), printed())
    eq(saved.autoInvite, nil)
    wow.whisper("Bran Holloway", "inv")
    eq(#wow.invited, 0)
end)

test("auto-invite: guild members only, when set", function()
    local ns = on()
    wow.roster = { { name = "Bran Holloway", online = true } }
    wow.type("/nlc autoinvite guild")
    eq(ns.db.inviteGuildOnly, true)
    assert(says("from guild members only"), printed())
    wow.whisper("Bran Holloway", "inv")
    eq(wow.invited[1], "Bran Holloway")
    wow.whisper("Some Stranger", "inv")
    eq(#wow.invited, 1)
    assert(says("Some Stranger whispered 'inv', but isn't in the guild"), printed())
    wow.type("/nlc autoinvite anyone")
    wow.wait(11)
    wow.whisper("Some Stranger", "inv")
    eq(wow.invited[2], "Some Stranger")
end)

test("auto-invite: only as the group's leader or a raid assistant; a full party becomes a raid", function()
    on()
    -- In someone else's party, not leading.
    wow.group = { wow.player, { "Ilsa", "Marrow", leader = true } }
    wow.whisper("Bran Holloway", "inv")
    eq(#wow.invited, 0)
    assert(says("only the group's leader (or a raid assistant) can invite"), printed())
    -- An assistant in a raid may.
    wow.raid({ { "Ilsa", "Marrow", leader = true } })
    wow.player.assist = true
    wow.wait(11)
    wow.whisper("Bran Holloway", "inv")
    eq(wow.invited[1], "Bran Holloway")
    wow.player.assist = nil

    -- Leading a full party: it's made a raid, then the invite goes.
    wow.leader, wow.inRaid = true, false
    wow.group = { wow.player, { "A", "One" }, { "B", "Two" }, { "C", "Three" }, { "D", "Four" } }
    clearPrinted()
    wow.whisper("Seren Vale", "inv")
    eq(wow.converted, 1)
    eq(#wow.invited, 1, "the invite waits for the raid")
    wow.wait(1)
    eq(wow.invited[2], "Seren Vale")
    assert(says("it's a raid now"), printed())

    -- A full raid.
    local forty = {}
    for i = 1, 39 do forty[i] = { "Raider", "No" .. i } end
    wow.raid(forty)
    wow.whisper("Doran Pike", "inv")
    eq(#wow.invited, 2)
    assert(says("the raid is full"), printed())
end)

test("auto-invite: a whisper the game keeps secret is left alone", function()
    on()
    wow.whisper("Bran Holloway", wow.SECRET)
    wow.whisper(wow.SECRET, "inv")
    eq(#wow.invited, 0)
end)
