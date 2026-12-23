"""One boss pull of a Warcraft Logs report, as saved (rawlogs.py), with its events sorted so that questions
about one player are quick: when they were alive, how long something was up, what hit them. Pure."""
from __future__ import annotations

import re
from collections import defaultdict
from typing import Iterable

MELEE = 1  # the ability ID of a plain swing
LOST = 1 / 3  # of the raid dead at once (three at least): the pull is lost, and what happens after doesn't count
TARGET = 0.1  # an enemy that took this share of the raid's damage is one to keep debuffs on, and so is every boss
# kind of event -> the player it belongs to
WHOSE = {"casts": "sourceID", "damage": "sourceID", "healing": "sourceID", "debuffs": "sourceID", "dispels": "sourceID",
         "taken": "targetID", "buffs": "targetID", "mydebuffs": "targetID", "deaths": "targetID"}


_RANK = re.compile(r"\s*\(Rank \d+\)$")


def spell_name(name: str | None) -> str:
    """A spell's name without its rank. Warcraft Logs puts one on ('Holy Strike (Rank 8)') in some answers
    and not in others, for the same report minutes apart; everything here goes by the plain name."""
    return _RANK.sub("", name or "")


def clock(ms: float) -> str:
    return f"{int(ms // 60000)}:{int(ms // 1000) % 60:02d}"


class PullLog:
    """Times are milliseconds since the pull."""

    def __init__(self, saved: dict):
        self.fight = saved["fight"]
        self.boss: str = self.fight["name"]
        self.begin = self.fight["startTime"]
        self.length = self.fight["endTime"] - self.begin
        self.kill = bool(self.fight.get("kill"))
        self.actors = {a["id"]: a for a in saved["actors"]}
        self.spells = {a["gameID"]: spell_name(a["name"]) for a in saved["abilities"]}
        self.physical = {a["gameID"] for a in saved["abilities"] if str(a.get("type")) == "1"} | {MELEE}
        self.players = {i: self.actors[i]["name"] for i in self.fight.get("friendlyPlayers") or []
                        if (self.actors.get(i) or {}).get("type") == "Player"}
        self.events: dict[str, list[dict]] = saved["events"]
        self._of: dict[str, dict[int, list[dict]]] = {}
        for kind, key in WHOSE.items():
            mine: dict[int, list[dict]] = defaultdict(list)
            for e in self.events.get(kind) or []:
                who = e.get(key)
                if kind in ("damage", "healing"):  # a pet's is its owner's
                    who = (self.actors.get(who) or {}).get("petOwner") or who
                if not (kind == "deaths" and e.get("feign")):
                    mine[who].append(e)
            self._of[kind] = mine
        self.targets = self._targets()
        self.life = {p: self._life(p) for p in self.players}
        self.lost = None if self.kill else self._lost()
        self.counted = self.length if self.lost is None else self.lost  # until when what someone did mattered

    # ---- the pull ----------------------------------------------------------

    def _targets(self) -> set[int]:
        taken: dict[int, int] = defaultdict(int)
        for e in self.events.get("damage") or []:
            if not self.is_player(e.get("targetID")):
                taken[e.get("targetID")] += e.get("amount", 0)
        whole = sum(taken.values())
        return {i for i, n in taken.items() if n and (n >= TARGET * whole or (self.actors.get(i) or {}).get("subType") == "Boss")}

    def _life(self, p: int) -> list[tuple[int, int]]:
        """When they were alive: until each death, and again from the first thing they cast afterwards."""
        out, since = [], 0
        for death in self.of("deaths", p):
            if since is None:
                continue
            died = self.when(death)
            out.append((since, died))
            since = min((t for e in self.of("casts", p) if e["type"] == "cast" and (t := self.when(e)) > died + 2500),
                        default=None)
        if since is not None:
            out.append((since, self.length))
        return out

    def _lost(self) -> int | None:
        for t in sorted(b for life in self.life.values() for _, b in life if b < self.length):
            dead = sum(not any(a <= t + 1 < b for a, b in life) for life in self.life.values())
            if dead >= max(3, len(self.life) * LOST):
                return t
        return None

    # ---- one player ----------------------------------------------------------

    def of(self, kind: str, p: int) -> list[dict]:
        return self._of[kind].get(p) or []

    def is_player(self, i: int | None) -> bool:
        return (self.actors.get(i) or {}).get("type") == "Player"

    def when(self, e: dict) -> int:
        return e["timestamp"] - self.begin

    def spell(self, e: dict) -> str:
        return self.spells.get(e.get("abilityGameID"), "")

    def alive(self, p: int) -> int:
        return sum(b - a for a, b in self.life[p])

    def used(self, p: int, *names: str) -> list[int]:
        return [self.when(e) for e in self.of("casts", p) if e["type"] == "cast" and self.spell(e) in names]

    def playing(self, p: int) -> list[tuple[int, int]]:
        """When they were alive and the pull could still be won."""
        return [(a, min(b, self.counted)) for a, b in self.life[p] if a < self.counted]

    def hits(self, p: int, *spell_ids: int) -> list[dict]:
        """What an enemy's spells did to them while the pull could still be won."""
        return [e for e in self.of("taken", p) if e.get("abilityGameID") in spell_ids
                and e.get("amount", 0) + e.get("absorbed", 0) > 0 and self.when(e) <= self.counted]

    def spans(self, p: int, kind: str, name: str) -> list[tuple[int, int]]:
        """When an aura of theirs was up: on themselves (buffs), or put by them on any of the targets (debuffs)."""
        by_target: dict[tuple, list[dict]] = defaultdict(list)
        for e in self.of(kind, p):
            if self.spell(e) == name and (kind == "buffs" or e.get("targetID") in self.targets):
                by_target[e.get("targetID"), e.get("targetInstance")].append(e)
        spans = []
        for events in by_target.values():
            since = None
            for n, e in enumerate(events):
                stack = e["type"].endswith("stack")
                if e["type"].startswith("remove") and not stack:
                    if since is None and n == 0:
                        since = 0  # on since before the pull
                    if since is not None:
                        spans.append((since, self.when(e)))
                    since = None
                elif since is None:
                    fresh = e["type"].startswith("apply") and not stack
                    since = 0 if n == 0 and not fresh else self.when(e)
            if since is not None:
                spans.append((since, self.length))
        return merged(spans)

    def up(self, p: int, kind: str, name: str) -> int:
        """How long of the time they were playing it was up."""
        return sum(max(0, min(b, d) - max(a, c)) for a, b in self.spans(p, kind, name) for c, d in self.playing(p))


def merged(spans: Iterable[tuple[int, int]]) -> list[tuple[int, int]]:
    out: list[tuple[int, int]] = []
    for a, b in sorted(spans):
        if out and a <= out[-1][1]:
            out[-1] = out[-1][0], max(out[-1][1], b)
        else:
            out.append((a, b))
    return out
