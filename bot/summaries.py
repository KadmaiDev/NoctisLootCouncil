"""Personal raid summaries, between Warcraft Logs and the database: fetches a report's new pulls, works out
the numbers of the characters whose players asked for it, and words their messages. No Discord here
(cogs/myraid.py sends them), and what's worth saying is decided in performance.py, bosses.py and specs.py.

A report with nobody in it who joined isn't fetched at all."""
from __future__ import annotations

import asyncio
import datetime as dt
import logging
from collections import Counter, defaultdict
from dataclasses import dataclass, field

import aiohttp

from . import bosses, performance, rules, specs, warcraftlogs
from .performance import Baseline, Cooldowns, Note, Numbers, Played, Pull
from .pulllog import PullLog
from .rawlogs import RawLogs
from .store import Store

log = logging.getLogger("noctis")

NIGHTS_BACK = 6  # raids before this one that a pull can be held against
MESSAGE = 1900  # characters of a Discord message; it takes 2000


@dataclass(frozen=True)
class Unknown:
    """A boss or a spec met in a log that there are no rules for."""
    kind: str  # boss, spec
    name: str
    who: str = ""


@dataclass
class Night:
    """What there is to say about a raid night: a note per boss, none if they weren't there."""
    title: str = ""
    zones: list[str] = field(default_factory=list)
    notes: list[Note] = field(default_factory=list)


def key_of(name: str) -> str:
    return " ".join(name.lower().split())


def unknown_in(pull: PullLog) -> list[Unknown]:
    out = [] if pull.boss in bosses.BOSSES else [Unknown("boss", pull.boss)]
    for p, name in pull.players.items():
        if pull.alive(p) < performance.JUDGED_MS:
            continue
        actor = pull.actors[p]
        cast = Counter(pull.spell(e) for e in pull.of("casts", p) if e["type"] == "cast")
        spec = specs.spec_of(str(actor.get("subType") or ""), cast, str(actor.get("icon") or ""))
        if spec and spec not in specs.SPECS:
            out.append(Unknown("spec", spec, name))
        elif not spec and sum(cast.values()) >= 15:
            out.append(Unknown("spec", f"{actor.get('subType') or 'Unknown'} (spec not recognised)", name))
    return out


