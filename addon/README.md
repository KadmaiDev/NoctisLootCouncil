# Noctis Loot Council

Loot rolls and loot council for raiding guilds on **World of Warcraft: Forever**. Type `/nlc` for the settings, `/nlc help` for the commands.

Version 1.0 ([changelog](CHANGELOG.md)): rolls have been used on the guild's raid nights since December 2026; the council is to be first used on 7 January. Install it from CurseForge, or unzip `NoctisLootCouncil-<version>.zip` from the repository's Releases into `<WoW>\_forever_\Interface\AddOns` (the folder must be named `NoctisLootCouncil`). What it does:

## The list of raid drops

Forever hides its raid loot from data miners at launch, so nobody knows the drops in advance. Noctis Loot Council keeps a list of every drop seen in a raid (rare quality and up), with the boss it came from and how many times it has dropped, and fills it in as you raid.

- **When an item drops for the first time**, whoever opens the loot window is told. New items are rolled; once the guild knows how big an upgrade it is, `/nlc council` makes it a council item from its next drop.
- **When it drops again**, they're told what was decided last time, with any note ("Priest priority").
- Drops are seen in the loot window, in "receives loot" chat lines and in group loot roll windows, so raiders without the loot window still fill in the list. A drop seen several ways counts once.
- The boss is learned from the first corpse or chest opened after a kill, so later kills are recognised from the corpse alone.
- Enchanting materials (a Nexus Crystal, a shard) are never listed: they're what disenchanting a drop gives, not a drop.

| Command | |
|---|---|
| `/nlc loot [text]` | list every raid drop seen, by boss (or only those whose name contains the text) |
| `/nlc council <item> [note]` | make it a council item |
| `/nlc roll <item> [note]` | make it a roll item |
| `/nlc undecided <item>` | neither |
| `/nlc note <item> [text]` | a note shown when it drops |
| `/nlc forget <item>` | remove it from the list |
| `/nlc quality [0-5]` | lowest quality recorded (3 = rare, the default; 4 = epic) |
| `/nlc dungeons on\|off` | record dungeon drops too, for trying it out |

`<item>` can be a shift-clicked item link, an item ID, or the item's name.

**Items can be decided before they drop for us.** Most loot will be known from other guilds' kills and the community's lists first, so `/nlc council`, `/nlc roll` and `/nlc note` also take a link or item ID of an item not in the list yet. It's added as "not seen in our raids yet", and when it first drops, the loot master is told the decision.

## Rolls

The loot master starts a roll with `/nlc start <item>` (or a button in the loot window). The raid is told in raid chat: `/roll` for main spec, `/roll 99` for off spec, 30 seconds, with a reminder 10 seconds before the end (both times can be changed: Settings, Timers). Raiders don't need the addon; those who have it get a pop-up whose **Main spec** and **Off spec** buttons roll for them. When time is up, the winner is announced and logged.

Who wins, by the guild's rules:

1. **Main spec** beats **second main spec** (a main-spec win already tonight), which beats **off spec**. When that puts a lower roll first, raid chat is told why.
2. Within those, **members beat trials**: a trial wins only if no member rolled the same kind of roll. Socials count as members.
3. Then the **highest roll**. A tie for first is rolled again by those tied.

Only each player's first roll counts. Main-spec wins count as "tonight's" for 12 hours, or until `/nlc newnight`. Second main spec is the guild's rule and on by default; `/nlc secondms off` turns it off on the loot master's addon (every main-spec roll then counts the same), `/nlc secondms on` puts it back. While it's on, a raider who has won a main-spec item tonight sees it on the roll pop-up, with a reminder that they can still roll main spec, after those who haven't won one (from the awards their addon has: everyone's since 0.1.8, when the loot master has the addon too).

Tiers are worked out when the time is up, from the loot log as it is then: a win shared by another loot master's addon, or one taken back, during the roll counts. Someone who has left the group by then isn't awarded it. If the game never says whether someone is a trial, they roll as a member, and the loot master is told if that decided it. While another leader or assistant has an item running, the addon won't start one, so the same rolls are never taken for two items.

**A mount, a pet, something for fun?** **Open roll** on a drop in the loot master's window (or `/nlc start <item> open`) is one straight roll: everyone types `/roll` (or presses **Roll** in the pop-up) and the highest wins. No main or off spec, no second main spec, no trials after members, and winning it doesn't count as a main-spec win tonight.

