"""A made-up raid as Warcraft Logs' API gives it, for the personal summaries: small, with the same shapes."""
from __future__ import annotations

MELEE, HOLY_SHIELD, HOLY_STRIKE, BULWARK, SINISTER, SND, BREATH, SPORE, MYCOSIS, MYCOSIS_CAST, SMITE, RENEW = (
    1, 20925, 407676, 1300001, 11294, 6774, 1258572, 1315458, 1258971, 1258747, 1300500, 139)
CRUSADER = 1300600
ABILITIES = [{"gameID": i, "name": n, "type": t} for i, n, t in (
    (MELEE, "Melee", "1"), (HOLY_SHIELD, "Holy Shield", "2"), (HOLY_STRIKE, "Holy Strike", "2"),
    (BULWARK, "Templar's Bulwark", "2"), (SINISTER, "Sinister Strike", "1"), (SND, "Slice and Dice", "1"),
    (BREATH, "Rotting Breath", "8"), (SPORE, "Spore Explosion", "8"), (MYCOSIS, "Mycosis", "8"),
    (MYCOSIS_CAST, "Mycosis", "8"), (SMITE, "Unknown Smite", "32"), (RENEW, "Renew", "2"), (CRUSADER, "Crusader Strike", "1"))]
TANK, ROGUE, PRIEST, RET, BOSS = 1, 2, 3, 4, 50
ACTORS = [{"id": i, "name": n, "type": "Player", "subType": c, "petOwner": None, "gameID": i, "icon": s} for i, n, c, s in (
    (TANK, "Ilsa Marrow", "Paladin", "Paladin-Protection"), (ROGUE, "Corvin Dusk", "Rogue", "Rogue-Combat"),
    (PRIEST, "Wren Hollow", "Priest", "Priest-Holy"), (RET, "Tobin Ash", "Paladin", "Paladin"))]
MASTER = {"actors": [*ACTORS, {"id": BOSS, "name": "Ancient of Decay", "type": "NPC", "subType": "Boss", "petOwner": None,
                               "gameID": 9, "icon": "Boss"}], "abilities": ABILITIES}


class PullMaker:
    """One pull. `at` is seconds since it began."""

    def __init__(self, fight: int, start: int, seconds: int, boss: str = "Ancient of Decay", kill: bool = False,
                 left: float = 50, players: tuple[int, ...] = (TANK, ROGUE, PRIEST, RET)):
        self.fight = {"id": fight, "name": boss, "kill": kill, "inProgress": False, "bossPercentage": 0 if kill else left,
                      "startTime": start, "endTime": start + seconds * 1000, "friendlyPlayers": list(players), "enemyNPCs": [{"id": BOSS}]}
        self.seconds, self.start = seconds, start
        self.events: dict[str, list[dict]] = {k: [] for k in (
            "casts", "damage", "healing", "taken", "buffs", "debuffs", "mydebuffs", "deaths", "dispels", "enemycasts", "pulls")}

    def add(self, kind: str, at: float, type_: str, source: int, target: int, spell: int, **more) -> "PullMaker":
        self.events[kind].append({"timestamp": self.start + int(at * 1000), "type": type_, "sourceID": source, "targetID": target,
                                  "abilityGameID": spell, "fight": self.fight["id"], **more})
        self.events[kind].sort(key=lambda e: e["timestamp"])
        return self

    def cast(self, who: int, spell: int, *at: float, **more) -> "PullMaker":
        for t in at:
            self.add("casts", t, "cast", who, BOSS, spell, **more)
        return self

    def aura(self, kind: str, who: int, target: int, spell: int, a: float, b: float) -> "PullMaker":
        put, off = ("applybuff", "removebuff") if kind == "buffs" else ("applydebuff", "removedebuff")
        return self.add(kind, a, put, who, target, spell).add(kind, b, off, who, target, spell)

    def hit(self, who: int, spell: int, at: float, amount: int) -> "PullMaker":
        return self.add("taken", at, "damage", BOSS, who, spell, amount=amount)

    def die(self, who: int, at: float, spell: int = MELEE) -> "PullMaker":
        return self.add("deaths", at, "death", -1, who, 0, killerID=BOSS, killingAbilityGameID=spell)

    def usual(self, strikes: int = 10) -> "PullMaker":
        """Everyone does their job: the tank blocks for half of it, the rogue's Slice and Dice is up throughout."""
        s = self.seconds
        self.cast(TANK, HOLY_SHIELD, *range(1, s, 20)).cast(TANK, HOLY_STRIKE, *(1 + i * s / strikes for i in range(strikes)))
        for t in range(0, s - 10, 20):
            self.aura("buffs", TANK, TANK, HOLY_SHIELD, t, t + 10)
        for t in range(2, s, 4):
            self.hit(TANK, MELEE, t, 900)
        self.cast(ROGUE, SINISTER, *range(1, s, 3)).aura("buffs", ROGUE, ROGUE, SND, 0, s)
        for t in range(1, s, 3):
            self.add("damage", t, "damage", ROGUE, BOSS, SINISTER, amount=1000)
        self.cast(PRIEST, RENEW, *range(1, s, 3), resourceActor=1, classResources=[{"type": 0, "amount": 5000, "max": 6000}])
        self.cast(RET, CRUSADER, *range(1, s, 6))
        return self

    def saved(self, begun: int = 0) -> dict:
        return {"start": begun, "fight": self.fight, **MASTER, "events": self.events}
