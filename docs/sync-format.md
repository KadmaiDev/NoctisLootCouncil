# Sync format: addon ⇄ companion app ⇄ bot

The game can't reach the internet. Data leaves it through the addon's saved file (written at
`/reload` or logout) and comes back through a small addon the companion app writes, which
the game loads at login. The bot is the source of truth for decisions; the addon is the
source of truth for what happened in the raid.

```
addon ──saved file──▶ companion app ──POST /api/upload──▶ bot ──▶ Discord
addon ◀─NoctisLootDecisions addon── companion app ◀──GET /api/decisions── bot
```

Officers who turn level milestones on in the addon send guild members' level-ups (and the guild roster) the same way (section 5).

## 1. The addon's saved file (read by the companion app)

`<WoW>\_forever_\WTF\Account\<account>\SavedVariables\NoctisLootCouncil.lua`, a Lua
assignment `NoctisLootCouncilDB = { ... }` written by the client: keys are `["string"]` or
`[number]`, values are strings (Lua-escaped: `\"`, `\\`, `\n`), numbers, booleans and nested
tables, one field per line, each followed by a comma, sometimes with `-- [n]` comments after
list entries. The client keeps the previous file as `NoctisLootCouncil.lua.bak` (ignore it).
Several accounts may each have one; read every `WTF\Account\*\SavedVariables\NoctisLootCouncil.lua`.

Fields the companion uses (others may exist; ignore them):

