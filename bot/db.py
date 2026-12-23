import pathlib
import sqlite3

from .rules import LAST_TIME, MAX_COPIES

SCHEMA = """
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

-- The official item list. `dirty` is a change counter: anything that changes what an item's
-- Discord posts show bumps it, and the poster clears it only if it hasn't moved since it rendered.
CREATE TABLE IF NOT EXISTS items (
    id            INTEGER PRIMARY KEY,           -- the game's item ID
    name          TEXT NOT NULL,
    link          TEXT,
    quality       INTEGER,
    slot          TEXT,                          -- free text from /loot add, e.g. "Waist · Cloth"
    source        TEXT,                          -- free text from /loot add, e.g. "Molten Core, Gehennas"
    inst          INTEGER,                       -- instance ID, from uploads
    first_at      INTEGER,
    last_at       INTEGER,
    seen          INTEGER NOT NULL DEFAULT 0,    -- the largest `seen` any upload reported
    added_by      TEXT,                          -- who used /loot add (NULL: it came from an upload)
    created_at    INTEGER NOT NULL,
    new_in_raid   INTEGER NOT NULL DEFAULT 0,    -- first reached the bot through an upload, already dropped
    decision      TEXT,                          -- 'council' / 'roll' from the officers' votes
    decided_at    INTEGER,
    cleared_at    INTEGER,                       -- decisions `at` that took the decision back ("none"); NULL once decided again
    priority      TEXT,
    priority_by   TEXT,
    game_handling TEXT,                          -- decision set in game, used only without a Discord one
    game_note     TEXT,
    game_by       TEXT,
    origin        TEXT,                          -- where an item was found before it dropped for us: wowhead, other_raid, revealed
    dirty         INTEGER NOT NULL DEFAULT 1
);

-- Items an officer took off the list (/loot remove). The game's copy of one it has never seen
-- drop doesn't bring it back; /loot add, an import or a drop does.
CREATE TABLE IF NOT EXISTS removed_items (
    item_id    INTEGER PRIMARY KEY,
    name       TEXT NOT NULL,
    removed_at INTEGER NOT NULL,
    removed_by TEXT,
    not_loot   INTEGER NOT NULL DEFAULT 0,       -- 1: it drops but isn't loot, so uploads leave it off (0: off until it drops)
    cleared_at INTEGER                           -- the decisions version that first told the game to forget it
);

-- Raid nights that weren't ours (/loot otherguild): an officer raided with another guild, and their
-- game uploaded what dropped there. Those drops and awards don't count; the items are on the list
-- as seen in another guild's raid.
CREATE TABLE IF NOT EXISTS other_raids (
    inst      INTEGER NOT NULL,                  -- the instance's ID, as drops have it
    night     TEXT NOT NULL,                     -- the raid night (rules.night_of), 2026-12-10
    marked_at INTEGER NOT NULL,
    marked_by TEXT,
    PRIMARY KEY (inst, night)
);

-- Raid nights an addon said were another guild's (1.0.2 on), left out without anyone marking them.
CREATE TABLE IF NOT EXISTS guild_raids (
    inst  INTEGER NOT NULL,
    night TEXT NOT NULL,
    guild TEXT NOT NULL,                         -- whose
    PRIMARY KEY (inst, night)
);

-- Those an officer said were ours after all (/loot otherguild ours).
CREATE TABLE IF NOT EXISTS our_raids (
    inst  INTEGER NOT NULL,
    night TEXT NOT NULL,
    PRIMARY KEY (inst, night)
);

CREATE TABLE IF NOT EXISTS item_sources (
    item_id INTEGER NOT NULL REFERENCES items(id),
    src     TEXT NOT NULL,                       -- e663 boss, n1234 trash, o5678 chest
    count   INTEGER NOT NULL,
    PRIMARY KEY (item_id, src)
);

CREATE TABLE IF NOT EXISTS votes (
    item_id   INTEGER NOT NULL REFERENCES items(id),
    user_id   INTEGER NOT NULL,
    user_name TEXT NOT NULL,
    choice    TEXT NOT NULL,
    at        INTEGER NOT NULL,
    PRIMARY KEY (item_id, user_id)
);

CREATE TABLE IF NOT EXISTS suggestions (
    item_id   INTEGER NOT NULL REFERENCES items(id),
    user_id   INTEGER NOT NULL,
    at        INTEGER NOT NULL,
    user_name TEXT,                              -- shown to the officers; NULL for suggestions made before 2026-10-28
    PRIMARY KEY (item_id, user_id)
);

-- What Wowhead says about an item (iteminfo.py): looked up once, or again a day later if its
-- Forever database didn't have it.
CREATE TABLE IF NOT EXISTS item_info (
    item_id    INTEGER PRIMARY KEY,
    found      INTEGER NOT NULL,
    icon       TEXT,
    slot       TEXT,
    fetched_at INTEGER NOT NULL,
    env        TEXT,                             -- forever or classic: the database that had it
    name       TEXT,
    quality    INTEGER,                          -- Forever's, used until the game reports one
    boss       TEXT,                             -- Forever's: what drops it and in which zone, shown
    zone       TEXT,                             -- until it drops for us or an officer says otherwise
    stats      TEXT,                             -- Forever's: the tooltip's lines ('' none; NULL: from before they were kept)
    material   INTEGER,                          -- Forever's: 1 an enchanting material, kept off the list (NULL: not known)
    tooltip    TEXT                              -- Forever's: the whole tooltip as the game's lines, JSON ('' none; NULL: from before it was kept)
);

-- The bot's own emoji for each icon, '<:inv_staff_13:123>', for item lines in lists.
CREATE TABLE IF NOT EXISTS icon_emojis (
    icon  TEXT PRIMARY KEY,
    emoji TEXT NOT NULL
);

-- Each icon's picture, for the item's name drawn in its quality colour (titleimage.py).
CREATE TABLE IF NOT EXISTS icon_images (
    icon  TEXT PRIMARY KEY,
    image BLOB NOT NULL
);

CREATE TABLE IF NOT EXISTS encounters (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    inst INTEGER
);

CREATE TABLE IF NOT EXISTS instances (
    id   INTEGER PRIMARY KEY,
    name TEXT NOT NULL
);

-- Drops, de-duplicated across officers: reports of the same item and source within 15 minutes of
-- each other are one drop (rules.same_drop), and `n` is the most copies any one upload saw of it.
-- (Before 2026-10-29 one drop could be several rows; their `n` add up.)
CREATE TABLE IF NOT EXISTS drops (
    id      INTEGER PRIMARY KEY,
    item_id INTEGER NOT NULL,
    src     TEXT NOT NULL,
    at      INTEGER NOT NULL,
    inst    INTEGER,
    n       INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS drops_item ON drops(item_id, src, at);

-- What each upload said of an item's drops from a source, which the rows of drops are worked out from: a
-- later report can join two of them, and then the most copies any one upload saw of the whole must be
-- known (Store._merge_drops). An upload that says no more than another isn't kept.
CREATE TABLE IF NOT EXISTS drop_reports (
    item_id INTEGER NOT NULL,
    src     TEXT NOT NULL,
    file    INTEGER NOT NULL,                    -- which upload, numbered per item and source; 0: rows from before this table
    at      INTEGER NOT NULL,
    last_at INTEGER NOT NULL,
    n       INTEGER NOT NULL,
    inst    INTEGER,
    PRIMARY KEY (item_id, src, file, at, last_at)
);

-- What was seen in raids marked as another guild's: its drops (who_key '') and who received them. They
-- aren't ours, but they say where an older addon's receipt, which doesn't name the raid, was.
CREATE TABLE IF NOT EXISTS other_loot (
    item_id INTEGER NOT NULL,
    inst    INTEGER NOT NULL,
    at      INTEGER NOT NULL,
    who_key TEXT NOT NULL,
    PRIMARY KEY (item_id, inst, at, who_key)
);

CREATE TABLE IF NOT EXISTS awards (
    who_key     TEXT NOT NULL,
    item_id     INTEGER NOT NULL,
    at          INTEGER NOT NULL,
    who         TEXT NOT NULL,
    class       TEXT,
    how         TEXT NOT NULL,
    roll        INTEGER,
    note        TEXT,
    inst        TEXT,
    boss        TEXT,
    nms         INTEGER,
    nos         INTEGER,
    tags        TEXT,                            -- council awards: the winner's bid tags
    link        TEXT,
    night       TEXT NOT NULL,                   -- raid night, ISO date in the guild's time zone
    uploader    TEXT,
    received_at INTEGER NOT NULL,
    PRIMARY KEY (who_key, item_id, at)
);

-- Awards taken back in game (/nlc undo), by the award's key. Kept, so an older copy of the award
-- (another officer's file, a re-upload) can't bring it back.
CREATE TABLE IF NOT EXISTS undone_awards (
    who_key     TEXT NOT NULL,
    item_id     INTEGER NOT NULL,
    at          INTEGER NOT NULL,
    uploader    TEXT,
    received_at INTEGER NOT NULL,
    PRIMARY KEY (who_key, item_id, at)
);

-- One #loot-log post per (raid, night); dirty works as for items.
CREATE TABLE IF NOT EXISTS log_groups (
    inst  TEXT NOT NULL,
    night TEXT NOT NULL,
    dirty INTEGER NOT NULL DEFAULT 1,
    PRIMARY KEY (inst, night)
);

-- Warcraft Logs reports officers linked (/loot wcl, warcraftlogs.py), and their boss kills. A #loot-log
-- post takes the report for its night (first_night..last_night) that best covers its loot.
CREATE TABLE IF NOT EXISTS wcl_reports (
    code        TEXT PRIMARY KEY,
    host        TEXT NOT NULL,                   -- the site, e.g. classic.warcraftlogs.com
    title       TEXT NOT NULL,
    start_at    INTEGER NOT NULL,
    end_at      INTEGER NOT NULL,
    first_night TEXT NOT NULL,
    last_night  TEXT NOT NULL,
    added_at    INTEGER NOT NULL,
    added_by    TEXT
);

CREATE TABLE IF NOT EXISTS wcl_fights (
    code   TEXT NOT NULL REFERENCES wcl_reports(code),
    id     INTEGER NOT NULL,
    name   TEXT NOT NULL,                        -- the boss, as Warcraft Logs names it
    end_at INTEGER NOT NULL,
    PRIMARY KEY (code, id)
);

-- Every message the bot owns, so restarts edit instead of reposting.
CREATE TABLE IF NOT EXISTS posts (
    kind       TEXT NOT NULL,                    -- officer, items, log
    key        TEXT NOT NULL,
    channel_id INTEGER NOT NULL,
    message_id INTEGER NOT NULL,
    thread_id  INTEGER,
    digest     TEXT NOT NULL,                    -- hash of what was last sent, to skip no-op edits
    PRIMARY KEY (kind, key)
);

CREATE TABLE IF NOT EXISTS tokens (
    owner        TEXT PRIMARY KEY,               -- 'discord:<user id>' or 'cli:<name>'
    owner_name   TEXT NOT NULL,
    token_hash   TEXT NOT NULL UNIQUE,
    created_at   INTEGER NOT NULL,
    last_used_at INTEGER
);

-- Who is signed in to the loot page (auth.py). The cookie holds a random token; only its hash is kept.
CREATE TABLE IF NOT EXISTS web_sessions (
    token_hash TEXT PRIMARY KEY,
    user_id    INTEGER NOT NULL,                 -- the Discord account
    created_at INTEGER NOT NULL,
    seen_at    INTEGER NOT NULL,
    expires_at INTEGER NOT NULL
);

-- Level milestones (milestones.py). The settings are in `meta` (ms_on, ms_guild, ms_channel, ms_levels,
-- ms_since). Characters of the guild as the newest roster read that had them showed them. A newer read
-- with a lower level, or a level-up from below the one before it, is a character deleted and made again
-- under the same name: `born` is when, and level-ups and milestones from before it aren't this one's.
CREATE TABLE IF NOT EXISTS ms_characters (
    key         TEXT PRIMARY KEY,                -- the name, lower-cased
    name        TEXT NOT NULL,
    class       TEXT,
    rank        TEXT,
    level       INTEGER NOT NULL,
    seen_at     INTEGER NOT NULL,
    roster_seen INTEGER,                         -- the newest roster read that had them (NULL: only older companions' uploads)
    born        INTEGER                          -- made again under the same name at about this time (NULL: never)
);

-- When each character reached each level (forecast.py): some time after `lo` (the last roster read that
-- still had them a level below; NULL: not known) and no later than `hi` (the read that noticed). Officers'
-- uploads narrow it: the latest `lo`, the earliest `hi`. Kept for every character, alts too.
CREATE TABLE IF NOT EXISTS ms_levels (
    key   TEXT NOT NULL,
    level INTEGER NOT NULL,
    lo    INTEGER,
    hi    INTEGER NOT NULL,
    PRIMARY KEY (key, level)
);

-- The guild roster channel's posts (roster.py), in channel order; the forecast channel's (forecast.py) are
-- here too, their keys starting "road". The forecast's settings are in `meta` (rd_on, rd_channel). The settings are in `meta` (rs_on,
-- rs_channel, rs_min_level, rs_hide, rs_alts), with rs_scanned (the newest roster read) and rs_dirty (a change
-- counter, as items.dirty).
CREATE TABLE IF NOT EXISTS roster_posts (
    key        TEXT PRIMARY KEY,                 -- roster, roster#2, ... (header, DRUID, ... before the embed)
    position   INTEGER NOT NULL,
    channel_id INTEGER NOT NULL,
    message_id INTEGER NOT NULL,
    digest     TEXT NOT NULL
);

-- At most one post per character and milestone, whichever officer's upload noticed it first.
-- message_id NULL: waiting to post; 0: not posted (it went stale while waiting).
CREATE TABLE IF NOT EXISTS ms_posts (
    key         TEXT NOT NULL,
    level       INTEGER NOT NULL,
    name        TEXT NOT NULL,
    class       TEXT,
    rank        TEXT,
    at          INTEGER NOT NULL,                -- when the level-up was noticed
    nth         INTEGER,                         -- max level: how many in the guild had reached it
    top         INTEGER NOT NULL DEFAULT 0,
    guild       TEXT NOT NULL,
    uploader    TEXT,
    received_at INTEGER NOT NULL,
    channel_id  INTEGER,
    message_id  INTEGER,
    PRIMARY KEY (key, level)
);

-- Epics other players' games have seen (revealed.py), each shown to the officers once.
-- message_id NULL: waiting to be shown; 0: not shown (it was on the list already).
-- outcome NULL: waiting for an officer; imported, skipped, deleted (the post was), elsewhere
-- (Wowhead says it drops somewhere that isn't one of our raids: not shown).
CREATE TABLE IF NOT EXISTS revealed (
    item_id    INTEGER PRIMARY KEY,
    name       TEXT NOT NULL,
    quality    INTEGER NOT NULL,
    item_level INTEGER,
    slot       TEXT,
    seen_at    INTEGER NOT NULL,                 -- when the bot first read it
    channel_id INTEGER,
    message_id INTEGER,
    outcome    TEXT,
    closed_by  TEXT,                             -- the officer who answered
    digest     TEXT                              -- of the post as last sent, as posts.digest
);

-- Personal raid summaries (summaries.py): who asked for them, and their characters. Nobody else's play is
-- worked out or kept.
CREATE TABLE IF NOT EXISTS raiders (
    user_id   INTEGER PRIMARY KEY,               -- the Discord account
    user_name TEXT NOT NULL,
    every     INTEGER NOT NULL DEFAULT 1,        -- 1: a message after each pull and one for the night; 0: the night's only
    joined_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS raider_characters (
    key     TEXT PRIMARY KEY,                    -- the name, lower-cased: a character has one owner
    name    TEXT NOT NULL,
    user_id INTEGER NOT NULL REFERENCES raiders(user_id),
    at      INTEGER NOT NULL
);

-- Boss pulls read from Warcraft Logs, each fetched once; the events themselves are files (rawlogs.py).
-- Times are milliseconds. twin: another report has this pull already, so it wasn't fetched again.
CREATE TABLE IF NOT EXISTS raid_pulls (
    host    TEXT NOT NULL,
    code    TEXT NOT NULL,
    fight   INTEGER NOT NULL,
    zone    TEXT NOT NULL,
    night   TEXT NOT NULL,                       -- raid night, ISO date in the guild's time zone
    boss    TEXT NOT NULL,
    start   INTEGER NOT NULL,                    -- since the epoch
    length  INTEGER NOT NULL,
    kill    INTEGER NOT NULL,
    left    REAL,                                -- the boss's health at the end, per cent
    lost    INTEGER,                             -- since the pull: when the raid had lost it
    logged  INTEGER NOT NULL,                    -- how long into the log it began
    players TEXT NOT NULL,                       -- JSON: the keys of who was in it
    twin    INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (code, fight)
);
CREATE INDEX IF NOT EXISTS raid_pulls_night ON raid_pulls(night, start);

-- What each of those characters did in each pull (performance.Numbers, as JSON).
CREATE TABLE IF NOT EXISTS raid_numbers (
    key     TEXT NOT NULL,
    code    TEXT NOT NULL,
    fight   INTEGER NOT NULL,
    numbers TEXT NOT NULL,
    PRIMARY KEY (key, code, fight)
);

-- Their long cooldowns, in the fights between the bosses too: what was ready at a pull.
CREATE TABLE IF NOT EXISTS raid_casts (
    key   TEXT NOT NULL,
    spell TEXT NOT NULL,
    at    INTEGER NOT NULL,                      -- ms since the epoch
    PRIMARY KEY (key, spell, at)
);

-- Messages sent, so nobody gets one twice: 'pull:<code>:<fight>' or 'night:<code>'.
CREATE TABLE IF NOT EXISTS raid_sent (
    user_id INTEGER NOT NULL,
    what    TEXT NOT NULL,
    at      INTEGER NOT NULL,
    PRIMARY KEY (user_id, what)
);

-- Bosses and specs met in a log that the summaries don't know, and when the bot's owner was told.
CREATE TABLE IF NOT EXISTS raid_unknown (
    kind    TEXT NOT NULL,                       -- boss or spec
    name    TEXT NOT NULL,
    who     TEXT NOT NULL,                       -- a spec: the character seen playing it
    zone    TEXT NOT NULL,
    host    TEXT NOT NULL,
    code    TEXT NOT NULL,
    fight   INTEGER NOT NULL,
    told_at INTEGER,
    PRIMARY KEY (kind, name)
);

-- The guild's boss pulls, for the raid progress post (progress.py), from every report that counts.
CREATE TABLE IF NOT EXISTS progress_pulls (
    code   TEXT NOT NULL,
    fight  INTEGER NOT NULL,
    host   TEXT NOT NULL,
    boss   TEXT NOT NULL,
    start  INTEGER NOT NULL,                     -- ms since the epoch
    length INTEGER NOT NULL,                     -- ms
    kill   INTEGER NOT NULL,
    left   REAL,                                 -- the boss's health at the end, per cent
    night  TEXT NOT NULL,                        -- raid night, ISO date in the guild's time zone
    PRIMARY KEY (code, fight)
);

-- Reports an officer took out of it: linking one again doesn't count it.
CREATE TABLE IF NOT EXISTS progress_removed (code TEXT PRIMARY KEY, at INTEGER NOT NULL);

-- Who got a drop, as officers' games saw it in loot chat (history.py). An award made with the addon says more.
CREATE TABLE IF NOT EXISTS receipts (
    id      INTEGER PRIMARY KEY,
    item_id INTEGER NOT NULL,
    who_key TEXT NOT NULL,                       -- the name, lower-cased
    who     TEXT NOT NULL,
    class   TEXT,
    at      INTEGER NOT NULL,
    inst    INTEGER
);
CREATE INDEX IF NOT EXISTS receipts_item ON receipts(item_id, who_key, at);

-- Who got it according to an officer (/loot winner): over anything the games say. It's of the item that
-- dropped about then, that raid night, and not of a row of drops or receipts: those come and go as more
-- officers' games upload, and their numbers are used again.
CREATE TABLE IF NOT EXISTS loot_said (
    id      INTEGER PRIMARY KEY,
    item_id INTEGER NOT NULL,
    raid    TEXT NOT NULL,                       -- the instance's name, as the history has it
    at      INTEGER NOT NULL,                    -- when it dropped
    copy    INTEGER NOT NULL,                    -- which of its copies, from 0
    was     TEXT NOT NULL,                       -- who the games said got that one; '' if none did
    who     TEXT NOT NULL,
    set_by  TEXT NOT NULL,
    set_at  INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS uploads (
    id         INTEGER PRIMARY KEY,
    at         INTEGER NOT NULL,
    owner      TEXT NOT NULL,
    uploader   TEXT,
    new_items  INTEGER NOT NULL,
    new_awards INTEGER NOT NULL
);
"""

