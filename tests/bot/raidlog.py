"""Builds a small combat log file, line by line, as the game writes one."""
from __future__ import annotations

import datetime as dt

BOSS = "Creature-0-9103-2981-1-250070-0000000001"
SPELLS = {"Thunder Clap": 11581, "Demoralizing Shout": 11556, "Demoralizing Roar": 9898, "Sunder Armor": 11597,
          "Power Word: Fortitude": 10938, "Mark of the Wild": 9885, "Well Fed": 1249927, "Flask of the Titans": 17626,
          "Elixir of the Phalanx": 1250920, "Restore Mana": 17531, "Battle Shout": 25289}
SPECS = {"Druid": 1484, "Priest": 1487, "Warrior": 1491}


class Log:
    """Times are seconds after 20:00. Players are 'First Last'."""

    def __init__(self, classes: dict[str, str], year: bool = True):
        self.classes, self.year = classes, year
        self.start = dt.datetime(2026, 12, 14, 20)
        self.lines: list[str] = []
        self.add(0, 'COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,1,BUILD_VERSION,1.60.1,PROJECT_ID,2')
        self.add(0, 'ZONE_CHANGE,2981,"Hyjal Summit",1')

    def add(self, at: float, event: str) -> None:
        t = self.start + dt.timedelta(seconds=at)
        day = f"{t.month}/{t.day}" + (f"/{t.year}" if self.year else "")
        self.lines.append(f"{day} {t:%H:%M:%S}.{t.microsecond // 1000:03d}  {event}\n")

    def guid(self, player: str) -> str:
        return f"Player-6797-{list(self.classes).index(player):08X}"

    def unit(self, name: str) -> str:
        if name in self.classes:
            return f'{self.guid(name)},"{name}-CAMWOW AU1 Realm 1 PvE",0x512,0x0'
        return f'{BOSS},"{name}",0xa48,0x0'

    def pull(self, at: float, boss: str = "Old Gloomlurker", **auras: list[str]) -> None:
        """`auras`: what each player has on as the game lists it, by first name."""
        self.boss = boss
        self.add(at, f'ENCOUNTER_START,3338,"{boss}",1,20,2981')
        for name, cls in self.classes.items():
            listed = ",".join(f"{self.guid(name)},{SPELLS[s]}" for s in auras.get(name.split()[0], []))
            self.add(at, f"COMBATANT_INFO,{self.guid(name)},1,120,200,300,80,0,0,0,{SPECS[cls]},[(1,2,1)],(0,0,0,0),"
                         f"[(16921,66,(),(),())],[{listed}],10,0,0,0")

    def end(self, at: float, kill: bool = False) -> None:
        self.add(at, f'ENCOUNTER_END,3338,"{self.boss}",1,20,{int(kill)},60000')

    def aura(self, at: float, what: str, who: str, target: str, spell: str, kind: str = "DEBUFF") -> None:
        self.add(at, f'SPELL_AURA_{what},{self.unit(who)},{self.unit(target)},{SPELLS[spell]},"{spell}",0x1,{kind}')

    def cast(self, at: float, who: str, spell: str) -> None:
        self.add(at, f'SPELL_CAST_SUCCESS,{self.unit(who)},0000000000000000,nil,0x80000000,0x80000000,{SPELLS[spell]},"{spell}",0x1')

    def die(self, at: float, who: str, feign: bool = False) -> None:
        self.add(at, f"UNIT_DIED,0000000000000000,nil,0x80000000,0x80000000,{self.unit(who)},{int(feign)}")

    def text(self) -> str:
        return "".join(self.lines)


def raid_night(year: bool = True) -> Log:
    """One wipe and the kill, 100 seconds each."""
    log = Log({"Apex Lykan": "Warrior", "Moogorn Bullring": "Druid", "Azoic Walker": "Priest"}, year)
    log.aura(5, "APPLIED", "Azoic Walker", "Apex Lykan", "Power Word: Fortitude", "BUFF")
    log.aura(6, "APPLIED", "Apex Lykan", "Apex Lykan", "Flask of the Titans", "BUFF")
    log.aura(7, "APPLIED", "Apex Lykan", "Moogorn Bullring", "Battle Shout", "BUFF")  # any line names them
    log.pull(60, Apex=["Flask of the Titans"], Moogorn=["Well Fed"], Azoic=["Well Fed"])
    log.aura(70, "APPLIED", "Apex Lykan", "Old Gloomlurker", "Thunder Clap")
    log.aura(80, "REMOVED", "Apex Lykan", "Old Gloomlurker", "Thunder Clap")
    log.cast(90, "Azoic Walker", "Restore Mana")
    log.aura(110, "REMOVED", "Azoic Walker", "Apex Lykan", "Power Word: Fortitude", "BUFF")
    log.die(110, "Apex Lykan")
    log.end(160)
    log.pull(300, Moogorn=["Well Fed"], Azoic=["Well Fed"])
    log.aura(300, "APPLIED", "Apex Lykan", "Old Gloomlurker", "Sunder Armor")
    log.end(400, kill=True)
    return log