class Summaries:
    def __init__(self, store: Store, raw: RawLogs, wcl: warcraftlogs.Api, tz: dt.tzinfo):
        self.store, self.raw, self.wcl, self.tz = store, raw, wcl, tz
        self._lock = asyncio.Lock()  # one report at a time: a pull's events are a lot to hold

    # ---- reading reports -----------------------------------------------------

    async def update(self, session: aiohttp.ClientSession, host: str, code: str) -> list[Pull] | None:
        """Fetches the report's pulls that aren't here yet, and returns them. None if nobody in it joined."""
        async with self._lock:
            if not self.store.raider_characters():
                return None
            head = await self.wcl.pulls(session, host, code)
            if not head["fights"]:
                return []
            master = head["masterData"]
            names = {a["id"]: a["name"] for a in master["actors"] if a["type"] == "Player"}
            joined = {key for key, *_ in self.store.raider_characters()}
            there = {key_of(names[i]) for f in head["fights"] for i in f.get("friendlyPlayers") or [] if i in names}
            if not joined & there:
                return None
            begun = int(head["startTime"])
            zone = str((head.get("zone") or {}).get("name") or head.get("title") or "Raid")
            await self._long_casts(session, host, code, head, names, joined, begun)
            new = []
            for f in head["fights"]:
                if self.store.has_raid_pull(code, f["id"]):
                    continue
                players = sorted({key_of(names[i]) for i in f.get("friendlyPlayers") or [] if i in names})
                pull = Pull(host, code, f["id"], f["name"], begun + f["startTime"], f["endTime"] - f["startTime"],
                            bool(f.get("kill")), f.get("bossPercentage"), None, f["startTime"])
                night = rules.night_of(pull.start // 1000, self.tz).isoformat()
                if self.store.raid_twin(pull, players):
                    self.store.add_raid_pull(pull, zone, night, players, twin=True)
                    continue
                saved = await asyncio.to_thread(self.raw.load, code, f["id"])
                if saved is None:
                    saved = {"start": begun, "fight": f, "actors": master["actors"], "abilities": master["abilities"],
                             "events": await self.wcl.pull_events(session, host, code, f)}
                    await asyncio.to_thread(self.raw.save, code, f["id"], saved)
                read = await asyncio.to_thread(self._read, saved, joined)
                pull = Pull(**{**pull.__dict__, "lost": read[0]})
                self.store.add_raid_pull(pull, zone, night, players, numbers=read[1])
                for unknown in read[2]:
                    self.store.note_unknown(unknown.kind, unknown.name, unknown.who, zone, host, code, f["id"])
                new.append(pull)
            for key in {key for key, *_ in self.store.raider_characters()} - joined:
                await self.catch_up(key)  # they joined while this was going on
            return new

    def kept(self, code: str):
        """The saved events of a report's pulls, for the raid check; None if there are none."""
        if not self.store.raid_nights_in(code):
            return None
        return lambda fight: self.raw.events(code, fight)

    @staticmethod
    def _read(saved: dict, wanted: set[str]) -> tuple[int | None, dict[str, Numbers], list[Unknown]]:
        pull = PullLog(saved)
        numbers = {key_of(name): performance.read(pull, p) for p, name in pull.players.items() if key_of(name) in wanted}
        return pull.lost, numbers, unknown_in(pull)

    async def _long_casts(self, session: aiohttp.ClientSession, host: str, code: str, head: dict, names: dict[int, str],
                          joined: set[str], begun: int) -> None:
        """Their big cooldowns, in the fights between the bosses too: else one used on the way looks ready."""
        after = self.store.raid_casts_until(code)
        fights = [f for f in head.get("all") or [] if f["endTime"] > after and f["endTime"] > f["startTime"]]
        spells = {a["gameID"]: a["name"] for a in head["masterData"]["abilities"] if a["name"] in specs.LONG}
        if not fights or not spells:
            return
        casts = [(key_of(names[e["sourceID"]]), spells[e["abilityGameID"]], begun + e["timestamp"])
                 for e in await self.wcl.casts(session, host, code, fights, sorted(spells)) if e.get("sourceID") in names]
        # The newest fight may still be going on: it's read again next time.
        newest = max(fights, key=lambda f: f["endTime"])
        self.store.add_raid_casts(code, [c for c in casts if c[0] in joined], newest["startTime"])

    async def catch_up(self, key: str) -> int:
        """The numbers of someone who joined after their raids were fetched, from the saved pulls."""
        done = 0
        for pull in self.store.raid_pulls_without(key):
            saved = await asyncio.to_thread(self.raw.load, pull.code, pull.fight)
            if saved is None:
                continue
            numbers = (await asyncio.to_thread(self._read, saved, {key}))[1]
            if key in numbers:
                self.store.add_raid_numbers(key, pull, numbers[key])
                done += 1
        return done

    # ---- wording ---------------------------------------------------------------

    def _before(self, key: str, night: str) -> list[tuple[dt.date, list[Played]]]:
        return [(dt.date.fromisoformat(n), self.store.raid_played(key, n))
                for n in self.store.raid_nights_of(key, night, NIGHTS_BACK)]

    def _context(self, key: str, night: str):
        tonight, before = self.store.raid_played(key, night), self._before(key, night)
        cd = Cooldowns([*tonight, *(x for _, played in before for x in played)], self.store.raid_casts(key))
        today = dt.date.fromisoformat(night)

        def base_of(now: Played) -> Baseline | None:
            return performance.baseline(now, tonight, before, today)

        def held_of(now: Played) -> list[performance.Record]:
            pull = now[0]
            return performance.records(now, self.store.raid_kills(key, pull.boss, pull.start) if pull.kill else [], today)
        return tonight, cd, base_of, held_of

    def about_pull(self, key: str, pull: Pull) -> Note | None:
        """What to say about one pull, or None if they weren't in it."""
        night = self.store.raid_night_of_pull(pull.code, pull.fight)
        if night is None:
            return None
        tonight, cd, base_of, held_of = self._context(key, night)
        now = next((x for x in tonight if x[0].code == pull.code and x[0].fight == pull.fight), None)
        if now is None:
            return None
        tries = [x for x in tonight if x[0].boss == pull.boss and x[0].start < pull.start]
        raid = [x for x in self.store.raid_pulls_with(key, night) if x.boss == pull.boss and x.start < pull.start]
        return performance.summary(now, base_of(now), cd, tries, raid, held_of(now))

    def about_night(self, key: str, night: str, code: str | None = None) -> Night:
        """What to say about a raid night (of one report, or all of it)."""
        tonight, cd, base_of, held_of = self._context(key, night)
        played = [x for x in tonight if code is None or x[0].code == code]
        if not played:
            return Night()
        zones = list(dict.fromkeys(self.store.raid_zones(night, code)))
        day = dt.date.fromisoformat(night)
        return Night(f"Your raid on {day:%A} {day.day} {day:%B}", zones,
                     performance.night(played, cd, self.store.raid_pulls_with(key, night), base_of, held_of))


def lesson(unknown: list[dict], host: str, code: str, night: dt.date) -> str:
    """What the bot's owner is told about the bosses and specs it met in a log and doesn't know."""
    by_kind = defaultdict(list)
    for u in unknown:
        by_kind[u["kind"]].append(u)
    out = ["**The raid summaries have something to learn**",
           f"-# {unknown[0]['zone']}, {rules.short_day_label(night)}"]
    for u in by_kind["boss"]:
        out.append(f"- **{u['name']}**: a boss I don't know. Until then people hear how they played it, not what to avoid.")
    for u in by_kind["spec"]:
        out.append(f"- **{u['name']}** (played by {u['who']}): a spec I don't know. Until then they hear about deaths and the "
                   "boss, not how they played.")
    url = warcraftlogs.fight_url(host, code, unknown[0]["fight"])
    names = [u["name"] for u in unknown]
    said = names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]
    out.append(f"To teach me, tell Claude in the loot project:\n```\nTeach the raid summaries {said}. The log: {url}\n```\n"
               "-# The pulls are saved for 30 days, so this doesn't use up Warcraft Logs requests again. I only say this once "
               "for each.")
    return "\n".join(out)[:MESSAGE]