# Columns added after the first release: CREATE TABLE IF NOT EXISTS leaves an older table as it was.
ADDED_COLUMNS = {("suggestions", "user_name"): "TEXT", ("item_info", "env"): "TEXT", ("item_info", "name"): "TEXT",
                 ("item_info", "quality"): "INTEGER", ("items", "origin"): "TEXT",
                 ("drops", "last_at"): "INTEGER",  # a drop's reports span at..last_at (NULL: just at)
                 ("ms_characters", "roster_seen"): "INTEGER",  # 2026-11-11, the guild roster channel
                 ("ms_characters", "born"): "INTEGER",  # 2026-11-23, characters made again
                 ("item_info", "boss"): "TEXT", ("item_info", "zone"): "TEXT",  # 2026-12-10, where Wowhead says it drops
                 ("revealed", "digest"): "TEXT", ("item_info", "stats"): "TEXT",
                 ("item_info", "material"): "INTEGER",  # 2026-12-11, enchanting materials stay off the list
                 ("item_info", "tooltip"): "TEXT",  # 2026-12-12, the loot page's tooltips
                 ("loot_said", "raid"): "TEXT NOT NULL DEFAULT ''",  # 2026-12-17, filled in below
                 ("removed_items", "not_loot"): "INTEGER NOT NULL DEFAULT 0",  # 2026-12-13, drops that aren't loot
                 ("removed_items", "cleared_at"): "INTEGER"}  # 2026-12-22, an old decision stays forgotten if it's listed again


