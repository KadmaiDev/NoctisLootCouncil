"""Warcraft Logs reports for the loot log. An officer gives the bot a report's link (/loot wcl) and
the bot asks Warcraft Logs' API for the report's boss kills, so that night's #loot-log post links to
the report and each boss heading to that boss's kill in it. The raid check (raidcheck.py) reads the
same report's boss pulls: who had what on, and what was on the boss.

Each game has its own site (classic.warcraftlogs.com, fresh.warcraftlogs.com, ...), and a report is
only on its own site's API, so the link says where to ask. One sign-in (a client ID and secret from
the site's API clients page) works for all of them, but WoW: Forever's takes it only once its owner
has chosen "Use New Limits" for it on their Warcraft Logs profile.
"""
from __future__ import annotations

import asyncio
import base64
import datetime as dt
import logging
import re
import time
from collections import defaultdict
from dataclasses import dataclass
from typing import Callable

import aiohttp

from . import raidcheck, rules
from .pulllog import spell_name
from .raidcheck import Aura, Pull, Raid

log = logging.getLogger("noctis")

TOKEN_URL = "https://www.warcraftlogs.com/oauth/token"
API_URL = "https://{host}/api/v2/client"
REPORT_URL = "https://{host}/reports/{code}"
TIMEOUT = aiohttp.ClientTimeout(total=20)
EVENTS_TIMEOUT = aiohttp.ClientTimeout(total=90)  # a whole raid's events take the API a while
PROGRESS_FOR = 45  # seconds an answer about how far a report has got is good for, at least
EACH_LASTS = 12  # and this many for each report being asked about: five requests a minute at most, however many there are
ASKED_LATELY = 300
OURS_TO_SPEND = 0.7  # of the hour's points: past it the reports being followed wait, and the rest is for what officers ask
MAX_PAGES = 40  # of 10,000 events each: far more than a raid has of what's asked for

# https://classic.warcraftlogs.com/reports/AbCd1234EfGh5678#fight=12 -> host, code
_LINK = re.compile(r"^(?:https?://)?((?:[a-z]+\.)?warcraftlogs\.com)/reports/([A-Za-z0-9]{16})(?![A-Za-z0-9])", re.I)

QUERY = ("query($code: String) { reportData { report(code: $code) { title startTime endTime "
         "fights(killType: Kills) { id name endTime } } } }")
RAID_QUERY = ("query($code: String) { reportData { report(code: $code) { title startTime endTime zone { name } "
              "fights(killType: Encounters) { id name kill inProgress bossPercentage startTime endTime friendlyPlayers "
              "enemyNPCs { id } } all: fights { id startTime endTime } "
              "masterData { actors { id name type subType } abilities { gameID name } } } } }")
PROGRESS_QUERY = ("query($code: String) { rateLimitData { limitPerHour pointsSpentThisHour pointsResetIn } reportData { report(code: $code) { endTime "
                  "fights(killType: Encounters) { name inProgress } } } }")
EVENTS_QUERY = ("query($code: String, $fights: [Int], $from: Float, $to: Float, $filter: String) "
                "{ reportData { report(code: $code) { events(dataType: %s, hostilityType: %s, fightIDs: $fights, "
                "startTime: $from, endTime: $to, limit: 10000, filterExpression: $filter) "
                "{ data nextPageTimestamp } } } }")


# A pull's events, for the personal raid summaries: everything about it, asked for once and kept (rawlogs.py).
PULL_EVENTS = {
    "casts": "dataType: Casts, hostilityType: Friendlies, includeResources: true",
    "damage": "dataType: DamageDone, hostilityType: Friendlies",
    "healing": "dataType: Healing, hostilityType: Friendlies",
    "taken": "dataType: DamageTaken, hostilityType: Friendlies, includeResources: true",
    "buffs": "dataType: Buffs, hostilityType: Friendlies",
    "debuffs": "dataType: Debuffs, hostilityType: Enemies",
    "mydebuffs": "dataType: Debuffs, hostilityType: Friendlies",
    "deaths": "dataType: Deaths, hostilityType: Friendlies",
    "dispels": "dataType: Dispels, hostilityType: Friendlies",
    "enemycasts": "dataType: Casts, hostilityType: Enemies",
    "pulls": "dataType: CombatantInfo, hostilityType: Friendlies",
}
PULLS_QUERY = ("query($code: String) { reportData { report(code: $code) { title startTime endTime zone { name } "
               "fights(killType: Encounters) { id name kill inProgress bossPercentage startTime endTime friendlyPlayers "
               "enemyNPCs { id } } all: fights { id startTime endTime } "
               "masterData { actors { id name type subType petOwner gameID icon } abilities { gameID name type } } } } }")
