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
    assert(says("it's being made a raid"), printed())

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

local function guildLines()
    local out = {}
    for _, s in ipairs(wow.sent) do if s[2] == "GUILD" then out[#out + 1] = s[1] end end
    return out
end

test("advert: posts 'whisper me inv' in guild chat and turns auto-invite on", function()
    local ns = start()
    clearPrinted()
    wow.type("/nlc autoinvite advertise")
    eq(guildLines()[1], "Raid invites: whisper me inv")
    assert(ns.AutoInviteOn(), "posting turns it on")
    assert(says("Auto-invite is on now"), printed())
    wow.type("/nlc autoinvite advertise")
    eq(#guildLines(), 1, "not twice straight after")
    assert(says("Posted in guild chat a moment ago."), printed())
    wow.whisper("Bran Holloway", "inv")
    eq(wow.invited[1], "Bran Holloway")

    -- Its own line; the default follows the first word.
    wow.type("/nlc autoinvite message Hyjal tonight 8pm! Whisper me inv")
    eq(ns.db.inviteAdvert, "Hyjal tonight 8pm! Whisper me inv")
    wow.wait(16)
    wow.type("/nlc autoinvite post")
    eq(guildLines()[2], "Hyjal tonight 8pm! Whisper me inv")
    wow.type("/nlc autoinvite message default")
    wow.type("/nlc autoinvite words raid inv")
    eq(ns.InviteAdvert(), "Raid invites: whisper me raid inv")
end)

test("advert: blocked by the game, or no guild: said, with the line to type", function()
    local ns = start()
    wow.type("/nlc autoinvite advertise")
    wow.fire("ADDON_ACTION_BLOCKED", "NoctisLootCouncil", "UNKNOWN()")
    assert(says("The game didn't let the addon post in guild chat; type it yourself: Raid invites: whisper me inv"), printed())
    clearPrinted()
    wow.type("/nlc autoinvite advertise")
    assert(not says("a moment ago"), "a blocked post can be tried again at once")
    -- Someone else's block later isn't ours.
    wow.wait(2)
    clearPrinted()
    wow.fire("ADDON_ACTION_BLOCKED", "NoctisLootCouncil", "UNKNOWN()")
    eq(printed(), "")

    wow.player.guild = nil
    clearPrinted()
    wow.wait(16)
    wow.type("/nlc autoinvite advertise")
    assert(says("You're not in a guild"), printed())
end)

test("advert: the Invites tab has the line and a button that posts it", function()
    local ns = start()
    wow.type("/nlc options invites")
    local f = NoctisLootCouncilOptions
    local post
    for _, b in ipairs(wow.frames) do
        if b.kind == "Button" and b.text == "Post in guild chat" and b:IsVisible() then post = b end
    end
    assert(post, "the button")
    post:Click()
    eq(guildLines()[1], "Raid invites: whisper me inv")
    assert(ns.AutoInviteOn())
end)

test("advert box: what's typed is kept on leaving it, changing tab or closing; Escape undoes", function()
    local ns = start()
    wow.type("/nlc options invites")
    local box = NoctisLootCouncilOptionsInviteAdvert
    local function tab(text)
        for _, b in ipairs(wow.frames) do
            if b.kind == "Button" and b.text == text and b:IsVisible() then return b end
        end
    end
    -- Typed, no Enter, then another tab and back: the owner's report.
    box:SetFocus()
    box:SetText("Onyxia tonight, whisper me inv")
    tab("Rolls"):Click()
    eq(ns.db.inviteAdvert, "Onyxia tonight, whisper me inv", "saved on changing tab")
    tab("Invites"):Click()
    eq(box:GetText(), "Onyxia tonight, whisper me inv", "still there on coming back")

    -- Escape puts back what was saved.
    box:SetFocus()
    box:SetText("something else")
    box:Run("OnEscapePressed")
    eq(ns.db.inviteAdvert, "Onyxia tonight, whisper me inv")
    eq(box:GetText(), "Onyxia tonight, whisper me inv")

    -- Closing the window keeps it too.
    box:SetFocus()
    box:SetText("Hyjal at 8, whisper me inv")
    NoctisLootCouncilOptions:Hide()
    eq(ns.db.inviteAdvert, "Hyjal at 8, whisper me inv", "saved on closing")

    -- Post sends what's in the box, typed or not.
    wow.type("/nlc options invites")
    box:SetFocus()
    box:SetText("Barrow Deeps now, whisper me inv")
    tab("Post in guild chat"):Click()
    eq(guildLines()[1], "Barrow Deeps now, whisper me inv")
    eq(ns.db.inviteAdvert, "Barrow Deeps now, whisper me inv")

    -- Words: leaving the box saves; untouched, nothing changes.
    local words = NoctisLootCouncilOptionsInviteWords
    words:SetFocus()
    words:SetText("inv, raid inv")
    words:ClearFocus()
    eq(table.concat(ns.InviteWords(), ", "), "inv, raid inv")
    words:SetFocus()
    words:ClearFocus()
    eq(table.concat(ns.InviteWords(), ", "), "inv, raid inv", "no change")
end)

local function fullParty()
    on()
    wow.leader, wow.inRaid = true, false
    wow.group = { wow.player, { "A", "One" }, { "B", "Two" }, { "C", "Three" }, { "D", "Four" } }
    clearPrinted()
end

test("auto-invite: turned off while the party becomes a raid, nobody is invited", function()
    fullParty()
    wow.whisper("Seren Vale", "inv")
    wow.type("/nlc autoinvite off")
    wow.wait(12)
    eq(#wow.invited, 0)
end)

test("auto-invite: a raid that's slow to come still invites everyone waiting, once; one that never comes is told", function()
    fullParty()
    wow.convertTakes = 4
    wow.whisper("Seren Vale", "inv")
    wow.whisper("Doran Pike", "inv")
    eq(wow.converted, 1, "asked for once")
    wow.wait(3)
    eq(#wow.invited, 0)
    wow.wait(9)
    eq(#wow.invited, 2)

    fullParty()
    wow.convertTakes = false
    wow.whisper("Seren Vale", "inv")
    wow.wait(12)
    eq(#wow.invited, 0)
    assert(says("couldn't be made a raid"), printed())
end)

test("auto-invite: leadership passed on while the party becomes a raid: said, not invited", function()
    fullParty()
    wow.whisper("Seren Vale", "inv")
    wow.leader = false
    wow.wait(2)
    eq(#wow.invited, 0)
    assert(says("only the group's leader"), printed())
end)

test("advert: Post with a new word still in the box posts the new word", function()
    local ns = start()
    wow.type("/nlc options invites")
    local post
    for _, b in ipairs(wow.frames) do
        if b.kind == "Button" and b.text == "Post in guild chat" and b:IsVisible() then post = b end
    end
    NoctisLootCouncilOptionsInviteWords:SetFocus()
    NoctisLootCouncilOptionsInviteWords:SetText("hyjal")
    post:Click()
    eq(guildLines()[1], "Raid invites: whisper me hyjal")
    eq(ns.InviteAsked("hyjal pls"), "hyjal")
    eq(ns.db.inviteAdvert, nil, "the default line isn't kept as their own")
end)

test("settings: a redraw while typing keeps the text, the keyboard and what was saved", function()
    local ns = start()
    wow.type("/nlc options invites")
    local box = NoctisLootCouncilOptionsInviteWords
    box:SetFocus()
    box:SetText("hyj")
    ns.OptionsChanged() -- the group or the guild roster changed
    eq(box:GetText(), "hyj")
    assert(box:HasFocus(), "still typing")
    assert(box:IsVisible())
    eq(ns.db.inviteWords, nil, "nothing half typed is saved")
    box:SetText("hyjal")
    box:Run("OnEnterPressed")
    eq(ns.db.inviteWords[1], "hyjal")
end)
