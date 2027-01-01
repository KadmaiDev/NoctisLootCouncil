# Changelog

## Noctis Loot Council 1.10.0

- **"Recommended for" instead of "best in slot".** What's best changes with the fight, the rest of your gear and every patch, and nobody should pass on an upgrade because it isn't "BiS". Tooltips, the pop-up and the loot windows now say "Recommended for Mage (Fire, Frost)", with no "best in some fights" or "just below the best": if a guide names it for your spec, it's recommended. "Recommended before raids" is still said apart.
- **Gold is for every recommended item you don't have yet**, marked "YOUR SPEC". An item that isn't marked can still be an upgrade for you: the guides don't know what you wear.
- **The BIS button on council bids is now "Long-term upgrade"**: tick it if you'd keep the item for a long time.
- The council's count is of recommended pieces, by Wowhead's list for everyone as before. The column is called GUIDE, and can still be turned off. Raiders on 1.5 to 1.9 count another way, so they're inspected for it.
- `/nlc recommended` and `/nlc reccount` are the new names of `/nlc bis` and `/nlc biscount`. The old ones still work, and what you've picked is kept.

## Noctis Loot Council 1.9.0

- **A loot window for the whole raid.** As soon as someone with the addon looks at a boss's body, everyone with the addon sees what dropped. The same small window then shows what's being rolled, with the time left, and who won it with what. On by default. It stays out of fights, closes a minute after everything is handed out, and stays where you drag it. Settings, Loot, or `/nlc drops off`, turns it off; `/nlc drops show` opens it any time. The Main spec / Off spec / Pass pop-up is as before.
- **Your best in slot is in gold**, at the top of that window and around the pop-up, if you don't have it yet. Worn, in your bags or in your bank counts as having it; for a tier token, having the piece your spec trades it for.
- **Pick the spec that best in slot goes by.** Playing one spec for the raid and collecting for another? Settings, Loot, "Your spec, for best in slot", or `/nlc spec holy, shadow`. It's your talents' spec until you pick, each character has its own, and the council is shown the spec you picked with your bid.
- **Best in slot by Wowhead, Icy Veins or both.** The addon knows Icy Veins' full sets now too, for raids and for before them. Settings, Loot, "Show best in slot": None, Wowhead, Icy Veins or Both (or `/nlc bis wowhead`, `icy`, `both`, `none`). It's both unless you pick, and none if you had it off. With both, a line says which guide when only one of them calls an item that: "Best in slot on Icy Veins: Hunter". The council's count of best in slot pieces stays by Wowhead for everyone, so raiders can be compared.
- **Loot on several bodies.** When a boss leaves loot on more than one, each raider who opens another body fills in the loot master's window too: "Seen by First Last only" is a drop the loot master hasn't looked at yet, and it can be rolled from there right away. Two of the same item on one body are shown as ×2, and are never counted twice because two people looked.
- Fixed: with dual specs, the addon could take your other spec for the active one, so a Marksmanship hunter with a Beast Mastery second spec had Beast Mastery's best in slot marked, and the council was told the same with their bids. It goes by the active spec now, and follows when you switch.
- The second body of the bosses that leave several (the Council of Thorns, Torment of the Sayaad and others) now counts as that boss's. Its drops used to be listed without a boss.
- Settings: a new Loot tab for everyone, with the pop-up, the loot window and best in slot. Raiders have the rest on a General tab.
- Raiders on older versions are not affected: they get the pop-up as before, and not the window.

## Noctis Loot Council 1.8.0

- **Change the winner of an item**, for one that was passed on or logged for the wrong raider. The main-spec win goes with it, so the next rolls are placed by whoever really has the item.
  - Press Change winner on a drop that's done in the loot master's window, or Change on any line of its Loot log tab, then pick who gets it. Or type `/nlc winner <item> First Last`.
  - You can change what it counts as too: main spec, off spec, an open roll or a disenchant. Nobody takes the item back, so it can be rolled for again.
  - Raid chat is told, the other officers' addons follow, and so does Discord after the next upload. It's for the raid's leader, assistants and master looter.
