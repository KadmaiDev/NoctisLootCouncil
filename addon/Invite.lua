-- Auto-invite: someone whispers a word such as "inv" or "invite" (alone or in a sentence, "can
-- I get an inv pls") and gets a group invite. Off until /nlc autoinvite on, and on for that
-- character only (the one leading tonight), with a reminder at each login while it is. The
-- words are the account's (/nlc autoinvite words inv, invite); a word counts only whole, so
-- "inv" doesn't catch "inventory". From anyone, or guild members only. A full party becomes a
-- raid first; a full raid, or a group where we can't invite, is said in our own chat. Nothing is
-- whispered back.
local ADDON, ns = ...
if ns.disabled then return end
local L = ns.L

local type, ipairs, next, pcall, concat, time = type, ipairs, next, pcall, table.concat, time

local DEFAULT_WORDS = { "inv", "invite" }
local AGAIN = 10 -- seconds: the same person asking twice in a row gets one invite
local asked = {} -- [name key] = when they were last answered

local function Me() return ns.NameKey(ns.PlayerName()) end

-- A phrase as compared: lower case, words only, one space apart.
local function Words(text)
    local out = {}
    for w in text:lower():gmatch("[%w']+") do out[#out + 1] = w end
    return concat(out, " ")
end

function ns.InviteWords()
    local list = ns.db.inviteWords
    return type(list) == "table" and #list > 0 and list or DEFAULT_WORDS
end

function ns.AutoInviteOn()
    local key = Me()
    return key ~= nil and type(ns.db.autoInvite) == "table" and ns.db.autoInvite[key] == true
end

-- The word in this whisper that asks for an invite, if any.
function ns.InviteAsked(text)
    if not (ns.Plain(text) and type(text) == "string") then return nil end
    local said = " " .. Words(text) .. " "
    for _, word in ipairs(ns.InviteWords()) do
        if said:find(" " .. word .. " ", 1, true) then return word end
    end
end

-- In our guild, by the roster the client has (offline members included).
local function InGuild(name)
    if not (GetNumGuildMembers and GetGuildRosterInfo) then return false end
    local key = ns.NameKey(name)
    for i = 1, (GetNumGuildMembers() or 0) do
        local member = GetGuildRosterInfo(i)
        if ns.Plain(member) and type(member) == "string" and ns.NameKey(ns.CleanName and ns.CleanName(member) or member) == key then
            return true
        end
    end
    return false
end

local function AskRoster()
    if C_GuildInfo and C_GuildInfo.GuildRoster and IsInGuild and IsInGuild() then pcall(C_GuildInfo.GuildRoster) end
end

-- Whether we may invite into the group we're in: nobody yet, or as its leader (in a raid an
-- assistant too).
local function MayInvite()
    if not (IsInGroup and IsInGroup()) then return true end
    if UnitIsGroupLeader and UnitIsGroupLeader("player") then return true end
    return IsInRaid and IsInRaid() and UnitIsGroupAssistant and UnitIsGroupAssistant("player") or false
end

local function Invite(name)
    local invite = C_PartyInfo and C_PartyInfo.InviteUnit or InviteUnit
    return invite ~= nil and pcall(invite, name)
end

-- Those waiting for the party to become a raid: { sender, who, word, untilAt }. Looked at when the
-- group changes and every second; the game may take a while, or never do it.
local CONVERTING = 10 -- seconds
local waiting = {}

-- Invites them, or says why not. Everything is as it is now: someone who had to wait may have
-- got in meanwhile, or the group, or who may invite, changed.
local function Answer(sender, who, word)
    if ns.GroupMember(sender) then return end -- with us already
    if ns.db.inviteGuildOnly and not InGuild(sender) then
        ns.Say(L["%s whispered '%s', but isn't in the guild (auto-invite is for guild members only)."]:format(who, word))
        AskRoster() -- in case they've just joined
        return
    end
    if not MayInvite() then
        ns.Say(L["%s whispered '%s', but only the group's leader (or a raid assistant) can invite."]:format(who, word))
        return
    end
    local members = GetNumGroupMembers and GetNumGroupMembers() or 0
    local raid = IsInRaid and IsInRaid()
    if raid and members >= 40 then
        ns.Say(L["%s whispered '%s', but the raid is full."]:format(who, word))
        return
    end
    if not raid and members >= 5 then return true end -- a full party
    if Invite(sender) then
        ns.Say(L["Invited %s (whispered '%s')."]:format(who, word))
    else
        ns.Say(L["Couldn't invite %s."]:format(who))
    end
end

local function LookAgain()
    if #waiting == 0 then return end
    if not ns.AutoInviteOn() or not (IsInGroup and IsInGroup()) then -- turned off, or the group is gone
        waiting = {}
        return
    end
    if IsInRaid and IsInRaid() then
        local list = waiting
        waiting = {}
        for _, w in ipairs(list) do Answer(w.sender, w.who, w.word) end
        return
    end
    for i = #waiting, 1, -1 do
        local w = waiting[i]
        if time() >= w.untilAt then
            table.remove(waiting, i)
            ns.Say(L["%s whispered '%s', but the party is full and couldn't be made a raid."]:format(w.who, w.word))
        end
    end
end
ns.On("GROUP_ROSTER_UPDATE", LookAgain)

local function Whispered(text, sender)
    if not (ns.db and ns.AutoInviteOn()) then return end
    if not (ns.Plain(sender) and type(sender) == "string" and sender ~= "") then return end
    local word = ns.InviteAsked(text)
    if not word then return end
    local key = ns.NameKey(sender)
    if not key or key == Me() then return end
    local now = time()
    if asked[key] and now - asked[key] < AGAIN then return end
    asked[key] = now
    local who = ns.CleanName and ns.CleanName(sender) or sender
    if not Answer(sender, who, word) then return end
    -- A full party: a raid first, then the invite once the game has made it one.
    if #waiting == 0 then
        local convert = C_PartyInfo and C_PartyInfo.ConvertToRaid
        if not (convert and pcall(convert)) then
            ns.Say(L["%s whispered '%s', but the party is full and couldn't be made a raid."]:format(who, word))
            return
        end
        ns.Say(L["The party is full, so it's being made a raid."])
    end
    waiting[#waiting + 1] = { sender = sender, who = who, word = word, untilAt = now + CONVERTING }
    for i = 1, CONVERTING do C_Timer.After(i, LookAgain) end
end

---------------------------------------------------------------------------
-- The advert: a line in guild chat telling people to whisper the word. Sent only from a click
-- or a typed command (Forever blocks guild chat from a timer), and if the game blocks it all
-- the same, the player is told and given the line to type. Posting turns auto-invite on.
---------------------------------------------------------------------------
local postedAt, watching, lastText
local AGAIN_POST = 15 -- seconds: a second click straight after doesn't post twice

function ns.InviteAdvert()
    local text = ns.db.inviteAdvert
    if type(text) == "string" and text ~= "" then return text end
    return L["Raid invites: whisper me %s"]:format(ns.InviteWords()[1])
end

local function TurnOn()
    local key = Me()
    if not key or ns.AutoInviteOn() then return end
    ns.db.autoInvite = type(ns.db.autoInvite) == "table" and ns.db.autoInvite or {}
    ns.db.autoInvite[key] = true
    ns.Say(L["Auto-invite is on now, so those whispers get an invite."])
end

function ns.AdvertiseInvites()
    if not (IsInGuild and IsInGuild()) then
        ns.Say(L["You're not in a guild, so there's no guild chat to post in."])
        return false
    end
    local now = time()
    if postedAt and now - postedAt < AGAIN_POST then
        ns.Say(L["Posted in guild chat a moment ago."])
        return false
    end
    local text = ns.InviteAdvert()
    local send = C_ChatInfo and C_ChatInfo.SendChatMessage or SendChatMessage
    lastText, watching = text, true
    local ok = send ~= nil and pcall(send, text, "GUILD")
    if C_Timer and C_Timer.After then C_Timer.After(1, function() watching = nil end) end
    if not ok then
        watching = nil
        ns.Say(L["Couldn't post in guild chat; type it yourself: %s"]:format(text))
        return false
    end
    postedAt = now
    TurnOn()
    if ns.OptionsChanged then ns.OptionsChanged() end
    return true
end

-- A block is silent to the sender (the call returns fine), so it's caught here.
ns.On("ADDON_ACTION_BLOCKED", function(blocked)
    if not watching or blocked ~= ADDON then return end
    watching, postedAt = nil, nil
    ns.Say(L["The game didn't let the addon post in guild chat; type it yourself: %s"]:format(lastText or ns.InviteAdvert()))
end)

ns.On("CHAT_MSG_WHISPER", Whispered)

local function WordList()
    return concat(ns.InviteWords(), ", ")
end

local function Status()
    if not ns.AutoInviteOn() then
        return L["Auto-invite is off. /nlc autoinvite on: a whisper with %s in it gets an invite."]:format(WordList())
    end
    return (ns.db.inviteGuildOnly and L["Auto-invite is on for %s: a whisper with %s in it gets an invite, from guild members only."]
        or L["Auto-invite is on for %s: a whisper with %s in it gets an invite, from anyone."]):format(ns.PlayerName() or "?", WordList())
end
ns.AutoInviteStatus = Status

ns.Command("autoinvite", function(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    local word, rest = text:match("^(%S*)%s*(.-)$")
    word = word:lower()
    local key = Me()
    if word == "on" or word == "off" then
        if not key then return ns.Say(L["Your character's name hasn't loaded yet; try again in a moment."]) end
        ns.db.autoInvite = type(ns.db.autoInvite) == "table" and ns.db.autoInvite or {}
        ns.db.autoInvite[key] = word == "on" or nil
        if word == "off" then waiting = {} end -- nobody is invited later either
        if next(ns.db.autoInvite) == nil then ns.db.autoInvite = nil end
        if word == "on" and ns.db.inviteGuildOnly then AskRoster() end
    elseif word == "words" then
        local list, seen = {}, {}
        for part in rest:gmatch("[^,]+") do
            local phrase = Words(part)
            if phrase ~= "" and not seen[phrase] then
                seen[phrase] = true
                list[#list + 1] = phrase
            end
        end
        local default = #list == 0 or (#list == 1 and list[1] == "default")
        ns.db.inviteWords = not default and list or nil
    elseif word == "advertise" or word == "post" then
        ns.AdvertiseInvites()
        return
    elseif word == "message" then
        local text = rest:match("^%s*(.-)%s*$")
        ns.db.inviteAdvert = text ~= "" and text:lower() ~= "default" and text:sub(1, 200) or nil
        ns.Say(L["Guild chat advert: %s"]:format(ns.InviteAdvert()))
        if ns.OptionsChanged then ns.OptionsChanged() end
        return
    elseif word == "guild" or word == "anyone" then
        ns.db.inviteGuildOnly = word == "guild" or nil
        if word == "guild" then AskRoster() end
    elseif word ~= "" then
        return ns.Say(L["/nlc autoinvite on|off, words inv, invite (or default), guild|anyone, advertise, message <text> (or default)"])
    end
    ns.Say(Status())
    if ns.OptionsChanged then ns.OptionsChanged() end
end, L["on|off, words <a, b>, guild|anyone: invite whoever whispers one of the words; advertise posts it in guild chat, message <text> sets that line"])

-- A reminder at login while it's on, so it isn't left on by surprise.
ns.On("PLAYER_LOGIN", function()
    if ns.db and ns.AutoInviteOn() then
        ns.Say(Status() .. " " .. L["/nlc autoinvite off stops it."])
        if ns.db.inviteGuildOnly then AskRoster() end
    end
end)