| Field | Shape | Meaning |
|---|---|---|
| `v` | number | format version, 1 |
| `me` | string | the character who last logged in with it ("First Last") |
| `items` | `{ [itemID] = item }` | every item in the list |
| item `link` | string | the game's item link (`|cffa335ee|Hitem:18000::...|h[Name]|h|r`), or `item:18000` if the game never loaded it |
| item `q` | number | quality (3 rare, 4 epic, 5 legendary) |
| item `first`, `last` | number | unix time first / last seen (or added) |
| item `seen` | number | copies seen dropping in our raids (0 = added before it dropped) |
| item `from` | `{ [source] = count }` | where it dropped: `e<encounterID>` a boss, `n<npcID>` trash, `o<objectID>` a chest |
| item `inst` | number | instance ID it dropped in |
| item `handling` | `"council"` / `"roll"` / nil | the decision as the addon has it |
| item `note` | string / nil | e.g. "Warlock priority" |
| item `slot` | string / nil | equip slot as the game names it: `INVTYPE_HEAD`, `INVTYPE_WAIST`, `INVTYPE_WEAPON`, ... (nil if the game knew nothing of it, or it isn't worn) |
| item `sub` | string / nil | armour or weapon type: "Cloth", "Plate", "Swords", ... |
| `decisionsAt` | number / nil | the `at` of the newest decisions the addon has applied (section 4) |
| `encounters` | `{ [encounterID] = { name, inst } }` | bosses |
| `instances` | `{ [instanceID] = name }` | raids |
| `drops` | list of `{ id, at, src, inst, n, guild }` | each sighting that added to `seen`: item ID, unix time, source (as in `from`, may be missing), instance, copies, and whose raid it was (`guild`, see below; may be missing) |
| `got` | list of `{ id, who, class, at, inst, guild }` | who the game's loot chat said received a raid drop: item ID, "First Last", class file name (may be missing), unix time, instance (missing in files from before addon 0.1.7) |
| `log` | list of awards, oldest first | see below |
| `undone` | list of `{ id, who, at }` | awards taken back with `/nlc undo`, or whose winner was changed (addon 1.8 on: the old award is taken back, and a new one, from a second or so later, is in `log`): the item ID, winner and time of the award as it was in `log` (missing in files from before 2026-10-29). From 1.9 on each also has `raid`, `since` and `gone`, for the raiders' window; the companion doesn't send them |

An award (`log` entry):

| Field | Shape | Meaning |
|---|---|---|
| `id` | number | item ID |
| `link` | string | item link |
| `who` | string | winner, "First Last" |
| `class` | string / nil | winner's class file name: `WARRIOR`, `MAGE`, ... |
| `at` | number | unix time |
| `how` | string | `ms` main spec roll, `ms2` second main spec, `os` off spec, `council` council award, `open` an open roll (addon 1.3 on: no main or off spec, everyone's roll the same; not a main-spec win; no `nms` or `nos`), `de` given to the disenchanter because nobody wanted it (`who` is the disenchanter; never a win) |
| `roll` | number / nil | the winning roll |
| `note` | string / nil | council awards: how it was decided, then `; bid: ` and the winner's bid tags and note if any. How: `council vote, 3 of 4` with `: ` and the reasons the winner's voters ticked (`class fit`, `biggest upgrade`, `less loot so far`, `reliability`, `effort`), `roll-off after a split vote, 87`, `the only main-spec bid` (or since 1.0 `the only off-spec bid`, `the only candidate`), or the loot master's own reason. An award whose winner was changed (any `how`; addon 1.8 on): `changed by the loot master, was First Last` |
| `tags` | string / nil | council awards: the winner's bid tags, e.g. "Long-term upgrade, Big upgrade" ("BIS" for the first up to 1.9) |
| `inst` | string / nil | raid name, e.g. "Molten Core" |
| `boss` | string / nil | boss name: the boss of the drop it was given from (addon 1.0 on), else of the last kill if recent |
| `nms`, `nos` | number / nil | how many wanted it main spec / off spec |
| `by` | string / nil | whose addon made the award, if not this one's (the companion doesn't send it) |
| `drop` | number / nil | the time of the drop in the loot master's window it was given from (addon 1.0 on; the companion doesn't send it) |
| `guild` | string / nil | whose raid it was, by guild name: the guild more than half the group was in, else its leader's (addon 1.1.0 on; missing when the game didn't say, and on awards another addon made) |
| `heard` | number / nil | when this addon heard of an award another one made, by its own clock (addon 1.0.1 on; the companion doesn't send it) |
| `raid` | number / nil | which raid it was made in, by a number only this saved file knows; with a minus, one it was not made in, which is all that's known of it (addon 1.9.0 on; the companion doesn't send it) |
| `src` | table / nil | for an award another addon made: the drop it was of, as that addon told it: `{ enc, body, at, killed }` (addon 1.9.0 on; the companion doesn't send it) |

Since addon 0.1.8 the addons in a raid share their awards and `undone` entries (`addon/Share.lua`), so
`log` holds the whole guild's awards of the night on every PC that was there, each with the winner, item
and time it has in the loot master's. The bot needs nothing for it: it keeps one of each (section 2).

## 2. Upload: companion → bot

`POST /api/upload`, header `Authorization: Bearer <token>` (a per-officer token the bot hands
out with `/loot token`), JSON body:

```json
{
  "uploader": "Kadmai Moonwhisper",
  "decisions_at": 1793078967,
  "items": { "18000": { "link": "...", "name": "Sash of the Unseen", "q": 4, "first": 1793000000,
             "last": 1793070000, "seen": 1, "from": { "e663": 1 }, "inst": 409,
             "handling": "council", "note": "Warlock priority", "slot": "INVTYPE_WAIST", "sub": "Cloth" } },
  "encounters": { "663": { "name": "Lucifron", "inst": 409 } },
  "instances": { "409": "Molten Core" },
  "drops": [ { "id": 18000, "at": 1793070000, "src": "e663", "inst": 409, "n": 1 } ],
  "awards": [ { "id": 18000, "link": "...", "who": "Ilsa Marrow", "class": "WARLOCK", "at": 1793070100,
                "how": "council", "note": "council vote, 3 of 4: biggest upgrade; bid: Long-term upgrade", "inst": "Molten Core",
                "boss": "Lucifron", "nms": 4, "nos": 1, "tags": "Long-term upgrade" } ],
  "got": [ { "id": 18000, "who": "Ilsa Marrow", "class": "WARLOCK", "at": 1793070130, "inst": 409 } ],
  "undone": [ { "id": 16866, "who": "Doran Pike", "at": 1793070400 } ]
}
```

`name` is taken from the link's `[...]`. Keys of JSON objects are strings. The companion sends
the whole file each time; the bot de-duplicates:

- **Awards:** one per (`who` lower-cased, `id`, `at`).
- **Awards taken back:** an `undone` entry removes the award with that key (and edits its
  #loot-log post, or deletes the post if the night has no awards left). The bot remembers it,
  so the award never comes back, even from an upload that still has it in `awards` (another
  officer's file, or an older one). An award's absence from `log` means nothing on its own:
  uploads are each officer's own partial history. `undone` may be missing (older companions).
- **Drops:** several officers may upload the same raid, and their clocks and the moment each
  saw the drop differ by seconds to minutes. Two drops are the same drop when they have the
  same `id` and `src` (missing counts as "") and their `at` are within 15 minutes. Each addon
  records copies its own way: two copies in the loot master's loot window are one entry with
  `n = 2`, while an officer who only sees the chat lines has two entries with `n = 1`. So the
  bot counts copies, not entries: an upload's entries for one `id` and `src` within 15 minutes
  of each other (one after another) are one drop with their `n` added up, and the bot keeps
  the most copies any one upload saw of it. An item's drop count in our raids is the sum over
  its distinct drops. (A fixed half-hour bucket would count a drop seen at 20:29 by one
  officer and 20:31 by another twice.)
- **Order within an upload:** `undone` is applied before `log`, and an award it takes back doesn't
  count for anything else, such as putting a removed item on the list again.
- **Who received what** (`got`, sent since companion 0.2.6, may be missing): one per (`who`
  lower-cased, `id`) within 15 minutes. It's only used for the loot history, where an award says
  more: under master loot the receiver is whoever was handed the item, even if it's traded on.
- **Raids with another guild:** a `drops`, `got` or `awards` entry whose `guild` isn't the bot's own (the
  one set with `/milestones settings`; none set, nothing is left out) doesn't count: it's left out like
  a night marked with `/loot otherguild`. An entry without a `guild` goes with the others of that raid
  and night in the same upload (awards, which name their raid, and drops and receipts, which have its
  ID, together), if those all name other guilds; else it's ours. An award or receipt for a drop the
  addon saw in that raid has the drop's guild, whoever is in the group by then. An officer's
  `/loot otherguild` (or `ours: True`) for the night goes over all of it.
- **Items:** name, link, quality, sources and first/last are merged (union of sources, min
  first, max last). An item the bot has never seen with `seen > 0` is **new in our raids**:
  the bot posts it for a vote (and shows how many wanted it, from the awards).
- **In-game decisions:** `handling`/`note` from an upload are used only for items the bot
  has no decision for (the bot shows them as "set in game by <uploader>"). Discord decisions
  always win. After a decision is taken back in Discord, the uploader's game still has the old
  one until it applies decisions that say `"none"`, so the bot ignores an item's uploaded
  handling while `decisions_at` is older than the decisions (`at`) that first said `"none"`.

Answer: `200 {"ok": true, "new_items": n, "new_awards": n}`; `401` bad token, or its owner is
no longer an officer in Discord (the token is revoked); `503` Discord couldn't be asked whether they
are, so try again later; `400` bad body. An entry with a number out of range (an item ID, time or
count no game would write) is left out or read as missing; the rest of the upload counts.

## 3. Decisions: bot → companion

`GET /api/decisions`, same header. Answer:

```json
{ "at": 1793078967,
  "items": { "18000": { "handling": "council", "note": "Warlock priority", "name": "Sash of the Unseen" } },
  "companion": "0.2.3" }
```

`at` is the time of the newest decision change. Every item with a decision is listed;
`handling` is `"council"`, `"roll"`, or `"none"` for an item taken off the list (also after it's put
back, until it's decided again) or whose decision was taken back in
Discord (so the game forgets it too). Items never decided are not listed, so a decision made
in game and not yet uploaded survives. `note` is the priority text, may be missing.

`companion`, once the bot knows it (it asks GitHub about once an hour; `RELEASE_CHECK=0` turns that
off), is the newest companion release's version, from the tags `companion-v<x.y.z>` (no drafts or
pre-releases). A companion older than it shows an update notice. It takes only a plain `x.y.z` and
builds the download link itself, so the bot can't point it anywhere else.

## 4. The decisions addon: companion → game

The companion writes its own addon folder, so updating the main addon never deletes it:

`<WoW>\_forever_\Interface\AddOns\NoctisLootDecisions\NoctisLootDecisions.toc` and
`NoctisLootDecisions_Camelot.toc` (identical):

```
## Interface: 16001
## Title: Noctis Loot Decisions
## Notes: Council and roll decisions from Discord, written by the Noctis Loot companion app. Don't edit; it's rewritten.
## Version: 1793078967
## IconTexture: Interface\AddOns\NoctisLootCouncil\media\icon.tga
## Category: Loot
## Category-deDE: Beute
(and the other languages, the same lines as the main addon's .toc)
Decisions.lua
```

The icon and category put it beside the main addon in the AddOns list. The icon is the main addon's
file: nothing extra is written, and without the main addon the list just shows no icon. A companion
that finds an older `.toc` rewrites it at its next check, without counting that as new decisions.

`Decisions.lua`:

```lua
-- Written by the Noctis Loot companion app. Don't edit; it's rewritten.
NoctisLootDecisions = {
  at = 1793078967,
  items = {
    [18000] = { h = "council", note = "Warlock priority", name = "Sash of the Unseen" },
    [16866] = { h = "roll" },
    [17109] = { h = "none" },
  },
}
```

Strings are written as Lua strings with `\\`, `\"`, `\n` escaped and anything outside printable
ASCII kept as UTF-8 bytes. Write to a temporary file and rename over the old one, so the game
never loads half a file. The new decisions reach the game at the next `/reload` or login.

The addon applies them at login when `at` is newer than the last decisions it applied
(`db.decisionsAt`): each listed item gets that handling and note (items not in its list are
added as not seen yet); `"none"` clears an item's handling and note and adds nothing. Items
decided only in game keep their decision. Since 0.1.8 the addon also passes the decisions on, as they
are in this file, to a loot master or officer in the raid whose game has older ones. It then says
"Decisions from 27 Oct, 18:40: 34 council, 112 roll."

## 5. Level milestones: the addon → companion → bot

The addon's milestones part (`addon/Milestones.lua`, `MilestonesChat.lua`) notes guild members'
level-ups from the guild roster. It's off until an officer types `/nlc milestones on`, and works
only on characters the game says are guild officers (`C_GuildInfo.IsGuildOfficer` or
`CanViewOfficerNote`). Everyone else is unaffected: the companion does nothing about milestones
unless a saved file has them on.

```
addon ──NoctisLootCouncil.lua, milestones──▶ companion ──GET, then POST /api/milestones──▶ bot ──▶ #milestones, the roster channel
```

**The saved file** is the addon's own (section 1): `NoctisLootCouncilDB.milestones`, absent until
`/nlc milestones on` (every character on the account shares it). `/api/upload` never carries it.

| Field | Type | |
|---|---|---|
| `on` | `true` / nil | turned on in game; the companion sends nothing from a file without it |
| `guilds` | table | by `"<guild>\|<realm>"`: each guild a character on the account is in, kept apart |
| `guilds[k].name`, `.realm` | string | the guild's name and realm (`GetGuildInfo`, else `GetRealmName`) |
| `guilds[k].scanned` | number / nil | the last roster read (that found anyone) |
| `tell`, `sound`, `levels` | | the addon's own in-game settings (`/nlc milestones tell`, `sound`, `levels`); the companion ignores them |
| `guilds[k].members` | table | by lower-cased name: `{ name, class, level, rank, seen }` (`class` is the file name, e.g. `DRUID`; `seen` the last roster read that had them). Members who left are kept: their `seen` stays older than `scanned` |
| `guilds[k].levels` | list | level-ups, oldest first: `{ name, class, from, to, at, since }`: last seen at `from` (at `since`), at `to` when read at `at`. Kept 30 days |

The first read of a guild, and the first sighting of a member, only note the level: nothing
before the addon started is a level-up.

**The settings:** `GET /api/milestones`, same header. Answer `{"on": true, "guild": "Noctis"}`, or
`{"on": false, "guild": null}` while officers have it off or no guild set (`/milestones settings`).
The companion asks at most every 10 minutes, and only when a saved file with milestones on has changed.

**The upload:** while it's on, for each changed file, one `POST /api/milestones` per guild in it
whose name is the bot's guild (case doesn't matter); other guilds' rosters are never sent:

```json
{ "uploader": "Kadmai Moonwhisper", "guild": "Noctis", "realm": "Forever", "scanned": 1793070000,
  "members": [ { "name": "Vespera Ashward", "class": "DRUID", "level": 20, "rank": "Raider", "seen": 1793070000 } ],
  "levels": [ { "name": "Vespera Ashward", "class": "DRUID", "from": 19, "to": 20, "at": 1793070000, "since": 1793069940 } ] }
```

`scanned` (the guild's) and each member's `seen` are unix times, whole numbers, both optional:
companions before 0.2.4 send neither, and a guild never read has no `scanned`. A level-up's
`since` (the last roster read that still had them at `from`) is optional too: companions before
0.2.5 don't send it.

The bot ignores it (`200 {"ok": true, "ignored": "...", "new_milestones": 0}`) while milestones
are off or the guild isn't its own. Otherwise it keeps each character at the highest level any
roster showed, with the name, class and rank of the newest roster that had them (the largest
`seen`; from an upload without `seen` only while no upload has given one for them). It also keeps
each character's newest `seen` and the newest `scanned` of any upload (neither later than the
bot's own clock). **The guild roster channel** (`/roster settings`) lists the characters in the
guild now: those whose newest `seen` is no more than 300 seconds before the newest `scanned` (a
roster read stamps every member it finds with the same time, so a later read by any officer that
lacks someone means they left). Characters only ever reported without `seen` aren't listed. An
upload whose roster read found fewer than half the characters now listed (the client hadn't
loaded it all) is taken without its times: nobody drops off because of it.

For each level-up it picks the highest milestone level in (`from`, `to`]: 18 to
31 earns 30, not 20 and 30. It posts that milestone unless the character already has it or a
higher one (another officer's roster saw it first), it was noticed more than 7 days ago, or
before milestones were last turned on. The top milestone (60 by default) records how many
characters in the guild had reached it.

**The road to max level** (`/roster forecast`) keeps every level-up: each level in (`from`, `to`]
was reached after `since` (when sent) and no later than `at` (neither later than the bot's
clock). Uploads of the same level-up narrow it: the latest `since`, the earliest `at`. From those
the bot estimates each listed character's pace and when they reach the top milestone.

Answer `200 {"ok": true, "new_milestones": n}`; `401`
bad token; `400` bad body.