- The Loot log tab is a list now, newest first, with tonight's main-spec wins in gold.
- The loot master's window keeps tonight's drops over a `/reload`. Until now they were gone from its Drops tab until the next boss was looted.

## Noctis Loot Council 1.7.0

- **Break timer, for anyone without one.** In Noctis Raid Tools: a small timer on your screen while the raid is on a break, with when you're due back, and a sound a minute before the end and at the end. On by default if you have no DBM, BigWigs or Fojji break timer switched on, off if you do. Change it under Settings, Windows ("Break timer"; for raiders it's on their one page), or with `/nlc break on` and `off`.
  - It shows breaks started with DBM, BigWigs, Fojji or this addon, and stays away from any that your own DBM, BigWigs or Fojji break timer is already showing you.
  - The leader or an assistant can start one for everyone with `/nlc break 10` (`/nlc break stop` ends it). DBM, BigWigs and Fojji users see it as one of theirs, and raid chat says when to be back, when a minute is left and when it's over, for those with none of them.
  - On your own, `/nlc break 1` shows what it looks like.

## Noctis Loot Council 1.6.0

- **Two of the same item, one roll.** When a boss drops several of an item, such as two tier tokens, they can go in one roll: the top two rolls win one each (or three, or as many as there are). Off by default, so each has its own roll as before. Turn it on under Settings, Rolls ("Several of the same item"), or with `/nlc copies on`: the drop's button in the loot master's window then says **Roll ×2**. For just once, `/nlc start <item> x2`.
  - The guild's order is the same: main spec, second main spec, off spec, members before trials, then the highest roll. Nobody wins two.
  - Only a tie for the last one is rolled again, by those in it. Whoever came before them keeps theirs.
  - If fewer people roll than there are, each gets one and raid chat says how many are left over.
  - Open rolls work the same way. The council still decides one at a time.
  - Only the loot master needs this version. A raider's pop-up says "top 2 win" with it; without it, raid chat does.
- **Settings fit the screen in a big raid.** With more than 15 in your group, the disenchanter is picked from a list in the loot master's window (a button on the Rolls page opens it), and a settings page taller than the screen is drawn smaller.

## Noctis Loot Council 1.5.0

- **Best in slot, for everyone with the addon.** What the class guides on Wowhead call best in slot is marked, with the specs it's best for:
  - on **item tooltips** anywhere in the game: "Best in slot: Mage (Fire), Warlock (Affliction)", then the ones best only in some fights, just below the best, and best before raids. A tier token has the specs its pieces are best for.
  - on the **loot pop-up**, when the item is best for your class: in gold when it's for your own spec, by your talents.
  - on the **loot master's window**, "BiS: Druid, Hunter" on each drop, and in the **council's window**, over the candidates and beside each one whose spec it's best for.
  - `/nlc bis <item>` looks one up. `/nlc bis off`, or Settings, Windows, hides all of it for you. It's the guides' opinion, from 627 items in the guides of 28 specs, as of 29 December 2026; nothing is decided by it.
- **The council sees both rings, both trinkets and both one-handers of everyone who wants the item**, also of raiders who type `/roll` and those without the addon, who used to show as "-". A raider's own addon says what they wear when they roll; for the others, the council's addons look for themselves, as the Inspect menu does, so they need to be near you. For a tier token, the council sees what they wear where its piece goes.
- **A gear score and a best in slot count for each candidate.** The gear score is the average item level of everything they wear; the count is how many of those pieces are best in slot for their own spec, by the same guides. `/nlc bis` tells you which of yours are. The loot master decides whether the council sees both, one or none, for the items they run: Settings, Council, or `/nlc gearscore off` and `/nlc biscount off`.
- **Timers you can change.** A new Timers tab in the settings: how long a roll lasts (30 seconds unless you change it), council bids (30 seconds), the council's vote (5 minutes), and how long before the end raid chat is reminded (10 seconds, or never). `/nlc timers roll 45`, `/nlc timers vote 3m` and so on do the same. The loot master's times count, whatever the others have set, and raiders needn't update.
- **Items as raid warnings.** Turn it on under Settings, Rolls ("Items you start"), or with `/nlc raidwarning on`, and each roll and council item you start is a raid warning in the middle of everyone's screen instead of a line in raid chat. Off by default. You need to lead the raid or be an assistant; otherwise it goes in raid chat as before. The reminder, the winner and everything else stay in raid chat.