def connect(path: pathlib.Path | str) -> sqlite3.Connection:
    if str(path) != ":memory:":
        pathlib.Path(path).parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(path))
    conn.row_factory = sqlite3.Row
    conn.executescript(SCHEMA)
    for (table, column), decl in ADDED_COLUMNS.items():
        if column not in {r["name"] for r in conn.execute(f"PRAGMA table_info({table})")}:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {decl}")
    # 2026-12-10: an item's stats are kept a number to a line. Those read before that (for a few
    # hours, several to a line) are forgotten, which has Wowhead asked again.
    if conn.execute("SELECT 1 FROM meta WHERE key = 'stats_lines'").fetchone() is None:
        conn.execute("UPDATE item_info SET stats = NULL WHERE stats <> ''")
        conn.execute("INSERT INTO meta(key, value) VALUES('stats_lines', '1')")
        conn.commit()
    # 2026-12-12: a cloak's tooltip names its slot in a row of one column, which wasn't read: no slot,
    # and "Back" and the numbers on the kind's line. Items without a slot are asked about once more.
    if conn.execute("SELECT 1 FROM meta WHERE key = 'slot_rows'").fetchone() is None:
        conn.execute("UPDATE item_info SET stats = NULL WHERE found = 1 AND slot IS NULL")
        conn.execute("INSERT INTO meta(key, value) VALUES('slot_rows', '1')")
        conn.commit()
    # Kept before uploads were checked for them (upload.py): a time no clock shows, or too many of one drop.
    for table in ("drops", "receipts", "loot_said"):
        conn.execute(f"DELETE FROM {table} WHERE at NOT BETWEEN 0 AND ?", (LAST_TIME,))
    # 2026-12-17: corrections were kept by the drop's row for a day.
    if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'drop_winners'").fetchone():
        conn.executescript("""BEGIN;
            INSERT INTO loot_said(item_id, raid, at, copy, was, who, set_by, set_at)
                SELECT d.item_id, COALESCE(i.name, 'Raid'), d.at, 0, '', w.who, w.set_by, w.at
                FROM drop_winners w JOIN drops d ON d.id = w.drop_id LEFT JOIN instances i ON i.id = d.inst
                UNION ALL
                SELECT r.item_id, COALESCE(i.name, 'Raid'), r.at, 0, r.who, w.who, w.set_by, w.at
                FROM drop_winners w JOIN receipts r ON r.id = -w.drop_id LEFT JOIN instances i ON i.id = r.inst;
            DROP TRIGGER IF EXISTS drops_gone;
            DROP TABLE drop_winners;
            COMMIT;""")
    # Corrections from before they had their raid: that of the drop or the receipt they were of.
    conn.execute("""UPDATE loot_said SET raid = COALESCE(
        (SELECT i.name FROM drops d JOIN instances i ON i.id = d.inst WHERE d.item_id = loot_said.item_id AND d.at = loot_said.at),
        (SELECT i.name FROM receipts r JOIN instances i ON i.id = r.inst WHERE r.item_id = loot_said.item_id AND r.at = loot_said.at),
        (SELECT a.inst FROM awards a WHERE a.item_id = loot_said.item_id AND a.at = loot_said.at), 'Raid') WHERE raid = ''""")
    conn.execute("UPDATE drops SET n = ? WHERE n > ?", (MAX_COPIES, MAX_COPIES))
    conn.commit()
    return conn
