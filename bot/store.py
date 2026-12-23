"""All reads and writes of the bot's database. No Discord here: the API and the cogs both call this."""
from __future__ import annotations

import dataclasses
import datetime as dt
import hashlib
import json
import re
import secrets
import sqlite3
import time
from collections.abc import Iterable
from typing import Callable
from zoneinfo import ZoneInfo

from . import forecast, history, iteminfo, milestones, progress, revealed, roster, rules, warcraftlogs
from .performance import Numbers, Played, Pull
from .importer import OTHER_RAID
from .model import AwardInfo, ItemState, LogGroup, Post, RosterPost, UploadResult
from .rules import COUNCIL, DISENCHANT, HANDLINGS, Vote
from .upload import Upload, UploadAward, UploadDrop, UploadItem, UploadReceipt, UploadUndone, name_from_link

TOKEN_PREFIX = "nlc_"
# Loot counts as in a Warcraft Logs report from an hour before it starts (logging switched on late)
# to two hours after it ends (logging stopped before the last loot went out).
REPORT_SLACK_BEFORE, REPORT_SLACK_AFTER = 3600, 7200
# The game's clock and the log's can disagree a little: a kill this soon after the loot still counts as before it.
FIGHT_SLACK = 120
# A character is still in the guild if the newest roster that had them is at most this much older than
# the newest roster read (officers' clocks differ a little).
ROSTER_SLACK = 300
REMADE_DROP = 3  # levels below the last read: a character made again, not officers' clocks out of step
# revealed.message_id of an epic shown to the officers on the loot page alone (notices.py): no post to edit.
ON_PAGE = -1
UNNAMED = "Raid"  # in the loot history, a raid whose name the game didn't know (db.py's carrying over has it too)


def _boss_key(name: str) -> str:
    """Boss names compared as the game and Warcraft Logs may spell them ('Majordomo Executus')."""
    return re.sub(r"[^a-z0-9]", "", name.lower())


def _hash_token(token: str) -> str:
    # Tokens are long and random, so a plain SHA-256 is enough: there's nothing to brute-force.
    return hashlib.sha256(token.strip().encode()).hexdigest()


def _says_as_much(one: dict[tuple[int, int], tuple[int, int | None]], other: dict[tuple[int, int], tuple[int, int | None]]) -> bool:
    """Whether one upload's reports of an item's drops (Store._merge_drops) hold everything another's do."""
    return all(span in one and one[span][0] >= n and inst in (None, one[span][1]) for span, (n, inst) in other.items())