## Noctis Loot Council 1.4.0

- **The council sees who voted for whom, and why, as the votes come in**, whether or not they've voted themselves: a line under each candidate, "Seren: biggest upgrade, less loot so far". Point at it for a list, if they don't all fit. Before, the window showed only how many votes each candidate had. It's still only the council and the loot master who see votes, and only those with this version see the names; the others on the council needn't update.
- **The council can vote for more than one candidate, if the loot master allows it.** Off by default: one vote each, as before. Turn it on under Settings, Council ("Candidates each may vote for"), or with `/nlc multivote on`, and it applies to the items you run, whoever is on the council. Each council member then votes for as many candidates as they like, for the reasons they've ticked, and the most votes still wins (a tie rolls off). "2 of 3" in the loot log is still council members, not votes. The votes are counted 10 seconds after the last change once everyone has voted, instead of at once, so nobody is cut off before their second vote. Council members on an older version can still only vote for one.
- **Council for every item**, for guilds that don't roll. Off by default. Turn it on under Settings, Council, or with `/nlc councilall on`, and every item you run as loot master goes to the council unless you've marked it as a roll item (`/nlc roll`): the drop's first button in the loot master's window is **Council**, new items included, and **Roll instead** is beside it. It's for the character you set it on, so one who raids with another guild keeps that guild's way.
- **The group's leader can change the loot threshold**, the quality from which items go to the master looter: Uncommon, Rare or Epic. It's the **Threshold** button beside the master looter's in the loot master's window (`/nlc show`), a row in the window that asks who is master looter, and `/nlc threshold epic`. The addon looks at it a moment later and gives you the script to type if the game didn't change it.

## Noctis Loot Council 1.3.0

- **Open roll, for mounts, pets and anything else the loot rules aren't meant for.** Each drop in the loot master's window has an **Open roll** button (or `/nlc start <item> open`): everyone types `/roll`, or presses the one **Roll** button in the pop-up, and the highest wins. No main or off spec, earlier wins don't matter, trials count like everyone else, and winning it doesn't count as a main-spec win tonight. Only the loot master needs this version; an older addon's pop-up still shows Main spec and Off spec, and either counts as your roll.

## Noctis Loot Council 1.2.1

- **Raid chat says why a higher roll didn't win.** When a main-spec roll beats a higher one from someone who has already won a main-spec item tonight, a line follows the winner's: "Tarnia Moonwhisper rolled 95 but has already won a main-spec item tonight, so Vespera Ashward goes first." Only with second main spec on (`/nlc secondms`).

## Noctis Loot Council 1.2.0

- **Who needs a repair, in the raid check.** Anyone with a broken item, most broken first, with **Tell the raid** as for the other lines. The game tells an addon only its own player's durability, so each raider's addon says it: this one does (percent left and broken items) when someone asks or a ready check starts, in the messages DBM and other addons already use, so raiders with either are covered and a leader using DBM's check sees yours. Raiders with none of them are listed as not having answered.
- **The raid check fits the screen with a whole raid unbuffed.** A line with more than eight names shows the first few and how many more; **Tell the raid** still names everyone. Point at a line to see everyone on it, one to a line, with which flask or elixirs each raider has, and for durability the whole raid's.

## Noctis Loot Council 1.1.0

