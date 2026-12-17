"""What a personal raid summary (performance.py) says about each boss: what hit you that you could have
avoided, and what you handled well. Pure.

A boss is one function: the pull, the player, and whether they were tanking in, lines out. Only what the
log proves goes in, and only what the player could do something about: a hit on everyone isn't here. A
boss without one is played as any other and the owner is told (cogs/myraid.py), so it can be added from
the saved pulls.

Checked against the guild's logs of 14 and 16 December 2026, and for the bosses it hadn't reached against
two or three other raids' logs of each. Ranges are the game's own (Wowhead's copy of the spells). What hit
the whole raid on clean kills too is never called a mistake, whatever a guide says: Infernal Slash and Rain
of Chaos, Passion Nova, Ricochet, the Ventings, Malady."""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Callable

from . import specs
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
    said.hit_by[name] = said.hit_by.get(name, 0) + len(hits)
    if not hits:
        return
    dead = killed_by(log, p, hits)
    line = f"{name} {'killed' if dead else 'hit'} you at {times(log, hits)}"
    if amount and (most := max(h.get("amount", 0) for h in hits)):  # 0: all of it absorbed
        line += f" for {most:,}"
    said.bad.append((10 if dead else weight, f"{line}. {advice}"))
    if dead:
        said.killed = name


def stood(log: PullLog, p: int, name: str, spells: tuple[int, ...], every: int, least: int, advice: str, weight: float,
          said: Said, where: str = "in") -> None:
    """Something on the floor that hits every `every` ms for as long as they're in it. The first hit can be
    bad luck, so only stays of `least` seconds count."""
    stays: list[list[dict]] = []
    for h in log.hits(p, *spells):
        if stays and log.when(h) - log.when(stays[-1][-1]) <= 1.5 * every + 100:
            stays[-1].append(h)
        else:
            stays.append([h])
    long = [(s, (log.when(s[-1]) - log.when(s[0]) + every) / 1000) for s in stays]
    long = [(s, seconds) for s, seconds in long if seconds >= least - 0.2]
    if not long:
        return
    hits = [h for s, _ in long for h in s]
    dead = killed_by(log, p, hits)
    whole = " in all" if len(long) > 1 else ""
    total = max(round(sum(n for _, n in long)), 1)
    said.bad.append((10 if dead else weight + min(1.5, total / 20), (
        f"You stood {where} {name} for {total} second{'s' if total > 1 else ''}{whole}, {'from' if len(long) == 1 else 'at'} "
        f"{times(log, [s[0] for s, _ in long])}{', and it killed you' if dead else ''} "
        f"({sum(h.get('amount', 0) for h in hits):,} damage). {advice}")))
    if dead:
        said.killed = name


def together(log: PullLog, hit: dict) -> set[int]:
    """Everyone the same spell hit at that moment."""
    return {e["targetID"] for e in log.events["taken"] if e["abilityGameID"] == hit["abilityGameID"]
            and abs(e["timestamp"] - hit["timestamp"]) < 400 and log.is_player(e.get("targetID"))}


def chained(log: PullLog, p: int, spell: int, name: str, least: int, advice: str, weight: float, said: Said) -> None:
    """A bolt that jumps between people: only a jump shows that they stood too close."""
    struck(log, p, [h for h in log.hits(p, spell) if len(together(log, h)) >= least], name, advice, weight, said, True)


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
    struck(log, p, spores, "Spore Explosion", "When mushrooms start to cast, get 9 yards away.", 9, said, True)
    breaths = [] if tank else log.hits(p, breath)
    if breaths:
        said.bad.append((7, f"Rotting Breath caught you at {times(log, breaths)}. It only hits in front of the boss, "
                            "so stay behind."))
    return said


@boss("Old Gloomlurker")
def old_gloomlurker(log: PullLog, p: int, tank: bool) -> Said:
    """Gruesome Wail and Writhing Agony hit everyone, Mournful Blow is the tank's: nothing to step out of."""
    return Said()