KILLS_QUERY = ("query($code: String) { reportData { report(code: $code) { title startTime endTime guild { name } "
               "fights(killType: Encounters) { id name kill inProgress bossPercentage startTime endTime } "
               "masterData { actors(type: \"Player\") { name } } } } }")
ZONES_QUERY = "{ worldData { expansions { zones { id name encounters { id name } } } } }"
FOREVER = "forever.warcraftlogs.com"


class WclError(Exception):
    """Why a report couldn't be fetched, worded for the officer who asked."""


@dataclass(frozen=True)
class Fight:
    id: int
    name: str
    end_at: int  # seconds since the epoch, like award times


@dataclass(frozen=True)
class Report:
    host: str
    code: str
    title: str
    start_at: int  # seconds since the epoch
    end_at: int
    fights: tuple[Fight, ...]  # boss kills

    @property
    def url(self) -> str:
        return report_url(self.host, self.code)


def report_url(host: str, code: str) -> str:
    return REPORT_URL.format(host=host, code=code)


def fight_url(host: str, code: str, fight_id: int) -> str:
    return f"{report_url(host, code)}#fight={fight_id}"


def parse_link(text: str) -> tuple[str, str] | None:
    """A report link's site and code, or None if it isn't one."""
    m = _LINK.match(text.strip())
    if m is None:
        return None
    host = m[1].lower()
    return ("www." + host if host == "warcraftlogs.com" else host), m[2]


def find_links(text: str) -> list[tuple[str, str]]:
    """The reports linked in a message, each once."""
    found = (parse_link(word.strip("<>()[].,")) for word in text.split())
    return list(dict.fromkeys(link for link in found if link))