**Two of the same item?** Each has its own roll, unless you turn on Settings, Rolls, **Several of the same item** (or `/nlc copies on`): then one roll is for all that are left of a drop, and the top rolls win one each, in the order above. A tie is rolled again only if it's for the last one. For just once, add how many: `/nlc start <item> x2`. Council items still go one at a time.

**Nobody wants it?** Each drop in the loot master's window has a **Disenchant** button. The button over the drops says who disenchants and changes it: pick anyone in your group (pressing Disenchant with nobody set asks too, and `/nlc disenchanter First Last` does the same). Raid chat is told who it goes to, and the loot log (and Discord's #loot-log) shows it as disenchanted. It never counts as a win. The loot master still hands the item over.

| Command | |
|---|---|
| `/nlc start <item> [roll\|council\|open] [x2]` | start its roll, or the council for a council item; `open`: one straight roll, no main or off spec; `x2`: two of them in one roll, the top two win |
| `/nlc copies on\|off` | whether several of the same item go in one roll, the top rolls winning one each (off by default: a roll for each) |
| `/nlc stop` | end it now (or close the council's bids, or count its votes) |
| `/nlc cancel` | call it off |
| `/nlc wins` | tonight's main-spec wins |
| `/nlc newnight` | start a new raid night |
| `/nlc raidwarning on\|off` | whether each roll or council item you start is a raid warning, for a leader or assistant (off by default: raid chat) |
| `/nlc secondms on\|off` | the second main spec rule (on: the guild's rule) |
| `/nlc undo` | remove your last award (from Discord's #loot-log too, after the next upload) |
| `/nlc winner [item] <First Last\|nobody>[, ms\|os\|open\|disenchant]` | change who won an item (the last one awarded if you name none), and with it whose main-spec win it is; alone, it opens the loot log |
| `/nlc disenchanter [First Last\|none]` | who items nobody wants go to (the Disenchant button) |
| `/nlc raidcheck [First Last\|ready on\|ready any\|ready off]` | who is missing raid buffs, a flask or food, or needs a repair (or one raider's buffs with their numbers; or whether it opens on your ready checks, or anyone's) |
| `/nlc break <minutes>\|stop` | as the group's leader or an assistant, start a break for everyone, or end it |
| `/nlc break on\|off\|auto` | whether breaks show on your own screen (`auto`, the default: if you have no DBM, BigWigs or Fojji timer) |
| `/nlc masterlooter [me\|First Last\|off]` | as the group's leader, make someone master looter (`off`: group loot). The game has no menu for it; the button is over the drops in the loot master's window |
| `/nlc threshold [uncommon\|rare\|epic]` | as the group's leader, set the loot threshold: from which quality items go to the master looter. Its button is beside the master looter's |
| `/nlc trials [rank, rank]` | the guild ranks that are trials (default: any rank with "trial" in its name) |
| `/nlc popup on\|off` | the Main spec / Off spec / Pass pop-up |
| `/nlc timers [roll\|bids\|vote\|warning] [45\|3m\|2:30\|off\|default]` | how long rolls, council bids and the council's vote last on items you run, and how long before the end raid chat is reminded |
| `/nlc recommended [both\|wowhead\|icy\|none\|item]` | which recommended pieces you wear; who an item is recommended for; or whose guides are shown, if any (`/nlc bis` still works) |

## The raid's loot window

A small window for raiders, on by default: what the boss dropped, what's being rolled now with the time left, and who won it with what. It opens as soon as anyone with the addon looks at the body, so you see the drops before the loot master starts anything. Main spec, Off spec and Pass stay in the pop-up.

- **What's recommended for your spec is in gold, on top**, if you don't have it yet. Worn, in your bags or in your bank counts as having it, and for a tier token, having the piece your spec trades it for. The pop-up gets the gold frame too.
- **Which spec that goes by is yours to pick**: your talents' unless you tick others under Settings, Loot (or `/nlc spec holy, shadow`), for when you raid in one spec and collect for another. Each character has its own. The spec you pick is also the one the council sees with your bid.
- **Loot on several bodies.** Some bosses leave loot on more than one. Whoever opens a body, their addon tells the raid what's on it, so the window has it all, and so does the loot master's: "Seen by First Last only" is a drop on a body the loot master hasn't opened, and it can be rolled right away. Two of the same item on one body show as x2, however many people look.
- It never opens in a fight (it waits for the end), goes away at the next pull, and closes a minute after everything is handed out. Drag it where you want it; closed with its cross, it stays closed until something new drops. The loot master has their own window instead.
- Epics and better, and anything the loot master starts. It needs the loot master or another raider with the addon (1.9.0 or later) near the body; with a loot master on an older version, rolls still show. If the loot master doesn't use the addon at all, loot chat says who received what.
- Raiders from another guild see it all too, winners changed or taken back included; the loot log itself stays in the guild.

| Command | |
|---|---|
| `/nlc drops show` | open the window now |
| `/nlc drops on\|off` | whether it opens by itself (on by default) |
| `/nlc spec [name, name\|auto]` | which of your specs items are marked as recommended for (`auto`: your talents'); alone, which it is now |

## The council

Council items go to the loot council instead of a roll. A guild that councils everything turns on **Council for every item** (Settings, Council, or `/nlc councilall on`) on its loot masters' characters: every item they run then goes to the council unless it's marked as a roll item.

1. **Bids, 30 seconds** (or as long as the loot master sets). The pop-up asks Main spec / Off spec / Pass, with optional tags (Long-term upgrade, Big upgrade, Sidegrade, Situational) and a short note. The bid goes to the loot master and the council only, with what you wear in that slot (both rings, both trinkets), your gear score and how many recommended pieces you wear; the winner's tags and note go with the award (raid chat's addon messages, the loot log and Discord's #loot-log). Raiders without the addon bid by rolling, and the council's addons look at what they wear, if they're near enough to inspect. The loot master's addon confirms each bid it takes: one it doesn't confirm within 5 seconds becomes a roll while bids are open. The pop-up closes when bids do.
2. **The council votes**, up to 5 minutes (or as long as the loot master sets), one vote each, ticking at least one reason from the rules: class fit, biggest upgrade, less loot so far, reliability, effort. A council member who bid on the item sits it out. Votes are for main-spec bidders only (off-spec bidders are candidates only when nobody bid main spec). A vote shows as sent until the loot master's addon confirms it; if it doesn't within 5 seconds, you're told, so you can whisper your vote instead. The loot master can let everyone vote for several candidates (`/nlc multivote on`, off by default); the votes are then counted once everyone has voted and none has changed for 10 seconds.
3. **The most votes wins**, and the loot log says why: the votes and the reasons at least half of the winner's voters gave ("council vote, 3 of 4: biggest upgrade, less loot so far"), with the winner's bid tags and note. A split vote goes to a roll-off between the tied. One main-spec bid wins without a vote; only off-spec bids roll off; no bids, and the loot master disenchants it (the Disenchant button) or banks it. The loot master can also award it with a reason.

The council window shows what each candidate wears now, their gear score (the average item level of everything they wear), how many pieces recommended for their spec they have, whether the item is recommended for them, their earlier loot, tags, note and votes: how many, who from and why, as they come in, also before you've voted yourself. Only the council and the loot master see them.

**Who is on the council:** everyone in the raid with `[LC]` in their officer note (in any case, anywhere in the note: "Main: Kadmai [LC]" works). Officers set it once in the guild roster, and whoever runs the loot gets the same council, on any character, because the loot master's addon reads the notes when each council item starts. To rotate the raider seat, move the tag. Only officers can read officer notes, so this works when an officer runs the loot. `/nlc councillors First Last, ...` names a council for one character instead (each character has its own), until `/nlc councillors none`; with neither, the loot master decides alone. Only those in the group sit on the council for an item; the loot master is told who is missing.

| Command | |
|---|---|
| `/nlc councillors` | who is on the council now, from the officer notes or as set |
| `/nlc councillors First Last, First Last` | a council for this character instead of the officer notes (`none` goes back to them) |
| `/nlc who` | who in your raid has the addon, and which version |
| `/nlc councilall on\|off` | every item you run goes to the council unless it's marked as a roll item (off by default, each character's own) |
| `/nlc multivote on\|off` | whether the council may vote for more than one candidate, on items you run (off by default) |
| `/nlc gearscore on\|off` | whether the council sees gear scores, on items you run (on by default) |
| `/nlc reccount on\|off` | whether the council sees how many recommended pieces each candidate has, on items you run (on by default) |
| `/nlc award First Last, reason` | award the council item to a candidate |
| `/nlc councilwindow` | open the council window again |

## Recommended items

The addon knows what the class guides on Wowhead and on Icy Veins recommend, for all 28 specs (`Bis.lua`, made by `tools/bis.py`; the dates are in `/nlc recommended`). It says "Recommended for Mage (Fire, Frost)", whether a guide calls the item the best, the best in some fights or just below it: what's best changes with the fight, the rest of your gear and every patch. Only what's for gearing up before raids is kept apart. **An item that isn't marked can still be an upgrade for you**: the guides don't know what you wear. It marks those items for everyone who has it: on item tooltips, on the loot pop-up (in gold when it's for your own spec and you don't have it), on the loot master's drops, and in the council's window. Tier tokens count as the pieces they're traded for. It's advice, and as old as the guides: no roll or vote is decided by it. Your own spec is your talents' unless you pick others: see [The raid's loot window](#the-raids-loot-window).

**Whose guides is up to you**: Settings, Loot, Show recommended items (or `/nlc recommended`): None, Wowhead, Icy Veins or Both. It's both until you pick. With both, a guide is named when only that one recommends an item to a spec ("Recommended on Icy Veins for Hunter"); where they agree, neither is. The council window's own line has no room for that: point at the item there. Of Icy Veins' it's the full sets, for raids and for before them; its guides don't rank the rest. The council's count of recommended pieces goes by Wowhead's list for everyone, whatever they show, so one raider's can be compared with another's.

## Windows, export and Discord

- **Raid check** (its own entry in the game's AddOns list, **Noctis Raid Tools**, so you can turn it off and keep the loot addon; `/nlc raidcheck`, the button in the loot master's window, or by itself when you start a ready check): who is missing Fortitude, Mark of the Wild, Arcane Intellect, their blessings, a flask or elixir, or food, and who gives each buff; and who needs a repair (something broken). A buff is only listed when someone in the group can give it. Blessings go by what each paladin is assigned in PallyPower or Oathkeeper, and you need neither yourself; without assignments it asks for as many blessings as there are paladins. Point at a line to see everyone on it, one to a line (with which flask or elixirs each raider has, and for durability, the whole raid's). **Tell the raid** posts a line's names in raid chat, only when you click it. The game hides buffs from addons during fights, so it keeps showing how things were before the pull. Anyone offline, dead or too far away is listed as not checked, not as missing. Durability is something only a raider's own addons know: this one tells the raid yours when someone asks or a ready check starts (percent left and broken items, in the messages DBM and other addons already use, so they see it too), and shows what everyone's sent. Raiders with none of these addons are listed as not having answered.
- **Break timer** (part of Noctis Raid Tools too): a small timer on your screen while the raid is on a break, with when you're due back and who started it, and a sound a minute before the end and at the end. On by default if you have no DBM, BigWigs or Fojji break timer switched on, off if you do; change it under Settings, Windows (raiders: General), or with `/nlc break on` and `off`. It hears breaks started with DBM, BigWigs, FojjiCore or this addon, and stays away from any that your own DBM or BigWigs, or Fojji's break aura, is already showing you. Its cross closes it for that break; a `/reload` doesn't lose it. The leader or an assistant can start one with `/nlc break 10`: DBM, BigWigs and Fojji users see it as one of theirs, and raid chat says when to be back, when a minute is left and when it's over, for everyone else. A break started with DBM's or Fojji's own `/break` isn't said in raid chat. On your own, `/nlc break 1` shows what it looks like.
- **Change winner**: for an item that was passed on, or logged for the wrong raider. On a drop that's done in the loot master's window, or on any line of its Loot log tab: pick who gets it instead, and whether it counts as main spec, off spec, an open roll or a disenchant; Nobody takes it back, so it can be rolled for again. The main-spec win goes with the item, so the next rolls (one running already, too) are placed by the new winner. Raid chat is told, and so are the other officers' addons and, after the next upload, Discord. In a raid it's for the leader, assistants and the master looter; after it, for your own log. If you had already pasted the night into oxm.gg, correct it there as well.
- **Who is master looter**: the group's leader is asked in a small window when the group becomes a raid (themselves ticked already), and when loot is set to a master looter some other way, such as a script. Nobody else is asked, and nothing is set without a click. The same window sets the loot threshold (Uncommon, Rare or Epic and up go to the master looter), as soon as you click one.
- **The disenchanter for the night**: once a raid night, on entering the raid as loot master, a small window asks who disenchants the items nobody wants, with last time's disenchanter ticked already (one click keeps them), or someone else from the group, or nobody. Setting it another way that night counts as the answer; closing it leaves things as they were.
- **Settings**: `/nlc` (or `/nlc options`, the loot master's window's Settings button, or the game's Options, AddOns, Noctis Loot) opens a window with every setting and what it does, on tabs. **Council**: officer notes with `[LC]` (who has it, lit if they're in your group) or your own list, picked from your group or typed, and whether each may vote for one candidate or several, and what the council sees of the candidates' gear. **Rolls**: second main spec, the trial ranks (ticked from your guild's ranks) and the disenchanter. **Timers**: how long rolls, bids and votes last, and the reminder. **Loot**, for everyone: the pop-up, the raid's loot window, recommended items and which spec they're for. **Windows**: whether the loot master's window opens by itself, the raid check, the break timer, the size. **Recording**: the lowest quality noted, raids or dungeons too, the combat log. **Milestones**, for officers: on or off, told in chat, the sound, the levels. Each is the same as typing its command, which still works. Those tabs are for officers and whoever runs the loot (leader, assistant, master looter, while they are); everyone else has two: **Loot**, and **General** with the break timer, the window size, the combat log and auto-invite.
- **`/nlc show`** opens the loot master's window (in a raid its header says how many have the addon, "Addon: 14 of 20": they're the ones who get the pop-up): tonight's drops with their decision, a button to start each and one to disenchant it, the running roll with everyone's standing, the item list and the loot log. It opens by itself when the loot master loots a boss (`/nlc autoopen off` stops that).
- **`/nlc preview [raider|master|council|raidcheck|off]`** shows the windows on a sample raid, for when you want to see them without raiding: a raider's view (the raid's loot window filling up, then the pop-up for a roll item and a council item in gold as recommended for your spec, and a council item that isn't), the loot master's window with a night's drops and a roll running (every button works), or a council member's window while another loot master runs a council item, or the raid check with a few buffs missing. The sample raiders roll, bid and vote by themselves. Only on your own, outside a group: nothing is sent, raid chat lines are shown to you alone, and nothing is saved or uploaded. Closing its bar ends it.
- **`/nlc logging [on|off|auto]`** keeps the game's combat log running in raids, with Advanced Combat Logging, for Warcraft Logs and the Noctis bot's raid check. `auto`, the default, does it for officers only; `/nlc logging` says how things are. The files are in the game's `Logs` folder and can be large.
- **`/nlc export [all]`** puts tonight's awards (or all of them) in a box to copy, in RCLootCouncil's CSV format, for oxm.gg's RCLootCouncil import.
- **Decisions from Discord**: officers vote council or roll in Discord; the Noctis Loot companion app writes them into a small `NoctisLootDecisions` addon that this one reads at login, and uploads the saved loot log back.
- **`/nlc autoinvite on|off`** invites whoever whispers you "inv" or "invite", alone or in a sentence (whole words only). On for the character that turns it on, with a reminder at each login. `/nlc autoinvite words a, b` changes the words (`default` puts them back), `/nlc autoinvite guild` or `anyone` says from whom. It invites while you're on your own, lead the group, or assist in a raid; a full party is made a raid first. Nothing is whispered back. `/nlc autoinvite advertise` (or the settings' Post in guild chat) posts "Raid invites: whisper me inv" in guild chat and turns it on; `/nlc autoinvite message <text>` changes the line. If the game won't let the addon post, it says so and gives you the line to type. All of it is on the settings window's Invites tab.
- **Another loot council**: if EllesmereUI's Simple Loot Council is switched on in a Noctis raid (raiders would be asked twice about every drop), your chat says what to do, once a raid: the raid leader who switched it on, that `/slc off` turns it off; a raid leader who only has it installed, to say no when it asks whether to use it; raiders, to say no when it asks whether they'll take part. Nothing is said to raiders who only have it installed, or in another guild's raid.
- **`/nlc scale [50-300]`** sets the size of the windows. They have their own look (dark panels, flat buttons, the item's icon), the same whatever UI addon you run or none; only the lettering follows EllesmereUI's or ElvUI's font if you use one. They work with the Gamepad UI.

## For officers: level milestones

Off for everyone until an officer turns it on, and it only ever works on characters whose guild rank is an officer's (the game's officer permissions). On anyone else's character it does nothing at all, even if turned on.

| Command | |
|---|---|
| `/nlc milestones on` / `off` | read the guild roster every minute and note level-ups, which the companion app sends to the Noctis bot for its Discord congratulations (every character on this account) |
| `/nlc milestones` | what's been noted, and the settings below |
| `/nlc milestones tell on` / `off` | a line in your own chat window when someone reaches a milestone (only you see it) |
| `/nlc milestones sound on` / `off` | a sound when someone reaches a milestone, your cue to `/reload` so it reaches Discord (once per roster read, at your sound effects volume; turning it on plays it once) |
| `/nlc milestones levels 10, 20, 30` | the levels told about in game (`default`: 10 to 60) |
| `/nlc milestones scan` | read the roster now |
