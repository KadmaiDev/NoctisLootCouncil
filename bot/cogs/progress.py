"""The raid progress post (progress.py) in CHANNEL_RAID_PROGRESS, edited in place.

It reads every Warcraft Logs report linked in CHANNEL_RAID_LOGS and CHANNEL_RAID_LINKS whose raid was the
guild's (by the roster), and while a report is still being logged looks again every minute. Officers can
add an older report, or one that was left out, with /progress add, and take one off with /progress remove."""
from __future__ import annotations

import asyncio
import dataclasses
import logging
import time
from dataclasses import dataclass

import discord
from discord import app_commands
from discord.ext import commands

from .. import follows, progress, render, rules, warcraftlogs
from ..checks import officer_only
from ..client import LootBot, UserError, reply

log = logging.getLogger("noctis")

LOOK_EVERY = 60  # seconds
LIVE_FOR = 30 * 60  # nothing logged for this long: the raid isn't going on now
OVER_AFTER = 60 * 60  # and for this long: it's over
FOLLOW_FOR = 12 * 60 * 60
ZONES_EVERY = 24 * 60 * 60  # the raids and their bosses are asked for again


@dataclass
class Follow:
    """A report being read, until its raid is over."""
    host: str
    code: str
    since: int
    pulls: int = -1
    ours: bool = False  # known to be the guild's


