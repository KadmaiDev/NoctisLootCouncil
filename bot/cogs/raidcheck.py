"""The raid check: an officer posts a Warcraft Logs link or the game's combat log file in the raid logs
channel (CHANNEL_RAID_LOGS) and the bot answers with what was kept up and what wasn't. /raidcheck does
the same privately, anywhere. Nothing of a log is stored: the reply is all there is.

A report that's still being logged (Warcraft Logs' uploader in live mode) is followed: every minute the
bot asks how far it has got, and after each finished pull its one post is brought up to date. Which
posts those are is kept in the database, so a restart in the middle of a raid doesn't lose them.

Only officers' messages are looked at. Reading them needs the Message Content intent."""
from __future__ import annotations

import asyncio
import dataclasses
import datetime as dt
import io
import logging
import re
import time
from dataclasses import dataclass

import discord
from discord import app_commands
from discord.ext import commands

from .. import combatlog, follows, raidcheck, raidpicture, render, rules, warcraftlogs
from ..checks import is_officer, officer_only
from ..client import NO_MENTIONS, LootBot, UserError

log = logging.getLogger("noctis")

COLOUR = 0xFFD100
MAX_FILE = 100 * 1024 * 1024
MOST_AT_ONCE = 3  # logs from one message
LOOK_EVERY = 60  # seconds between looks at the reports being followed
LIVE_FOR = 60 * 60  # a report whose last event is this old isn't being logged any more (a long break is shorter)
FOLLOW_FOR = 12 * 60 * 60  # and no raid is longer than this
MOST_FOLLOWED = 5  # reports at once: a look costs the hour's 1000 points about one each
NOTES = ("Uptime is the share of the whole fight, all pulls together, resets under 20 seconds left out. Flask or elixir and "
         "food: pulls where the log shows one on them. The game leaves some out (the Flasks of Natural Accuracy, Aggression "
         "and Precision show only when they run out), so a low number isn't proof of going without. "
         "Potions count runes and healthstones too, in boss pulls only.")


@dataclass
class Watch:
    """A post kept up to date with a report that's still being logged."""
    host: str
    code: str
    channel_id: int
    message_id: int
    since: int  # when it was first followed
    pulls: int = 0  # finished ones, as of the post


def is_live(ended_at: int, now: float) -> bool:
    return now - ended_at < LIVE_FOR


class AgainButton(discord.ui.DynamicItem[discord.ui.Button],
                  template=r"nlc:raidcheck:(?P<host>[a-z]+\.warcraftlogs\.com):(?P<code>[A-Za-z0-9]{16})"):
    """For a report linked while its raid was still being logged."""

    def __init__(self, host: str, code: str):
        super().__init__(discord.ui.Button(label="Check again", style=discord.ButtonStyle.secondary,
                                           custom_id=f"nlc:raidcheck:{host}:{code}"))
        self.host, self.code = host, code

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Button, match: re.Match[str], /):
        return cls(match["host"], match["code"])

    async def interaction_check(self, interaction: discord.Interaction) -> bool:
        if is_officer(interaction.user, interaction.client.config.officer_role_id):  # type: ignore[attr-defined]
            return True
        await interaction.response.send_message("That's for officers.", ephemeral=True)
        return False

    async def callback(self, interaction: discord.Interaction) -> None:
        await interaction.response.defer(ephemeral=True, thinking=True)
        cog: RaidCheckCog = interaction.client.get_cog("RaidCheckCog")  # type: ignore[attr-defined]
        try:
            view, files, raid = await cog.from_report(self.host, self.code, again=True)
            await interaction.message.edit(view=view, attachments=files, allowed_mentions=NO_MENTIONS)
            cog.follow(self.host, self.code, interaction.message, raid)
            said = "Checked again."
        except UserError as exc:
            said = str(exc)
        await interaction.followup.send(said, ephemeral=True)


LIVE_NOTE = "-# Live: brought up to date after each pull, until an hour after the last one."