class Store:
    def __init__(self, conn: sqlite3.Connection, tz: ZoneInfo, votes_to_decide: int = 3,
                 clock: Callable[[], float] = time.time):
        self.conn = conn
        self.tz = tz
        self.votes_to_decide = votes_to_decide
        self._clock = clock

    def now(self) -> int:
        return int(self._clock())

    # ---- meta ------------------------------------------------------------

    def _meta(self, key: str, default: str | None = None) -> str | None:
        row = self.conn.execute("SELECT value FROM meta WHERE key = ?", (key,)).fetchone()
        return row["value"] if row else default

    def _set_meta(self, key: str, value: str) -> None:
        self.conn.execute("INSERT INTO meta(key, value) VALUES(?, ?) "
                          "ON CONFLICT(key) DO UPDATE SET value = excluded.value", (key, value))

    # ---- the raid check's live posts ----------------------------------------

    def raid_watches(self) -> list[dict]:
        """The raid checks being kept up to date, as cogs/raidcheck.py's Watch."""
        return json.loads(self._meta("raid_watches") or "[]")

    def save_raid_watches(self, watches: list[dict]) -> None:
        with self.conn:
            self._set_meta("raid_watches", json.dumps(watches))

    # ---- raid progress (progress.py) -------------------------------------------

    def progress_follows(self) -> list[dict]:
        """The reports being read for it, as cogs/progress.py's Follow."""
        return json.loads(self._meta("progress_follows") or "[]")

    def save_progress_follows(self, follows: list[dict]) -> None:
        with self.conn:
            self._set_meta("progress_follows", json.dumps(follows))

    def progress_live(self) -> str:
        """The report of the raid that's going on now, or ''."""
        return self._meta("progress_live") or ""

    def set_progress_live(self, code: str) -> None:
        with self.conn:
            self._set_meta("progress_live", code)

    def progress_zones(self) -> list[dict]:
        return json.loads(self._meta("progress_zones") or "[]")

    def save_progress_zones(self, zones: list[dict]) -> None:
        with self.conn:
            self._set_meta("progress_zones", json.dumps(zones))

    def save_progress_pulls(self, code: str, host: str, pulls: list[progress.Pull]) -> None:
        with self.conn:
            self.conn.executemany(
                "INSERT OR REPLACE INTO progress_pulls(code, fight, host, boss, start, length, kill, left, night) "
                "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)",
                [(code, p.fight, host, p.boss, p.start, p.length, int(p.kill), p.left, p.night) for p in pulls])

    def progress_pulls(self, code: str | None = None) -> list[progress.Pull]:
        return [progress.Pull(r["code"], r["fight"], r["boss"], r["start"], r["length"], bool(r["kill"]), r["left"], r["night"])
                for r in self.conn.execute("SELECT * FROM progress_pulls WHERE ?1 IS NULL OR code = ?1 ORDER BY start", (code,))]

    def remove_progress_report(self, code: str) -> int:
        with self.conn:
            self.conn.execute("INSERT OR REPLACE INTO progress_removed(code, at) VALUES(?, ?)", (code, self.now()))
            return self.conn.execute("DELETE FROM progress_pulls WHERE code = ?", (code,)).rowcount

    def progress_removed(self, code: str) -> bool:
        return self.conn.execute("SELECT 1 FROM progress_removed WHERE code = ?", (code,)).fetchone() is not None

    def keep_progress_report(self, code: str) -> None:
        """A report that was taken out counts again."""
        with self.conn:
            self.conn.execute("DELETE FROM progress_removed WHERE code = ?", (code,))

    # ---- personal raid summaries (summaries.py) -------------------------------

    def raid_follows(self) -> list[dict]:
        """The reports being followed for the summaries, as cogs/myraid.py's Follow."""
        return json.loads(self._meta("raid_follows") or "[]")

    def save_raid_follows(self, follows: list[dict]) -> None:
        with self.conn:
            self._set_meta("raid_follows", json.dumps(follows))

    def raider(self, user_id: int) -> sqlite3.Row | None:
        return self.conn.execute("SELECT user_id, user_name, every FROM raiders WHERE user_id = ?", (user_id,)).fetchone()

    def raider_characters(self, user_id: int | None = None) -> list[tuple[str, str, int]]:
        """(key, name, user) of everyone who joined, or one person's."""
        return [tuple(r) for r in self.conn.execute(
            "SELECT key, name, user_id FROM raider_characters WHERE ?1 IS NULL OR user_id = ?1 ORDER BY at, key", (user_id,))]

    def raider_owner(self, key: str) -> int | None:
        row = self.conn.execute("SELECT user_id FROM raider_characters WHERE key = ?", (key,)).fetchone()
        return row["user_id"] if row else None

    def join_raider(self, user_id: int, user_name: str, key: str, name: str) -> None:
        with self.conn:
            self.conn.execute("INSERT INTO raiders(user_id, user_name, joined_at) VALUES(?, ?, ?) "
                              "ON CONFLICT(user_id) DO UPDATE SET user_name = excluded.user_name", (user_id, user_name, self.now()))
            self.conn.execute("INSERT OR IGNORE INTO raider_characters(key, name, user_id, at) VALUES(?, ?, ?, ?)",
                              (key, name, user_id, self.now()))

    def set_raider_every(self, user_id: int, every: bool) -> None:
        with self.conn:
            self.conn.execute("UPDATE raiders SET every = ? WHERE user_id = ?", (int(every), user_id))

    def forget_raider(self, user_id: int) -> None:
        """Someone stopped: they, their characters and everything worked out about them go."""
        for key, _, _ in self.raider_characters(user_id):
            self.forget_raider_character(key)
        with self.conn:
            self.conn.execute("DELETE FROM raid_sent WHERE user_id = ?", (user_id,))
            self.conn.execute("DELETE FROM raiders WHERE user_id = ?", (user_id,))

    def forget_raider_character(self, key: str) -> None:
        with self.conn:
            for table in ("raider_characters", "raid_numbers", "raid_casts"):
                self.conn.execute(f"DELETE FROM {table} WHERE key = ?", (key,))

    def raider_names(self) -> dict[str, str]:
        """Characters someone could mean when joining: the guild's, as the roster has them, by key."""
        return {" ".join(r["name"].lower().split()): r["name"]
                for r in self.conn.execute("SELECT name FROM ms_characters WHERE roster_seen IS NOT NULL ORDER BY name")}

    def seen_in_raid(self, key: str) -> bool:
        return self.conn.execute("SELECT 1 FROM raid_pulls, json_each(raid_pulls.players) WHERE json_each.value = ? LIMIT 1",
                                 (key,)).fetchone() is not None

    @staticmethod
    def _raid_pull(r: sqlite3.Row) -> Pull:
        return Pull(r["host"], r["code"], r["fight"], r["boss"], r["start"], r["length"], bool(r["kill"]), r["left"],
                    r["lost"], r["logged"])

    def has_raid_pull(self, code: str, fight: int) -> bool:
        return self.conn.execute("SELECT 1 FROM raid_pulls WHERE code = ? AND fight = ?", (code, fight)).fetchone() is not None

    def raid_twin(self, pull: Pull, players: list[str]) -> bool:
        """Another report has the same pull: the same raid's (two can be on one boss at once), and not one
        that's already the twin of another pull of this report."""
        near = {(p.code, p.fight): (p, set(json.loads(r["players"])), r["twin"]) for r in self.conn.execute(
            "SELECT * FROM raid_pulls WHERE boss = ? AND ABS(start - ?) < ?", (pull.boss, pull.start, 12 * 3_600_000))
            for p in [self._raid_pull(r)]}
        near[pull.code, pull.fight] = pull, set(players), True

        def same(a: Pull, b: Pull) -> bool:
            return rules.same_pull(a, b) and rules.same_raid(near[a.code, a.fight][1], near[b.code, b.fight][1])
        (its,) = [g for g in rules.by_pull([p for p, _, _ in near.values()], same) if pull in g]
        return any(not near[p.code, p.fight][2] for p in its)

    def add_raid_pull(self, pull: Pull, zone: str, night: str, players: list[str], *, twin: bool = False,
                      numbers: dict[str, Numbers] | None = None) -> None:
        with self.conn:
            self.conn.execute(
                "INSERT OR IGNORE INTO raid_pulls(host, code, fight, zone, night, boss, start, length, kill, left, lost, "
                "logged, players, twin) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (pull.host, pull.code, pull.fight, zone, night, pull.boss, pull.start, pull.length, int(pull.kill),
                 pull.left, pull.lost, pull.logged, json.dumps(players), int(twin)))
            for key, n in (numbers or {}).items():
                self._add_raid_numbers(key, pull, n)

    def _add_raid_numbers(self, key: str, pull: Pull, numbers: Numbers) -> None:
        # Only for who is still joined: they may have stopped while the pull was being read.
        self.conn.execute("INSERT OR REPLACE INTO raid_numbers(key, code, fight, numbers) SELECT key, ?, ?, ? "
                          "FROM raider_characters WHERE key = ?",
                          (pull.code, pull.fight, json.dumps(dataclasses.asdict(numbers), separators=(",", ":")), key))

    def add_raid_numbers(self, key: str, pull: Pull, numbers: Numbers) -> None:
        with self.conn:
            self._add_raid_numbers(key, pull, numbers)

    def raid_pulls_without(self, key: str) -> list[Pull]:
        """Pulls a character was in whose numbers weren't worked out: they hadn't joined yet."""
        return [self._raid_pull(r) for r in self.conn.execute(
            "SELECT * FROM raid_pulls p WHERE twin = 0 AND EXISTS (SELECT 1 FROM json_each(p.players) j WHERE j.value = ?1) "
            "AND NOT EXISTS (SELECT 1 FROM raid_numbers n WHERE n.key = ?1 AND n.code = p.code AND n.fight = p.fight) "
            "ORDER BY start", (key,))]

    def raid_pulls_of(self, night: str) -> list[Pull]:
        return [self._raid_pull(r) for r in self.conn.execute(
            "SELECT * FROM raid_pulls WHERE night = ? AND twin = 0 ORDER BY start", (night,))]

    def raid_pulls_with(self, key: str, night: str) -> list[Pull]:
        """The pulls that night of the raid a character was in, whether they were in each or not: not
        another group's, that someone logged the same night."""
        rows = [(self._raid_pull(r), set(json.loads(r["players"]))) for r in self.conn.execute(
            "SELECT * FROM raid_pulls WHERE night = ? AND twin = 0 ORDER BY start", (night,))]
        theirs = [players for _, players in rows if key in players]
        return [p for p, players in rows if any(rules.same_raid(players, t) for t in theirs)]

    def raid_zones(self, night: str, code: str | None = None) -> list[str]:
        return [r["zone"] for r in self.conn.execute(
            "SELECT zone FROM raid_pulls WHERE night = ?1 AND twin = 0 AND (?2 IS NULL OR code = ?2) ORDER BY start", (night, code))]

    def raid_night_of_pull(self, code: str, fight: int) -> str | None:
        row = self.conn.execute("SELECT night FROM raid_pulls WHERE code = ? AND fight = ?", (code, fight)).fetchone()
        return row["night"] if row else None

    def raid_nights_in(self, code: str) -> list[str]:
        """The nights a report has pulls of, that no other report had first."""
        return [r["night"] for r in self.conn.execute(
            "SELECT DISTINCT night FROM raid_pulls WHERE code = ? AND twin = 0 ORDER BY night", (code,))]

    def raid_played(self, key: str, night: str) -> list[Played]:
        """A character's pulls of a night with their numbers, in order."""
        return [(self._raid_pull(r), Numbers.load(json.loads(r["numbers"]))) for r in self.conn.execute(
            "SELECT p.*, n.numbers FROM raid_pulls p JOIN raid_numbers n ON n.code = p.code AND n.fight = p.fight "
            "WHERE n.key = ? AND p.night = ? AND p.twin = 0 ORDER BY p.start", (key, night))]

    def raid_kills(self, key: str, boss: str | None = None, before: int | None = None) -> list[tuple[dt.date, Played]]:
        """A character's kills (of one boss, before a time in ms), oldest first, each with its raid night."""
        return [(dt.date.fromisoformat(r["night"]), (self._raid_pull(r), Numbers.load(json.loads(r["numbers"]))))
                for r in self.conn.execute(
            "SELECT p.*, n.numbers FROM raid_pulls p JOIN raid_numbers n ON n.code = p.code AND n.fight = p.fight "
            "WHERE n.key = ?1 AND p.kill = 1 AND p.twin = 0 AND (?2 IS NULL OR p.boss = ?2) AND (?3 IS NULL OR p.start < ?3) "
            "ORDER BY p.start", (key, boss, before))]

    def raid_nights_of(self, key: str, before: str, most: int) -> list[str]:
        """A character's raid nights before one, newest first."""
        return [r["night"] for r in self.conn.execute(
            "SELECT DISTINCT p.night FROM raid_pulls p JOIN raid_numbers n ON n.code = p.code AND n.fight = p.fight "
            "WHERE n.key = ? AND p.night < ? AND p.twin = 0 ORDER BY p.night DESC LIMIT ?", (key, before, most))]

    def raid_casts_until(self, code: str) -> int:
        """How far into a report the long cooldowns have been read (ms)."""
        return int(self._meta(f"raid_casts:{code}") or 0)

    def add_raid_casts(self, code: str, casts: list[tuple[str, str, int]], until: int) -> None:
        with self.conn:
            self.conn.executemany("INSERT OR IGNORE INTO raid_casts(key, spell, at) "
                                  "SELECT key, ?2, ?3 FROM raider_characters WHERE key = ?1", casts)
            self._set_meta(f"raid_casts:{code}", str(until))

    def raid_casts(self, key: str) -> dict[str, list[int]]:
        out: dict[str, list[int]] = {}
        for r in self.conn.execute("SELECT spell, at FROM raid_casts WHERE key = ? ORDER BY at", (key,)):
            out.setdefault(r["spell"], []).append(r["at"])
        return out

    def raid_was_sent(self, user_id: int, what: str) -> bool:
        return self.conn.execute("SELECT 1 FROM raid_sent WHERE user_id = ? AND what = ?", (user_id, what)).fetchone() is not None

    def mark_raid_sent(self, user_id: int, what: str) -> None:
        with self.conn:
            self.conn.execute("INSERT OR IGNORE INTO raid_sent(user_id, what, at) VALUES(?, ?, ?)", (user_id, what, self.now()))

    def note_unknown(self, kind: str, name: str, who: str, zone: str, host: str, code: str, fight: int) -> None:
        """A boss or spec the summaries don't know. The first sighting is the one that's kept."""
        with self.conn:
            self.conn.execute("INSERT OR IGNORE INTO raid_unknown(kind, name, who, zone, host, code, fight) "
                              "VALUES(?, ?, ?, ?, ?, ?, ?)", (kind, name, who, zone, host, code, fight))

    def unknown_to_tell(self) -> list[dict]:
        return [dict(r) for r in self.conn.execute("SELECT * FROM raid_unknown WHERE told_at IS NULL ORDER BY code, kind, name")]

    def mark_unknown_told(self, unknown: list[dict]) -> None:
        with self.conn:
            self.conn.executemany("UPDATE raid_unknown SET told_at = ? WHERE kind = ? AND name = ?",
                                  [(self.now(), u["kind"], u["name"]) for u in unknown])

    # ---- items -------------------------------------------------------------

    def _mark_dirty(self, item_id: int) -> None:
        self.conn.execute("UPDATE items SET dirty = dirty + 1 WHERE id = ?", (item_id,))

    def item_exists(self, item_id: int) -> bool:
        return self.conn.execute("SELECT 1 FROM items WHERE id = ?", (item_id,)).fetchone() is not None

    def add_item(self, item_id: int, name: str, *, slot: str | None = None, source: str | None = None,
                 quality: int | None = None, by: str | None = None, origin: str | None = None) -> bool:
        """/loot add. Returns True if the item is new; an existing item gets the given details updated.
        The quality is the officer's choice until an upload from the game sets the real one. `origin`
        says where an item that hasn't dropped for us was found (wowhead, other_raid, revealed)."""
        name = name.strip()
        with self.conn:
            if self.item_exists(item_id):
                self.conn.execute(
                    "UPDATE items SET name = ?, slot = COALESCE(?, slot), source = COALESCE(?, source), "
                    "quality = CASE WHEN link IS NULL THEN COALESCE(?, quality) ELSE quality END, "
                    "origin = COALESCE(origin, ?) WHERE id = ?",
                    (name, slot or None, source or None, quality, origin, item_id))
                self._mark_dirty(item_id)
                self._refresh_decisions_at()
                return False
            self.conn.execute(
                "INSERT INTO items(id, name, slot, source, quality, added_by, created_at, origin, cleared_at) "
                "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (item_id, name, slot or None, source or None, quality, by, self.now(), origin,
                 self._put_back(item_id)))
            self._refresh_decisions_at()
            return True

    def _put_back(self, item_id: int) -> int | None:
        """An item is going on the list again: it's no longer one taken off. Returns the decisions
        version that told the game to forget what was decided before (its new row's cleared_at), so a
        game that hasn't heard yet can't bring the old decision back; None if it wasn't taken off."""
        row = self.conn.execute("SELECT cleared_at FROM removed_items WHERE item_id = ?", (item_id,)).fetchone()
        if row is None:
            return None
        self.conn.execute("DELETE FROM removed_items WHERE item_id = ?", (item_id,))
        # Taken off before the version was kept: whoever has the newest decisions has heard.
        return row["cleared_at"] if row["cleared_at"] is not None else int(self._meta("decisions_at", "0") or 0)

    def game_raid(self, item_id: int) -> str | None:
        """The raid the game saw an item drop in: not an officer's to change."""
        row = self.conn.execute("SELECT inst FROM items WHERE id = ?", (item_id,)).fetchone()
        return self._instance_name(row["inst"]) if row else None

    def set_source(self, item_id: int, source: str | None) -> None:
        """An officer says where an item drops ('Hyjal Summit, Old Gloomlurker'), which is shown in
        place of what the game or Wowhead say; None goes back to those."""
        with self.conn:
            self.conn.execute("UPDATE items SET source = ? WHERE id = ?", (source or None, item_id))
            self._mark_dirty(item_id)

    def has_dropped(self, item_id: int) -> bool:
        """It has dropped for us (seen in game, a drop or an award): part of the raids' record."""
        state = self.item_state(item_id)
        return bool(state and state.dropped)

    def item_posts(self, item_id: int) -> list[Post]:
        return [p for p in (self.get_post("officer", str(item_id)), self.get_post("items", str(item_id))) if p]

    def remove_item(self, item_id: int, by: str | None = None, *, material: bool = False,
                    not_loot: bool = False) -> bool:
        """/loot remove: an item that hasn't dropped for us is taken off the list, with its votes,
        suggestions and priority. Its posts are the caller's to delete first (item_posts). The
        game is told to forget its decision ('none' in the decisions), and a copy the game still
        uploads doesn't bring it back. False if it isn't on the list or has dropped.
        `material`: an enchanting material (materials_listed) goes with the drops the game took
        it for.
        `not_loot`: an officer says it drops but isn't loot the raid hands out (a shard every boss
        gives, a quest piece). It goes with its drops, and the game's uploads leave it off from
        then on (is_not_loot); False for one that was handed out, which is in the raids' record."""
        row = self.conn.execute("SELECT name FROM items WHERE id = ?", (item_id,)).fetchone()
        if row is None:
            return False
        if not_loot:
            if self.was_awarded(item_id):
                return False
        elif self.has_dropped(item_id) and not (material and item_id in self.materials_listed()):
            return False
        with self.conn:
            for table in ("votes", "suggestions", "item_sources", "drops", "drop_reports", "receipts", "loot_said"):
                self.conn.execute(f"DELETE FROM {table} WHERE item_id = ?", (item_id,))
            self.conn.execute("DELETE FROM posts WHERE kind IN ('officer', 'items', 'discuss') AND key = ?",
                              (str(item_id),))
            self.conn.execute("DELETE FROM items WHERE id = ?", (item_id,))
            self.conn.execute("INSERT OR REPLACE INTO removed_items(item_id, name, removed_at, removed_by, not_loot) "
                              "VALUES(?, ?, ?, ?, ?)", (item_id, row["name"], self.now(), by, int(not_loot)))
            self._refresh_decisions_at()
            self.conn.execute("UPDATE removed_items SET cleared_at = ? WHERE item_id = ?",
                              (int(self._meta("decisions_at", "0") or 0), item_id))
        return True

    def was_awarded(self, item_id: int) -> bool:
        """The loot master handed one out in a raid of ours."""
        return self.conn.execute("SELECT 1 FROM awards WHERE item_id = ?", (item_id,)).fetchone() is not None

    def is_not_loot(self, item_id: int) -> bool:
        """An officer took it off the list as something that drops but isn't loot (/loot remove
        not_loot): what the game uploads about it is left out, until one is handed out or an
        officer adds it again."""
        return self.conn.execute("SELECT 1 FROM removed_items WHERE item_id = ? AND not_loot = 1",
                                 (item_id,)).fetchone() is not None

    def is_material(self, item_id: int) -> bool:
        """Wowhead calls it an enchanting material: what disenchanting a drop gives, not a drop."""
        return self.conn.execute("SELECT 1 FROM item_info WHERE item_id = ? AND material = 1",
                                 (item_id,)).fetchone() is not None

    def materials_listed(self) -> list[int]:
        """Enchanting materials on the list only because a game saw one in loot chat: nobody added
        them, decided how they're handed out or was awarded one. They're taken off (LootBot.drop_materials)."""
        return [r["id"] for r in self.conn.execute(
            "SELECT i.id FROM items i JOIN item_info ii ON ii.item_id = i.id AND ii.material = 1 "
            "WHERE i.added_by IS NULL AND i.origin IS NULL AND i.decision IS NULL AND i.game_handling IS NULL "
            "AND NOT EXISTS(SELECT 1 FROM awards a WHERE a.item_id = i.id) ORDER BY i.id")]

    # ---- raids with another guild (/loot otherguild) -------------------------

    def _night(self, at: int) -> str:
        return rules.night_of(at, self.tz).isoformat()

    def _other_raids(self) -> set[tuple[int, str]]:
        return {(r["inst"], r["night"]) for r in self.conn.execute("SELECT inst, night FROM other_raids")}

    def _our_raids(self) -> set[tuple[int, str]]:
        return {(r["inst"], r["night"]) for r in self.conn.execute("SELECT inst, night FROM our_raids")}

    def raid_nights(self, limit: int = 25) -> list[tuple[int, str, str, bool]]:
        """(instance ID, its name, night, whether it's marked as another guild's) for the raid nights
        that have drops, or loot seen in chat alone, and those marked or left out, newest first."""
        nights = {(r["inst"], self._night(r["at"])): False for r in self.conn.execute(
            "SELECT inst, at FROM drops WHERE inst IS NOT NULL UNION SELECT inst, at FROM receipts WHERE inst IS NOT NULL")}
        ours = self._our_raids()
        for r in self.conn.execute("SELECT inst, night FROM guild_raids").fetchall():
            nights.setdefault((r["inst"], r["night"]), (r["inst"], r["night"]) not in ours)
        nights.update({key: True for key in self._other_raids()})
        newest = sorted(nights, key=lambda k: (k[1], k[0]), reverse=True)[:limit]
        return [(inst, self._instance_name(inst) or f"Instance {inst}", night, nights[(inst, night)])
                for inst, night in newest]

    def _seen_elsewhere(self, item_id: int) -> None:
        """An item whose only sightings were in another guild's raid hasn't dropped for us: it's on the
        list as seen there, behind #loot-items' spoiler. Where it dropped (its sources) is kept."""
        self.conn.execute(
            "UPDATE items SET origin = ?, new_in_raid = 0 WHERE id = ? AND seen = 0 "
            "AND NOT EXISTS(SELECT 1 FROM drops d WHERE d.item_id = items.id) "
            "AND NOT EXISTS(SELECT 1 FROM awards a WHERE a.item_id = items.id)", (OTHER_RAID, item_id))
        self._mark_dirty(item_id)

    def set_other_raid(self, inst: int, night: str, by: str | None = None) -> tuple[int, int]:
        """/loot otherguild: the raid there that night was another guild's. Its drops and awards stop
        counting as ours, now and in every later upload (the officers' games go on sending them).
        Returns (copies that no longer count, items they were of or that were only noted there)."""
        with self.conn:
            self.conn.execute("INSERT OR REPLACE INTO other_raids(inst, night, marked_at, marked_by) "
                              "VALUES(?, ?, ?, ?)", (inst, night, self.now(), by))
            self.conn.execute("DELETE FROM our_raids WHERE inst = ? AND night = ?", (inst, night))
            theirs: dict[int, int] = {}
            for r in self.conn.execute("SELECT id, item_id, src, at, last_at, n FROM drops WHERE inst = ?", (inst,)).fetchall():
                if self._night(r["at"]) == night:
                    theirs[r["item_id"]] = theirs.get(r["item_id"], 0) + r["n"]
                    self.conn.execute("DELETE FROM drops WHERE id = ?", (r["id"],))
                    self.conn.execute("DELETE FROM drop_reports WHERE item_id = ? AND src = ? AND at BETWEEN ? AND ?",
                                      (r["item_id"], r["src"], r["at"], r["last_at"] if r["last_at"] is not None else r["at"]))
                    self._remember_elsewhere(r["item_id"], inst, r["at"])
            for r in self.conn.execute("SELECT id, item_id, who_key, at FROM receipts WHERE inst = ?", (inst,)).fetchall():
                if self._night(r["at"]) == night:
                    self.conn.execute("DELETE FROM receipts WHERE id = ?", (r["id"],))
                    self._remember_elsewhere(r["item_id"], inst, r["at"], r["who_key"])
            for item_id, n in theirs.items():
                self.conn.execute("UPDATE items SET seen = MAX(seen - ?, 0) WHERE id = ?", (n, item_id))
            name = self._instance_name(inst)
            awarded = [r["item_id"] for r in self.conn.execute(
                "SELECT item_id FROM awards WHERE inst = ? AND night = ?", (name, night))]
            if awarded:
                self.conn.execute("DELETE FROM awards WHERE inst = ? AND night = ?", (name, night))
                self.conn.execute("UPDATE log_groups SET dirty = dirty + 1 WHERE inst = ? AND night = ?", (name, night))
            # Those only noted there: seen in loot chat with no kill to count them under.
            noted = {r["id"]: r["first_at"] for r in self.conn.execute(
                "SELECT id, first_at FROM items WHERE inst = ? AND seen = 0 AND first_at IS NOT NULL", (inst,))
                if self._night(r["first_at"]) == night}
            for item_id, at in noted.items():
                self._remember_elsewhere(item_id, inst, at)
            self._place_receipts()
            for item_id in {*theirs, *awarded, *noted}:
                self._seen_elsewhere(item_id)
        return sum(theirs.values()), len({*theirs, *awarded, *noted})

    def clear_other_raid(self, inst: int, night: str) -> bool:
        """It was our raid after all, whether an officer marked it or an addon said it was another guild's:
        its drops count again from the next upload that has them. False if it was neither."""
        with self.conn:
            marked = self.conn.execute("DELETE FROM other_raids WHERE inst = ? AND night = ?", (inst, night)).rowcount > 0
            said = self.conn.execute("SELECT 1 FROM guild_raids WHERE inst = ? AND night = ?", (inst, night)).fetchone()
            if not marked and not said:
                return False
            # Kept also for a mark alone: a later upload may be the first to say whose raid it was.
            return self.conn.execute("INSERT OR IGNORE INTO our_raids(inst, night) VALUES(?, ?)",
                                     (inst, night)).rowcount > 0 or marked

    def _remember_elsewhere(self, item_id: int, inst: int, at: int, who_key: str = "") -> None:
        """Seen in another guild's raid (who_key: received by them). It leaves our loot, but not what we
        know of where it was: an older addon's receipt may come again without the raid."""
        self.conn.execute("INSERT OR IGNORE INTO other_loot(item_id, inst, at, who_key) VALUES(?, ?, ?, ?)",
                          (item_id, inst, at, who_key))

    def _elsewhere(self, item_id: int, who: str, at: int, by_night: bool = True) -> int | None:
        """The instance a receipt without one is of, by what was seen in raids marked as another guild's
        (some may have been unmarked since): that very receipt, or, `by_night`, the one such raid with the
        item that night if it dropped in none of ours."""
        seen = self.conn.execute("SELECT inst, at, who_key FROM other_loot WHERE item_id = ?", (item_id,)).fetchall()
        same = {r["inst"] for r in seen if r["who_key"] == who.strip().lower() and abs(r["at"] - at) <= rules.DROP_WINDOW_SECONDS}
        if len(same) == 1:
            return same.pop()
        night = self._night(at)
        there = {r["inst"] for r in seen if self._night(r["at"]) == night}
        if not by_night or len(there) != 1:
            return None
        ours = self.conn.execute("SELECT at FROM drops WHERE item_id = ? UNION ALL SELECT at FROM receipts WHERE item_id = ? "
                                 "AND inst IS NOT NULL UNION ALL SELECT at FROM awards WHERE item_id = ?", (item_id,) * 3)
        return None if any(self._night(r["at"]) == night for r in ours) else there.pop()

    def _place_receipts(self) -> None:
        """Receipts kept without their raid that turn out to be of one marked as another guild's go."""
        others = self._other_raids()
        for r in self.conn.execute("SELECT id, item_id, who_key, at FROM receipts WHERE inst IS NULL").fetchall():
            inst = self._elsewhere(r["item_id"], r["who_key"], r["at"])
            if inst is not None and (inst, self._night(r["at"])) in others:
                self.conn.execute("DELETE FROM receipts WHERE id = ?", (r["id"],))
                self._remember_elsewhere(r["item_id"], inst, r["at"], r["who_key"])

    def _with_raids(self, up: Upload) -> Upload:
        """Receipts from older addons don't say which raid they're of: the one raid the same upload has
        the item dropping in that night, one it was seen in that was marked as another guild's
        (_elsewhere), else the raid the upload has the item from."""
        if all(g.inst is not None for g in up.receipts):
            return up
        dropped: dict[tuple[int, str], set[int]] = {}
        for d in up.drops:
            if d.inst is not None:
                dropped.setdefault((d.id, self._night(d.at)), set()).add(d.inst)
        noted = {it.id: {it.inst} for it in up.items if it.inst is not None}
        receipts = []
        for g in up.receipts:
            if g.inst is None:
                where = dropped.get((g.id, self._night(g.at)))
                inst = self._elsewhere(g.id, g.who, g.at, by_night=not where)
                if inst is None and len(where or noted.get(g.id, ())) == 1:
                    inst = next(iter(where or noted[g.id]))
                g = dataclasses.replace(g, inst=inst)
            receipts.append(g)
        return dataclasses.replace(up, receipts=receipts)

    def _whose(self, up: Upload) -> Callable[[int | str | None, int, str | None], bool]:
        """Whether something in the upload is from another guild's raid, by its raid (the instance's ID, or its
        name for an award), time and the guild its addon noted. One without a guild goes with the rest of that
        raid and night, when all of those are other guilds'."""
        mine, marked, kept = self.milestone_settings().guild, self._other_raids(), self._our_raids()
        ids: dict[str, set[int]] = {}
        for r in self.conn.execute("SELECT id, name FROM instances"):
            ids.setdefault(r["name"], set()).add(r["id"])

        def place(inst: int | str | None) -> int | str | None:
            """An award's raid by its ID, as drops and receipts have it, when only one has that name."""
            return next(iter(ids[inst])) if isinstance(inst, str) and len(ids.get(inst, ())) == 1 else inst

        theirs: dict[tuple[int | str | None, str], bool] = {}
        for inst, at, guild in [*((d.inst, d.at, d.guild) for d in (*up.drops, *up.receipts)),
                                *((aw.inst, aw.at, aw.guild) for aw in up.awards)]:
            inst = place(inst)
            if mine and guild:
                other, night = not milestones.same_guild(guild, mine), self._night(at)
                for key in {inst, self._instance_name(inst) if isinstance(inst, int) else inst}:
                    if key is not None:
                        theirs[(key, night)] = theirs.get((key, night), True) and other
                if other and isinstance(inst, int):
                    self.conn.execute("INSERT OR IGNORE INTO guild_raids(inst, night, guild) VALUES(?, ?, ?)", (inst, night, guild))
        marked |= {(name, night) for inst, night in marked if (name := self._instance_name(inst))}
        kept |= {(name, night) for inst, night in kept if (name := self._instance_name(inst))}

        def another(inst: int | str | None, at: int, guild: str | None) -> bool:
            key = (place(inst), self._night(at))
            if key in marked or key in kept or not mine:
                return key in marked
            return not milestones.same_guild(guild, mine) if guild else theirs.get(key, False)
        return another

    def _without_other_raids(self, up: Upload) -> tuple[Upload, set[int]]:
        """The upload without what dropped in another guild's raids (marked, or by the addon's word), and the
        items seen there: an item's count goes down by its drops there, and awards made there are left out."""
        another = self._whose(up)
        theirs: dict[int, int] = {}
        drops = []
        for d in up.drops:
            if another(d.inst, d.at, d.guild):
                theirs[d.id] = theirs.get(d.id, 0) + d.n
                if d.inst is not None:
                    self._remember_elsewhere(d.id, d.inst, d.at)
            else:
                drops.append(d)
        items = []
        for it in up.items:
            if it.id in theirs:
                it = dataclasses.replace(it, seen=max(it.seen - theirs[it.id], 0))
            elif it.seen == 0 and it.first is not None and it.inst is not None and another(it.inst, it.first, None):
                theirs[it.id] = 0  # only noted there
                self._remember_elsewhere(it.id, it.inst, it.first)
            items.append(it)
        awards = [aw for aw in up.awards if not another(aw.inst, aw.at, aw.guild)]
        receipts = []
        for g in up.receipts:
            if another(g.inst, g.at, g.guild):
                if g.inst is not None:
                    self._remember_elsewhere(g.id, g.inst, g.at, g.who.strip().lower())
            else:
                receipts.append(g)
        return dataclasses.replace(up, items=items, drops=drops, awards=awards, receipts=receipts), set(theirs)

    def import_items(self, found: list[tuple[int, str, str | None, int | None]], origin: str,
                     by: str | None = None) -> tuple[int, int]:
        """/loot import: (item ID, name, source, quality) found outside our raids. New items are added;
        one already on the list only gets a source if it had none. Returns (added, sources filled)."""
        added = filled = 0
        for item_id, name, source, quality in found:
            if not self.item_exists(item_id):
                self.add_item(item_id, name, source=source, quality=quality, by=by, origin=origin)
                added += 1
            elif source:
                with self.conn:
                    cur = self.conn.execute("UPDATE items SET source = ? WHERE id = ? AND source IS NULL "
                                            "AND inst IS NULL", (source, item_id))
                    if cur.rowcount:
                        self._mark_dirty(item_id)
                        filled += 1
        return added, filled

    def find_items(self, text: str, limit: int = 25) -> list[tuple[int, str]]:
        text = text.strip()
        if text.isdigit():
            rows = self.conn.execute("SELECT id, name FROM items WHERE CAST(id AS TEXT) LIKE ? ORDER BY id LIMIT ?",
                                     (text + "%", limit))
        else:
            rows = self.conn.execute("SELECT id, name FROM items WHERE name LIKE ? ORDER BY name LIMIT ?",
                                     (f"%{text}%", limit))
        return [(r["id"], r["name"]) for r in rows]

    def _votes(self, item_id: int) -> list[Vote]:
        rows = self.conn.execute("SELECT user_id, user_name, choice, at FROM votes WHERE item_id = ?", (item_id,))
        return [Vote(r["user_id"], r["user_name"], r["choice"], r["at"]) for r in rows]

    def _instance_name(self, inst: int | None) -> str | None:
        if inst is None:
            return None
        row = self.conn.execute("SELECT name FROM instances WHERE id = ?", (inst,)).fetchone()
        return row["name"] if row else None

    def _source_text(self, row: sqlite3.Row) -> str | None:
        """'Molten Core, Lucifron': typed in with /loot add, or built from where it dropped."""
        if row["source"]:
            return row["source"]
        parts: list[str] = []
        inst = self._instance_name(row["inst"])
        if inst:
            parts.append(inst)
        srcs = self.conn.execute("SELECT src, count FROM item_sources WHERE item_id = ? ORDER BY count DESC, src",
                                 (row["id"],)).fetchall()
        for s in srcs:
            src = s["src"]
            label = None
            if src.startswith("e"):
                label = self._boss_of(src)
            elif src.startswith("n"):
                label = "trash"
            elif src.startswith("o"):
                label = "a chest"
            if label and label not in parts:
                parts.append(label)
        return ", ".join(parts) or None

    def _raid_name(self, row: sqlite3.Row) -> str | None:
        """The raid an item belongs to, for grouping #loot-priorities."""
        inst = self._instance_name(row["inst"])
        if inst:
            return inst
        if row["source"]:
            return row["source"].split(",")[0].strip() or None
        return None

    def _award_info(self, r: sqlite3.Row, item_name: str, new_item: bool = False) -> AwardInfo:
        return AwardInfo(item_id=r["item_id"], item_name=item_name, who=r["who"], how=r["how"], at=r["at"],
                         roll=r["roll"], note=r["note"], inst=r["inst"], boss=r["boss"], nms=r["nms"],
                         nos=r["nos"], tags=r["tags"], new_item=new_item)

    def item_state(self, item_id: int) -> ItemState | None:
        row = self.conn.execute("SELECT * FROM items WHERE id = ?", (item_id,)).fetchone()
        if row is None:
            return None
        drops = self.conn.execute("SELECT COALESCE(SUM(n), 0) AS n, MIN(at) AS first, "
                                  "MAX(COALESCE(last_at, at)) AS last "
                                  "FROM drops WHERE item_id = ?", (item_id,)).fetchone()
        aw = self.conn.execute("SELECT MIN(at) AS first, MAX(at) AS last FROM awards WHERE item_id = ?",
                               (item_id,)).fetchone()
        first_award = self.conn.execute("SELECT * FROM awards WHERE item_id = ? ORDER BY at LIMIT 1",
                                        (item_id,)).fetchone()
        firsts = [t for t in (drops["first"], aw["first"]) if t is not None]
        lasts = [t for t in (drops["last"], aw["last"]) if t is not None]
        suggesters = [r["user_name"] for r in self.conn.execute(
            "SELECT user_name FROM suggestions WHERE item_id = ? ORDER BY at, user_id", (item_id,))]
        info = self._info(item_id)
        # Quality: the game's once an upload has it, else Wowhead's Forever data, else /loot add's.
        quality = row["quality"]
        if row["link"] is None and info and info["quality"] is not None:
            quality = info["quality"]
        return ItemState(
            id=row["id"], name=row["name"], quality=quality, slot=row["slot"] or (info and info["slot"]),
            icon=info and info["icon"], emoji=info and info["emoji"], icon_image=bool(info and info["has_image"]),
            wowhead=(info["env"], info["name"] or row["name"]) if info and info["found"] and info["env"] else None,
            source_text=self._source_text(row) or (iteminfo.source_text(info["zone"], info["boss"]) if info else None),
            raid=self._raid_name(row) or (info and info["zone"]),
            tally=rules.tally(self._votes(item_id), self.votes_to_decide),
            decision=row["decision"], decided_at=row["decided_at"],
            game_handling=row["game_handling"], game_note=row["game_note"],
            game_by=row["game_by"], priority=row["priority"], priority_by=row["priority_by"],
            suggestions=len(suggesters), suggested_by=tuple(n for n in suggesters if n),
            drops=max(drops["n"], row["seen"]),
            first_drop_at=min(firsts) if firsts else None, last_drop_at=max(lasts) if lasts else None,
            new_in_raid=bool(row["new_in_raid"]), created_at=row["created_at"], origin=row["origin"],
            first_award=self._award_info(first_award, row["name"]) if first_award else None,
            stats=(info and info["stats"]) or "", tooltip=(info and info["tooltip"]) or "",
        )

    def _info(self, item_id: int) -> sqlite3.Row | None:
        """What Wowhead says of an item, with the bot's emoji for its icon and whether its picture is stored."""
        return self.conn.execute("SELECT ii.*, e.emoji, im.icon IS NOT NULL AS has_image FROM item_info ii "
                                 "LEFT JOIN icon_emojis e ON e.icon = ii.icon "
                                 "LEFT JOIN icon_images im ON im.icon = ii.icon WHERE ii.item_id = ?",
                                 (item_id,)).fetchone()

    def all_item_ids(self) -> list[int]:
        return [r["id"] for r in self.conn.execute("SELECT id FROM items ORDER BY id")]

    # ---- votes, suggestions, priority -------------------------------------

    def cast_vote(self, item_id: int, user_id: int, user_name: str, choice: str) -> rules.Tally:
        """One vote per officer, changeable. Re-tallies and records the decision if it changed."""
        if choice not in HANDLINGS:
            raise ValueError(choice)
        with self.conn:
            self.conn.execute(
                "INSERT INTO votes(item_id, user_id, user_name, choice, at) VALUES(?, ?, ?, ?, ?) "
                "ON CONFLICT(item_id, user_id) DO UPDATE SET user_name = excluded.user_name, "
                "choice = excluded.choice, at = CASE WHEN votes.choice = excluded.choice THEN votes.at ELSE excluded.at END",
                (item_id, user_id, user_name, choice, self.now()))
            result = rules.tally(self._votes(item_id), self.votes_to_decide)
            current = self.conn.execute("SELECT decision FROM items WHERE id = ?", (item_id,)).fetchone()["decision"]
            taken_back = result.decided is None and current is not None
            if taken_back:
                # Taken back: the game is told "none", and an older in-game decision doesn't
                # come back in its place.
                self.conn.execute("UPDATE items SET decision = NULL, decided_at = NULL, cleared_at = ?, "
                                  "game_handling = NULL, game_note = NULL, game_by = NULL WHERE id = ?",
                                  (self.now(), item_id))
            elif result.decided != current:
                self.conn.execute("UPDATE items SET decision = ?, decided_at = ?, cleared_at = NULL WHERE id = ?",
                                  (result.decided, self.now(), item_id))
            self._mark_dirty(item_id)
            self._refresh_decisions_at()
            if taken_back:
                # cleared_at is the decisions version that carries the "none": a game that has
                # applied it (its decisions_at is at least this) has heard. A time would do too,
                # except when the decision and its taking back fall in the same second.
                self.conn.execute("UPDATE items SET cleared_at = ? WHERE id = ?",
                                  (int(self._meta("decisions_at", "0") or 0), item_id))
        return result

    def toggle_suggestion(self, item_id: int, user_id: int, user_name: str | None = None) -> tuple[bool, int]:
        """Suggest for council, or take the suggestion back. Returns (suggesting now, total)."""
        with self.conn:
            cur = self.conn.execute("DELETE FROM suggestions WHERE item_id = ? AND user_id = ?", (item_id, user_id))
            on = cur.rowcount == 0
            if on:
                self.conn.execute("INSERT INTO suggestions(item_id, user_id, at, user_name) VALUES(?, ?, ?, ?)",
                                  (item_id, user_id, self.now(), user_name))
            self._mark_dirty(item_id)
        n = self.conn.execute("SELECT COUNT(*) AS n FROM suggestions WHERE item_id = ?", (item_id,)).fetchone()["n"]
        return on, n

    def marks_of(self, user_id: int) -> tuple[set[int], dict[int, str]]:
        """One person's own input, for the loot page: the items they suggested, and their votes."""
        suggested = {r["item_id"] for r in self.conn.execute(
            "SELECT item_id FROM suggestions WHERE user_id = ?", (user_id,))}
        votes = {r["item_id"]: r["choice"] for r in self.conn.execute(
            "SELECT item_id, choice FROM votes WHERE user_id = ?", (user_id,))}
        return suggested, votes

    def set_priority(self, item_id: int, text: str | None, by: str) -> None:
        text = (text or "").strip() or None
        with self.conn:
            self.conn.execute("UPDATE items SET priority = ?, priority_by = ? WHERE id = ?",
                              (text, by if text else None, item_id))
            self._mark_dirty(item_id)
            self._refresh_decisions_at()

    # ---- decisions (GET /api/decisions) -----------------------------------

    def _decision_items(self) -> dict[str, dict[str, str]]:
        out: dict[str, dict[str, str]] = {}
        for row in self.conn.execute("SELECT id, name, decision, priority, game_handling, game_note FROM items "
                                     "WHERE decision IS NOT NULL OR game_handling IS NOT NULL OR cleared_at IS NOT NULL "
                                     "ORDER BY id"):
            handling = row["decision"] or row["game_handling"] or "none"
            note = row["priority"] or (row["game_note"] if row["decision"] is None else None)
            entry = {"handling": handling, "name": row["name"]}
            if note:
                entry["note"] = note
            out[str(row["id"])] = entry
        # One taken off the list: the game forgets what was decided about it.
        for row in self.conn.execute("SELECT item_id, name FROM removed_items ORDER BY item_id"):
            out.setdefault(str(row["item_id"]), {"handling": "none", "name": row["name"]})
        return out

    def _refresh_decisions_at(self) -> None:
        """Move `at` forward whenever the decisions list changes (and only then).

        Comparing a digest of the whole list catches every way it can change (a vote, a priority,
        a rename, an in-game decision) without each caller having to know. `at` always moves
        forward by at least a second, so two changes in one second still look like a change.
        """
        digest = hashlib.sha256(json.dumps(self._decision_items(), sort_keys=True).encode()).hexdigest()
        if digest == self._meta("decisions_digest"):
            return
        prev = int(self._meta("decisions_at", "0") or 0)
        self._set_meta("decisions_digest", digest)
        self._set_meta("decisions_at", str(max(self.now(), prev + 1)))

    def decisions(self) -> dict:
        return {"at": int(self._meta("decisions_at", "0") or 0), "items": self._decision_items()}

    # ---- uploads -----------------------------------------------------------

    def _merge_item(self, it: UploadItem, uploader: str, decisions_at: int | None = None) -> bool:
        """Merge one uploaded item; returns True if the bot had never seen it."""
        row = self.conn.execute("SELECT * FROM items WHERE id = ?", (it.id,)).fetchone()
        created = row is None
        if created and self.conn.execute("SELECT 1 FROM removed_items WHERE item_id = ?", (it.id,)).fetchone():
            if it.seen <= 0:  # an officer took it off the list, and this is the game's copy of the decision
                return False
        if created:
            self.conn.execute(
                "INSERT INTO items(id, name, link, quality, inst, first_at, last_at, seen, created_at, new_in_raid, "
                "cleared_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (it.id, it.name or f"Item {it.id}", it.link, it.quality, it.inst, it.first, it.last, it.seen,
                 self.now(), 1 if it.seen > 0 else 0, self._put_back(it.id)))
            row = self.conn.execute("SELECT * FROM items WHERE id = ?", (it.id,)).fetchone()
        else:
            firsts = [t for t in (row["first_at"], it.first) if t is not None]
            lasts = [t for t in (row["last_at"], it.last) if t is not None]
            self.conn.execute(
                "UPDATE items SET name = ?, link = ?, quality = COALESCE(?, quality), inst = COALESCE(inst, ?), "
                "first_at = ?, last_at = ?, seen = MAX(seen, ?) WHERE id = ?",
                (it.name or row["name"], rules.better_link(row["link"], it.link), it.quality, it.inst,
                 min(firsts) if firsts else None, max(lasts) if lasts else None, it.seen, it.id))
        # /loot add's free text wins; otherwise the slot and type the game reported.
        slot = rules.slot_text(it.slot, it.sub)
        if slot and not row["slot"]:
            self.conn.execute("UPDATE items SET slot = ? WHERE id = ?", (slot, it.id))
        old = {r["src"]: r["count"] for r in
               self.conn.execute("SELECT src, count FROM item_sources WHERE item_id = ?", (it.id,))}
        for src, n in rules.merge_sources(old, it.sources).items():
            self.conn.execute("INSERT INTO item_sources(item_id, src, count) VALUES(?, ?, ?) "
                              "ON CONFLICT(item_id, src) DO UPDATE SET count = excluded.count", (it.id, src, n))
        # An in-game decision counts only while Discord has none. Recording it only then also keeps
        # the addon's echo of a Discord decision (written back by the companion) from being taken
        # for a decision made in game. After a decision is taken back, the game still has it until
        # its decisions are newer than that, so until then what it reports is the old echo.
        stale = row["cleared_at"] is not None and (decisions_at or 0) < row["cleared_at"]
        if row["decision"] is None and not stale and it.handling is not None and (
                it.handling != row["game_handling"] or it.note != row["game_note"]):
            self.conn.execute("UPDATE items SET game_handling = ?, game_note = ?, game_by = ? WHERE id = ?",
                              (it.handling, it.note, uploader, it.id))
        self._mark_dirty(it.id)
        return created

    def apply_upload(self, up: Upload, owner: str, owner_name: str) -> UploadResult:
        uploader = up.uploader or owner_name
        new_items = new_awards = 0
        with self.conn:
            for iid, name in up.instances.items():
                self.conn.execute("INSERT INTO instances(id, name) VALUES(?, ?) "
                                  "ON CONFLICT(id) DO UPDATE SET name = excluded.name", (iid, name))
            for eid, (name, inst) in up.encounters.items():
                self.conn.execute("INSERT INTO encounters(id, name, inst) VALUES(?, ?, ?) "
                                  "ON CONFLICT(id) DO UPDATE SET name = excluded.name, inst = COALESCE(excluded.inst, inst)",
                                  (eid, name, inst))
            up, elsewhere = self._without_other_raids(self._with_raids(up))
            # Awards taken back in game go first, and every copy of one with them: it's no reason to
            # list an item, or to count one that was left off.
            undone = self._undo_awards(up.undone, uploader)
            up = dataclasses.replace(up, awards=[aw for aw in up.awards if not self._was_undone(aw)])
            # Enchanting materials a game noted from loot chat (someone disenchanted a drop) aren't
            # drops, and neither is what an officer took off the list as not loot: left out, unless
            # one is on the list (an officer's doing) or was awarded. So are rares and below (the
            # officers' choice, 2026-12-16), unless one was decided on in game.
            awarded = {aw.id for aw in up.awards}
            low = {it.id for it in up.items
                   if it.quality is not None and it.quality < rules.MIN_QUALITY and it.handling is None}
            left_out = {i for i in {it.id for it in up.items} | {d.id for d in up.drops}
                        if i not in awarded and not self.item_exists(i)
                        and (i in low or self.is_material(i) or self.is_not_loot(i))}
            up = dataclasses.replace(up, items=[it for it in up.items if it.id not in left_out],
                                     drops=[d for d in up.drops if d.id not in left_out],
                                     receipts=[g for g in up.receipts if g.id not in left_out])
            listed = {it.id for it in up.items}
            for it in up.items:
                new_items += self._merge_item(it, uploader, up.decisions_at)
            # An award for an item missing from the list still means it dropped for us.
            for aw in up.awards:
                if not self.item_exists(aw.id):  # not listed, or listed as one an officer had removed
                    new_items += self._merge_item(UploadItem(id=aw.id, name=name_from_link(aw.link), link=aw.link,
                                                             seen=1, first=aw.at, last=aw.at), uploader)
                    listed.add(aw.id)
            self._merge_drops(up.drops)
            self._merge_receipts(up.receipts)
            self._place_receipts()
            for aw in up.awards:
                who_key, item_id, at = rules.award_key(aw.who, aw.id, aw.at)
                night = rules.night_of(at, self.tz).isoformat()
                cur = self.conn.execute(
                    "INSERT OR IGNORE INTO awards(who_key, item_id, at, who, class, how, roll, note, inst, boss, "
                    "nms, nos, tags, link, night, uploader, received_at) "
                    "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (who_key, item_id, at, aw.who, aw.cls, aw.how, aw.roll, aw.note, aw.inst, aw.boss, aw.nms,
                     aw.nos, aw.tags, aw.link, night, uploader, self.now()))
                if cur.rowcount:
                    new_awards += 1
                    self.conn.execute("INSERT INTO log_groups(inst, night) VALUES(?, ?) "
                                      "ON CONFLICT(inst, night) DO UPDATE SET dirty = dirty + 1", (aw.inst or "", night))
                    self._mark_dirty(item_id)
            for item_id in elsewhere:
                self._seen_elsewhere(item_id)
            self.conn.execute("INSERT INTO uploads(at, owner, uploader, new_items, new_awards) VALUES(?, ?, ?, ?, ?)",
                              (self.now(), owner, uploader, new_items, new_awards))
            self._refresh_decisions_at()
        return UploadResult(new_items=new_items, new_awards=new_awards, undone=undone, skipped=up.skipped)

    def _merge_drops(self, drops: list[UploadDrop]) -> None:
        """Officers' addons report the same drops differently: two copies in the loot master's window
        are one report with n = 2, while another officer sees two chat lines, two reports with n = 1.
        So copies are reconciled, not rows: reports of an item and source close together in time
        (rules.DROP_WINDOW_SECONDS, chained, whoever they're from) are one drop, and it has the most
        copies any one upload saw of it. A later report can join what were two drops, so what each
        upload said is kept (drop_reports) and the rows are worked out afresh: the order the uploads
        came in, and one coming again, make no difference. A row keeps the time span of its reports
        (at..last_at)."""
        by_source: dict[tuple[int, str], dict[tuple[int, int], tuple[int, int | None]]] = {}
        for d in drops:
            said = by_source.setdefault((d.id, d.src or ""), {})
            n, inst = said.get((d.at, d.at), (0, None))
            said[(d.at, d.at)] = (n + d.n, d.inst if inst is None else inst)
        for (item_id, src), said in by_source.items():
            rows = self.conn.execute("SELECT * FROM drops WHERE item_id = ? AND src = ? ORDER BY at, id",
                                     (item_id, src)).fetchall()
            files = self._drop_files(item_id, src, rows)
            if not any(_says_as_much(file, said) for file in files.values()):
                for number in [k for k, file in files.items() if _says_as_much(said, file)]:
                    del files[number]
                    self.conn.execute("DELETE FROM drop_reports WHERE item_id = ? AND src = ? AND file = ?",
                                      (item_id, src, number))
                files[max(files, default=0) + 1] = said
                self._keep_reports(item_id, src, max(files), said)
            spans = sorted({span for file in files.values() for span in file})
            found: list[tuple[int, int]] = []
            for first, last in spans:
                if found and first - found[-1][1] <= rules.DROP_WINDOW_SECONDS:
                    found[-1] = (found[-1][0], max(found[-1][1], last))
                else:
                    found.append((first, last))
            for first, last in found:
                parts = [[seen for (at, _), seen in sorted(file.items()) if first <= at <= last] for file in files.values()]
                copies = min(max(sum(n for n, _ in part) for part in parts), rules.MAX_COPIES)
                here = [r for r in rows if first <= r["at"] <= last]
                inst = next((x for x in [*(r["inst"] for r in here), *(i for part in parts for _, i in part)]
                             if x is not None), None)
                if here:
                    self.conn.execute("UPDATE drops SET n = ?, at = ?, last_at = ?, inst = ? WHERE id = ?",
                                      (copies, first, last, inst, here[0]["id"]))
                    self.conn.executemany("DELETE FROM drops WHERE id = ?", [(r["id"],) for r in here[1:]])
                else:
                    self.conn.execute("INSERT INTO drops(item_id, src, at, last_at, inst, n) VALUES(?, ?, ?, ?, ?, ?)",
                                      (item_id, src, first, last, inst, copies))
                if copies != sum(r["n"] for r in here) and self.item_exists(item_id):
                    self._mark_dirty(item_id)

    def _drop_files(self, item_id: int, src: str, rows: list[sqlite3.Row]) -> dict[int, dict[tuple[int, int], tuple[int, int | None]]]:
        """What each upload kept said of an item's drops from a source: {number: {(at, last_at): (copies,
        instance)}}. Rows from before the reports were kept stand as one more, number 0."""
        files: dict[int, dict[tuple[int, int], tuple[int, int | None]]] = {}
        for r in self.conn.execute("SELECT * FROM drop_reports WHERE item_id = ? AND src = ?", (item_id, src)):
            files.setdefault(r["file"], {})[(r["at"], r["last_at"])] = (r["n"], r["inst"])
        old: dict[tuple[int, int], tuple[int, int | None]] = {}
        for r in rows:
            last = r["last_at"] if r["last_at"] is not None else r["at"]
            if not any(r["at"] <= at <= last for file in files.values() for at, _ in file):
                n, _ = old.get((r["at"], last), (0, None))
                old[(r["at"], last)] = (n + r["n"], r["inst"])
        if old:
            files.setdefault(0, {}).update(old)
            self._keep_reports(item_id, src, 0, old)
        return files

    def _keep_reports(self, item_id: int, src: str, number: int, said: dict[tuple[int, int], tuple[int, int | None]]) -> None:
        self.conn.executemany("INSERT INTO drop_reports(item_id, src, file, at, last_at, n, inst) VALUES(?, ?, ?, ?, ?, ?, ?)",
                              [(item_id, src, number, at, last, n, inst) for (at, last), (n, inst) in said.items()])

    def _merge_receipts(self, receipts: list[UploadReceipt]) -> None:
        """Several officers' games see the same loot line, on clocks of their own: one item to one raider
        within the drops' window is one receipt."""
        for g in receipts:
            key = g.who.strip().lower()
            row = self.conn.execute("SELECT id FROM receipts WHERE item_id = ? AND who_key = ? AND ABS(at - ?) <= ? "
                                    "ORDER BY ABS(at - ?), id", (g.id, key, g.at, rules.DROP_WINDOW_SECONDS, g.at)).fetchone()
            if row is not None:  # an older addon's may lack the raid or the class
                self.conn.execute("UPDATE receipts SET inst = COALESCE(inst, ?), class = COALESCE(class, ?) WHERE id = ?",
                                  (g.inst, g.cls, row["id"]))
            else:
                self.conn.execute("INSERT INTO receipts(item_id, who_key, who, class, at, inst) VALUES(?, ?, ?, ?, ?, ?)",
                                  (g.id, key, g.who.strip(), g.cls, g.at, g.inst))

    # ---- the loot history (history.py) ----------------------------------------

    def history_nights(self) -> list[history.Night]:
        """Every raid night with loot, oldest first. An item known only from an award or from loot chat
        (nobody's game saw it drop) is a drop too, from no boss in particular."""
        nights: dict[tuple[str, str], history.Night] = {}

        def at(raid: str | None, night: str) -> history.Night:
            return nights.setdefault((raid or UNNAMED, night), history.Night(raid or UNNAMED, night))

        infos = {r["id"]: r for r in self.conn.execute(
            "SELECT i.id, i.name, e.emoji, ii.found, ii.env, ii.name AS wh_name FROM items i "
            "LEFT JOIN item_info ii ON ii.item_id = i.id LEFT JOIN icon_emojis e ON e.icon = ii.icon")}

        def drop(number: int, item_id: int, when: int, copies: int, boss: str | None, link: str | None = None) -> history.Drop:
            i = infos.get(item_id)
            name = i and (i["name"] or i["wh_name"]) or name_from_link(link) or f"Item {item_id}"
            url = iteminfo.page_url(item_id, i["wh_name"] or name, i["env"]) if i and i["found"] and i["env"] else None
            return history.Drop(number, item_id, name, when, copies, boss, i and i["emoji"] or "", url)

        for r in self.conn.execute("SELECT * FROM drops ORDER BY at, id").fetchall():
            at(self._instance_name(r["inst"]), self._night(r["at"])).drops.append(
                drop(r["id"], r["item_id"], r["at"], r["n"], self._boss_of(r["src"])))
        seen = {(key, d.item_id) for key, n in nights.items() for d in n.drops}
        for r in self.conn.execute("SELECT rowid AS number, a.*, '' AS item_name FROM awards a ORDER BY at").fetchall():
            # An award made where the game didn't know the raid's name: that night's raid with the item.
            raid = r["inst"] or next((k[0] for k, item in sorted(seen) if k[1] == r["night"] and item == r["item_id"]), None)
            n = at(raid, r["night"])
            n.awards.setdefault(r["item_id"], []).append(
                history.Winner(r["who"], r["class"], history.how(self._award_info(r, "", False)), r["at"], r["boss"]))
            if ((n.raid, n.night), r["item_id"]) not in seen:
                n.drops.append(drop(-history.AWARD - r["number"], r["item_id"], r["at"], 1, r["boss"], r["link"]))
        seen = {(key, d.item_id) for key, n in nights.items() for d in n.drops}
        classes = {r["key"]: r["class"] for r in self.conn.execute("SELECT key, class FROM ms_characters")}
        for r in self.conn.execute("SELECT * FROM receipts ORDER BY at").fetchall():
            night, raid = self._night(r["at"]), self._instance_name(r["inst"])
            if raid is None:  # an older addon didn't note the raid: that night's one raid with the item
                where = {key[0] for key, item in seen if key[1] == night and item == r["item_id"]}
                raid = where.pop() if len(where) == 1 else None
            n = at(raid, night)
            n.receipts.setdefault(r["item_id"], []).append(history.Winner(r["who"], r["class"] or classes.get(r["who_key"]),
                                                                              at=r["at"]))
            if ((n.raid, n.night), r["item_id"]) not in seen:
                n.drops.append(drop(-r["id"], r["item_id"], r["at"], 1, None))
        for r in self.conn.execute("SELECT * FROM loot_said ORDER BY id").fetchall():
            # Of that raid's drop and no other's, though the same item dropped there too: it waits while the
            # raid is marked as another guild's. A raid whose name wasn't known then is that night's with the item.
            night = self._night(r["at"])
            n = nights.get((r["raid"], night))
            if r["raid"] == UNNAMED and (n is None or all(d.item_id != r["item_id"] for d in n.drops)):
                n = next((n for key, n in sorted(nights.items()) if key[1] == night
                          and any(d.item_id == r["item_id"] for d in n.drops)), None)
            if n is not None:
                n.words.setdefault(r["item_id"], []).append(history.Word(r["id"], r["who"], r["at"], r["was"], r["copy"]))
        return sorted(nights.values(), key=lambda n: (n.night, min(d.at for d in n.drops)))

    def _boss_of(self, src: str) -> str | None:
        if not re.fullmatch(r"e[0-9]{1,10}", src):
            return None
        row = self.conn.execute("SELECT name FROM encounters WHERE id = ?", (int(src[1:]),)).fetchone()
        return row["name"] if row else None

    def set_drop_winner(self, raid: str, drop: history.Drop, copy: int, got: history.Copy, who: str | None, by: str) -> None:
        """What an officer says of who got that copy of a drop (`got`: how it stands); None: back to what
        the games say."""
        with self.conn:
            if got.word:
                self.conn.execute("DELETE FROM loot_said WHERE id = ?", (got.word.id,))
            if who is not None:
                self.conn.execute("INSERT INTO loot_said(item_id, raid, at, copy, was, who, set_by, set_at) "
                                  "VALUES(?, ?, ?, ?, ?, ?, ?, ?)", (drop.item_id, raid, drop.at, copy, got.was, who, by, self.now()))

    def _was_undone(self, aw: UploadAward) -> bool:
        """Taken back in game: this is an older copy of the log."""
        return self.conn.execute("SELECT 1 FROM undone_awards WHERE who_key = ? AND item_id = ? AND at = ?",
                                 rules.award_key(aw.who, aw.id, aw.at)).fetchone() is not None

    def _undo_awards(self, undone: list[UploadUndone], uploader: str) -> int:
        """Awards taken back in game: remembered (so no older copy brings one back) and removed, with
        their #loot-log post and item marked for editing. Returns how many were removed."""
        removed = 0
        for u in undone:
            who_key, item_id, at = rules.award_key(u.who, u.id, u.at)
            self.conn.execute("INSERT OR IGNORE INTO undone_awards(who_key, item_id, at, uploader, received_at) "
                              "VALUES(?, ?, ?, ?, ?)", (who_key, item_id, at, uploader, self.now()))
            row = self.conn.execute("SELECT inst, night FROM awards WHERE who_key = ? AND item_id = ? AND at = ?",
                                    (who_key, item_id, at)).fetchone()
            if row is None:
                continue  # never uploaded, or already removed
            self.conn.execute("DELETE FROM awards WHERE who_key = ? AND item_id = ? AND at = ?", (who_key, item_id, at))
            removed += 1
            self.conn.execute("UPDATE log_groups SET dirty = dirty + 1 WHERE inst = ? AND night = ?",
                              (row["inst"] or "", row["night"]))
            self._mark_dirty(item_id)
        return removed

    # ---- #loot-log ---------------------------------------------------------

    def _first_night(self, item_id: int) -> str | None:
        row = self.conn.execute(
            "SELECT MIN(at) AS t FROM (SELECT at FROM drops WHERE item_id = ? UNION ALL "
            "SELECT at FROM awards WHERE item_id = ?)", (item_id, item_id)).fetchone()
        return rules.night_of(row["t"], self.tz).isoformat() if row["t"] is not None else None

    def log_group(self, inst: str, night: str) -> LogGroup:
        rows = self.conn.execute("SELECT a.*, i.name AS item_name, e.emoji, ii.found AS wh_found, "
                                 "ii.env AS wh_env, ii.name AS wh_name FROM awards a "
                                 "LEFT JOIN items i ON i.id = a.item_id "
                                 "LEFT JOIN item_info ii ON ii.item_id = a.item_id "
                                 "LEFT JOIN icon_emojis e ON e.icon = ii.icon "
                                 "WHERE COALESCE(a.inst, '') = ? AND a.night = ? ORDER BY a.at, a.who_key",
                                 (inst, night)).fetchall()
        awards = []
        for r in rows:
            name = r["item_name"] or name_from_link(r["link"]) or f"Item {r['item_id']}"
            # "new item": rolled on its first night in our raids (council items were decided, so not
            # new; a disenchanted one wasn't rolled for).
            new_item = r["how"] not in (COUNCIL, DISENCHANT) and self._first_night(r["item_id"]) == night
            url = (iteminfo.page_url(r["item_id"], r["wh_name"] or name, r["wh_env"])
                   if r["wh_found"] and r["wh_env"] else None)
            awards.append(dataclasses.replace(self._award_info(r, name, new_item), emoji=r["emoji"], url=url))
        report = self._report_for(night, [a.at for a in awards])
        if report is None:
            return LogGroup(inst=inst, night=night, awards=awards)
        return LogGroup(inst=inst, night=night, awards=awards,
                        report_url=warcraftlogs.report_url(report["host"], report["code"]),
                        fight_urls=self._fight_urls(report, awards))

    # ---- Warcraft Logs (warcraftlogs.py) -------------------------------------

    def save_report(self, report: warcraftlogs.Report, by: str | None = None) -> list[tuple[str, str]]:
        """Keep a report and its boss kills. Returns the #loot-log posts (raid, night) that now link to it."""
        first, last = (rules.night_of(t, self.tz).isoformat() for t in (report.start_at, report.end_at))
        with self.conn:
            self.conn.execute(
                "INSERT INTO wcl_reports(code, host, title, start_at, end_at, first_night, last_night, added_at, "
                "added_by) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(code) DO UPDATE SET host = excluded.host, "
                "title = excluded.title, start_at = excluded.start_at, end_at = excluded.end_at, "
                "first_night = excluded.first_night, last_night = excluded.last_night, "
                "added_at = excluded.added_at, added_by = excluded.added_by",
                (report.code, report.host, report.title, report.start_at, report.end_at, first, last, self.now(), by))
            self.conn.execute("DELETE FROM wcl_fights WHERE code = ?", (report.code,))
            self.conn.executemany("INSERT INTO wcl_fights(code, id, name, end_at) VALUES(?, ?, ?, ?)",
                                  [(report.code, f.id, f.name, f.end_at) for f in report.fights])
            self.conn.execute("UPDATE log_groups SET dirty = dirty + 1 WHERE night BETWEEN ? AND ?", (first, last))
        groups = self.conn.execute("SELECT inst, night FROM log_groups WHERE night BETWEEN ? AND ? "
                                   "ORDER BY night, inst", (first, last)).fetchall()
        linked = []
        for g in groups:
            times = [r["at"] for r in self.conn.execute(
                "SELECT at FROM awards WHERE COALESCE(inst, '') = ? AND night = ?", (g["inst"], g["night"]))]
            chosen = self._report_for(g["night"], times)
            if chosen is not None and chosen["code"] == report.code:
                linked.append((g["inst"], g["night"]))
        return linked

    def _report_for(self, night: str, times: list[int]) -> sqlite3.Row | None:
        """Of the reports on this night, the one whose span holds the most of the loot (the latest
        linked on a tie: an officer correcting a link). One holding none of it is another raid's."""
        rows = self.conn.execute("SELECT * FROM wcl_reports WHERE ? BETWEEN first_night AND last_night",
                                 (night,)).fetchall()

        def covered(r: sqlite3.Row) -> int:
            return sum(r["start_at"] - REPORT_SLACK_BEFORE <= t <= r["end_at"] + REPORT_SLACK_AFTER for t in times)
        scored = [(covered(r), r["added_at"], r["code"], r) for r in rows]
        return max((s for s in scored if s[0]), key=lambda s: s[:3], default=(None,) * 4)[3]

    def _fight_urls(self, report: sqlite3.Row, awards: list[AwardInfo]) -> dict[str, str]:
        """Each boss's kill: the last one before its loot was handed out (or the nearest, if the
        clocks disagree)."""
        fights = self.conn.execute("SELECT id, name, end_at FROM wcl_fights WHERE code = ?",
                                   (report["code"],)).fetchall()
        first_loot: dict[str, int] = {}
        for a in awards:
            if a.boss:
                first_loot.setdefault(a.boss, a.at)
        urls = {}
        for boss, at in first_loot.items():
            kills = [f for f in fights if _boss_key(f["name"]) == _boss_key(boss)]
            if not kills:
                continue
            before = [f for f in kills if f["end_at"] <= at + FIGHT_SLACK]
            kill = max(before, key=lambda f: f["end_at"]) if before else min(kills, key=lambda f: abs(f["end_at"] - at))
            urls[boss] = warcraftlogs.fight_url(report["host"], report["code"], kill["id"])
        return urls

    # ---- item info (iteminfo.py) ---------------------------------------------

    def items_to_look_up(self, limit: int = 25) -> list[int]:
        """Items due a Wowhead lookup: first those about to be posted (dirty, in a dirty log post, or
        seen by other players and waiting for the officers), then any other, a few at a time so a
        long list doesn't flood Wowhead."""
        soon = {r["id"] for r in self.conn.execute("SELECT id FROM items WHERE dirty > 0")}
        soon |= {r["item_id"] for r in self.conn.execute(
            "SELECT DISTINCT a.item_id FROM awards a JOIN log_groups g "
            "ON COALESCE(a.inst, '') = g.inst AND a.night = g.night WHERE g.dirty > 0")}
        soon |= {r["item_id"] for r in self.conn.execute(
            "SELECT item_id FROM revealed WHERE outcome IS NULL AND (message_id IS NULL OR message_id > 0)")}
        rest = {r["id"] for r in self.conn.execute(
            "SELECT id FROM items UNION SELECT item_id FROM revealed WHERE outcome IS NULL")} - soon
        due = [i for i in (*sorted(soon), *sorted(rest)) if self.item_info_due(i)]
        return due[:limit]

    def item_info_due(self, item_id: int) -> bool:
        """Never looked up; or, a day or more ago, and either Wowhead's Forever database didn't have it
        (or what kind of thing it is), or it's on the list or waiting for the officers' answer: Blizzard
        changes items (nearly every raid item in December 2026), and Wowhead learns where they drop."""
        r = self.conn.execute("SELECT env, fetched_at, stats, material, tooltip FROM item_info WHERE item_id = ?",
                              (item_id,)).fetchone()
        # Looked up before its stats, or the whole tooltip, were kept.
        if r is None or (r["env"] == iteminfo.FOREVER and (r["stats"] is None or r["tooltip"] is None)):
            return True
        if self.now() - r["fetched_at"] < iteminfo.RETRY_SECONDS:
            return False
        if r["env"] != iteminfo.FOREVER or r["material"] is None:
            return True
        return self.conn.execute("SELECT EXISTS(SELECT 1 FROM items WHERE id = :id) "
                                 "OR EXISTS(SELECT 1 FROM revealed WHERE item_id = :id AND outcome IS NULL)",
                                 {"id": item_id}).fetchone()[0] == 1

    def save_item_info(self, item_id: int, info: iteminfo.ItemInfo) -> None:
        """Items are asked about again daily, so one answer without what's known mustn't lose it."""
        with self.conn:
            if info.env != iteminfo.FOREVER and self.conn.execute(
                    "SELECT 1 FROM item_info WHERE item_id = ? AND env = ?", (item_id, iteminfo.FOREVER)).fetchone():
                self.conn.execute("UPDATE item_info SET fetched_at = ? WHERE item_id = ?", (self.now(), item_id))
                return  # Forever's own version of it doesn't turn into Classic's, or into nothing
            self.conn.execute(
                "INSERT INTO item_info(item_id, found, icon, slot, fetched_at, env, name, quality, boss, zone, stats, "
                "material, tooltip) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
                "ON CONFLICT(item_id) DO UPDATE SET found = excluded.found, icon = excluded.icon, "
                "slot = excluded.slot, fetched_at = excluded.fetched_at, env = excluded.env, "
                "name = excluded.name, quality = excluded.quality, "
                "stats = COALESCE(NULLIF(excluded.stats, ''), stats, ''), "
                "tooltip = COALESCE(NULLIF(excluded.tooltip, ''), tooltip, ''), "
                # A source once known stays if the feed can't be asked the next time.
                "boss = COALESCE(excluded.boss, boss), zone = COALESCE(excluded.zone, zone), "
                "material = COALESCE(excluded.material, material)",
                (item_id, int(info.found), info.icon, info.slot, self.now(), info.env, info.name, info.quality,
                 info.boss, info.zone, info.stats, None if info.material is None else int(info.material), info.tooltip))
            self._mark_dirty(item_id)
            self.conn.execute(
                "UPDATE log_groups SET dirty = dirty + 1 WHERE EXISTS (SELECT 1 FROM awards a WHERE a.item_id = ? "
                "AND COALESCE(a.inst, '') = log_groups.inst AND a.night = log_groups.night)", (item_id,))

    def icons_without_image(self) -> list[str]:
        return [r["icon"] for r in self.conn.execute(
            "SELECT DISTINCT icon FROM item_info WHERE found = 1 AND icon IS NOT NULL "
            "AND icon NOT IN (SELECT icon FROM icon_images) ORDER BY icon")]

    def icon_image(self, icon: str) -> bytes | None:
        r = self.conn.execute("SELECT image FROM icon_images WHERE icon = ?", (icon,)).fetchone()
        return bytes(r["image"]) if r else None

    def save_icon_image(self, icon: str, image: bytes) -> None:
        """A new picture: the posts of items with that icon are marked for editing (their title has it)."""
        with self.conn:
            self.conn.execute("INSERT INTO icon_images(icon, image) VALUES(?, ?) "
                              "ON CONFLICT(icon) DO UPDATE SET image = excluded.image", (icon, image))
            self.conn.execute("UPDATE items SET dirty = dirty + 1 WHERE id IN "
                              "(SELECT item_id FROM item_info WHERE icon = ?)", (icon,))

    def icons_without_emoji(self) -> list[str]:
        return [r["icon"] for r in self.conn.execute(
            "SELECT DISTINCT icon FROM item_info WHERE found = 1 AND icon IS NOT NULL "
            "AND icon NOT IN (SELECT icon FROM icon_emojis) ORDER BY icon")]

    def icon_emojis(self, icons: Iterable[str]) -> dict[str, str]:
        """The emojis made so far for these icons: {icon: emoji markup}."""
        wanted = sorted(set(icons))
        if not wanted:
            return {}
        return {r["icon"]: r["emoji"] for r in self.conn.execute(
            f"SELECT icon, emoji FROM icon_emojis WHERE icon IN ({','.join('?' * len(wanted))})", wanted)}

    def save_icon_emoji(self, icon: str, emoji: str) -> None:
        """A new emoji: every list line with that icon changes, so their posts are marked for editing
        (a class's: the roster, whose headings have it)."""
        with self.conn:
            self.conn.execute("INSERT INTO icon_emojis(icon, emoji) VALUES(?, ?) "
                              "ON CONFLICT(icon) DO UPDATE SET emoji = excluded.emoji", (icon, emoji))
            if icon.startswith(roster.CLASS_ICON_PREFIX):
                self._bump_roster()
            self.conn.execute(
                "UPDATE log_groups SET dirty = dirty + 1 WHERE EXISTS (SELECT 1 FROM awards a "
                "JOIN item_info ii ON ii.item_id = a.item_id WHERE ii.icon = ? "
                "AND COALESCE(a.inst, '') = log_groups.inst AND a.night = log_groups.night)", (icon,))

    # ---- dirty queues ------------------------------------------------------

    def dirty_items(self) -> list[tuple[int, int]]:
        return [(r["id"], r["dirty"]) for r in self.conn.execute("SELECT id, dirty FROM items WHERE dirty > 0 ORDER BY id")]

    def clear_item_dirty(self, item_id: int, generation: int) -> None:
        with self.conn:
            self.conn.execute("UPDATE items SET dirty = 0 WHERE id = ? AND dirty = ?", (item_id, generation))

    def dirty_log_groups(self) -> list[tuple[str, str, int]]:
        return [(r["inst"], r["night"], r["dirty"]) for r in
                self.conn.execute("SELECT inst, night, dirty FROM log_groups WHERE dirty > 0 ORDER BY night, inst")]

    def clear_log_dirty(self, inst: str, night: str, generation: int) -> None:
        with self.conn:
            self.conn.execute("UPDATE log_groups SET dirty = 0 WHERE inst = ? AND night = ? AND dirty = ?",
                              (inst, night, generation))

    def mark_all_dirty(self) -> None:
        with self.conn:
            self.conn.execute("UPDATE items SET dirty = dirty + 1")
            self.conn.execute("UPDATE log_groups SET dirty = dirty + 1")
            self._bump_roster()

    # ---- posts -------------------------------------------------------------

    def get_post(self, kind: str, key: str) -> Post | None:
        r = self.conn.execute("SELECT * FROM posts WHERE kind = ? AND key = ?", (kind, key)).fetchone()
        return Post(r["kind"], r["key"], r["channel_id"], r["message_id"], r["thread_id"], r["digest"]) if r else None

    def save_post(self, post: Post) -> None:
        with self.conn:
            self.conn.execute(
                "INSERT INTO posts(kind, key, channel_id, message_id, thread_id, digest) VALUES(?, ?, ?, ?, ?, ?) "
                "ON CONFLICT(kind, key) DO UPDATE SET channel_id = excluded.channel_id, "
                "message_id = excluded.message_id, thread_id = excluded.thread_id, digest = excluded.digest",
                (post.kind, post.key, post.channel_id, post.message_id, post.thread_id, post.digest))

    def post_keys(self, kind: str, prefix: str) -> list[str]:
        """The keys of the stored posts of this kind that start with prefix."""
        rows = self.conn.execute("SELECT key FROM posts WHERE kind = ? AND substr(key, 1, ?) = ? ORDER BY key",
                                 (kind, len(prefix), prefix))
        return [r["key"] for r in rows]

    def post_with_thread(self, kind: str, thread_id: int) -> str | None:
        """The key of the post of this kind whose thread it is."""
        row = self.conn.execute("SELECT key FROM posts WHERE kind = ? AND thread_id = ?", (kind, thread_id)).fetchone()
        return row["key"] if row else None

    def forget_post(self, kind: str, key: str) -> None:
        with self.conn:
            self.conn.execute("DELETE FROM posts WHERE kind = ? AND key = ?", (kind, key))

    def posts_of(self, kind: str) -> list[Post]:
        rows = self.conn.execute("SELECT * FROM posts WHERE kind = ? ORDER BY key", (kind,))
        return [Post(r["kind"], r["key"], r["channel_id"], r["message_id"], r["thread_id"], r["digest"]) for r in rows]

    # ---- notices (notices.py) ------------------------------------------------

    def notices_since(self, start: bool = True) -> int | None:
        """When Discord went over to notices: what happened before isn't news. Noted the first time
        it is asked (`start`)."""
        since = self._meta("notices_since")
        if since is None and start:
            since = str(self.now())
            with self.conn:
                self._set_meta("notices_since", since)
        return int(since) if since is not None else None

    def end_notices(self) -> None:
        """Notices were turned off: turned on again, they start from then."""
        with self.conn:
            self.conn.execute("DELETE FROM meta WHERE key = 'notices_since' OR key LIKE 'notice:%'")

    def notice_sent(self, key: str) -> tuple[frozenset[int], int]:
        """What a to-do line counted as it stands, and when it was sent."""
        try:
            kept = json.loads(self._meta(f"notice:{key}") or "")
            return frozenset(int(i) for i in kept["ids"]), int(kept["at"])
        except (ValueError, KeyError, TypeError):
            return frozenset(), 0

    def set_notice_sent(self, key: str, ids: Iterable[int] | None, at: int = 0) -> None:
        with self.conn:
            if ids is None:
                self.conn.execute("DELETE FROM meta WHERE key = ?", (f"notice:{key}",))
            else:
                self._set_meta(f"notice:{key}", json.dumps({"ids": sorted(ids), "at": at}))

    # ---- lists for #loot-priorities and /loot status ----------------------

    def item_states(self) -> list[ItemState]:
        return [s for s in (self.item_state(i) for i in self.all_item_ids()) if s is not None]

    def raid_names(self) -> list[str]:
        names = {s.raid for s in self.item_states() if s.raid}
        return sorted(names)

    # ---- tokens ------------------------------------------------------------

    def issue_token(self, owner: str, owner_name: str) -> str:
        """Create or replace an officer's API token. Only its hash is stored; the token is shown once."""
        token = TOKEN_PREFIX + secrets.token_urlsafe(32)
        with self.conn:
            self.conn.execute(
                "INSERT INTO tokens(owner, owner_name, token_hash, created_at) VALUES(?, ?, ?, ?) "
                "ON CONFLICT(owner) DO UPDATE SET owner_name = excluded.owner_name, "
                "token_hash = excluded.token_hash, created_at = excluded.created_at, last_used_at = NULL",
                (owner, owner_name, _hash_token(token), self.now()))
        return token

    # ---- level milestones (milestones.py) ----------------------------------

    # ---- epics other players' games have seen (revealed.py) ---------------------------------

    def note_revealed(self, items: Iterable[revealed.Revealed]) -> int:
        """Keeps the items not read before, to be shown to the officers. Returns how many were new."""
        new = 0
        with self.conn:
            for i in items:
                cur = self.conn.execute(
                    "INSERT OR IGNORE INTO revealed(item_id, name, quality, item_level, slot, seen_at) "
                    "VALUES(?, ?, ?, ?, ?, ?)", (i.item_id, i.name, i.quality, i.item_level, i.slot, self.now()))
                new += cur.rowcount
        return new

    @staticmethod
    def _revealed(rows: Iterable[sqlite3.Row]) -> list[revealed.Revealed]:
        return [revealed.Revealed(r["item_id"], r["name"], r["quality"], r["item_level"], r["slot"]) for r in rows]

    def revealed_waiting(self) -> list[revealed.Revealed]:
        """Those not shown to the officers yet. One that got on the list meanwhile won't be shown."""
        with self.conn:
            self.conn.execute("UPDATE revealed SET message_id = 0 WHERE message_id IS NULL "
                              "AND item_id IN (SELECT id FROM items)")
        return self._revealed(self.conn.execute("SELECT * FROM revealed WHERE message_id IS NULL ORDER BY item_id"))

    def revealed_shown(self, item_ids: Iterable[int], channel_id: int, message_id: int,
                       digest: str | None = None) -> None:
        with self.conn:
            self.conn.executemany("UPDATE revealed SET channel_id = ?, message_id = ?, digest = ? WHERE item_id = ?",
                                  [(channel_id, message_id, digest, i) for i in item_ids])

    def revealed_open(self) -> list[tuple[revealed.Revealed, int, int, str | None]]:
        """The posts still waiting for an officer: (item, channel, message, digest as last sent)."""
        rows = self.conn.execute("SELECT * FROM revealed WHERE message_id > 0 AND outcome IS NULL ORDER BY item_id").fetchall()
        return [(item, r["channel_id"], r["message_id"], r["digest"]) for item, r in zip(self._revealed(rows), rows)]

    def revealed_pending(self) -> list[tuple[revealed.Revealed, int | None, int]]:
        """Those an officer can answer on the loot page: (item, channel, message) of its post, or
        (item, None, ON_PAGE) for one shown on the page alone."""
        rows = self.conn.execute(
            "SELECT * FROM revealed WHERE outcome IS NULL AND (message_id > 0 OR (message_id = ? "
            "AND item_id NOT IN (SELECT id FROM items))) ORDER BY item_id", (ON_PAGE,)).fetchall()
        return [(item, r["channel_id"], r["message_id"]) for item, r in zip(self._revealed(rows), rows)]

    def revealed_on_page(self) -> list[revealed.Revealed]:
        """Those shown on the loot page alone, waiting for an officer. One that got on the list
        meanwhile isn't waiting any more."""
        with self.conn:
            self.conn.execute("UPDATE revealed SET message_id = 0 WHERE message_id = ? AND outcome IS NULL "
                              "AND item_id IN (SELECT id FROM items)", (ON_PAGE,))
        return self._revealed(self.conn.execute(
            "SELECT * FROM revealed WHERE message_id = ? AND outcome IS NULL ORDER BY item_id", (ON_PAGE,)))

    def show_revealed_on_page(self, item_id: int) -> None:
        """It is on the loot page for the officers from now on, with no post of its own (or no longer)."""
        with self.conn:
            self.conn.execute("UPDATE revealed SET channel_id = NULL, message_id = ?, digest = NULL "
                              "WHERE item_id = ? AND outcome IS NULL", (ON_PAGE, item_id))

    def revealed_off_page(self) -> int:
        """Those shown on the page alone wait for a post again (DISCORD_NOTICES was turned off)."""
        with self.conn:
            cur = self.conn.execute("UPDATE revealed SET message_id = NULL WHERE message_id = ? "
                                    "AND outcome IS NULL", (ON_PAGE,))
        return cur.rowcount

    def answer_revealed(self, item_id: int, outcome: str, by: str) -> bool:
        """An officer's answer to an item on the loot page, once: False if it has had one."""
        with self.conn:
            cur = self.conn.execute("UPDATE revealed SET outcome = ?, closed_by = ? WHERE item_id = ? "
                                    "AND outcome IS NULL AND (message_id > 0 OR message_id = ?)",
                                    (outcome, by, item_id, ON_PAGE))
        return cur.rowcount > 0

    def set_revealed_digest(self, message_id: int, digest: str) -> None:
        with self.conn:
            self.conn.execute("UPDATE revealed SET digest = ? WHERE message_id = ?", (digest, message_id))

    def revealed_state(self, item: revealed.Revealed) -> ItemState:
        """An item that isn't on the list, as its post would show it: Wowhead's icon, slot and link."""
        info = self._info(item.item_id)
        return ItemState(
            id=item.item_id, name=item.name, quality=item.quality, slot=(info and info["slot"]) or item.slot,
            icon=info and info["icon"], emoji=info and info["emoji"], icon_image=bool(info and info["has_image"]),
            wowhead=(info["env"], info["name"] or item.name) if info and info["found"] and info["env"] else None,
            source_text=iteminfo.source_text(info["zone"], info["boss"]) if info else None,
            raid=info and info["zone"], origin="revealed", stats=(info and info["stats"]) or "",
            tooltip=(info and info["tooltip"]) or "")

    def revealed_grouped(self) -> list[tuple[int, int]]:
        """(channel, message) of unanswered posts that list several items: the first version's, which
        are replaced by a post per item."""
        rows = self.conn.execute("SELECT channel_id, message_id FROM revealed WHERE message_id > 0 AND outcome IS NULL "
                                 "GROUP BY message_id HAVING COUNT(*) > 1 ORDER BY message_id")
        return [(r["channel_id"], r["message_id"]) for r in rows]

    def reopen_revealed(self, message_id: int) -> None:
        """The post's items wait to be shown again."""
        with self.conn:
            self.conn.execute("UPDATE revealed SET channel_id = NULL, message_id = NULL WHERE message_id = ? "
                              "AND outcome IS NULL", (message_id,))

    def set_aside_revealed(self, item_id: int) -> None:
        """It drops somewhere that isn't one of our raids: not shown, or no longer."""
        with self.conn:
            self.conn.execute("UPDATE revealed SET outcome = 'elsewhere', channel_id = NULL, message_id = 0, "
                              "digest = NULL WHERE item_id = ? AND outcome IS NULL", (item_id,))

    def revealed_set_aside(self) -> list[revealed.Revealed]:
        return self._revealed(self.conn.execute("SELECT * FROM revealed WHERE outcome = 'elsewhere' ORDER BY item_id"))

    def bring_back_revealed(self, item_id: int) -> None:
        """Its raid is one of ours after all (the settings changed): it waits to be shown."""
        with self.conn:
            self.conn.execute("UPDATE revealed SET outcome = NULL, message_id = NULL WHERE item_id = ? "
                              "AND outcome = 'elsewhere'", (item_id,))

    def revealed_on(self, message_id: int) -> list[revealed.Revealed]:
        """The items one of the officers' posts shows."""
        return self._revealed(self.conn.execute("SELECT * FROM revealed WHERE message_id = ? ORDER BY item_id",
                                                (message_id,)))

    def close_revealed(self, message_id: int, outcome: str, by: str) -> bool:
        """An officer's answer to a post, once: False if it has had one."""
        with self.conn:
            cur = self.conn.execute("UPDATE revealed SET outcome = ?, closed_by = ? WHERE message_id = ? "
                                    "AND outcome IS NULL",
                                    (outcome, by, message_id))
        return cur.rowcount > 0

    # ---- the companion app's newest release (releases.py) ---------------------------------

    def companion_latest(self) -> str | None:
        return self._meta("companion_latest") or None

    def set_companion_latest(self, version: str) -> None:
        with self.conn:
            self._set_meta("companion_latest", version)

    def milestone_settings(self) -> milestones.Settings:
        levels = self._meta("ms_levels")
        channel = self._meta("ms_channel")
        return milestones.Settings(
            on=self._meta("ms_on") == "1",
            guild=self._meta("ms_guild") or None,
            channel_id=int(channel) if channel and channel.isdigit() else None,
            levels=milestones.parse_levels(levels) if levels else milestones.DEFAULT_LEVELS,
            since=int(self._meta("ms_since", "0") or 0),
        )

    def set_milestone_settings(self, *, on: bool | None = None, guild: str | None = None,
                               channel_id: int | None = None, levels: tuple[int, ...] | None = None) -> milestones.Settings:
        """Change what's given. Turning it on starts a new `since`: nothing from before is announced."""
        before = self.milestone_settings()
        with self.conn:
            if guild is not None:
                self._set_meta("ms_guild", guild.strip())
            if channel_id is not None:
                self._set_meta("ms_channel", str(channel_id))
            if levels is not None:
                self._set_meta("ms_levels", ",".join(str(lv) for lv in levels))
            if on is not None:
                self._set_meta("ms_on", "1" if on else "0")
                if on and not before.on:
                    self._set_meta("ms_since", str(self.now()))
            self._bump_roster()  # the roster channel needs milestones on, and shows the guild's name
        return self.milestone_settings()

    def apply_milestones(self, up: milestones.MilestoneUpload, owner_name: str) -> tuple[int, str | None]:
        """Take an upload's roster and level-ups. Returns (milestones queued to post, why it was
        ignored or None). Ignored while off or unset, and for any guild but the one set."""
        s = self.milestone_settings()
        if not s.on or not s.guild:
            return 0, "milestones are off"
        if not milestones.same_guild(up.guild, s.guild):
            return 0, "another guild"
        now, top, queued = self.now(), max(s.levels), 0
        # Level, name, class and rank follow the newest roster read that had the character
        # (`roster_seen`); an older companion's upload (no `seen`) sets name, class and rank only for
        # characters no newer companion has reported, and can only raise their level. A newer read
        # with a much lower level is a character deleted and made again under the same name (see
        # below); one or two levels lower is taken for two officers' clocks disagreeing, and ignored.
        newer = ("((excluded.roster_seen IS NOT NULL AND (roster_seen IS NULL OR excluded.roster_seen >= roster_seen)) "
                 "OR (excluded.roster_seen IS NULL AND roster_seen IS NULL))")
        upsert = ("INSERT INTO ms_characters(key, name, class, rank, level, seen_at, roster_seen) "
                  "VALUES(?, ?, ?, ?, ?, ?, ?) ON CONFLICT(key) DO UPDATE SET "
                  f"name = CASE WHEN {newer} THEN excluded.name ELSE name END, "
                  f"class = CASE WHEN {newer} THEN COALESCE(excluded.class, class) ELSE class END, "
                  f"rank = CASE WHEN {newer} THEN COALESCE(excluded.rank, rank) ELSE rank END, "
                  "level = CASE WHEN excluded.roster_seen IS NOT NULL AND (roster_seen IS NULL OR "
                  "excluded.roster_seen >= roster_seen) AND (excluded.level >= level OR "
                  f"excluded.level <= level - {REMADE_DROP}) THEN excluded.level "
                  "WHEN roster_seen IS NULL THEN MAX(level, excluded.level) ELSE level END, "
                  "seen_at = MAX(seen_at, excluded.seen_at), "
                  "roster_seen = MAX(COALESCE(roster_seen, excluded.roster_seen), "
                  "COALESCE(excluded.roster_seen, roster_seen))")
        roster_before = self._roster_digest()
        history_before = self._history_digest()
        # When each level was reached, for the forecast: between `since` and `at`, narrowed by every upload.
        reached = ("INSERT INTO ms_levels(key, level, lo, hi) VALUES(?, ?, ?, ?) ON CONFLICT(key, level) DO UPDATE SET "
                   "hi = MIN(hi, excluded.hi), "
                   "lo = MIN(MAX(COALESCE(lo, excluded.lo), COALESCE(excluded.lo, lo)), MIN(hi, excluded.hi)) "
                   "WHERE excluded.hi < hi OR (excluded.lo IS NOT NULL AND (lo IS NULL OR excluded.lo > lo))")
        # A roster read that has fewer than half the guild (the client hadn't loaded it all, or hides
        # offline members) says nothing about who left: its times are left out, so nobody drops off.
        partial = False
        if up.scanned is not None:
            present = sum(1 for m in up.members if m.seen is not None and m.seen >= up.scanned - ROSTER_SLACK)
            partial = present * 2 < len(self.roster_characters())
        # A character deleted and made again under the same name shows in two ways: a level-up that
        # starts below where the one before it ended (`restarts`: when the new one's first was
        # noticed), or a newer roster read with a level lower by REMADE_DROP or more. From then (`born`) the first one's
        # level-ups and milestones aren't this one's: its history is dropped (the posts stay in
        # Discord; the new character gets its own), and officers' files that still hold its
        # level-ups don't bring it back.
        shown = {milestones.name_key(m.name): m.level for m in up.members}
        restarts: dict[str, int] = {}
        last: dict[str, int] = {}
        for e in sorted(up.levels, key=lambda e: e.at):
            key = milestones.name_key(e.name)
            if key in last and e.frm < last[key]:
                restarts[key] = e.at
            last[key] = e.to
        with self.conn:
            for m in up.members:
                key = milestones.name_key(m.name)
                seen = min(m.seen, now) if m.seen is not None and not partial else None
                was = self.conn.execute("SELECT level, roster_seen, born FROM ms_characters WHERE key = ?", (key,)).fetchone()
                born = None
                if key in restarts and restarts[key] > ((was["born"] if was else None) or 0):
                    born = min(restarts[key], now)
                elif (seen is not None and was and was["level"] - m.level >= REMADE_DROP
                      and (was["roster_seen"] is None or seen >= was["roster_seen"])):
                    born = (was["roster_seen"] or 0) + 1  # some time after the first one was last seen
                self.conn.execute(upsert, (key, m.name, m.cls, m.rank, m.level, now, seen))
                if born is not None:
                    self.conn.execute("DELETE FROM ms_levels WHERE key = ? AND hi < ?", (key, born))
                    self.conn.execute("DELETE FROM ms_posts WHERE key = ? AND at < ?", (key, born))
                    self.conn.execute("UPDATE ms_characters SET born = ?, level = ? WHERE key = ?", (born, m.level, key))
            reborn = {r["key"]: r["born"] for r in self.conn.execute("SELECT key, born FROM ms_characters WHERE born IS NOT NULL")}
            if up.scanned is not None and not partial and up.scanned > int(self._meta("rs_scanned", "0") or 0):
                self._set_meta("rs_scanned", str(min(up.scanned, now)))
            for e in sorted(up.levels, key=lambda e: e.at):
                key = milestones.name_key(e.name)
                if e.at < reborn.get(key, 0) or e.to > shown.get(key, e.to):
                    continue  # the first one's, or to a level above the one this roster shows
                self.conn.execute(upsert, (key, e.name, e.cls, None, e.to, e.at, None))
                hi = min(e.at, now)
                lo = min(e.since, hi) if e.since is not None else None
                for lv in range(e.frm + 1, e.to + 1):
                    self.conn.execute(reached, (key, lv, lo, hi))
                level = milestones.milestone_for(e.frm, e.to, s.levels)
                if level is None or e.at < s.since or e.at < now - milestones.STALE_SECONDS:
                    continue
                # Never a milestone at or below one already posted (another officer's roster saw it first).
                done = self.conn.execute("SELECT 1 FROM ms_posts WHERE key = ? AND level >= ?", (key, level)).fetchone()
                if done:
                    continue
                nth = None
                if level == top:
                    nth = self.conn.execute("SELECT COUNT(*) FROM ms_characters WHERE level >= ?", (top,)).fetchone()[0]
                row = self.conn.execute("SELECT class, rank FROM ms_characters WHERE key = ?", (key,)).fetchone()
                self.conn.execute(
                    "INSERT INTO ms_posts(key, level, name, class, rank, at, nth, top, guild, uploader, received_at) "
                    "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                    (key, level, e.name, e.cls or row["class"], row["rank"], e.at, nth, int(level == top), s.guild,
                     up.uploader or owner_name, now))
                queued += 1
            if self._roster_digest() != roster_before or self._history_digest() != history_before:
                self._bump_roster()
        return queued, None

    def pending_milestones(self) -> list[milestones.Milestone]:
        rows = self.conn.execute("SELECT * FROM ms_posts WHERE message_id IS NULL ORDER BY at, key").fetchall()
        return [milestones.Milestone(key=r["key"], name=r["name"], level=r["level"], at=r["at"], cls=r["class"],
                                     rank=r["rank"], nth=r["nth"], top=bool(r["top"]), guild=r["guild"]) for r in rows]

    def milestone_posted(self, m: milestones.Milestone, channel_id: int, message_id: int) -> None:
        """Record the post (message_id 0: dropped without posting)."""
        with self.conn:
            self.conn.execute("UPDATE ms_posts SET channel_id = ?, message_id = ? WHERE key = ? AND level = ?",
                              (channel_id, message_id, m.key, m.level))

    def milestone_counts(self) -> tuple[int, int, int]:
        """(characters known, milestones posted, waiting to post)."""
        chars = self.conn.execute("SELECT COUNT(*) FROM ms_characters").fetchone()[0]
        posted = self.conn.execute("SELECT COUNT(*) FROM ms_posts WHERE message_id > 0").fetchone()[0]
        waiting = self.conn.execute("SELECT COUNT(*) FROM ms_posts WHERE message_id IS NULL").fetchone()[0]
        return chars, posted, waiting

    # ---- the guild roster channel (roster.py) --------------------------------------------------
    # It rides on the milestones upload. A roster read stamps every member it saw with the same time,
    # so a character is in the guild now if the newest roster that had them is no older than the
    # newest roster read any officer uploaded (less a little slack): another officer's later read
    # without them means they left. Uploads from companions before 0.2.4 carry no times and never
    # put anyone on the roster.

    def roster_settings(self) -> roster.Settings:
        channel, level = self._meta("rs_channel"), self._meta("rs_min_level")

        def ranks(key: str) -> tuple[str, ...]:
            try:
                return tuple(str(r) for r in json.loads(self._meta(key) or "[]"))
            except (ValueError, TypeError):
                return ()
        return roster.Settings(
            on=self._meta("rs_on") == "1",
            channel_id=int(channel) if channel and channel.isdigit() else None,
            min_level=int(level) if level and level.isdigit() else roster.DEFAULT_MIN_LEVEL,
            hidden_ranks=ranks("rs_hide"),
            alt_ranks=ranks("rs_alts"),
        )

    def set_roster_settings(self, *, on: bool | None = None, channel_id: int | None = None,
                            min_level: int | None = None, hidden_ranks: tuple[str, ...] | None = None,
                            alt_ranks: tuple[str, ...] | None = None) -> roster.Settings:
        """Change what's given (hidden_ranks=() shows every rank, alt_ranks=() lists everyone together). Turning it back on rechecks every
        post, so any deleted while it was off are put back."""
        before = self.roster_settings()
        with self.conn:
            if channel_id is not None:
                self._set_meta("rs_channel", str(channel_id))
            if min_level is not None:
                self._set_meta("rs_min_level", str(min_level))
            if hidden_ranks is not None:
                self._set_meta("rs_hide", json.dumps(list(hidden_ranks)))
            if alt_ranks is not None:
                self._set_meta("rs_alts", json.dumps(list(alt_ranks)))
            if on is not None:
                self._set_meta("rs_on", "1" if on else "0")
                if on and not before.on:
                    self.conn.execute("UPDATE roster_posts SET digest = ''")
            self._bump_roster()
        return self.roster_settings()

    def roster_scanned(self) -> int | None:
        """The newest roster read any upload reported."""
        value = self._meta("rs_scanned")
        return int(value) if value and value.isdigit() else None

    def roster_characters(self) -> list[roster.Character]:
        """The guild's characters now, in no particular order (roster.py sorts them)."""
        newest = max(self.roster_scanned() or 0, self.conn.execute(
            "SELECT COALESCE(MAX(roster_seen), 0) FROM ms_characters").fetchone()[0])
        rows = self.conn.execute("SELECT name, level, class, rank FROM ms_characters WHERE roster_seen IS NOT NULL "
                                 "AND roster_seen >= ? ORDER BY key", (newest - ROSTER_SLACK,))
        return [roster.Character(name=r["name"], level=r["level"], cls=r["class"], rank=r["rank"]) for r in rows]

    def roster_counts(self) -> tuple[int, int]:
        """(characters in the guild now, of those listed)."""
        chars = self.roster_characters()
        return len(chars), len(roster.listed(chars, self.roster_settings()))

    def _roster_digest(self) -> str:
        data = [dataclasses.astuple(c) for c in self.roster_characters()]
        return hashlib.sha256(json.dumps([data, self.roster_scanned()]).encode()).hexdigest()

    def _bump_roster(self) -> None:
        self._set_meta("rs_dirty", str(self.roster_dirty() + 1))

    def roster_dirty(self) -> int:
        return int(self._meta("rs_dirty", "0") or 0)

    def clear_roster_dirty(self, generation: int) -> None:
        with self.conn:
            self.conn.execute("UPDATE meta SET value = '0' WHERE key = 'rs_dirty' AND value = ?", (str(generation),))

    def roster_posts(self, kind: str = "roster") -> list[RosterPost]:
        """The roster channel's posts, or with kind "road" the forecast channel's (keys starting "road")."""
        return [RosterPost(r["key"], r["position"], r["channel_id"], r["message_id"], r["digest"])
                for r in self.conn.execute("SELECT * FROM roster_posts ORDER BY position, key")
                if r["key"].startswith("road") == (kind == "road")]

    # ---- the road to max level (forecast.py) ---------------------------------------------------
    # Its posts change with the roster's (who is listed, the newest read) and the level-ups, so it
    # shares the roster's dirty counter.

    def forecast_settings(self) -> forecast.Settings:
        channel = self._meta("rd_channel")
        return forecast.Settings(on=self._meta("rd_on") == "1",
                                 channel_id=int(channel) if channel and channel.isdigit() else None)

    def set_forecast_settings(self, *, on: bool | None = None, channel_id: int | None = None) -> forecast.Settings:
        """Change what's given. Turning it back on rechecks every post."""
        before = self.forecast_settings()
        with self.conn:
            if channel_id is not None:
                self._set_meta("rd_channel", str(channel_id))
            if on is not None:
                self._set_meta("rd_on", "1" if on else "0")
                if on and not before.on:
                    self.conn.execute("UPDATE roster_posts SET digest = '' WHERE key LIKE 'road%'")
            self._bump_roster()
        return self.forecast_settings()

    def level_history(self) -> dict[str, list[forecast.Reached]]:
        """By character (the name's key): the levels they were seen to reach, lowest first."""
        out: dict[str, list[forecast.Reached]] = {}
        for r in self.conn.execute("SELECT key, level, lo, hi FROM ms_levels ORDER BY key, level"):
            out.setdefault(r["key"], []).append(forecast.Reached(r["level"], r["lo"], r["hi"]))
        return out

    def _history_digest(self) -> tuple:
        return tuple(self.conn.execute("SELECT COUNT(*), COALESCE(SUM(hi), 0), COALESCE(SUM(lo), 0), COUNT(lo) "
                                       "FROM ms_levels").fetchone())

    def save_roster_post(self, post: RosterPost) -> None:
        with self.conn:
            self.conn.execute(
                "INSERT INTO roster_posts(key, position, channel_id, message_id, digest) VALUES(?, ?, ?, ?, ?) "
                "ON CONFLICT(key) DO UPDATE SET position = excluded.position, channel_id = excluded.channel_id, "
                "message_id = excluded.message_id, digest = excluded.digest",
                (post.key, post.position, post.channel_id, post.message_id, post.digest))

    def forget_roster_post(self, key: str) -> None:
        with self.conn:
            self.conn.execute("DELETE FROM roster_posts WHERE key = ?", (key,))

    # ---- who is signed in to the loot page (auth.py) -------------------------

    def open_session(self, user_id: int, seconds: int, keep: int = 10) -> str:
        """A new session for a Discord account; returns the token its cookie holds. Sessions that
        have run out go, and so do a person's oldest beyond `keep` (one a device, more or less)."""
        token = secrets.token_urlsafe(32)
        now = self.now()
        with self.conn:
            self.conn.execute("DELETE FROM web_sessions WHERE expires_at <= ?", (now,))
            self.conn.execute("INSERT INTO web_sessions(token_hash, user_id, created_at, seen_at, expires_at) "
                              "VALUES(?, ?, ?, ?, ?)", (_hash_token(token), user_id, now, now, now + seconds))
            self.conn.execute(
                "DELETE FROM web_sessions WHERE user_id = ? AND token_hash NOT IN (SELECT token_hash FROM "
                "web_sessions WHERE user_id = ? ORDER BY created_at DESC, rowid DESC LIMIT ?)", (user_id, user_id, keep))
        return token

    def session_user(self, token: str) -> int | None:
        """The Discord account a session cookie belongs to, while it lasts."""
        if not token:
            return None
        row = self.conn.execute("SELECT user_id, seen_at FROM web_sessions WHERE token_hash = ? AND expires_at > ?",
                                (_hash_token(token), self.now())).fetchone()
        if row is None:
            return None
        if self.now() - row["seen_at"] >= 3600:  # roughly when it was last used, without a write a request
            with self.conn:
                self.conn.execute("UPDATE web_sessions SET seen_at = ? WHERE token_hash = ?",
                                  (self.now(), _hash_token(token)))
        return row["user_id"]

    def close_session(self, token: str) -> None:
        with self.conn:
            self.conn.execute("DELETE FROM web_sessions WHERE token_hash = ?", (_hash_token(token),))

    def revoke_token(self, token: str) -> None:
        with self.conn:
            self.conn.execute("DELETE FROM tokens WHERE token_hash = ?", (_hash_token(token),))

    def token_owner(self, token: str) -> tuple[str, str] | None:
        if not token:
            return None
        row = self.conn.execute("SELECT owner, owner_name FROM tokens WHERE token_hash = ?",
                                (_hash_token(token),)).fetchone()
        if row is None:
            return None
        with self.conn:
            self.conn.execute("UPDATE tokens SET last_used_at = ? WHERE owner = ?", (self.now(), row["owner"]))
        return row["owner"], row["owner_name"]
