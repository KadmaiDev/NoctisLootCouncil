"""What a personal raid summary (performance.py) says about each boss: what hit you that you could have
avoided, and what you handled well. Pure.

A boss is one function: the pull, the player, and whether they were tanking in, lines out. Only what the
log proves goes in, and only what the player could do something about: a hit on everyone isn't here. A
boss without one is played as any other and the owner is told (cogs/myraid.py), so it can be added from
the saved pulls.

Checked against the guild's logs of 14 and 16 December 2026 (Hyjal Summit, The Barrow Deeps)."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Callable

from .pulllog import MELEE, PullLog, clock


@dataclass
class Said:
    """Lines with their weight: the heaviest two of each are sent."""
    good: list[tuple[float, str]] = field(default_factory=list)
    bad: list[tuple[float, str]] = field(default_factory=list)
    hit_by: dict[str, int] = field(default_factory=dict)  # avoidable things and how often: none next time is worth a line
    killed: str = ""  # the line that already says what killed them
    chased: int = 0  # ms spent running instead of playing: their damage isn't judged


BOSSES: dict[str, Callable[[PullLog, int, bool], Said]] = {}


def boss(name: str):
    def add(fn):
        BOSSES[name] = fn
        return fn
    return add


def times(log: PullLog, events: list[dict]) -> str:
    at = list(dict.fromkeys(clock(log.when(e)) for e in events))
    return at[0] if len(at) == 1 else ", ".join(at[:-1]) + " and " + at[-1]


def often(n: int) -> str:
    return {1: "once", 2: "twice"}.get(n, f"{n} times")


def killed_by(log: PullLog, p: int, hits: list[dict]) -> bool:
    """One of these hits was the last thing before a death."""
    return any(abs(log.when(d) - log.when(h)) < 100 and d.get("killingAbilityGameID") == h["abilityGameID"]
               for d in log.of("deaths", p) for h in hits)


def struck(log: PullLog, p: int, hits: list[dict], name: str, advice: str, weight: float, said: Said, amount: bool) -> None:
    if not hits:
        return
    dead = killed_by(log, p, hits)
    line = f"{name} {'killed' if dead else 'hit'} you at {times(log, hits)}"
    if amount:
        line += f" for {max(h.get('amount', 0) for h in hits):,}"
    said.bad.append((10 if dead else weight, f"{line}. {advice}"))
    if dead:
        said.killed = name


# ---- Hyjal Summit ------------------------------------------------------------

@boss("Bandalar, Summit Guardian")
def bandalar(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    wrath, burst, slash = 1250387, 1250396, 1250494
    marks = [e for e in log.events["mydebuffs"] if e["abilityGameID"] == wrath and e["type"] == "applydebuff"]
    mine = [e for e in marks if e["targetID"] == p and log.when(e) <= log.counted]
    caught = 0
    for mark in mine:
        marked = {e["targetID"] for e in marks if abs(e["timestamp"] - mark["timestamp"]) < 300}
        caught += sum(e["targetID"] not in marked for e in log.events["taken"] if e["abilityGameID"] == burst
                      and 4000 < e["timestamp"] - mark["timestamp"] < 8500)
    if mine and not caught:
        said.good.append((5, f"Heaven's Wrath was on you {often(len(mine))} and nobody else got hit: good spacing"))
    if not tank:
        struck(log, p, log.hits(p, slash), "Wild Slash", "It only hits in front of the boss, so stay behind.", 8, said, False)
    return said


@boss("Ancient of Decay")
def ancient_of_decay(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    cast, mycosis, spore, breath = 1258747, 1258971, 1315458, 1258572
    # Each cast infects three people at once. Caught at any other moment, it came from a patch on the floor.
    casts = [e["timestamp"] for e in log.events["enemycasts"] if e["abilityGameID"] == cast and e["type"] == "cast"]
    on_me = [e for e in log.of("mydebuffs", p) if e["abilityGameID"] == mycosis]
    patches = [e for e in on_me if e["type"] == "applydebuff" and (log.lost is None or log.when(e) < log.lost)
               and not any(-300 <= e["timestamp"] - t <= 600 for t in casts)]
    if patches:
        just_off = any(0 <= patches[0]["timestamp"] - e["timestamp"] <= 5000 for e in on_me if e["type"] == "removedebuff")
        said.bad.append((8, f"You caught Mycosis from a patch on the floor at {times(log, patches)}" + (
            ", just after your dispel. The dispel leaves a patch under you: step straight out of it, away from the raid."
            if just_off else ", not from the boss. Watch the floor on your way back in.")))
    spores = log.hits(p, spore)
    said.hit_by["Spore Explosion"] = len(spores)
    struck(log, p, spores, "Spore Explosion", "When mushrooms start to cast, get 9 yards away.", 9, said, True)
    breaths = [] if tank else log.hits(p, breath)
    if breaths:
        said.bad.append((7, f"Rotting Breath caught you at {times(log, breaths)}. It only hits in front of the boss, "
                            "so stay behind."))
    return said


# ---- The Barrow Deeps ----------------------------------------------------------

@boss("Chillhowl")
def chillhowl(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    toss, mine, neighbours = 1302846, 1302989, 1305105  # a Stalagmite aimed at you, and at someone beside you
    struck(log, p, log.hits(p, toss), "Snowlder Toss", "Move 5 yards once it's thrown at you.", 8, said, True)
    beside = len(log.hits(p, neighbours))
    if beside > 1:
        said.bad.append((5.2, f"{beside} of the {beside + len(log.hits(p, mine))} Stalagmites that hit you were aimed at "
                              "someone beside you. Stay 5 yards apart and they miss you."))
    return said


@boss("Amethrax")
def amethrax(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    stood = log.hits(p, 1306262)  # Unstable Amethyst, a tick a second
    if len(stood) > 1:
        said.bad.append((7, f"You stood in Unstable Amethyst for {len(stood)} seconds "
                            f"({sum(e.get('amount', 0) for e in stood):,} damage). Walk out of it."))
    return said


@boss("Khalith the Dreadspinner")
def khalith(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    fixated = sum(e["abilityGameID"] == 1308207 and e["type"] == "applydebuff" and log.when(e) <= log.counted for e in log.of("mydebuffs", p))
    if not fixated or tank:
        return said
    caught = sum(e["abilityGameID"] == MELEE and "Khalith" in (log.actors.get(e["sourceID"]) or {}).get("name", "")
                 for e in log.of("taken", p) if log.when(e) <= log.counted)
    said.chased = fixated * 20_000
    if caught:
        said.bad.append((7, f"Khalith caught you {often(caught)} while chasing you. Keep moving around Arrax."))
    else:
        said.good.append((6, f"Khalith chased you {often(fixated)} and never landed a hit"))
    return said


@boss("Well of Sorrow")
def well_of_sorrow(log: PullLog, p: int, tank: bool) -> Said:
    """Power Overwhelming: free casts and more of everything with each stack, until it kills you. When to
    clear it (18 to 20) is from a guide, not from the log."""
    said = Said()
    power, runs = 1293537, []  # [most stacks, when it ended]
    for e in log.of("mydebuffs", p):
        if e["abilityGameID"] != power or log.when(e) > log.counted + 100:  # (100: what ends with a death)
            continue
        if e["type"] == "applydebuff":
            runs.append([1, None])
        elif e["type"] == "applydebuffstack" and runs:
            runs[-1][0] = max(runs[-1][0], e.get("stack", 1))
        elif e["type"] == "removedebuff" and runs:
            runs[-1][1] = log.when(e)
    if not runs:
        return said
    deaths = [log.when(d) for d in log.of("deaths", p)]
    by_it = [log.when(d) for d in log.of("deaths", p) if d.get("killingAbilityGameID") == power
             and (log.lost is None or log.when(d) <= log.lost)]
    most = max(n for n, _ in runs)
    if by_it:
        stacks = next((n for n, end in runs if end is not None and abs(end - by_it[0]) < 1500), most)
        said.killed = "Power Overwhelming"
        said.bad.append((10, f"Power Overwhelming killed you at {stacks} stacks ({clock(by_it[0])}). It hurts more with "
                             "every stack: " + ("clear it in a green pool sooner, at about 18 to 20." if stacks > 18 else
                                                "with healing this thin, clear it in a green pool sooner.")))
    elif most >= 25 and not log.kill:  # on the kill, riding it out below 30% is right
        hurt = sum(e.get("amount", 0) for e in log.hits(p, power))
        said.bad.append((6, f"You let Power Overwhelming reach {most} stacks and it did {hurt:,} damage to you in all. "
                            "About 18 to 20 is the usual point to clear it."))
    else:
        cleared = [n for n, end in runs if end is not None and not any(abs(end - d) < 1500 for d in deaths)]
        if cleared and max(cleared) < 25:
            said.good.append((4, f"You cleared Power Overwhelming in good time (at {' and '.join(map(str, cleared))} stacks)"))
    return said