def parse_report(host: str, code: str, report: dict) -> Report:
    """The API's report (times in milliseconds, fights' relative to the report's start)."""
    start_ms = int(report["startTime"])
    fights = tuple(Fight(id=int(f["id"]), name=str(f["name"]), end_at=(start_ms + int(f["endTime"])) // 1000)
                   for f in report.get("fights") or [] if f.get("name"))
    return Report(host=host, code=code, title=str(report.get("title") or ""), start_at=start_ms // 1000,
                  end_at=int(report["endTime"]) // 1000, fights=fights)


class Api:
    """Warcraft Logs' API, signed in as the bot's client. The token lasts about a year; it's fetched
    again if the API stops taking it."""

    def __init__(self, client_id: str, client_secret: str):
        self._basic = "Basic " + base64.b64encode(f"{client_id}:{client_secret}".encode()).decode()
        self._token: str | None = None
        self._progress: dict[tuple[str, str], tuple[float, tuple[int, int]]] = {}
        self._saving_until = 0.0  # no following until then: the hour's points are mostly gone
        self._wanted: dict[tuple[str, str], float] = {}  # when each was last asked about
        self._asking: defaultdict[tuple[str, str], asyncio.Lock] = defaultdict(asyncio.Lock)

    async def _sign_in(self, session: aiohttp.ClientSession) -> str:
        async with session.post(TOKEN_URL, data={"grant_type": "client_credentials"},
                                headers={"Authorization": self._basic}, timeout=TIMEOUT) as r:
            if r.status in (400, 401):
                raise WclError("Warcraft Logs didn't accept the bot's client ID and secret: "
                               "check WCL_CLIENT_ID and WCL_CLIENT_SECRET in its .env.")
            if r.status != 200:
                raise WclError(f"Warcraft Logs isn't answering (HTTP {r.status}); try again later.")
            return (await r.json(content_type=None))["access_token"]

    async def _ask(self, session: aiohttp.ClientSession, host: str, query: str, variables: dict,
                   timeout: aiohttp.ClientTimeout = TIMEOUT) -> dict:
        """The answer's report, or WclError: no such report, or one the bot may not see."""
        code = variables["code"]
        data = await self._post(session, host, query, variables, timeout, f"report {code}")
        self._count((data.get("data") or {}).get("rateLimitData") or {})
        report = ((data.get("data") or {}).get("reportData") or {}).get("report")
        if not report:
            if data.get("errors"):
                log.warning("Warcraft Logs on report %s: %s", code, str(data["errors"])[:500])
            raise WclError("Warcraft Logs doesn't have that report, or it's private "
                           "(the bot can only see public and unlisted reports).")
        return report

    def _count(self, limit: dict) -> None:
        """Notes what's left of the hour's points, when an answer says."""
        if limit.get("limitPerHour") and float(limit.get("pointsSpentThisHour") or 0) >= OURS_TO_SPEND * limit["limitPerHour"]:
            self._saving_until = time.monotonic() + float(limit.get("pointsResetIn") or 0)

    async def _post(self, session: aiohttp.ClientSession, host: str, query: str, variables: dict,
                    timeout: aiohttp.ClientTimeout, what: str) -> dict:
        """The API's answer as it is, or WclError."""
        try:
            for attempt in (1, 2):
                if self._token is None:
                    self._token = await self._sign_in(session)
                async with session.post(API_URL.format(host=host), json={"query": query, "variables": variables},
                                        headers={"Authorization": f"Bearer {self._token}"}, timeout=timeout) as r:
                    if r.status == 401:
                        if attempt == 1:
                            self._token = None
                            continue
                        raise WclError(await self._refusal(r, host))
                    if r.status == 429:
                        raise WclError("The bot has used up its Warcraft Logs requests for this hour; try again later.")
                    if r.status != 200:
                        raise WclError(f"Warcraft Logs isn't answering (HTTP {r.status}); try again later.")
                    return await r.json(content_type=None)
        except (aiohttp.ClientError, TimeoutError, ValueError, KeyError) as exc:
            log.warning("Warcraft Logs, %s on %s, failed: %s", what, host, exc)
            raise WclError("Couldn't reach Warcraft Logs; try again later.") from exc
        raise WclError("Couldn't reach Warcraft Logs; try again later.")

    @staticmethod
    async def _refusal(r: aiohttp.ClientResponse, host: str) -> str:
        """Why a fresh sign-in is still refused. WoW: Forever's site wants the key opted in first."""
        try:
            said = str((await r.json(content_type=None)).get("error") or "")
        except (ValueError, AttributeError):
            said = ""
        if "opted in" in said:
            return (f"Warcraft Logs wants the bot's API key switched to its new limits first: whoever made the key "
                    f"chooses that on https://{host}/profile.")
        return "Warcraft Logs refused the bot (HTTP 401); try again later."

    async def report(self, session: aiohttp.ClientSession, host: str, code: str) -> Report:
        return parse_report(host, code, await self._ask(session, host, QUERY, {"code": code}))

    async def _events(self, session: aiohttp.ClientSession, host: str, code: str, fights: list[dict], kind: str,
                      side: str = "Friendlies", spells: list[int] | None = None) -> list[dict]:
        """All of one kind of event in those fights; with `spells`, only theirs."""
        if spells is not None and not spells:
            return []
        variables = {"code": code, "fights": [f["id"] for f in fights], "from": min(f["startTime"] for f in fights),
                     "to": max(f["endTime"] for f in fights),
                     "filter": f"ability.id in ({', '.join(map(str, spells))})" if spells else None}
        out: list[dict] = []
        for _ in range(MAX_PAGES):
            page = (await self._ask(session, host, EVENTS_QUERY % (kind, side), variables, EVENTS_TIMEOUT))["events"]
            if not page:
                raise WclError("Warcraft Logs didn't give the report's events; try again later.")
            out += page["data"]
            if not page.get("nextPageTimestamp"):
                break
            variables["from"] = page["nextPageTimestamp"]
        return out

    async def raid(self, session: aiohttp.ClientSession, host: str, code: str, tz: dt.tzinfo,
                   kept: Callable[[int], dict[str, list[dict]] | None] | None = None) -> Raid:
        """A report's boss pulls, for the raid check. About ten requests and 12 of the hour's points.
        `kept`: a pull's events by its number, if they've been fetched before (pull_events): those pulls
        aren't asked for again."""
        head = await self._ask(session, host, RAID_QUERY, {"code": code})
        head["fights"] = _finished(head)
        if not head["fights"]:
            return parse_raid(host, code, head, {}, tz)
        names = _spells(head["masterData"])

        def ids(wanted) -> list[int]:
            return sorted(i for i, name in names.items() if wanted(name))

        spells = {"debuffs": ids(raidcheck.DEBUFF_SPELLS.__contains__), "buffs": ids(raidcheck.is_kept_buff),
                  "casts": ids(raidcheck.is_potion), "deaths": None, "pulls": None}
        have = await asyncio.to_thread(_from_kept, head["fights"], kept, spells) if kept else {}
        fights = [f for f in head["fights"] if f["id"] not in have]

        async def events(into: str, kind: str, side: str = "Friendlies") -> list[dict]:
            new = await self._events(session, host, code, fights, kind, side, spells[into]) if fights else []
            return sorted([e for pull in have.values() for e in pull[into]] + new, key=lambda e: e["timestamp"])

        return parse_raid(host, code, head, {
            "debuffs": await events("debuffs", "Debuffs", "Enemies"),
            "buffs": await events("buffs", "Buffs"),
            # Flasks and elixirs in the fights between the bosses too: one running out tells when it was on.
            "worn": await self._events(session, host, code, head.get("all") or fights, "Buffs", "Friendlies",
                                       ids(raidcheck.is_drunk)),
            "casts": await events("casts", "Casts"),
            "deaths": await events("deaths", "Deaths"), "pulls": await events("pulls", "CombatantInfo")}, tz)

    async def pulls(self, session: aiohttp.ClientSession, host: str, code: str) -> dict:
        """A report's finished boss pulls (its `fights`; `all` has the fights between them too), and its actors
        and spells. About three points."""
        head = await self._ask(session, host, PULLS_QUERY, {"code": code})
        for a in head["masterData"].get("abilities") or []:
            a["name"] = spell_name(a["name"])
        head["fights"] = [f for f in _finished(head) if f.get("kill") is not None
                          and f["endTime"] - f["startTime"] >= raidcheck.MIN_PULL_MS]
        return head

    async def kills(self, session: aiohttp.ClientSession, host: str, code: str) -> dict:
        """A report's finished boss pulls, its players and its guild, for the raid progress. About a point."""
        head = await self._ask(session, host, KILLS_QUERY, {"code": code})
        head["fights"] = [f for f in _finished(head) if f.get("kill") is not None
                          and f["endTime"] - f["startTime"] >= raidcheck.MIN_PULL_MS]
        return head

    async def zones(self, session: aiohttp.ClientSession) -> list[dict]:
        """WoW: Forever's zones, each with its bosses in order."""
        data = await self._post(session, FOREVER, ZONES_QUERY, {}, TIMEOUT, "the raids")
        expansions = ((data.get("data") or {}).get("worldData") or {}).get("expansions") or []
        return [z for e in expansions for z in e.get("zones") or []]

    async def pull_events(self, session: aiohttp.ClientSession, host: str, code: str, fight: dict) -> dict[str, list[dict]]:
        """Everything that happened in one pull, by PULL_EVENTS. Two points or more, by its length: to be asked once, and kept."""
        out: dict[str, list[dict]] = {kind: [] for kind in PULL_EVENTS}
        since = {kind: float(fight["startTime"]) for kind in PULL_EVENTS}  # where each kind's next page starts
        for _ in range(MAX_PAGES):
            wanted = " ".join(f"{kind}: events({PULL_EVENTS[kind]}, fightIDs: $fights, startTime: {at:.0f}, endTime: $to, "
                              "limit: 10000) { data nextPageTimestamp }" for kind, at in since.items())
            pages = await self._ask(session, host, "query($code: String, $fights: [Int], $to: Float) "
                                    "{ reportData { report(code: $code) { " + wanted + " } } }",
                                    {"code": code, "fights": [fight["id"]], "to": fight["endTime"] + 1}, EVENTS_TIMEOUT)
            more = {}
            for kind in since:
                page = pages.get(kind)
                if not page:
                    raise WclError("Warcraft Logs didn't give the pull's events; try again later.")
                out[kind] += page["data"]
                if page.get("nextPageTimestamp"):
                    more[kind] = page["nextPageTimestamp"]
            if not more:
                return out
            since = more
        raise WclError("That pull has more events than any pull has.")

    async def casts(self, session: aiohttp.ClientSession, host: str, code: str, fights: list[dict],
                    spells: list[int]) -> list[dict]:
        """The raid's casts of those spells in those fights."""
        return [e for e in await self._events(session, host, code, fights, "Casts", "Friendlies", spells)
                if e.get("type") == "cast"] if fights else []

    async def progress(self, session: aiohttp.ClientSession, host: str, code: str, fresh: bool = False) -> tuple[int, int]:
        """How far a report has got: its last moment (seconds since the epoch) and its finished boss pulls.
        Cheap (about one point), for asking every minute; all who follow the same report share an answer, and
        with many reports at once each answer is good for longer: 300 of the hour's 1000 points at most.
        `fresh`: not one of those, for who is about to stop following it. WclError once most of the hour's
        points are gone: everything that follows a report asks this before it reads any more of it."""
        async with self._asking[host, code]:  # who asks meanwhile waits for this one's answer
            now = time.monotonic()
            self._wanted = {k: t for k, t in self._wanted.items() if now - t < ASKED_LATELY} | {(host, code): now}
            good_for = PROGRESS_FOR if fresh else max(PROGRESS_FOR, EACH_LASTS * len(self._wanted))
            at, answer = self._progress.get((host, code), (float("-inf"), (0, 0)))
            if now < self._saving_until:
                raise WclError("Most of this hour's Warcraft Logs requests are used; the reports being followed wait for the next.")
            if now - at < good_for:
                return answer
            head = await self._ask(session, host, PROGRESS_QUERY, {"code": code})
            answer = int(head.get("endTime") or 0) // 1000, len(_finished(head))
            self._progress = {(host, code): (time.monotonic(), answer)} | {
                k: v for k, v in self._progress.items() if k in self._wanted and k != (host, code)}
            return answer


def _from_kept(fights: list[dict], kept: Callable[[int], dict[str, list[dict]] | None],
               spells: dict[str, list[int] | None]) -> dict[int, dict[str, list[dict]]]:
    """What the raid check needs of the pulls that were kept, by pull. Reads files: for a thread."""
    out = {}
    for f in fights:
        events = kept(f["id"])
        if events is not None:
            out[f["id"]] = {kind: [e for e in events[kind] if ids is None or e.get("abilityGameID") in ids]
                            for kind, ids in spells.items()}
    return out


def _finished(head: dict) -> list[dict]:
    """The boss pulls that are over: a report being logged live can end in the middle of one."""
    return [f for f in head.get("fights") or [] if f.get("name") and not f.get("inProgress")]


def _spells(master: dict) -> dict[int, str]:
    """The report's spells by number."""
    return {a["gameID"]: raidcheck.NAMED.get(a["gameID"], spell_name(a["name"])) for a in master.get("abilities") or []}


def parse_raid(host: str, code: str, head: dict, events: dict[str, list[dict]], tz: dt.tzinfo) -> Raid:
    """The API's report and events as a raid. Actors' IDs are the keys of enemies; players go by name."""
    master = head.get("masterData") or {}
    actors = {a["id"]: a for a in master.get("actors") or []}
    spells = _spells(master)
    players = {i: a["name"] for i, a in actors.items() if a["type"] == "Player"}
    pulls: dict[int, Pull] = {}
    for f in head.get("fights") or []:
        if not f.get("name"):
            continue
        bosses = [n["id"] for n in f.get("enemyNPCs") or [] if (actors.get(n["id"]) or {}).get("subType") == "Boss"]
        pulls[f["id"]] = Pull(boss=f["name"], start=f["startTime"], end=f["endTime"], kill=bool(f.get("kill")),
                              left=f.get("bossPercentage"),
                              players=[players[i] for i in f.get("friendlyPlayers") or [] if i in players],
                              enemies={str(i): actors[i]["name"] for i in bosses})

    def auras(kind: str, target_of) -> None:
        for e in events.get(kind) or []:
            pull, target = pulls.get(e.get("fight")), target_of(e.get("targetID"))
            if pull is None or target is None or e["type"].startswith("remove") and e["type"].endswith("stack"):
                continue  # losing one stack of several isn't losing it
            into = pull.debuffs if kind == "debuffs" else pull.buffs
            into.append(Aura(e["timestamp"], not e["type"].startswith("remove"), spells.get(e["abilityGameID"], ""),
                             target, str(e.get("sourceID", ""))))

    worn = [Aura(e["timestamp"], not e["type"].startswith("remove"), spells.get(e["abilityGameID"], ""),
                 players[e["targetID"]]) for e in events.get("worn") or [] if e.get("targetID") in players]
    auras("debuffs", str)
    auras("buffs", players.get)
    for e in events.get("deaths") or []:
        if e.get("fight") in pulls and e.get("targetID") in players and not e.get("feign"):
            pulls[e["fight"]].deaths.append((e["timestamp"], players[e["targetID"]]))
    for e in events.get("casts") or []:
        if e.get("type") == "cast" and e.get("fight") in pulls and e.get("sourceID") in players:
            pulls[e["fight"]].used.append(players[e["sourceID"]])
    for e in events.get("pulls") or []:
        if e.get("type") == "combatantinfo" and e.get("fight") in pulls and e.get("sourceID") in players:
            pulls[e["fight"]].at_pull[players[e["sourceID"]]] = {
                raidcheck.NAMED.get(a.get("ability"), a.get("name") or "") for a in e.get("auras") or []}
    return Raid(title=str((head.get("zone") or {}).get("name") or head.get("title") or "Raid"),
                night=rules.night_of(int(head["startTime"]) // 1000, tz), pulls=list(pulls.values()), url=report_url(host, code),
                ended_at=int(head.get("endTime") or 0) // 1000, worn=worn,
                classes={a["name"]: a["subType"] for a in actors.values()
                         if a["type"] == "Player" and a.get("subType") not in (None, "", "Unknown")})