- **Raid check: who is missing a buff, a flask or food.** `/nlc raidcheck`, the button in the loot master's window, or by itself when you start a ready check. A line for each raid buff someone in the group can give (Fortitude with a priest, Mark of the Wild with a druid...), for flasks and elixirs and for food, with who is missing it, whose is about to run out, and who gives it. Blessings follow what each paladin is assigned in PallyPower or Oathkeeper, even if you have neither. **Tell the raid** posts a line in raid chat when you click it. Buffs can't be read during a fight, so it then keeps what it last saw. It's an addon of its own in the AddOns list, **Noctis Raid Tools**, installed along with this one: turn it off there if you don't want it. `/nlc preview raidcheck` shows it on a sample raid. It can open on anyone's ready check instead (`/nlc raidcheck ready any`), or never by itself (`ready off`); both are on the settings' Windows tab.
- **Set the master looter without a script.** The game has no menu for it, so the loot master's window (`/nlc show`) now has a **Set a master looter** button for the group's leader: pick anyone in the group, or go back to group loot. `/nlc masterlooter me`, `/nlc masterlooter First Last` and `/nlc masterlooter off` do the same. The leader is also asked without opening anything: when the group becomes a raid (they're ticked already, so taking it themselves is one click), and when loot is set to a master looter some other way, such as a script. Nobody else is asked or can set it. The addon looks at the loot method a moment later, says who it is now, and gives you the script to type if the game didn't change it.
- **Raids with another guild are told apart.** Each drop, who received it and each award you make now say whose raid it was: the guild more than half the raid is in, or else the raid leader's. With companion 0.2.8, the guild's bot leaves another guild's raid out by itself, with nothing to mark afterwards.
- **A boss killed in one raid isn't named for the next one's drops.** Going from one raid to another within ten minutes, an item seen only in loot chat could be put down to the first raid's boss.

## Noctis Loot Council 1.0.1

- **Auto-invite.** `/nlc autoinvite on` and whoever whispers you "inv" or "invite" (on its own or in a sentence, "can I get an inv pls") gets a group invite. On for that character only, with a reminder at each login while it's on; `/nlc autoinvite off` stops it. `/nlc autoinvite words inv, invite, raid inv` changes the words (whole words only, so "inventory" doesn't count), `/nlc autoinvite guild` limits it to guild members (`anyone` puts it back). A full party becomes a raid first. Only while you lead the group, or assist in a raid; nothing is whispered back. **Post in guild chat** (or `/nlc autoinvite advertise`) puts "Raid invites: whisper me inv" in guild chat and turns auto-invite on; `/nlc autoinvite message <text>` changes the line. All of it is on the settings window's new Invites tab (and the first three on a raider's page).
- **Text boxes in the settings window keep what you type** when you click away, change tab or close the window, not only when you press Enter (the invite words, the guild chat advert, the milestone levels). Escape puts back what was saved.
- **Another loot council switched on in the raid is pointed out.** If EllesmereUI's Simple Loot Council is switched on in a Noctis raid, raiders would be asked twice about every drop, so your own chat says what to do, once a raid: the raid leader who switched it on is told `/slc off` turns it off; a raid leader who only has it installed is told to say no when it asks whether to use it for the raid; raiders are told to say no when it asks whether they'll take part (or, if they said yes, that it's passing their loot rolls). Raiders who just have it installed hear nothing, and neither does anyone in another guild's raid.
- **Two loot masters starting an item at the same moment** no longer award both from the same rolls: both are called off, with a line in raid chat, and either can start again.
- **Disenchant** waits while another loot master is running that item, and is refused once every copy has been handed out, also in the moment between another loot master's roll ending and their award reaching you, also when their PC's clock is behind yours, and for as long as a council takes to decide (both need 1.0.1).
- **The council:** a council member who is an off-spec candidate no longer votes on the item, and the reason typed for one award doesn't carry over to the next.
- **A drop seen in loot chat and then in a loot window whose source only read on the second look** counts once.

## Noctis Loot Council 1.0.0

The first full release (no longer a beta): rolls have been used on the guild's raid nights since December 2026.

- **Who disenchants tonight?** Once a raid night, on entering the raid as loot master, you're asked, with last time's disenchanter already ticked: one click keeps them. Not during a fight, and not if you've set one already that night.
- **A settings window.** `/nlc` opens it (`/nlc help` lists the commands now), as do the Settings button on the loot master's window and Options, AddOns, Noctis Loot. Every setting is there with a line on what it does: the council (officer notes or your own list, picked from your group), second main spec, trial ranks (ticked from the guild's ranks), the disenchanter, the pop-up, the loot master's window opening by itself, window size, what's noted and where, the combat log, and level milestones for officers. A guild member who isn't an officer and isn't running the loot sees only their own three: the pop-up, the window size and the combat log.
- **The council comes from officer notes.** Put `[LC]` in the officer note of each council member; everyone in the raid with it votes on council items. Whoever runs the loot gets the same council on any character, with nothing to set up, and the rotating raider seat moves with the tag. `/nlc councillors` says who it is; `/nlc councillors First Last, ...` still names one for your character instead, until `/nlc councillors none`. Only officers can read officer notes, so an officer has to run the loot for the tags to count.
- **The guild's owl** in the settings window and on its Options page, with who made it (Kadmai).
- **Second main spec can be turned off.** It's the guild's rule and stays on by default; `/nlc secondms off` on the loot master's addon makes every main-spec roll count the same, and `/nlc secondms on` puts it back.
- **The roll pop-up tells you when you've already won.** A raider who has won a main-spec item tonight sees which one, and that they can still roll main spec: those who haven't won one yet come first. Only while the loot master has the rule on.
- **Rolls are settled on how things stand at the end.** A win or undo shared by another loot master's addon during the roll counts; someone who left the group isn't awarded it (and a reordered raid no longer gives the winner the wrong class in the log); a raider whose guild rank the game couldn't read is read again, and the loot master is told if it decided it. A tie whose players are no longer level starts again from the first rolls.
- **One item at a time across loot masters.** While another leader or assistant has a roll or council running, `/nlc start` and the window's buttons wait for it, so the same rolls are never taken for two items.
- **Awards belong to the drop they were started from.** Two kills dropping the same item: the award from the older row names the older boss, and that row is the one marked done.
- **The council, tightened up.** Votes count for main-spec bidders only (off-spec ones only when nobody bid main spec). The pop-up closes when bids close. The loot master's addon confirms each bid and vote: a bid it doesn't confirm in 5 seconds becomes a roll, an unconfirmed vote is pointed out, and a vote that didn't reach the loot master isn't shown as cast. A council member's window follows roll-offs, and ends if the loot master leaves or goes quiet. Calling off a roll-off no longer lets the old vote clock award it, and an off-spec roll-off called off keeps its candidates. A bid reminder from a called-off item no longer reaches the next. `/nlc councillors` is per character, and only those in the group sit on the council. The pop-up says the winner's tags and note go with the award.
- **Shared loot log:** messages count only from someone the game says is in our guild.
- **The loot window:** opens by itself for a raid's appointed master looter; a loot window without a readable source counts once; a second copy read on a later look is added to its row.
- **See who has the addon.** `/nlc who` asks everyone's addon in your raid and lists them by version, with who wasn't heard from (no addon, or a version older than 0.1.8). The loot master's window shows the count in its header, "Addon: 14 of 20": those are the raiders who get the pop-up.