def waiting(raid: raidcheck.Raid, again: tuple[str, str], over: bool) -> discord.ui.LayoutView:
    """The post for a report that has no pulls yet, but is being logged (or was, and never had any)."""
    box = discord.ui.Container(accent_colour=COLOUR)
    box.add_item(discord.ui.TextDisplay(f"-# RAID CHECK\n### {render.md(raid.title)}\n"
                                        f"-# {rules.short_day_label(raid.night)} · [Warcraft Logs]({raid.url})"))
    box.add_item(discord.ui.Separator())
    box.add_item(discord.ui.TextDisplay("No boss pulls were logged." if over else
                                        "Waiting for the first boss pull.\n" + LIVE_NOTE))
    view = discord.ui.LayoutView(timeout=None)
    view.add_item(box)
    view.add_item(discord.ui.ActionRow(AgainButton(*again)))
    return view


def words(check: raidcheck.Check) -> tuple[str, str]:
    """The reply's heading and its advice."""
    pulls = sum(b.pulls for b in check.bosses)
    facts = [rules.short_day_label(check.night), render.plural(len(check.raiders), "raider"),
             render.plural(pulls, "boss pull")]
    if check.url:
        facts.append(f"[Warcraft Logs]({check.url})")
    head = f"-# RAID CHECK\n### {render.md(check.title)}\n-# {' · '.join(facts)}"
    fix = raidcheck.to_fix(check, render.md)
    body = "**Worth fixing first**\n" + "\n".join(f"{n}. {line}" for n, line in enumerate(fix, 1)) if fix else \
        "**Nothing stands out to fix.**"
    good = raidcheck.went_well(check)
    return head, body + (f"\n\n**Kept up well:** {good}." if good else "")


def post(check: raidcheck.Check, again: tuple[str, str] | None = None,
         live: str = "") -> tuple[discord.ui.LayoutView, list[discord.File]]:
    """The reply: words, then the pictures. `live`: the last pull's line, while the raid goes on. Slow
    enough (the drawing) to be called in a thread."""
    head, body = words(check)
    box = discord.ui.Container(accent_colour=COLOUR)
    box.add_item(discord.ui.TextDisplay(head))
    box.add_item(discord.ui.Separator())
    if live:
        box.add_item(discord.ui.TextDisplay(f"{live}\n{LIVE_NOTE}"))
        box.add_item(discord.ui.Separator())
    box.add_item(discord.ui.TextDisplay(body[:3000]))
    files = []
    for kind, pictures, alt in (("debuffs", raidpicture.bosses(check), "How long each debuff was on each boss"),
                                ("raiders", raidpicture.raiders(check), "Flasks, food, potions and deaths of each raider")):
        items = []
        for n, png in enumerate(pictures[:5], 1):
            files.append(discord.File(io.BytesIO(png), filename=f"{kind}{n}.png"))
            items.append(discord.MediaGalleryItem(f"attachment://{kind}{n}.png", description=alt))
        if items:
            box.add_item(discord.ui.MediaGallery(*items))
    box.add_item(discord.ui.TextDisplay(render.small(NOTES)))
    view = discord.ui.LayoutView(timeout=None)
    view.add_item(box)
    if again:
        view.add_item(discord.ui.ActionRow(AgainButton(*again)))
    return view, files


@dataclass
class Unsent:
    """A check that Discord didn't take: kept, so that trying again doesn't ask Warcraft Logs for it all."""
    pulls: int  # the report's, when it was made
    over: bool
    view: discord.ui.LayoutView
    files: list[tuple[str, bytes]]
    shown: int  # pulls in it