@boss("Gharalis the Abyssal")
def gharalis(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    stood(log, p, "the acid of Rotting Spit", (1263738,), 1000, 2, "It stays on the floor where the spit lands: walk out "
          "of it.", 7, said)
    return said


@boss("Kathris the Haunted")
def kathris(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    stood(log, p, "Shadow Vent", (1289433,), 1000, 4, "It only hurts while you're in it: step out as soon as it opens "
          "under you.", 7, said)
    return said


@boss("Time-Lost Battalion")
def time_lost_battalion(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    struck(log, p, log.hits(p, 1291088), "Boulder Toss", "He takes 2 seconds to throw it: step out of its way.", 9, said, True)
    if not tank:  # the fire is left behind whoever Vaelorian is on
        stood(log, p, "Fel Fire", (1313148,), 1000, 2, "The patches trail behind the tank: walk out of them, not through.", 7, said)
    return said


@boss("Sylvestris Dusksong")
def sylvestris(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    stood(log, p, "Rain of Arrows", (1272606,), 1000, 2, "It falls where someone was standing: move as soon as it starts.", 8, said)
    return said


@boss("Anara Chillwind")
def anara(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    struck(log, p, log.hits(p, 1294728), "Starfall", "Each star only hits within 3 yards of where it lands: keep moving "
           "while they fall.", 8, said, True)
    stood(log, p, "a collapsing star", (1271414, 1294914), 2000, 5, "One forms where a marked player's mark ends: get out, "
          "even slowed.", 6, said)
    return said


@boss("Elder Minderel")
def minderel(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    stood(log, p, "Lucent Beam", (1300821,), 3000, 5, "It burns for as long as you're in it: step out of the light.", 7, said)
    struck(log, p, log.hits(p, 1289941), "Cyclonic Winds", "It travels out and comes back, and stuns you for 6 seconds: "
           "watch for it both ways.", 7.5, said, False)
    if not tank:
        struck(log, p, log.hits(p, 1306794, 1306811), "Lunar Rage", "The Huntress takes 5 seconds to cast it: be 12 yards away "
               "from her by then.", 8, said, True)
    return said


@boss("Tracker Stillwind")
def stillwind(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    if not tank:
        stood(log, p, "Multi-Shot", (1289053,), 1000, 2, "It's a cone in front of him that lasts 4 seconds: step out to the side.",
              8, said)
    struck(log, p, log.hits(p, 1294353), "Freezing Trap", "Traps land where people stand and arm after 3 seconds: move off "
           "them, and don't run over one.", 8.5, said, False)
    stood(log, p, "the ice", (1294444,), 2000, 8, "It spreads from the traps and slows you: walk out of it.", 6, said, "on")
    return said


@boss("Council of Thorns")
def council_of_thorns(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    if not tank:
        stood(log, p, "Hurricane", (1289130,), 3000, 6, "It stays for 30 seconds: walk out of it at once.", 8, said)
    return said


@boss("Nythus the Dreambound")
def nythus(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    chained(log, p, 1270262, "Emerald Lightning", 3, "It jumps between people who stand close together: spread out while he "
            "casts it.", 8, said)
    if not tank:
        struck(log, p, log.hits(p, 1315237), "Breath of Decay", "It only hits in front of him, so stay behind.", 8, said, True)
    return said


@boss("The Wild King")
def wild_king(log: PullLog, p: int, tank: bool) -> Said:
    """A Wild Spirit fixates on someone and detonates when it gets to them. The log has which spirit was whose."""
    said = Said()
    fixate, detonate = 1327369, 1269508
    chasing = [e for e in log.events["mydebuffs"] if e["abilityGameID"] == fixate and e["type"] == "applydebuff"
               and log.when(e) <= log.counted]
    bursts = [e for e in log.events["taken"] if e["abilityGameID"] == detonate and log.when(e) <= log.counted]
    mine = [e for e in chasing if e["targetID"] == p]
    reached = []
    for e in mine:
        burst = [b for b in bursts if b.get("sourceInstance") == e.get("sourceInstance")
                 and 0 < b["timestamp"] - e["timestamp"] < 30_000]
        if burst:
            reached.append((burst[0], {b["targetID"] for b in burst} - {p}))
    my_hits = log.hits(p, detonate)
    if reached:
        others = len(set().union(*(who for _, who in reached)))
        dead = killed_by(log, p, my_hits)
        said.bad.append((10 if dead else 8.5, f"The Wild Spirit after you reached you at {times(log, [b for b, _ in reached])} and "
                         "detonated" + (f", with {others} others in it" if others > 1 else ", with someone else in it" if others else "")
                         + (". It killed you" if dead else "") + ". Run from it, away from the raid, until it's dead."))
        if dead:
            said.killed = "Detonate"
    elif mine and not log.of("deaths", p):
        said.good.append((5.5, f"A Wild Spirit came after you {often(len(mine))} and never reached you"))
    at = [log.when(b) for b, _ in reached]
    struck(log, p, [h for h in my_hits if not any(abs(log.when(h) - t) < 400 for t in at)], "Detonate",
           "That was a Wild Spirit reaching someone beside you: keep away from whoever one is chasing.", 8, said, True)
    struck(log, p, [h for h in log.hits(p, 1269877) if len(together(log, h)) > 1], "Savage Slam",
           "He charges someone and stuns everyone within 15 yards of them: stay spread out.", 7, said, True)
    if not tank:
        chained(log, p, 1269904, "Chain Lightning", 2, "It jumps from the tank to whoever is near: keep your distance.", 7.5, said)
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
    clear it is the guild's officers' word (17 December 2026): 18 to 20, and healers and ranged can go
    slightly more."""
    said = Said()
    far = specs.at_range(specs.played(log, p))
    point, fine = ("18 to 20, or slightly more at range", 23) if far else ("18 to 20", 20)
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
                             "every stack: " + (f"clear it in a green pool sooner, at {point}." if stacks > fine else
                                                "with healing this thin, clear it in a green pool sooner.")))
    elif most >= fine + 3 and not log.kill:  # on the kill, riding it out below 30% is right
        hurt = sum(e.get("amount", 0) for e in log.hits(p, power))
        said.bad.append((6, f"You let Power Overwhelming reach {most} stacks and it did {hurt:,} damage to you in all. "
                            f"Clear it at {point}."))
    else:
        cleared = [n for n, end in runs if end is not None and not any(abs(end - d) < 1500 for d in deaths)]
        if cleared and max(cleared) <= fine:
            said.good.append((4, f"You cleared Power Overwhelming in good time (at {' and '.join(map(str, cleared))} stacks)"))
    return said


@boss("Elder Tangleclaw")
def tangleclaw(log: PullLog, p: int, tank: bool) -> Said:
    """Flame Nova is everyone's: what kills people here is the totem, not where they stood."""
    said = Said()
    if not tank:
        chained(log, p, 1302131, "Chain Lightning", 2, "It jumps between people who stand close together: spread out.", 7, said)
    return said


@boss("Del'lynar Songwood")
def dellynar(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    soak, vulnerable = 1295764, 1298674
    stood(log, p, "an Arcane Image", (1295641,), 2000, 6, "Its Arcane Cascade only reaches 8 yards: walk away from it.", 7, said, "near")
    stood(log, p, "Overflowing Mana", (1297905,), 500, 1, "The pools last 6 seconds: step straight out.", 7.5, said)
    struck(log, p, log.hits(p, 1297898), "Inexorable Advance", "He teleports across the room between his images: be 10 yards away "
           "from them all.", 9, said, True)
    if not tank:  # the orb flies at the tank: the others choose to step into it
        soaked = log.hits(p, soak)
        since = [log.when(e) for e in log.of("mydebuffs", p) if e["abilityGameID"] == vulnerable and e["type"] == "applydebuff"]
        again = [h for h in soaked if any(2000 < log.when(h) - t < 30_000 for t in since)]
        if again:
            said.bad.append((8, f"You stepped into an Arcane Orb at {times(log, again)} while still Vulnerable from the last one: that's "
                                "six times the damage. Leave the next one to someone else."))
        elif soaked:
            said.good.append((5.5, f"You took a charge off the Arcane Orb {often(len(soaked))}"))
    return said


@boss("Ravus and Darlissa")
def ravus_and_darlissa(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    marks, bang = (1292397, 1292407), 1292406
    marked = [e for e in log.events["mydebuffs"] if e["abilityGameID"] in marks and e["type"] == "removedebuff"]
    bangs = [e for e in log.events["taken"] if e["abilityGameID"] == bang and log.when(e) <= log.counted]

    def of(mark: dict) -> list[dict]:
        return [h for h in bangs if h.get("sourceID") == mark.get("sourceID") and abs(h["timestamp"] - mark["timestamp"]) < 600]
    mine = [m for m in marked if m["targetID"] == p and of(m)]  # nothing goes off when they die with it
    carriers = {id(h): m["targetID"] for m in marked for h in of(m)}
    caught = [m for m in mine if any(h["targetID"] not in {o["targetID"] for o in marked if abs(o["timestamp"] - m["timestamp"]) < 600}
                                     for h in of(m))]
    if caught:
        said.bad.append((7, f"Out With a Bang went off on you at {times(log, caught)} with someone else in it. You have 6 seconds: "
                            "get 15 yards away from everyone."))
    elif mine:
        said.good.append((5, f"You carried Out With a Bang {often(len(mine))} and nobody else got hit"))
    at = [log.when(m) for m in mine]
    struck(log, p, [h for h in log.hits(p, bang) if carriers.get(id(h), p) != p and not any(abs(log.when(h) - t) < 600 for t in at)],
           "Out With a Bang", "It was on someone else: keep 15 yards away from whoever has it.", 7.5, said, True)
    stood(log, p, "Wicked Discharge", (1292412,), 1000, 2, "It's the pool Out With a Bang leaves: step out of it.", 7, said)
    return said


@boss("Sonya Darkhallow")
def sonya(log: PullLog, p: int, tank: bool) -> Said:
    said = Said()
    struck(log, p, log.hits(p, 1305053), "Shadow Barrage", "She takes 3 seconds to throw it at where someone stands: get out of "
           "there.", 9, said, True)
    stood(log, p, "Mark of the Raven", (1310753,), 1000, 2, "It only hurts while the effigy has you: get out of its reach.", 7, said)
    return said


@boss("Umbrinoth")
def umbrinoth(log: PullLog, p: int, tank: bool) -> Said:
    """Infernal Slash is shared by everyone in front of him: being hit by it is the job."""
    said = Said()
    chaos, flames, doom, burst = 1295767, 1295809, 1295704, 1296053
    blasts = [h for h in log.hits(p, 1296425) if len(together(log, h)) <= len(log.players) // 2]  # more is the raid's, not theirs
    struck(log, p, blasts, "Phase Explosion", "It goes off around a Fel Imp that blinks: stay 10 yards away from "
           "them.", 8.5, said, True)
    bursts = [e for e in log.events["taken"] if e["abilityGameID"] == burst and log.when(e) <= log.counted]
    mine, since = [], 0  # (when it burst, how long they'd had it)
    for e in log.of("mydebuffs", p):
        if e["abilityGameID"] == doom and e["type"] == "applydebuff":
            since = e["timestamp"]
        elif e["abilityGameID"] == doom and e["type"] == "removedebuff":
            around = {h["targetID"] for h in bursts if abs(h["timestamp"] - e["timestamp"]) < 600}
            if around:
                mine.append((e, e["timestamp"] - since, around - {p}))
    caught = [e for e, held, around in mine if around and held >= 3000]  # sooner is whoever dispelled it
    if caught and not tank:
        said.bad.append((7, f"Your Mark of Doom was dispelled at {times(log, caught)} with someone else beside you, and it burst on them "
                            "too. Get 5 yards away from everyone first."))
    elif mine and not any(around for _, _, around in mine):
        said.good.append((5, f"You carried Mark of Doom {often(len(mine))} and it burst on nobody else"))
    at = [log.when(m) for m, _, _ in mine]
    struck(log, p, [h for h in log.hits(p, burst) if not any(abs(log.when(h) - t) < 600 for t in at)], "Mark of Doom",
           "It burst off someone else as it was dispelled: keep 5 yards away from whoever has it.", 7.5, said, True)
    if not tank and not any(e["abilityGameID"] == chaos for e in log.of("mydebuffs", p)):  # it follows whoever is marked
        stood(log, p, "the flames of Mark of Chaos", (flames,), 1000, 2, "They trail behind whoever is marked: walk out of them.", 6.5, said)
    return said