## Noctis Loot Council 0.1.8

- **The loot log is shared in the raid.** Every award the loot master makes (how it was won, the council's votes and reasons, the winner's bid, what went to the disenchanter), and every one taken back with `/nlc undo`, now reaches everyone in the raid who has the addon and is in the same guild. So any officer's companion app can send the whole night to Discord; it doesn't have to be the loot master's. Whoever takes over as loot master also knows who has already won tonight. Someone who was disconnected catches up by themselves, and a loot master whose game crashed gets their awards back.
- **Discord's decisions are shared too.** If an officer's companion app fetched newer council and roll decisions than the loot master has, the loot master's addon gets them when the raid forms, and says who sent them. They count from raid leaders and assistants, and from guild ranks with "officer" in their name.
- `/nlc undo` takes back your own last award, never one another loot master made.
- `/nlc export` gives an award the same ID in every officer's export.
- Combat logging: when the game can't say whether the combat log is on, the addon tells you so, and no longer turns off a log it may not have started.

## Noctis Loot Council 0.1.7

- **Pick the disenchanter in the window.** The loot master's window has a button over the drops that shows who disenchants; press it to pick someone from your group. Pressing Disenchant on a drop with nobody set, or when they aren't in the raid, asks who and gives them the item. `/nlc disenchanter First Last` still works.
- **Who received each raid drop is noted**, from the game's own loot chat, so the guild's loot history in Discord is complete even for items that weren't rolled or voted on with the addon. It goes to Discord with an officer's companion app (0.2.6 or later), like the drops themselves.

