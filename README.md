# Noctis Loot

The Noctis guild's loot system for WoW: Forever: loot rolls and a loot council in game, decisions and the loot log in Discord. Three programs, one repo, each packaged for the people who use it:

| | Folder | Who gets it | How |
|---|---|---|---|
| **Noctis Loot Council**, the addon (`/nlc`) | [`addon/`](addon/README.md) | everyone in the raid | CurseForge, or the zip on [Releases](../../releases) |
| **The companion app** | `companion/` | officers, on their Windows PCs | `NoctisLootCompanion.exe` from [Releases](../../releases), built by GitHub Actions |
| **The loot bot** | `bot/` | the server | `docker compose up -d --build` (below) |

- The **addon** runs the rolls and the council in game and keeps the list of raid drops; its README is the player's guide.
- The **loot bot**, always on, keeps the official item list, runs the officers' votes in Discord and posts the loot log. It also serves a small HTTP API.
- The **companion app**, a small window and a tray icon, uploads what the addon saw in the raid and writes the latest decisions where the game can load them.
- **Level milestones**, an officers' part of the addon (off until turned on), notes guild members' level-ups from the guild roster; the companion sends them and the bot congratulates them in Discord ([Level milestones](#level-milestones)). The same roster can keep a channel listing the guild's characters by class ([Guild roster channel](#guild-roster-channel)).

### How it hangs together

The game can't reach the internet, so data moves through files: the companion app carries it between the addon's files and the bot, and the bot keeps the official list and talks to Discord.

```mermaid
flowchart TB
  subgraph game["In the game · WoW: Forever"]
    direction LR
    raiders["<b>Raiders' addons</b><br/>Main spec / Off spec / Pass pop-up;<br/>tags and a note on council items"]
    lm["<b>Loot master's addon</b><br/>drop list · rolls · council window · loot log"]
    saved[("<b>Saved file</b><br/>drops, awards, interest, bid tags")]
    decided[("<b>NoctisLootDecisions</b><br/>council / roll list and priorities")]
  end
  subgraph pc["Officers' PCs"]
    companion["<b>Companion app</b><br/>watches the saved file, uploads what's new,<br/>writes the latest decisions"]
  end
  subgraph server["Server"]
    bot["<b>Loot bot</b> · always on<br/>the official item list, officers' votes,<br/>raiders' suggestions, every officer's<br/>uploads merged, the loot log"]
  end
  subgraph discord["Discord"]
    direction LR
    officers["<b>loot-officers</b> (private)<br/>votes, priority"]
    items["<b>loot-items</b> (public)<br/>status, suggestions"]
    log["<b>loot-log</b><br/>every award, with the reason"]
    prio["<b>loot-priorities</b><br/>council items, before each raid"]
  end
  oxm["<b>oxm.gg</b><br/>loot history and roster"]

  raiders -- "rolls in raid chat; bids and notes" --> lm
  lm -- "roll call, results, pop-up" --> raiders
  lm -- "/reload or logout" --> saved
  decided -- "loaded at login" --> lm
  saved -- reads --> companion
  companion -- writes --> decided
  companion -- "POST /api/upload" --> bot
  bot -- "GET /api/decisions" --> companion
  bot -- "items" --> officers
  bot -- "items" --> items
  officers -- "votes, priority" --> bot
  items -- "suggestions" --> bot
  bot -- "awards" --> log
  bot -- "priorities" --> prio
  lm -. "/nlc export, RCLootCouncil CSV" .-> oxm
```

Rolls work from raid chat alone: raiders without the addon type `/roll` or `/roll 99`, and the pop-up is a shortcut on top. Bid tags and notes need the addon and go only to the loot master and the council.

The exact file and API formats are in [`docs/sync-format.md`](docs/sync-format.md). A change to them changes the addon and the bot together, in one commit.

### The weekly flow

1. **Between raids, in Discord.** An officer posts a known item with `/loot add`. In the private **#loot-officers** channel officers vote **Council** or **Roll** and set a priority ("Warlock priority"); an option wins once it has 3 votes (and more than the other). To discuss an item, an officer starts a thread on its post (Discord's own Create Thread). In the public **#loot-items** channel raiders see every item's status and can press **Suggest for council**; officers see who suggested it, and it never changes anything by itself. Each post shows the item's icon and links to its Wowhead page (Forever's when Wowhead has it). Items seen on Wowhead or in other guilds' raids can go on the list before they drop for us (`/loot add` with a link, `/loot import`); raiders see those behind a spoiler.
2. **Before the raid.** An officer runs `/loot priorities`: the council items and their priorities go to **#loot-priorities**. The companion app has already written the latest decisions into the game's AddOns folder; the loot master types `/reload` and the addon says "Decisions from 27 Oct, 18:40: 34 council, 112 roll."
3. **In the raid.** The addon applies the decisions. Items nobody has decided are rolled.
4. **After the raid.** The loot master, or any officer who was in the raid (from addon 0.1.8 on the addons share the loot log), logs out or types `/reload`. Their companion app uploads the night. The bot posts the awards to **#loot-log** (one post per raid and night) and every item that dropped for the first time to **#loot-officers** ("NEW IN OUR RAID LAST NIGHT", who won it, how many wanted it) and **#loot-items**, for a vote.

Decisions made in Discord always win. A decision set in game (`/nlc council ...`) is used only for items Discord hasn't decided, and is shown as "Set in game by *character*".

---

## Setting up the bot

### 1. Create the Discord application

1. Go to https://discord.com/developers/applications, **New Application**, name it "Noctis Loot".
2. **Bot** tab: **Reset Token** and copy the token (it goes in `.env` as `DISCORD_TOKEN`). No privileged intents are needed (Message Content only if you use `CHANNEL_RAID_LOGS` or `CHANNEL_RAID_LINKS`, below).
3. **OAuth2 → URL Generator**: scopes **`bot`** and **`applications.commands`**; bot permissions **View Channels, Send Messages, Embed Links, Attach Files, Read Message History**. (Attach Files is for the drawn item titles on #loot-items and #loot-officers. Manage Messages isn't needed: the bot only edits its own posts.) Open the generated link and add the bot to the server. The same link by hand, with your application ID:
   `https://discord.com/oauth2/authorize?client_id=APPLICATION_ID&scope=bot+applications.commands&permissions=117760`

### 2. Channels and the officer role

- Create **#loot-officers** (private: officers only), **#loot-items**, **#loot-priorities** and **#loot-log**. Give the bot access to the private channel (channel settings → Permissions → add the bot's role with View Channel, Send Messages, Embed Links, Attach Files, Read Message History).
- Only members with the officer role can vote, set priorities and use the officer commands (server admins without the role can't vote).
- Suggested pinned post for #loot-items (post and pin it yourself), from the mockup:
  > The officers decide which items are council items. If you think a roll item matters enough to be councilled, press **Suggest for council**. It's counted for the officers' next look at the list and never changes anything during a raid.

### 3. Configure

Copy `.env.example` to `.env` and fill it in. Turn on Developer Mode in Discord (Settings → Advanced) to copy IDs with a right-click.

| Setting | |
|---|---|
| `DISCORD_TOKEN` | the bot token |
| `GUILD_ID` | your server's ID |
| `OFFICER_ROLE_ID` | the officers' role |
| `CHANNEL_LOOT_OFFICERS`, `CHANNEL_LOOT_ITEMS`, `CHANNEL_LOOT_PRIORITIES`, `CHANNEL_LOOT_LOG` | channel IDs. All four, or [none](#without-the-loot-list) |
| `CHANNEL_RAID_LOGS` | optional: the channel where officers post raid logs and the bot answers with a raid check (below). Only officers' messages are looked at. Needs **Message Content Intent** on (turn it on first, or the bot can't connect), and View, Send, Attach Files and Read History in that channel |
| `RAID_SUMMARIES` | optional: [personal raid summaries](#personal-raid-summaries). `owner` to try them yourself first (only the bot's owner can join), `on` for everyone, empty for off. Needs `WCL_CLIENT_ID` and `WCL_CLIENT_SECRET` |
| `CHANNEL_RAID_LINKS` | optional, for the summaries and the raid progress: another channel where people link Warcraft Logs reports. The bot only reads it (View and Read History are enough; **Message Content Intent** on) |
| `CHANNEL_RAID_PROGRESS` | optional: the channel for the [raid progress](#raid-progress) post. Reads the reports linked in `CHANNEL_RAID_LOGS` and `CHANNEL_RAID_LINKS`; needs `WCL_CLIENT_ID` and `WCL_CLIENT_SECRET`, and View, Send, Embed Links and Read History in that channel |
| `CHANNEL_LOOT_HISTORY` | optional: the channel for the [loot history](#loot-history) (same permissions, and Use External Emojis isn't needed) |
| `OWNER_ID` | optional: the Discord user ID of whoever is told when a log has a boss or spec the summaries don't know (default: the Discord application's owner) |
| `API_HOST`, `API_PORT` | where the API listens (default `127.0.0.1:8080`) |
| `VOTES_TO_DECIDE` | votes an option needs (default 3) |
| `DB_PATH` | the SQLite database (default `data/noctis-loot.db`) |
| `WCL_CLIENT_ID`, `WCL_CLIENT_SECRET` | optional, for `/loot wcl`, the raid check and the raid summaries: a client from warcraftlogs.com → API clients (any redirect URL, not a public client). For WoW: Forever's reports, the client's owner also has to choose "Use New Limits" on forever.warcraftlogs.com/profile |
| `TIMEZONE` | for raid nights and dates in posts (default `Europe/London`; a raid night runs until 06:00) |
| `RELEASE_CHECK` | `0` turns off the companion's update notice (the bot asks GitHub for the newest companion release about once an hour; default on) |
| `REVEALED_WATCH` | `1` turns on [epics seen by other players](#epics-seen-by-other-players): the bot reads one page of foreverchanges.pro every six hours (default off) |
| `WEB_URL`, `DISCORD_CLIENT_SECRET`, `VIEWER_ROLE_IDS` | optional, for [the loot page](#the-loot-page): its public address, the application's client secret, and the roles that may open it (IDs separated by commas; officers always can). The page is off until the first two are set |
| `DISCORD_NOTICES` | optional, `1` once the page is where people look: [Discord only says that something happened](#discord-as-notices), with no post per item |
| `RAIDS` | your raids, separated by commas (default `Barrow Deeps, Hyjal Summit, Onyxia's Lair`): the ones an officer can put such an item under, and an item Wowhead places anywhere else isn't shown |

### 4. Run it

**Docker (recommended).** The server doesn't need git: `python tools/package.py bot` makes `dist/NoctisLootBot.zip`, a `NoctisLootBot` folder with just what Docker needs and a short README. Unpack it on the server, fill in `.env` there, then in that folder:

```sh
docker compose up -d --build
docker compose logs -f
```

To update, unpack a new zip over the folder (it never contains a `.env`, so yours stays) and run the same command. The database lives in the `noctis-loot_loot-data` volume, which `docker compose down` keeps (`down -v` would delete it). The API is published on the host's `127.0.0.1:8080` only, for the reverse proxy or tunnel. Anything for one server only, such as another host port, goes in a `docker-compose.override.yml` next to the compose file; git ignores it, like `.env`.

On Windows with Docker Desktop, Docker only runs while a user is signed in: turn on "Start Docker Desktop when you sign in" and make sure that account signs in after a reboot.

**systemd instead.** See the instructions at the top of [`deploy/noctis-loot-bot.service`](deploy/noctis-loot-bot.service): a venv in `/opt/noctis-loot-bot`, a `noctis` system user, `API_HOST=127.0.0.1`.

**By hand** (Python 3.11): `pip install -r requirements.txt`, then `python -m bot`.

Slash commands are registered on your server at start-up, so they appear straight away.

### 5. Put the API behind your reverse proxy

The companion apps reach the bot over the internet, so put the API behind the existing reverse proxy with HTTPS (the token is a password). Only `/api/` needs forwarding; uploads can reach a few MB late in a season.

Caddy:

```
loot.example.org {
    reverse_proxy /api/* 127.0.0.1:8080
}
```

nginx (inside the `server` block that already has your certificate):

```nginx
location /api/ {
    proxy_pass http://127.0.0.1:8080;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    client_max_body_size 32m;
}
```

With [the loot page](#the-loot-page) on, forward `/loot/*` and `/auth/*` the same way (`reverse_proxy /loot/* 127.0.0.1:8080`, and so on), and nothing else.

Check it from outside: `https://loot.example.org/api/health` should answer `{"ok": true}`. The companion app's "bot address" is then `https://loot.example.org`.

**No reverse proxy yet, and 443 reaches the host** (even if 80 is taken or blocked): run the stock `caddy` image next to the bot in a `docker-compose.override.yml`, publishing 443, with the Caddyfile below minus the `dns` and `propagation_*` lines and with `issuer acme { disable_http_challenge }` in the `tls` block. Let's Encrypt then checks the host on 443 itself (the TLS-ALPN challenge), and the bot address is `https://loot.example.org`.

**Your ISP blocks incoming 80 and 443** (some home connections do): run Caddy next to the bot in a `docker-compose.override.yml`, on another port, and get the certificate by Let's Encrypt's DNS challenge, which needs no incoming connection. If your DNS host has no API Caddy supports, delegate just the challenge to Duck DNS: build Caddy with `xcaddy build --with github.com/caddy-dns/duckdns`, add a CNAME from `_acme-challenge.loot.example.org` to a free `something.duckdns.org`, forward the router's port 8443 to the host's 443, and use:

```
loot.example.org {
	tls {
		dns duckdns {$DUCKDNS_TOKEN} {
			override_domain {$DUCKDNS_DOMAIN}
		}
		propagation_delay 30s
		propagation_timeout -1
	}
	handle /api/* {
		reverse_proxy bot:8080
	}
	handle {
		respond 404
	}
}
```

The bot address is then `https://loot.example.org:8443`. Keep the Duck DNS token in an env file next to the override, out of git like `.env`.

### Backups

Everything is in the one SQLite file. A consistent copy while the bot runs: `sqlite3 data/noctis-loot.db ".backup backup.db"` (Docker: `docker compose exec bot python -c "import sqlite3; sqlite3.connect('/data/noctis-loot.db').backup(sqlite3.connect('/data/backup.db'))"`).

### Without the loot list

A guild that councils every item in game may have nothing to vote on in Discord, and want only the [raid check](#the-raid-check) and the [loot history](#loot-history). Leave `CHANNEL_LOOT_OFFICERS`, `CHANNEL_LOOT_ITEMS`, `CHANNEL_LOOT_PRIORITIES` and `CHANNEL_LOOT_LOG` blank and set `CHANNEL_RAID_LOGS` and `CHANNEL_LOOT_HISTORY`. There are then no item posts, votes or #loot-log, and of the `/loot` commands only `token`, `winner`, `remove` and `otherguild` are there. With only some of the four set, the bot says which are missing and doesn't start; the same if the loot page or its parts (`WEB_URL`, `DISCORD_NOTICES`, `REVEALED_WATCH`) are on without them.

The loot history still needs the companion app on an officer's PC. In game, loot masters turn on **Council for every item** (`/nlc councilall on`). `/milestones settings guild:<your guild>` tells the bot the guild's name, so that an officer's raids with another guild are left out; it turns nothing else on.

### Two guilds on one server

Each guild has its own bot: its own Discord application, folder, `.env` and database. In the second one's `.env` set `BOT_NAME` (`other-guild-loot`, say) and `HOST_PORT` (`8081`) **before its first start**: without them `docker compose up` in the second folder takes the place of the first guild's bot. The container is then `other-guild-loot-bot`, the database volume `other-guild-loot_loot-data`, and the API is on `127.0.0.1:8081`. The first bot sets neither.

Give the second bot an address of its own in the reverse proxy, forwarded to its port. A Caddy container reaches it as `host.docker.internal:8081` on Docker Desktop. Don't put the two bots on one Docker network: both are called `bot` there, and either could get the other's uploads.

---

## Using it in Discord

| | Who | |
|---|---|---|
| `/loot add <item> [name] [slot] [source] [quality] [found]` | officers | Puts an item on the list and posts it to #loot-officers and #loot-items. `item` is a Wowhead link, an in-game link or the item ID; the name, slot and quality come from Wowhead's Forever data (Classic's when Forever's doesn't have it), or type the name if Wowhead doesn't know the item. Slot ("Waist · Cloth") and source ("Molten Core, Gehennas") are optional text. `found` says where an item that hasn't dropped for us was seen (Wowhead, another guild's raid). Using it again on the same item updates the details. |
| `/loot import [text] [file] [found]` | officers | Puts items found outside our raids on the list, so they can be decided before they drop for us. Paste Wowhead links, in-game links or IDs in `text`, or attach another guild's RCLootCouncil or oxm.gg CSV export in `file` (their item IDs, raids and bosses are used; who won is not). Just for you, it first shows what it would add, with **Import** and **Cancel**. Items already on the list are left alone, except that one without a source gets the CSV's. |
| **Import** (or the raid menu) / **Not this one** | officers | Under a post of an [epic seen by other players](#epics-seen-by-other-players) in #loot-officers. Importing puts the item on the list and turns that post into its vote; **Not this one** leaves it off and removes the post. The first officer's answer stands. |
| **Council** / **Roll** buttons | officers | One vote each, press the other button to change it. Decided once an option has `VOTES_TO_DECIDE` votes and more than the other. |
| **Set priority** button | officers | A short text such as "Warlock priority", shown in #loot-items, #loot-priorities and in game. Empty clears it. |
| **Suggest for council** button | everyone | On roll and undecided items in #loot-items. Press again to take it back. |
| `/loot priorities [raid] [day]` | officers | Posts the council items and priorities to #loot-priorities, then the paragraph about everything else being rolled. `day` is the heading ("Thursday 30 Oct"; default today). |
| `/loot remove <item> [not_loot]` | officers | Takes an item that hasn't dropped for us off the list: its two posts, its votes, suggestions and priority go, and the game forgets its decision at the next login. The game's own copy of it doesn't bring it back; `/loot add`, an import or the item dropping does. An item that has dropped stays: it's part of the raids' record. `not_loot: True` is for what drops but isn't loot the raid hands out (a shard every boss gives, a quest piece): it goes even though it has dropped, with its drops, and stays off whatever the game uploads, until `/loot add` or the loot master handing one out with the addon brings it back. One that was handed out stays. |
| `/loot otherguild <raid> [ours]` | officers | For a raid night an officer spent with another guild, whose drops would count as ours. From addon 1.1.0 and companion 0.2.8 on, the bot leaves such a raid out by itself: the addon says whose raid it was (the guild more than half the raid is in, else its leader's), and any but the guild set with `/milestones settings` isn't ours. This is for older addons, and for when that's wrong. Pick the night from the list ("Hyjal Summit · Thursday 10 Dec") and its drops and awards stop counting, now and in every later upload: the items stay on the list as seen in another guild's raid, with the boss they dropped from, behind #loot-items' spoiler until they drop for us, and the night's #loot-log post goes. `ours: True` takes it back, or says a raid the bot left out by itself was ours after all; the drops return with the next upload. |
| `/loot status [item]` | everyone | Just for you: what's decided, or one item. |
| `/loot token` | officers | Just for you: a token for the companion app. Running it again replaces the old one, and it stops working when you're no longer an officer. |
| `/milestones settings [guild] [channel] [levels] [announce]` | officers | Just for you: shows or changes the [level milestones](#level-milestones). |
| `/roster settings [channel] [min_level] [hide_ranks] [alt_ranks] [show]` | officers | Just for you: shows or changes the [guild roster channel](#guild-roster-channel). |
| `/roster forecast [channel] [show]` | officers | Just for you: shows or changes the [road to max level](#road-to-max-level) channel. |
| `/loot wcl <link>` | officers | Links a Warcraft Logs report to its night's #loot-log post: "Warcraft Logs" under the heading, and each boss heading to that boss's kill (the last one before its loot went out). The post that takes it is the one on the report's night whose loot falls in the report's time; a report linked before the upload is used once the loot comes. Linking another report that holds that night's loot replaces it. The report must be public or unlisted. Needs `WCL_CLIENT_ID` and `WCL_CLIENT_SECRET`. |
| `/raidcheck [link] [file]` | officers | The raid check (below) for a Warcraft Logs report or a combat log file, shown only to you. |
| `/myraid join <character>` | everyone | [A private summary of your own play](#personal-raid-summaries) from every raid, from then on. Join again with another character for an alt. |
| `/myraid when`, `/myraid last`, `/myraid bests`, `/myraid stop` | everyone | After each pull or for the night only; your newest raid's summary again, and your personal best on each boss, both shown only to you; no more of them, and what was kept about you is deleted. |
| `/myraid panel` | officers | Posts a message with a button to join. |
| `/myraid list`, `/myraid unlink <character>` | officers | Who gets summaries for which character, and undoing a wrong one. Neither shows anyone's summaries. |

The posts are edited in place as votes, priorities, suggestions and uploads change things; restarting the bot never reposts. If a post is deleted, the bot posts it again on the next change.

An item that hasn't dropped for us yet is behind a spoiler on #loot-items and #loot-priorities (its name, picture and details; tap to see them), for raiders who'd rather not see loot before it drops. Its status, priority and Suggest button stay visible. The officers' post shows it plainly, with where it was found. The spoiler goes once it drops in our raid.

### The raid check

The addon turns the game's combat log on by itself when an officer enters a raid (`/nlc logging`).

Post a Warcraft Logs link, or the game's own combat log (`WoWCombatLog-….txt`, better as a `.zip` or `.gz`), in the `CHANNEL_RAID_LOGS` channel, and the bot answers with:

- **what to fix first**, in words, and what was kept up well;
- **a picture of the debuffs on each boss**: Thunder Clap, Demoralizing Shout or Roar, Sunder or Expose Armor, Curse of the Elements, Faerie Fire, Judgement of Wisdom, Hunter's Mark. Only those the raid has a class for. Uptime is the share of the whole fight, as Warcraft Logs shows it, with all pulls of a boss added up; pulls under 20 seconds are left out;
- **a picture of the raiders**: flask or elixir and food at each pull, potions used in boss pulls (runes and healthstones too) and deaths.

Raid buffs (Fortitude, Mark of the Wild, Kings, Intellect, Spirit) are read from what falls off people as they die, the only moment a log shows them for certain. The game's list at the pull leaves some flasks and elixirs out, Forever's own among them (the Flasks of Natural Accuracy, Aggression and Precision). Those show only when they run out; the bot then counts them for the two hours (an elixir: one) before that. Someone whose flask hasn't run out yet looks the same as someone without, so the picture's count is what was seen, and nobody is called out over it. Food is only ever on that list, so the picture shows the pulls it was seen at, and the advice leaves it out.

**During a raid**, run Warcraft Logs' uploader in live mode and post the report's link once, before the first pull if you like. The bot keeps that one post up to date: within a minute or two of each pull reaching Warcraft Logs, the figures take it in, with a line for the last pull on its own ("**Pull 14**, Ancient of Decay, wipe at 12% after 2:10: Thunder Clap 8%, Demo Shout or Roar 50%."). It stops an hour after the last thing in the report, or when the post is deleted. Looking costs about 1 of the API's 1000 points an hour each minute, and bringing the post up to date about 12 (less with the summaries below on: pulls already fetched for them aren't asked for again).

**Check again** under the answer reads a Warcraft Logs report once more, whenever you like. The raid check stores nothing of a log: a file is read in memory and forgotten, and for a report being followed only the link and where the post is are kept, until it's over. Files can be 100 MB at most (and no bigger than Discord lets you post). The file reader follows the modern client's log format and hasn't been tried on a file from WoW: Forever yet.

### Raid progress

With `CHANNEL_RAID_PROGRESS` set, the bot keeps one post there with every WoW: Forever raid and how far the guild is: bosses down, when each first died and after how many tries, and for those still standing the best try so far. While a raid is being logged live, a **Raiding now** line on top shows the boss, the tries tonight and the best one, within a minute or two of each pull reaching Warcraft Logs.

- It reads the WoW: Forever reports (`forever.warcraftlogs.com`) anyone links in `CHANNEL_RAID_LOGS` or `CHANNEL_RAID_LINKS`. A report counts if at least half the people in it are in the guild's roster (from the level milestones' upload), or if it was uploaded to a guild of that name on Warcraft Logs and at least three are. Until there's a roster, an officer adds each with `/progress add`. Two people's logs of one raid count once, and pulls under 20 seconds don't count.
- `/progress add <link>` (officers) counts an older report, or one it left out; `/progress remove <link>` takes one off for good.
- Kills nobody logged aren't on it. The raids and bosses are Warcraft Logs' list, asked for once a day, so a new raid appears by itself. A minute's look costs about 1 of the API's 1000 points an hour, shared with the raid check's and the summaries'. With more than three reports being logged at once each is looked at less often, so that looking never takes more than about 300 of them. Once 700 of the hour's points are gone, for whatever reason, the reports being followed wait for the next hour; what officers ask for still works.

### Loot history

With `CHANNEL_LOOT_HISTORY` set, the bot keeps a post there for each raid night: every drop by boss, and who got it. `CHANNEL_LOOT_LOG` has only what was handed out with the addon; this has everything the officers' games saw.

- Who got it comes from the award, when the addon was used (with how: the council's vote, the roll, disenchanted), otherwise from the game's loot chat, which the addon notes from 0.1.7 on and the companion sends from 0.2.6 on. Under master loot that's whoever the item was handed to: one traded on afterwards still shows the first.
- `/loot winner` (officers) corrects or fills in one: pick the drop (each copy is on the list by itself), then the raider, or `Disenchanted`; `none` goes back to what the game saw. It holds whatever the officers' games upload afterwards.
- Raids with another guild (`/loot otherguild`, or left out by the bot itself), and items taken off as not loot, aren't on it.

### Personal raid summaries

For raiders who want it: a short private message about their own play, after each boss pull while the raid is being logged and once for the night.

> **Ancient of Decay**
> Try 15 · 3:48
> ▰▰▰▱▱▱▱▱▱▱ boss at 30% · **the raid's best try so far**
>
> **Went well**
> - **Holy Shield** up for 100% of hits (earlier tries: 83%).
>
> **💡 For next time**
> - You died at 2:43 to **Rotting Breath** and melee hits. **Templar's Bulwark** was ready: press it when you get low.

Each is a card, green for a kill and amber for a wipe; the night's is one card with every boss on it.

`/myraid join` once, with a character's name, covers every raid from then on: whenever someone links a Warcraft Logs report in `CHANNEL_RAID_LOGS` or `CHANNEL_RAID_LINKS` that has the character in it. Run Warcraft Logs' uploader in live mode and link the report at the start, and each pull's message comes a minute or two after the pull; a report linked after the raid gives the night's message only.

- **You're only compared with yourself**: your earlier tries on that boss that night, else the last raid that had it, else your last raid. No ranks, no averages, and nobody else is named.
- **At most two things that went well and two for next time**, the ones that matter for your class and role, and what hit you that you could have avoided.
- **Personal bests on every kill**, against your own kills of that boss in that spec: damage per second, for tanks also how many of the hits they took had their block up, and for healers the least overhealing (on a kill where they healed about as much as usual, since how much there is to heal is up to the raid; healing per second is shown beside it). The figures are the ones Warcraft Logs shows. A kill spent on dispels or running from the boss isn't held against your best. `/myraid bests` lists them all.
- **Only what the log proves.** Pulls you were alive for less than 40 seconds of aren't judged, nor is what happens once a third of the raid is dead. Flasks and food are left out (see above), and so are jobs several people share.
- **Only you see yours.** The messages are direct messages; officers can see who joined with which character, to undo a wrong one, but not the summaries. Anyone can name any character nobody else has, since Forever links none to Discord accounts.

It knows the bosses in [`bot/bosses.py`](bot/bosses.py) and the specs in [`bot/specs.py`](bot/specs.py). On another boss the message covers how you played, for another spec deaths and the boss, and it says so; the bot's owner gets a direct message, once for each, saying what's missing and in which log.

**What's kept.** A report is fetched only if someone who joined is in it, each pull once (from 2 of the API's points, for a short one); the same raid logged by two people is read once. The pulls' events are kept as files beside the database for 30 days. In the database: who joined with which character, and for those characters a small set of numbers for each pull, so raids can be compared. `/myraid stop` deletes a person's. If their direct messages are closed, joining says so and sets nothing up.

### The loot page

The same list as one web page: every item with filters (raid, boss, slot, type, class, status), a switch for items that haven't dropped for us yet (hidden until you turn it on, and remembered in your browser), **Suggest for council** for raiders, and for officers their votes, priorities and the [epics seen by other players](#epics-seen-by-other-players). A vote or suggestion on the page is the same vote as the button in Discord: the posts follow, and so does the game. Hold the mouse over an item's picture or name for its tooltip, laid out as the game's (name in the quality's colour, slot and type, damage and speed, stats, effects in green, a set's pieces and bonuses, sell price); on a phone, tap the row and it's inside. The tooltip is Wowhead's for Forever, kept by the bot: the page itself still loads nothing from anywhere else.

Officers can also say **where an item drops** when they know better than Wowhead, or Wowhead doesn't say: open the item's row, pick the raid and type the boss (the box suggests the bosses already on the list, so one boss is spelt one way; **Trash**, the first suggestion, is for what no boss drops, and gets its own group after the raid's bosses), **Save**. That is shown from then on, on the page and on the Discord posts; saving both empty goes back to what the game or Wowhead say. The raid the game has seen an item drop in can't be changed, only its boss. On the Newly seen tab the same boss box is on every item Wowhead names no boss for, and is saved with **Add to the list**.

Officers also get **Open discussion** on an item: the bot posts one line in #loot-officers and starts a thread on it, named after the item, and the page links to it from then on. Only items somebody wants to talk about get a thread. Delete the thread in Discord and its line goes with it. (The bot needs **Create Public Threads** in #loot-officers for this.)

To turn it on:

1. In the Discord application, **OAuth2**: add the redirect `https://loot.example.org/auth/callback` (your address), and copy the **Client Secret**.
2. In `.env`: `WEB_URL=https://loot.example.org`, `DISCORD_CLIENT_SECRET=` the secret, and `VIEWER_ROLE_IDS=` the roles that may read #loot-items (officers are let in by `OFFICER_ROLE_ID`).
3. In the reverse proxy, forward `/loot/*` and `/auth/*` to the bot as well as `/api/*`.

#### Discord as notices

With the page on, the posts per item are the same list twice. `DISCORD_NOTICES=1` in `.env` hands the list to the page and leaves Discord to say that something happened:

- **#loot-items** keeps one line saying where the list is. After a raid it gets one line for the night's **first drops** (each name links to its row on the page), and one a day for what the officers **decided**. An item that hasn't dropped for us is never named there, only counted.
- **#loot-officers** has at most two lines: how many items have **no decision yet**, and how many [epics seen by other players](#epics-seen-by-other-players) **wait to go on the list or be dismissed**, each with a link to that tab of the page. A line follows its count and goes when nothing waits. When more arrives after a quiet hour the line is sent afresh, so the channel shows something new; within the hour it is edited where it stands. Discussion threads opened from the page are there too.
- **#loot-log** and `/loot priorities` are as before.

The posts per item already in the two channels are deleted when it is turned on, and the newly seen epics wait on the page's Newly seen tab with no post each. Nothing is lost: votes, suggestions and priorities are in the bot's database, not in the posts. Drops and decisions from before it was turned on aren't announced. Take the setting out again and the notices go and every item gets its posts back.

**What the page knows about you.** "Sign in with Discord" asks Discord for one thing: who you are (the `identify` scope: your account's ID and name; no email, no list of your servers, no messages). The bot then looks that account up in its own server, as it can any member, to read its roles, and hands Discord's token straight back; it is never stored. What's kept is a session: a random token in a cookie in your browser and its hash in the bot's database, for 30 days or until you press **Sign out**. Roles are read again as you use the page, at most once a minute, so a role taken away in Discord closes the page. While Discord can't be asked, raiders can go on reading for up to an hour after the last answer; signing in, changing anything and the officers' part wait. The page loads nothing from anywhere but the bot (no fonts, scripts or trackers from elsewhere), and your votes and suggestions are stored under your Discord ID and server name, as the buttons' are.

### Epics seen by other players

Forever keeps raid loot out of the game files: an item's details reach a player's game only once that player has seen the item. [ForeverChanges](https://foreverchanges.pro/hidden-items) gathers what players' games have seen and lists the latest. With `REVEALED_WATCH=1` in `.env` the bot reads that one page when it starts and every six hours, and gives each epic it hasn't shown before a post of its own in #loot-officers, drawn like the item's own post: icon, name, item level, slot, the Wowhead link, and where it drops when Wowhead says.

- **Import** (shown when Wowhead says where the item drops) puts it on the list. When Wowhead doesn't say yet, a menu takes its place: pick the raid it's from (`RAIDS` in `.env`) or "Raid not known". Either way that same post turns into the item's vote, with Council, Roll and Set priority, and the item appears in #loot-items behind a spoiler, marked "seen in game by other players".
- **Not this one** leaves the item off the list and removes its post, for things that aren't raid loot or that we decide another way: a tier piece bought with a token, say, when the vote belongs on the token. `/loot import` with the item's ID still adds it later. An officer deleting the post by hand does the same.
- Nothing goes on the list until an officer says so, and `/loot remove` takes one off again. Each item is shown once, and one already on the list isn't shown at all.
- Only epics and legendaries are shown. A token of lower quality isn't; add it with `/loot add`.
- A post that's waiting follows what's known: once Wowhead learns where the item drops, the menu gives way to **Import** and the source.
- It's off unless you turn it on, and it's somebody else's site: its terms ask visitors not to overload it with automated requests and not to republish its data wholesale. The bot takes the ID, name, quality, item level and slot of the items on that page, for the officers' list. If the page's layout changes the bot logs a warning and shows nothing new until its reader (`bot/revealed.py`) is brought up to date.

**Not enchanting materials.** What disenchanting gives (a Nexus Crystal, a shard) is announced in loot chat like a drop, and addon versions before 0.1.5 uploaded it as one. Once Wowhead's data says an item is an enchanting material the bot takes it off the list with its posts, and leaves it out of later uploads and of the epics shown to the officers; one an officer adds with `/loot add`, decides on or awards stays.

**Epics and up.** Rares and below that the game saw drop don't go on the list. One an officer adds with `/loot add`, decides on in game or hands out with the addon does.

**Only your raids.** An item Wowhead places in a raid, dungeon or zone that isn't in `RAIDS` gets no post, and one already posted is removed when Wowhead places it. One nobody can place yet is shown, for the officers to say. Add a raid to `RAIDS` and its items come back.

**Where an item drops.** For every item on the list that hasn't dropped for us and has no source typed in, the bot asks Wowhead's item feed for Forever (`wowhead.com/forever/item=<id>&xml`) what drops it and in which zone, and shows that as the item's source ("Hyjal Summit, Bandalar, Summit Guardian") until our own raid or an officer says otherwise. Wowhead learns a new raid's loot from its users over the first weeks, so the bot asks again daily. This comes with `WOWHEAD_LOOKUP`.

**When Blizzard changes an item**, the new stats are picked up the same way: everything on the list, and everything waiting for the officers, is asked about again once a day. An item keeps its number, and with it its votes and priority.

**Stats.** An item Wowhead's Forever database has shows its tooltip under its name on the officers' post and in #loot-items (there behind the spoiler until it drops for us): item level and binding, then one line for each number ("529 Armor", "+24 Strength"; a weapon's damage and speed share one, as in the game) and each Equip, Use or Chance on hit effect. They are Wowhead's, read once when the item is looked up.

### Level milestones

The bot congratulates guild members in a channel of your choice when they reach level 10, 20, 30, 40, 50 and 60: "Vespera Ashward reached level 40", in their class colour, with their class and rank. Reaching the top level also says how many in the guild got there before them.

It takes three things: officers who want to help turn it on in the addon, the companion app (which sends what the addon noticed), and one officer setting it up in Discord:

```
/nlc milestones on                                                      (in game, each officer)
/milestones settings guild:Noctis channel:#milestones announce:True     (in Discord, once)
```

- **In game** it's off for everyone until `/nlc milestones on` (it then counts for every character on that WoW account), and even then it only works on characters whose guild rank is an officer's (the game's own permission: officer chat or officer notes). On anyone else's character it doesn't read the roster, save it or say anything. While it's on, the addon reads the guild roster every minute, so it sees anyone's level, not only yours. `/nlc milestones off` stops it.

- **guild** is the in-game guild's name. An officer's characters in other guilds are kept apart by the addon, and the companion sends only this guild's roster, so forgetting to switch the addon off on an alt does no harm.
- **levels** changes which levels are congratulated, e.g. `levels:10, 20, 30, 40, 50, 60`.
- **announce:False** stops it; while it's off, uploads are ignored. Turning it on announces only what's noticed from then on.
- Give the bot View Channel and Send Messages in the channel.

Things to know:

- The game writes the addon's file when you log out or `/reload`, so congratulations arrive then, not the moment someone levels. Each post says when the level-up was noticed.
- A level is seen only while an officer with the addon is online. Someone who went from 18 to 31 in between gets one post, for 30.
- Each milestone is posted once, whichever officer noticed it first, and never after a higher one. Level-ups noticed more than 7 days before they reach the bot aren't posted.
- A character deleted and made again under the same name starts over: the bot sees it when their level-ups begin again from a lower level, or a newer roster shows them three or more levels lower. The first one's posts stay, and the new one gets its own milestones, roster level and forecast.
- The first time the addon reads a guild it notes everyone's level and posts nothing.

In game, the addon can also tell you, off until you turn it on (`/nlc milestones` alone shows where things stand):

- `/nlc milestones tell on`: a line in your own chat window when someone reaches a milestone. Nothing is sent; only you see it. Level-ups found at login after time away say so ("caught up: last seen at level 18").
- `/nlc milestones sound on`: a sound when someone reaches a milestone, your cue to `/reload`, since the companion can only send it to Discord after the game saves. Turning it on plays it once so you know what to listen for. It uses your sound effects volume.
- `/nlc milestones levels 10, 20, 30` changes the levels told about in game (`/nlc milestones levels default` puts back 10 to 60). The bot's levels are set in Discord.

### Guild roster channel

The bot can keep one post in a channel listing the guild's characters, laid out like a Raid-Helper sign-up: a gold embed titled "Noctis · Guild roster", a row of counters (members, how many at the top level, when the roster was last read), the count per rank, then a column per class, three side by side in alphabetical order, each headed with the class's icon, name and count and listing its characters by level (`60` **Thorgar Ironvale**). It's edited in place as people level, join or leave. A class too long for its column carries on just below it; only a guild too big for one Discord message (25 columns or 6000 characters) gets a second post under the first. The roster comes with the level milestones upload, so milestones must be on with a guild (above), and only companions from 0.2.4 send what it needs.

```
/roster settings channel:#roster hide_ranks:Trial show:True     (in Discord, once)
```

- **channel** is any channel you pick; the bot sets no permissions there, so it's for officers unless the channel is open to others. Give the bot View Channel and Send Messages. Changing it moves the posts: the old ones are deleted.
- **min_level** lists characters at that level and above (default 10). **hide_ranks** leaves out these ranks, e.g. `Trial` (`none` shows every rank).
- **alt_ranks** lists these ranks apart, e.g. `Alt, Officer Alt`: the roster becomes "Mains", with an "Alts" post under it (`none` puts everyone back in one roster).
- **show:False** stops updating; the posts stay as they are.
- Someone has left once a later roster read by any officer doesn't have them. When the roster grows into a second post or shrinks back to one, or a post was deleted, the bot deletes its roster posts and posts them again.
- The class icons are Wowhead's, uploaded once as the bot's own emojis (`class_warrior`, ...); until they're there (or while Wowhead isn't answering) the columns are headed without them, and the post is edited when they arrive.

### Road to max level

The bot can also keep a rough forecast of when each character reaches the top level (the highest milestone level, 60 by default), in a channel of its own:

```
/roster forecast channel:#road-to-60 show:True     (in Discord, once)
```

- One gold embed, "Noctis · Road to 60", edited in place: how many are there already, how many are on the way, then who is expected within a week, within a month and later, soonest first, each with a range of dates (`58` **Thorgar Ironvale** · 24 Nov – 2 Dec).
- It lists who the roster lists (`/roster settings`: minimum level, hidden ranks) except the roster's `alt_ranks`: the forecast is for mains. It works whether or not the roster channel itself is on. The bot sets no permissions: pick a channel only officers can see if it's for officers.
- **How it's worked out:** the game shows another player's level, not their experience, so the bot measures pace between the level-ups officers' addons noticed in the last two weeks, weighed by how long each level takes, and carries it forward. A level's weight is its experience (Classic's table) divided by what a monster of that level gives (45 + 5 × level), because the same evening's play earns more experience the higher you are: quests and kills both pay more. By that measure level 30 is 21% of the way to 60, 40 is 40% and 50 is 66% (by experience alone they'd be 12%, 28% and 56%, and low-level characters would be forecast far too late). A character that goes quiet slips later with every roster read.
- Each name follows its class's icon, as in the roster.
- **How good each estimate is** shows before the name: a green circle for good data (four or more level-ups over three days or more, each noticed soon after it happened), yellow for less to go on, orange for thin (a single level-up, less than a day of play, or level-ups noticed long after). Characters without an estimate are listed under **Quiet** (no level-up in two weeks, or over a year away at their pace) or **No history yet** (joined lately, or not seen levelling: the bot needs level-ups noticed at two different times, and at least two days since the first one it measures from, because one evening shows how fast someone levels, not how often they play).
- **How rough it is:** a level-up is only known to within the gap between two roster reads: a minute while an officer with milestones on is online, hours when none was. The more officers have it on, the better. The range is never narrower than a quarter earlier to half as long again, because people's play isn't steady. Companions from 0.2.5 also send when the character was last seen at the old level, which tells the bot how wide each gap was.
- The addon keeps level-ups for 30 days; the bot keeps every one it's sent, so the forecast starts from whatever the officers' files still hold.
---

## For officers: the companion app

A small window, and an owl in the tray by the clock. It checks the addon's saved file every 30 seconds, uploads it when it changes, and keeps the decisions addon up to date. Closing the window keeps it running in the tray; **Quit** is in the tray icon's menu.

**Install:** download `NoctisLootCompanion.exe` from the [latest release](../../releases/latest), put it in a folder of its own (its settings and log go beside it) and run it. It needs Windows 10 or 11: the window is Windows' own WebView2. The `.exe` isn't code-signed, so Windows may say it "protected your PC": **More info**, then **Run anyway**. [Checking the .exe](#checking-the-exe) shows how to make sure it's the one built from this code.

The first run asks for three things, then **Connect** checks them with the bot before saving:

1. **The WoW: Forever folder.** It suggests one it found, usually `C:\Program Files (x86)\World of Warcraft\_forever_`; **Browse…** picks another.
2. **The bot address**, e.g. `https://loot.example.org`. Your guild's release fills it in; otherwise ask whoever runs the bot.
3. **Your token**: type `/loot token` in Discord and paste it.

**Start with Windows**, on unless you untick it, starts it in the tray when you sign in.

The window then shows whether it's connected to the bot, the last upload, which decisions the game has, the folder it watches and what it's done lately. **Upload now** sends the saved file again straight away, and the gear opens the settings. The tray icon pops up a notification when it uploads something new, when it writes new decisions, and when it needs a new token.

**Version and updates:** the window's header and the tray icon's tooltip show the version (the `.exe`'s Properties → Details too). When a newer one is released, the window shows "Companion 0.2.3 is out" with a link to its page on GitHub to copy, and the tray tells you once. It downloads nothing and opens nothing: you download the new `.exe` and put it in place of the old one (quit first, from the tray), and your settings stay. **Not now** hides the notice until the next version. The companion doesn't ask GitHub itself: the bot does, and adds the version number to the decisions it sends anyway, so there's no extra check; the link is built into the app, so it always points at this project's releases. If `/loot token` is used again for your Discord account, the old token stops working: the window turns red and asks for the new one. Uploads wait until then; nothing is lost.

It keeps its settings and token in `companion.ini`, and its log in `companion.log`, next to the app (or in `%APPDATA%\NoctisLoot\` if that folder isn't writable). Starting it again while it runs brings up the window of the copy that's running.

**From the code:** install Python 3.11 from python.org, download this project, and in its folder run `python -m pip install -r requirements-companion.txt`, then `python -m companion`. Without those packages, or with `--console`, it runs in the console instead and asks its questions there; `--setup` asks them again, and `--once` does one pass and exits.

What it does each pass:

- For every `WTF\Account\*\SavedVariables\NoctisLootCouncil.lua` that changed since it last uploaded: reads it and sends it to the bot. (The game writes it at `/reload` and logout.)
- If you turned milestones on in game: from each of those files, sends your guild's roster and level-ups (only while the bot has milestones on), for the milestones and the guild roster channel.
- Fetches the decisions, and if they changed, writes `Interface\AddOns\NoctisLootDecisions\` (two `.toc` files and `Decisions.lua`). The game loads it at the next `/reload` or login. It shows in the AddOns list as "Noctis Loot Decisions", beside the main addon with its icon; leave it enabled.

### What it reads, writes and sends

All of it is in a few short files: `companion/savedfile.py` (what it takes from the saved file), `companion/client.py` (the only part that talks to the network), and `companion/ui.py` with `companion/page.html` (the window). A test, `tests/companion/test_what_it_touches.py`, fails if:

- any part but `client.py` imports networking;
- any part but `ui.py` uses code from outside Python's standard library (the window uses pywebview, pystray and Pillow, at the versions pinned in `requirements-companion.txt`);
- it starts other programs or runs code it's given;
- the window's page could load anything from the internet.

It **reads**:

- `WTF\Account\*\SavedVariables\NoctisLootCouncil.lua`, the addon's saved file, for each account on the PC. Its milestones part is there only if you typed `/nlc milestones on`; without it, or while it's off, the companion does nothing about milestones and doesn't even ask the bot about them.
- Nothing else in the game folder.
- At setup only: whether WoW is in the usual folders, and where Battle.net installed it (from the registry), to suggest the `_forever_` folder.

It **writes**:

- `Interface\AddOns\NoctisLootDecisions\` (two `.toc` files and `Decisions.lua`). Nothing else in the game folder.
- `companion.ini` (your settings and token) and `companion.log`, next to the app or in `%APPDATA%\NoctisLoot\`, with `companion.lock` and `companion.show` beside them, which keep it to one copy.
- With **Start with Windows** on: one value, `Noctis Loot companion`, under `HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run`, which starts it in the tray at sign-in. Turning it off removes the value.

It **talks to** the bot address in `companion.ini` (and a second bot's, only if you add one there: see [below](#a-second-guilds-bot)), and nowhere else:

- `POST /api/upload`, with what the saved file holds about raid loot: the items (name, link, quality, where and when they dropped, the decision and note), the drops it saw, who the game's loot chat said received each one (name and class), and the awards (who won what, their class, how, the roll, the note and bid tags; from addon 0.1.8 on also those another loot master made while you were in the raid) and those taken back with `/nlc undo`, the name of the guild whose raid each of these was from (addon 1.1.0 on, so the bot can leave out a raid with another guild), and the name of the character that uploaded. The account folder's name stays on your PC.
- `GET /api/decisions`: the council and roll decisions, and the newest companion version (for the update notice).
- With milestones on in game only: `GET /api/milestones` (whether the bot is taking level-ups, and for which guild; asked at most every 10 minutes), then, while it is, `POST /api/milestones` with that guild's roster as your addon saw it (each member's name, class, level, rank and when your addon last saw them in the roster, and when it last read the roster, so the bot can tell who has left), the level-ups it noticed (who, from which level to which, when, and when it last saw them at the old level) and the name of the character that uploaded. The rosters of any other guild your characters are in stay on your PC.

All of these carry your token. It tells the bot the upload is yours, and does nothing else: the bot accepts it for these requests only, and it gives no access to your Discord or Battle.net account. `/loot token` replaces it, and the bot stops taking it when its owner is no longer an officer in Discord (checked at most once a minute). The app sends it only to the bot address it was entered for, over `https://` (plain `http://` only to your own PC), and doesn't follow the bot to another server: a new address needs its own token.

The window loads nothing: its page, pictures and font are inside the app, shown by WebView2 in private mode (no cookies or history kept), and the page's Content-Security-Policy refuses to load anything from anywhere. There's no auto-update and no analytics. A new version is a new download, when you choose: the update notice only tells you one is out. To see the connections for yourself, Resource Monitor's Network tab (or Sysinternals TCPView) shows it connecting to the bot alone.

### A second guild's bot

For an officer who also raids with another guild that has its own copy of the bot. Quit the app, add this to `companion.ini` with the token from `/loot token` in that guild's Discord, and start it again:

```
[second]
guild = Their Guild
bot_url = https://loot.their-guild.example.org
token = 
```

That bot gets a `POST /api/upload` with the loot of the raids the addon noted as that guild's (addon 1.1.0 on): the items that dropped there, the drops, who received them, and awards you made there and took back. It isn't sent anything else: not your own guild's raids, decisions or notes, not a raid with no guild noted, not level-ups. Nothing is read from it either: the game's decisions come from your own bot only. If it can't be reached or doesn't take the token, the app says so and carries on with yours.

### Checking the .exe

The released `.exe` isn't built on anyone's PC. GitHub Actions builds it from the commit a release's tag points at, after the companion's tests pass (`.github/workflows/companion-release.yml`), and publishes it on the Releases page. Two checks:

- **Your download is the released file.** In PowerShell, in the folder you saved it to, `Get-FileHash NoctisLootCompanion.exe` should print the SHA-256 shown on the release (also in its `SHA256SUMS.txt`).
- **The released file was built from this code.** GitHub signs a build provenance for each `.exe`, naming the repository, the commit and the workflow. With the [GitHub CLI](https://cli.github.com), `gh attestation verify NoctisLootCompanion.exe -R <owner>/<repository>` (as in this repository's address) prints them, and fails if the file was changed after GitHub built it. The release notes give the exact command.

The one thing in the `.exe` that isn't in the code is the bot address it fills in at setup, if the repository's `COMPANION_BOT_URL` setting has one. Setup shows it, and you can change it.

**Building it yourself:** `python -m pip install -r requirements-dev.txt`, then `python tools/package.py companion` builds `dist\NoctisLootCompanion.exe`. To fill in your bot's address for your officers (they can still change it), first create `companion\_guild.py` with one line, `BOT_URL = "https://loot.example.org"`; git ignores that file.

---

## Trying it without Discord

```
python -m bot --new-token "Test"     # prints a token
python -m bot --api-only             # just the API on 127.0.0.1:8080
python -m companion                  # bot address http://127.0.0.1:8080, the token above
```

## Development

```
python -m pip install -r requirements-dev.txt
python -m pytest                          # the bot, the companion and the harness (below)
cd addon && luajit tests/run.lua          # the addon, against a fake WoW: Forever client
python tools/package.py all               # dist/: the addon zip, NoctisLootCompanion.exe, NoctisLootBot.zip
python addon/tools/install_dev.py "<WoW>\_forever_"   # a dev copy of the addon in game
```

**Releasing the addon:** bump `## Version` in the four `.toc` files (`addon/` and `raidtools/`, the raid tools players can turn off on their own), put a `## Noctis Loot Council <version>` section at the top of `addon/CHANGELOG.md`, commit and push, then `python tools/release_addon.py --upload`. It runs the addon's tests, builds the zip (only the `.toc` and `.lua` files, the LICENSE and the icon: CurseForge rejects scripts), uploads it to CurseForge for WoW Forever as a release, then tags `addon-v<version>` and makes a GitHub release with the same zip and that changelog section. It needs the CurseForge API token in `CURSE_API_KEY` and refuses unless everything is committed and pushed. `--versions` lists CurseForge's Forever game versions, for when the live client gets its own.

**Releasing the companion:** set `__version__` in `companion/__init__.py`, commit and push, then `git tag companion-v<version>` and `git push origin companion-v<version>`. The workflow refuses a tag that doesn't match the version. Set the repository variable `COMPANION_BOT_URL` (Settings, Secrets and variables, Actions, Variables) to prefill your bot's address.

The rules (vote tally, upload merge and de-duplication, post wording) are plain modules with no Discord import (`bot/rules.py`, `bot/upload.py`, `bot/store.py`, `bot/render.py`) and are tested directly; the API is tested with aiohttp's test client against a temporary database; the poster against fake channels; the companion end to end against the real API, and what its window shows and does without a window (`tests/companion/test_controller.py`).

### The test harness

`python -m pytest` also runs the three programs together, with Discord and the game faked (`harness/`, `tests/harness/`):

- **A fake Discord** (`harness/fake_discord.py`): a local server that speaks enough of Discord's REST API and gateway for the real bot to connect to it unchanged. Tests type slash commands, press buttons and fill in forms as officers and raiders, then read what the bot posted.
- **A raid realm** (`harness/realm/`): several players, each running the real addon in its own LuaJIT process on the fake WoW: Forever client from the addon's tests. The realm passes addon messages between them, rolls their `/roll`s and keeps their clocks together. Each player has their own PC folder, so the real companion app reads their saved files and writes their decisions just as it would on an officer's PC.
- **Scenarios**: a whole week (officers decide in Discord, the companion brings it into the game, a raid night with council votes and rolls, two officers upload, the bot posts the night and the new items, next week's game knows), plus checks of each part. With `dist/NoctisLootCompanion.exe` built, one scenario runs the built app.
- **Forever's API**: `harness/forever_api.json` lists the functions and events the Forever client has (from [forever-addon-kit](https://github.com/Thunderz96/forever-addon-kit) and [forever-addon-dev](https://github.com/imperial64/forever-addon-dev), MIT). A test fails if the fake client offers, or the addon uses, one the game doesn't have. Regenerate it with `python tools/forever_api.py <forever-addon-kit> <forever-addon-dev>`.

The realm needs LuaJIT on the PATH (or in `LUAJIT`); without it those tests are skipped. The fakes are only as right as our guesses about Discord and the game: the harness proves the parts agree with each other, not that Forever behaves as the fake client does.

## Not done yet

- The council hasn't run in a real raid yet (first planned for 7 January); rolls, loot noting and level milestones have.
- No command to revoke someone else's token: it stops by itself when they're no longer an officer, and `/loot token` replaces one's own.
- Only the winner's bid tags (BIS, Sidegrade...) reach the bot, with the award; the other bidders' tags stay in game. "NEW IN OUR RAID" posts show how many wanted an item, not what they tagged.
- The CSV export for oxm.gg from the bot isn't built; the addon's `/nlc export` makes it for now.
- Milestones are levels only. The roster also shows rank changes and the guild's event log shows who joined, so promotions (a trial passed) and welcomes could follow; they're held back while the guild fills up.
