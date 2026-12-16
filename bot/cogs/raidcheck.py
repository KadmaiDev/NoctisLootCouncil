"""The raid check: an officer posts a Warcraft Logs link or the game's combat log file in the raid logs
channel (CHANNEL_RAID_LOGS) and the bot answers with what was kept up and what wasn't. /raidcheck does
the same privately, anywhere. Nothing is stored: the reply is all there is.

Only officers' messages are looked at. Reading them needs the Message Content intent."""
from __future__ import annotations

import asyncio
import datetime as dt
import io
import logging
import re

import discord
from discord import app_commands
from discord.ext import commands

from .. import combatlog, raidcheck, raidpicture, render, rules, warcraftlogs
from ..checks import is_officer, officer_only
from ..client import NO_MENTIONS, LootBot, UserError

log = logging.getLogger("noctis")

COLOUR = 0xFFD100
MAX_FILE = 100 * 1024 * 1024
MOST_AT_ONCE = 3  # logs from one message
NOTES = ("Uptime is the share of the whole fight, all pulls together, resets under 20 seconds left out. Flask or elixir and "
         "food: seen on them at the pull. A few elixirs don't show there, so only raiders who died without one are marked. "
         "Potions count runes and healthstones too, in boss pulls only.")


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
            view, files = await cog.from_report(self.host, self.code, again=True)
            await interaction.message.edit(view=view, attachments=files, allowed_mentions=NO_MENTIONS)
            said = "Checked again."
        except UserError as exc:
            said = str(exc)
        await interaction.followup.send(said, ephemeral=True)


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


def post(check: raidcheck.Check, again: tuple[str, str] | None = None) -> tuple[discord.ui.LayoutView, list[discord.File]]:
    """The reply: words, then the pictures. Slow enough (the drawing) to be called in a thread."""
    head, body = words(check)
    box = discord.ui.Container(accent_colour=COLOUR)
    box.add_item(discord.ui.TextDisplay(head))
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


class RaidCheckCog(commands.Cog):
    def __init__(self, bot: LootBot):
        self.bot = bot
        self._one_at_a_time = asyncio.Lock()  # a night's log is a lot to hold twice

    async def from_report(self, host: str, code: str, again: bool):
        if self.bot.wcl is None:
            raise UserError("Warcraft Logs isn't set up: add WCL_CLIENT_ID and WCL_CLIENT_SECRET to the bot's .env.")
        async with self._one_at_a_time:
            try:
                raid = await self.bot.wcl.raid(self.bot._session(), host, code, self.bot.tz)
            except warcraftlogs.WclError as exc:
                raise UserError(str(exc)) from exc
            return await self._answer(raid, (host, code) if again else None)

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
            return await self._answer(raid, None)

    @staticmethod
    async def _answer(raid: raidcheck.Raid, again: tuple[str, str] | None):
        check = raidcheck.check(raid)
        if not check.bosses:
            raise UserError("There are no boss pulls in that log yet (resets under 20 seconds don't count). "
                            "Post it again after the raid.")
        return await asyncio.to_thread(post, check, again)

    @commands.Cog.listener()
    async def on_message(self, message: discord.Message) -> None:
        if message.channel.id != self.bot.config.ch_raid_logs or message.author.bot \
                or not is_officer(message.author, self.bot.config.officer_role_id):
            return
        work = [self.from_report(*link, again=True) for link in warcraftlogs.find_links(message.content)]
        work += [self.from_file(a) for a in message.attachments if combatlog.is_log_name(a.filename)]
        for skipped in work[MOST_AT_ONCE:]:
            skipped.close()
        for job in work[:MOST_AT_ONCE]:
            try:
                async with message.channel.typing():
                    view, files = await job
                await message.reply(view=view, files=files, mention_author=False, allowed_mentions=NO_MENTIONS)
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
            view, files = await self.from_report(*links[0], again=False)
        elif link:
            raise UserError("That isn't a Warcraft Logs report link; they look like "
                            "https://forever.warcraftlogs.com/reports/AbCd1234EfGh5678.")
        elif file:
            view, files = await self.from_file(file)
        else:
            raise UserError("Give me a Warcraft Logs link, or the game's WoWCombatLog file.")
        await interaction.followup.send(view=view, files=files, ephemeral=True, allowed_mentions=NO_MENTIONS)


async def setup(bot: LootBot) -> None:
    bot.add_dynamic_items(AgainButton)
    await bot.add_cog(RaidCheckCog(bot))