## Noctis Loot Council 0.1.6

- **Combat logging by itself in raids, for officers.** When an officer enters a raid, the addon turns the game's combat log on, with Advanced Combat Logging (without it the log leaves out flasks and food), and says so in your own chat window. That's the log Warcraft Logs and the Noctis bot's raid check read. It looks again at each ready check and pull in case something stopped it, and turns it off ten minutes after you've left the raid, if it was the addon that started it. `/nlc logging off` leaves it to you, `/nlc logging on` does it for anyone who isn't an officer, and `/nlc logging` says how things are. The addon itself reads and sends nothing of the log; the files are in the game's `Logs` folder and can be large, so delete old ones now and then.

## Noctis Loot Council 0.1.5

- **Milestones: level-ups are no longer lost when the game doesn't give a realm name.** In such a session the addon started a second record of the guild, where everyone counted as new, so a level reached since the last session was never noted or sent to Discord. It now carries on in the guild's own record, and takes in what a second record noted: the level-ups it hid are noted at the next read of the roster.
- **A preview of every window: `/nlc preview`.** On your own, outside a group, it shows what a raider, the loot master and a council member see, on a sample raid whose raiders roll, bid and vote by themselves: the pop-up for a roll item and for a council item, the loot master's window with a night's drops and a running roll (its buttons work: start a council item, award it, roll off, disenchant), and the council window while someone else runs the item. Nothing is sent to anyone, raid chat lines are shown to you only, and nothing of it is saved or reaches Discord. Closing its bar ends it; so does joining a group.
- **The windows have a look of their own.** The pop-up, the loot master's window and the council window are redrawn: dark panels with thin lines, flat buttons with the one you'd usually press in blue, the item's icon edged in its quality's colour with its slot and quality beside it, the time left as a clock and a bar that empties, tags you tick as chips, the rolls and the candidates as tables, names in their class's colour. They no longer borrow the game's stock frame or a UI addon's skin, so every raider sees the same thing; EllesmereUI's or ElvUI's font is still used if you have one. The pop-up also shows what you wear in the item's slot, and the council window is only as tall as its candidates need. Text that could drift out of line (a line squeezed between two anchors) is fixed.
- **Item tooltips in the windows.** In the council window, what each candidate wears is now shown as the game writes items (in its quality's colour) and shows the game's tooltip, stats and all, under the mouse; so does the item being decided, in the council window, the pop-up and the loot master's window. A worn item the game hadn't loaded used to stay a number; it's now fetched.
- **Enchanting materials are no longer taken for drops.** When someone disenchanted a drop in a raid, the Nexus Crystal or shard it gave was announced in loot chat and went on the list of raid drops, and from there to Discord. They're left out now, and ones already noted are forgotten at login.

## Noctis Loot Council 0.1.4

- **Guild chat congratulations are gone.** The game doesn't let an addon post in guild chat by itself, so they only ever gave an error. Level milestones are congratulated in Discord, and `/nlc milestones tell on` still puts a line in your own chat window.
- **A sound for milestones, if you want one.** `/nlc milestones sound on` plays a sound when someone reaches a milestone: your cue to `/reload`, because the companion app can only send it to Discord after the game saves. Off until turned on, and turning it on plays it once so you know what to listen for.

## Noctis Loot Council 0.1.3

- **Level milestones, for officers.** `/nlc milestones on` makes the addon read the guild roster every minute and note level-ups; the companion app sends them to the Noctis bot, which congratulates 10, 20 ... 60 in Discord. Off for everyone until turned on, and it only works on characters whose guild rank has officer permissions: for raiders it does nothing at all.
- **Milestones in game too**, both off until turned on: `/nlc milestones tell on` puts a line in your own chat window, `/nlc milestones guildchat on` congratulates in guild chat. With several officers on, their addons agree that the one online longest posts, and the next takes over when they log off.

## Noctis Loot Council 0.1.2

- **A Disenchant button.** Set the guild's disenchanter with `/nlc disenchanter First Last`; each drop in the loot master's window then has a Disenchant button for items nobody wants. Raid chat is told who it goes to, and the loot log, the export (RCLootCouncil's "Disenchant" award reason) and Discord's #loot-log show it as disenchanted. It never counts as a win, tonight or in the council's "Before tonight".
- **A drop of several copies stays open** in the loot master's window until each copy is handed out (won or disenchanted), instead of showing as done after the first.

## Noctis Loot Council 0.1.1

- **Council votes come with a reason.** Each council member ticks why they vote, from the guild's rules: class fit, biggest upgrade, less loot so far, reliability, effort (at least one). The loot log says why the winner got it: "council vote, 3 of 4: biggest upgrade, less loot so far", with their bid tags and note.
- **A council item that goes to an off-spec roll-off** is logged with the winning roll, like any other roll ("off-spec roll, 90").
- **`/nlc undo` reaches Discord**: an award taken back after it was uploaded leaves the #loot-log post at the next upload, instead of staying there next to the correction.
- **Bids and votes stay private.** They never go raid-wide: if the game won't whisper them, a bid becomes a roll (without its tags and note) and a council member is told their vote didn't arrive.
- **Only the loot master runs the council.** Pop-ups, council sessions and their next steps only count from the raid's leader, an assistant or the master looter, and from the loot master they name; a vote without a reason doesn't count.
- **No more upgrade %.** It was worked out from levelling stat weights and missed set bonuses, procs and caps, so it's gone from the pop-up and the council window (and `/nlc role` with it). The council goes by the bid's tags, note and what the raider wears in that slot.
- **The council window pages** through more than eight candidates, so every one can be voted for.
- **No roll starts while a council item is open** (its rolls would be taken as bids), and a council roll-off that's called off, or a tie nobody re-rolls, goes back to the vote for the loot master to decide.
- **Long roll-off and tie announcements** go over several lines of raid chat instead of not at all.
- **A council item decided in Discord before it ever dropped** is counted at its first drop, even when it's only seen in chat.
- Fixed: candidates' names in the council window are in their class colour, and the pop-up shows a council item's name once the game has loaded it.

## Noctis Loot Council 0.1.0

The first release, a beta: it hasn't been used in a real raid yet. Type `/nlc` for the commands.

- **A list of every raid drop seen**, with its boss and how often it has dropped, filled in by everyone in the raid who has the addon. The loot master is told when an item drops for the first time, and what was decided last time when it drops again.
- **Council or roll, decided per item**, in game (`/nlc council`, `/nlc roll`) or by the officers in Discord. An item can be decided before it has ever dropped for the guild.
- **Rolls**: main spec beats second main spec beats off spec, members beat trials, then the highest roll. Raiders without the addon just `/roll`; those with it get Main spec and Off spec buttons.
- **The council**: private bids with tags, a note and an upgrade %, votes from the council in their own window, and a roll-off for a split vote.
- **The loot master's window** (`/nlc show`): tonight's drops, the running roll, the item list and the loot log.
- **Export** for oxm.gg (`/nlc export`), in RCLootCouncil's CSV format.
- Window size with `/nlc scale`, EllesmereUI's and ElvUI's look, and the Gamepad UI.