class ProgressCog(commands.Cog):
    group = app_commands.Group(name="progress", description="The guild's raid progress post", guild_only=True)

    def __init__(self, bot: LootBot):
        self.bot = bot
        self.follows = [Follow(**f) for f in bot.store.progress_follows()]
        self._task: asyncio.Task | None = None
        self._zones_at = 0.0
        self.waits = follows.Waits()
        self._lock = asyncio.Lock()

    async def cog_load(self) -> None:
        self._task = asyncio.create_task(self._keep_looking())

    async def cog_unload(self) -> None:
        if self._task is not None:
            self._task.cancel()

    @commands.Cog.listener()
    async def on_message(self, message: discord.Message) -> None:
        config = self.bot.config
        if message.channel.id not in (config.ch_raid_logs, config.ch_raid_links) or message.author == self.bot.user:
            return
        text = " ".join([message.content, *(e.url or "" for e in message.embeds), *(e.description or "" for e in message.embeds)])
        for host, code in warcraftlogs.find_links(text):
            # Another game's site (classic., www.) can have a guild and a boss of the same name.
            if host == warcraftlogs.FOREVER and not any(f.code == code for f in self.follows) \
                    and not self.bot.store.progress_removed(code):
                self._follow(Follow(host, code, int(time.time())))

    def _follow(self, follow: Follow) -> None:
        # One that has been looked at and kept is a raid that's going on; one an officer added is the guild's.
        kept, gone = follows.added(self.follows, follow, lambda f: f.pulls >= 0 or f.ours)
        self._save(kept)
        for f in gone:
            log.warning("Too many reports at once: %s isn't read for the raid progress", f.code)
            self._live(f.code, False)

    def _save(self, follows: list[Follow]) -> None:
        self.follows = follows
        self.bot.store.save_progress_follows([dataclasses.asdict(f) for f in follows])

    def _drop(self, follow: Follow) -> None:
        self.waits.worked(follow.code)
        self._save([f for f in self.follows if f.code != follow.code])
        self._live(follow.code, False)

    def _live(self, code: str, on: bool) -> None:
        """Whether this report's raid is going on now, on the post."""
        now = self.bot.store.progress_live()
        if on and now != code:
            self.bot.store.set_progress_live(code)
        elif not on and now == code:
            self.bot.store.set_progress_live("")
        else:
            return
        self.bot.notify()

    async def _keep_looking(self) -> None:
        await self.bot.wait_until_ready()
        while True:
            try:
                await self.read_zones()
            except warcraftlogs.WclError as exc:
                log.warning("Could not read the raids from Warcraft Logs: %s", exc)
            except Exception:
                log.exception("Could not read the raids from Warcraft Logs")
            for follow in list(self.follows):
                if self.waits.waiting(follow.code):
                    continue
                try:
                    await self.look(follow)
                except Exception:
                    log.exception("Could not read report %s for the raid progress", follow.code)
                    self.waits.failed(follow.code)
                    if time.time() - follow.since > FOLLOW_FOR:
                        self._drop(follow)
            await asyncio.sleep(LOOK_EVERY)

    async def read_zones(self) -> None:
        """The raids and their bosses, once a day: a new raid is on the post by itself."""
        if time.time() - self._zones_at < ZONES_EVERY:
            return
        self._zones_at = time.time() - ZONES_EVERY + 600  # a failure is tried again in ten minutes
        zones = progress.raids_of(await self.bot.wcl.zones(self.bot._session()))
        self._zones_at = time.time()
        if zones and zones != self.bot.store.progress_zones():
            self.bot.store.save_progress_zones(zones)
            self.bot.notify()

    async def look(self, follow: Follow) -> None:
        now = time.time()
        try:
            ended_at, pulls = await self.bot.wcl.progress(self.bot._session(), follow.host, follow.code)
            if now - ended_at >= OVER_AFTER:  # sure of it: with many reports the answer can be minutes old
                ended_at, pulls = await self.bot.wcl.progress(self.bot._session(), follow.host, follow.code, fresh=True)
            over = now - ended_at >= OVER_AFTER or now - follow.since > FOLLOW_FOR
            if pulls and (pulls != follow.pulls or over):
                counted = await self.read(follow.host, follow.code, follow.ours)
                follow.ours = follow.ours or counted  # an officer may have added it meanwhile
        except warcraftlogs.WclError as exc:
            log.warning("Could not read report %s for the raid progress: %s", follow.code, exc)
            self.waits.failed(follow.code)
            if now - follow.since > FOLLOW_FOR:
                self._drop(follow)
            return
        if follow not in self.follows:
            return  # taken off in the meantime
        self.waits.worked(follow.code)
        if over or (pulls and not follow.ours):
            return self._drop(follow)
        follow.pulls = pulls
        self._save(self.follows)
        self._live(follow.code, follow.ours and now - ended_at < LIVE_FOR)

    async def read(self, host: str, code: str, ours: bool = False, asked: bool = False) -> bool:
        """Keeps a report's pulls. False if the raid wasn't the guild's (`ours`: it's known to be) or an
        officer has taken the report out, even while it was being fetched; `asked`: one wants it in."""
        async with self._lock:
            store = self.bot.store
            head = await self.bot.wcl.kills(self.bot._session(), host, code)
            guild = (store.milestone_settings().guild or "").casefold()
            players = {a["name"].lower() for a in (head.get("masterData") or {}).get("actors") or [] if a.get("name")}
            theirs = str((head.get("guild") or {}).get("name") or "").casefold()
            members = {c.name.lower() for c in store.roster_characters()}
            if not (ours or progress.is_ours(players, members, bool(guild) and theirs == guild)):
                return False
            if asked:
                store.keep_progress_report(code)
            elif store.progress_removed(code):
                return False
            begun = int(head["startTime"])
            store.save_progress_pulls(code, host, [progress.Pull(
                code, f["id"], f["name"], begun + f["startTime"], f["endTime"] - f["startTime"], bool(f["kill"]),
                f.get("bossPercentage"), rules.night_of((begun + f["startTime"]) // 1000, self.bot.tz).isoformat())
                for f in head["fights"]])
        self.bot.notify()
        return True

    # ---- officers ---------------------------------------------------------------

    @staticmethod
    def _link(link: str) -> tuple[str, str]:
        found = warcraftlogs.parse_link(link)
        if found is None:
            raise UserError("That isn't a Warcraft Logs report link.")
        return found

    @group.command(name="add", description="Count a Warcraft Logs report in the raid progress (officers)")
    @app_commands.describe(link="The report's link: an older raid, or one the bot left out")
    @officer_only()
    async def add(self, interaction: discord.Interaction, link: app_commands.Range[str, 10, 300]) -> None:
        host, code = self._link(link)
        await interaction.response.defer(ephemeral=True, thinking=True)
        try:
            await self.read(host, code, ours=True, asked=True)
        except warcraftlogs.WclError as exc:
            raise UserError(str(exc)) from exc
        try:
            ended_at, _ = await self.bot.wcl.progress(self.bot._session(), host, code)
        except warcraftlogs.WclError:
            ended_at = time.time()  # can't tell whether it's going on: followed until it can
        if follow := next((f for f in self.follows if f.code == code), None):  # linked before: now it's known to be ours
            follow.ours = True
            self._save(self.follows)
        elif time.time() - ended_at < OVER_AFTER:
            self._follow(Follow(host, code, int(time.time()), 0, True))
        count = len(self.bot.store.progress_pulls(code))
        await reply(interaction, f"Counted: {render.plural(count, 'boss pull')} from that report."
                    if count else "That report has no boss pulls yet.", ephemeral=True)

    @group.command(name="remove", description="Take a Warcraft Logs report out of the raid progress (officers)")
    @app_commands.describe(link="The report's link, e.g. of a raid that wasn't the guild's")
    @officer_only()
    async def remove(self, interaction: discord.Interaction, link: app_commands.Range[str, 10, 300]) -> None:
        _, code = self._link(link)
        for follow in [f for f in self.follows if f.code == code]:
            self._drop(follow)
        count = self.bot.store.remove_progress_report(code)
        self.bot.notify()
        await reply(interaction, f"Taken out: {render.plural(count, 'boss pull')}. Linking it again doesn't bring it back; "
                    "`/progress add` does.", ephemeral=True)


async def setup(bot: LootBot) -> None:
    await bot.add_cog(ProgressCog(bot))