class RaidCheckCog(commands.Cog):
    def __init__(self, bot: LootBot):
        self.bot = bot
        self._one_at_a_time = asyncio.Lock()  # a night's log is a lot to hold twice
        self.watches = [Watch(**w) for w in bot.store.raid_watches()]
        self._task: asyncio.Task | None = None
        self.waits = follows.Waits()
        self._unsent: dict[int, Unsent] = {}  # by message

    async def cog_load(self) -> None:
        self._task = asyncio.create_task(self._keep_looking())

    async def cog_unload(self) -> None:
        if self._task is not None:
            self._task.cancel()

    # ---- following a report that's being logged ------------------------------

    def follow(self, host: str, code: str, message: discord.Message, raid: raidcheck.Raid) -> None:
        """Keep this post up to date, if its report is still being logged. One post a report: the newest."""
        now = int(time.time())
        before = next((w for w in self.watches if w.message_id == message.id), None)
        if not is_live(raid.ended_at, now):
            return
        others = [w for w in self.watches if (w.host, w.code) != (host, code) and w.message_id != message.id]
        self._save([*others, Watch(host, code, message.channel.id, message.id, before.since if before else now,
                                   len(raid.pulls))][-MOST_FOLLOWED:])

    def _save(self, watches: list[Watch]) -> None:
        self.watches = watches
        self.bot.store.save_raid_watches([dataclasses.asdict(w) for w in watches])

    def _drop(self, watch: Watch) -> None:
        self._forget(watch)
        self._save([w for w in self.watches if w.message_id != watch.message_id])

    def _forget(self, watch: Watch) -> None:
        self.waits.worked(watch.message_id)
        self._unsent.pop(watch.message_id, None)

    async def _keep_looking(self) -> None:
        await self.bot.wait_until_ready()
        while True:
            for watch in list(self.watches):
                if self.waits.waiting(watch.message_id):
                    continue
                try:
                    await self.look(watch)
                except Exception:
                    log.exception("Could not follow report %s", watch.code)
                    self.waits.failed(watch.message_id)
            await asyncio.sleep(LOOK_EVERY)

    async def look(self, watch: Watch) -> None:
        """One look at a followed report: bring its post up to date after a pull, and for the last time
        once the raid is over."""
        now = time.time()
        if now - watch.since > FOLLOW_FOR + LIVE_FOR:
            return self._drop(watch)  # its report can't be read any more
        if self.bot.wcl is None:
            return
        try:
            ended_at, pulls = await self.bot.wcl.progress(self.bot._session(), watch.host, watch.code)
            if not is_live(ended_at, now):  # sure of it: with many reports the answer can be minutes old
                ended_at, pulls = await self.bot.wcl.progress(self.bot._session(), watch.host, watch.code, fresh=True)
        except warcraftlogs.WclError as exc:
            log.warning("Could not look at report %s: %s", watch.code, exc)
            self.waits.failed(watch.message_id)
            return
        over = not is_live(ended_at, now) or now - watch.since > FOLLOW_FOR
        if pulls == watch.pulls and not over:
            return
        ready = self._unsent.get(watch.message_id)
        if ready and (ready.pulls, ready.over) != (pulls, over):
            ready = None  # there's more to show by now
        if self.bot.summaries and not ready:  # it reads the new pull too: first, so the pull is fetched once for both
            try:
                await self.bot.summaries.update(self.bot._session(), watch.host, watch.code)
            except warcraftlogs.WclError as exc:
                log.warning("Could not read report %s for the raid summaries: %s", watch.code, exc)
            except Exception:  # whatever is wrong with them, the raid check goes on
                log.exception("The raid summaries failed on report %s", watch.code)
        channel = self.bot.get_partial_messageable(watch.channel_id, guild_id=self.bot.config.guild_id)
        message = channel.get_partial_message(watch.message_id)
        try:
            if not ready:
                view, files, raid = await self.from_report(watch.host, watch.code, again=True, over=over)
                ready = Unsent(pulls, over, view, [(f.filename, f.fp.read()) for f in files], len(raid.pulls))
            if watch not in self.watches:
                return  # posted again, or checked again by hand, in the meantime
            self._unsent[watch.message_id] = ready
            await message.edit(view=ready.view, attachments=[discord.File(io.BytesIO(b), filename=n) for n, b in ready.files],
                               allowed_mentions=NO_MENTIONS)
        except UserError as exc:  # not now: tried again in a while
            log.warning("Could not bring report %s up to date: %s", watch.code, exc)
            return self.waits.failed(watch.message_id)
        except discord.NotFound:
            return self._drop(watch)  # someone deleted the post: that's an answer
        except discord.Forbidden as exc:  # "Check again" starts it again once that's put right
            log.warning("The bot may not edit the raid check of report %s any more; it isn't followed: %s", watch.code, exc)
            return self._drop(watch)
        except discord.HTTPException as exc:
            log.warning("Could not edit the raid check of report %s: %s", watch.code, exc)
            return self.waits.failed(watch.message_id)
        if over:
            return self._drop(watch)
        self._forget(watch)
        watch.pulls = ready.shown
        self._save(self.watches)

    # ---- reading a log ---------------------------------------------------------

    async def from_report(self, host: str, code: str, again: bool, over: bool = False):
        """The answer's view and files, and the raid. `again`: in a channel, so it can be brought up to date."""
        if self.bot.wcl is None:
            raise UserError("Warcraft Logs isn't set up: add WCL_CLIENT_ID and WCL_CLIENT_SECRET to the bot's .env.")
        async with self._one_at_a_time:
            try:
                kept = self.bot.summaries.kept(code) if self.bot.summaries else None
                raid = await self.bot.wcl.raid(self.bot._session(), host, code, self.bot.tz, kept)
            except warcraftlogs.WclError as exc:
                raise UserError(str(exc)) from exc
            live = again and not over and is_live(raid.ended_at, time.time())
            if (live or over) and not raidcheck.latest(raid):
                return waiting(raid, (host, code), over), [], raid
            return *await self._answer(raid, (host, code) if again else None, live), raid

    async def from_file(self, attachment: discord.Attachment):
        if attachment.size > MAX_FILE:
            raise UserError(f"{attachment.filename} is too big for me: 100 MB at most. A .zip of it is about a tenth the size.")
        today = dt.datetime.now(self.bot.tz).date()
        async with self._one_at_a_time:
            try:
                data = io.BytesIO(await attachment.read())
                raid = await asyncio.to_thread(
                    lambda: combatlog.read(combatlog.lines_of(data, attachment.filename), today))
            except combatlog.LogError as exc:
                raise UserError(str(exc)) from exc
            except discord.HTTPException as exc:
                raise UserError(f"I couldn't download {attachment.filename} from Discord; post it again.") from exc
            return *await self._answer(raid, None), raid

    @staticmethod
    async def _answer(raid: raidcheck.Raid, again: tuple[str, str] | None, live: bool = False):
        check = raidcheck.check(raid)
        if not check.bosses:
            raise UserError("There are no boss pulls in that log yet (resets under 20 seconds don't count). "
                            "Post it again after the raid.")
        return await asyncio.to_thread(post, check, again, raidcheck.latest(raid, render.md) if live else "")

    @commands.Cog.listener()
    async def on_message(self, message: discord.Message) -> None:
        if message.channel.id != self.bot.config.ch_raid_logs or message.author.bot \
                or not is_officer(message.author, self.bot.config.officer_role_id):
            return
        work: list = [*warcraftlogs.find_links(message.content),
                      *(a for a in message.attachments if combatlog.is_log_name(a.filename))]
        for job in work[:MOST_AT_ONCE]:
            try:
                async with message.channel.typing():
                    view, files, raid = await (self.from_report(*job, again=True) if isinstance(job, tuple)
                                               else self.from_file(job))
                sent = await message.reply(view=view, files=files, mention_author=False, allowed_mentions=NO_MENTIONS)
                if isinstance(job, tuple):
                    self.follow(*job, sent, raid)
            except UserError as exc:
                await message.reply(str(exc), mention_author=False, allowed_mentions=NO_MENTIONS)
            except discord.HTTPException as exc:
                log.warning("Could not answer with a raid check: %s", exc)
            except Exception:
                log.exception("The raid check failed")
                await message.reply("Something went wrong reading that log; it's in the bot's log.", mention_author=False)

    @app_commands.command(name="raidcheck", description="What a raid kept up and what it didn't: buffs, debuffs, "
                                                        "flasks, food and potions")
    @app_commands.describe(link="A Warcraft Logs report, e.g. https://forever.warcraftlogs.com/reports/AbCd1234EfGh5678",
                           file="Or the game's WoWCombatLog file, best as a .zip")
    @officer_only()
    async def raidcheck(self, interaction: discord.Interaction, link: app_commands.Range[str, 1, 300] | None = None,
                        file: discord.Attachment | None = None) -> None:
        await interaction.response.defer(ephemeral=True, thinking=True)
        links = warcraftlogs.find_links(link or "")
        if links:
            view, files, _ = await self.from_report(*links[0], again=False)
        elif link:
            raise UserError("That isn't a Warcraft Logs report link; they look like "
                            "https://forever.warcraftlogs.com/reports/AbCd1234EfGh5678.")
        elif file:
            view, files, _ = await self.from_file(file)
        else:
            raise UserError("Give me a Warcraft Logs link, or the game's WoWCombatLog file.")
        await interaction.followup.send(view=view, files=files, ephemeral=True, allowed_mentions=NO_MENTIONS)


async def setup(bot: LootBot) -> None:
    bot.add_dynamic_items(AgainButton)
    await bot.add_cog(RaidCheckCog(bot))
