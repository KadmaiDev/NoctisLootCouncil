"""/myraid: a private summary of your own raiding, for whoever asks for it (summaries.py).

Joining once covers every raid from then on: any Warcraft Logs report the bot sees linked (in
CHANNEL_RAID_LOGS or CHANNEL_RAID_LINKS) that has your character in it. While a report is still being
logged each pull gets its own message (or not: /myraid when); an hour after the raid, or at once for a
finished report, there's one for the night. They go to that person alone, as direct messages.

When a log has a boss or a spec there are no rules for, the bot's owner is told, once for each."""
from __future__ import annotations

import asyncio
import dataclasses
import datetime as dt
import logging
import re
import time
from dataclasses import dataclass
from typing import Callable

import discord
from discord import app_commands
from discord.ext import commands

from .. import bosses, follows, performance, raidcards, render, rules, specs, summaries, warcraftlogs
from ..checks import officer_only
from ..client import NO_MENTIONS, LootBot, UserError, reply
from ..performance import Pull
from ..summaries import key_of

log = logging.getLogger("noctis")

LOOK_EVERY = 60  # seconds
STRANGERS_EVERY = 15 * 60  # a report with nobody in it who joined
LIVE_FOR = 60 * 60  # a report whose last event is newer than this is still being logged
FOLLOW_FOR = 12 * 60 * 60
FRESH_FOR = 15 * 60  # a pull that ended longer ago than this is left to the night's message
WORTH_A_MESSAGE_MS = 60_000  # a shorter pull is a reset, unless it's a kill
NIGHT_WITHIN = 7 * 86400  # an older raid's report is kept for comparison, without a message
MOST_CHARACTERS = 10
DELIVER_FOR = 24 * 60 * 60  # a night's messages Discord won't take are tried again for this long


@dataclass
class Follow:
    """A report being read, until its raid is over."""
    host: str
    code: str
    since: int
    pulls: int = -1
    sending: bool = False  # the raid is over and read: only its messages are left to send
    strangers: bool = False  # nobody in it has joined: looked at now and then, in case someone does


class JoinForm(discord.ui.Modal):
    def __init__(self) -> None:
        super().__init__(title="Your own raid summaries")
        self.character = discord.ui.TextInput(label="Your character's full name", max_length=40,
                                              placeholder="e.g. Kadmai Moonwhisper")
        self.add_item(self.character)

    async def on_submit(self, interaction: discord.Interaction) -> None:
        cog: MyRaidCog = interaction.client.get_cog("MyRaidCog")  # type: ignore[attr-defined]
        await cog.answer_join(interaction, self.character.value)


class JoinButton(discord.ui.DynamicItem[discord.ui.Button], template=r"nlc:myraid:join"):
    def __init__(self) -> None:
        super().__init__(discord.ui.Button(label="Send me mine", style=discord.ButtonStyle.primary,
                                           custom_id="nlc:myraid:join"))

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Button, match: re.Match[str], /):
        return cls()

    async def callback(self, interaction: discord.Interaction) -> None:
        cog: MyRaidCog | None = interaction.client.get_cog("MyRaidCog")  # type: ignore[attr-defined]
        if cog is None or not cog.may_join(interaction.user):
            await reply(interaction, "The raid summaries aren't open yet.", ephemeral=True)
            return
        await interaction.response.send_modal(JoinForm())


WHAT = ("A private message about your own raiding: what went well, what to try next time, and your personal best on each boss. "
        "You're only ever compared with yourself, and nobody else is sent yours.\n\n"
        "**When:** after each boss pull while the raid is logged live, and one for the whole night at the end. Only want the one "
        "for the night? `/myraid when`\n"
        "**Opting out:** `/myraid stop`, any time. What was kept about your play is deleted.\n\n"
        "🧪 **This is an experiment.** It reads the raid's Warcraft Logs and will get things wrong, so please tell us what's "
        "useful, what's off and what you'd like to see.\n"
        "-# It works on trust: whoever first gives a character's name gets its summaries, and those of its earlier raids. If "
        "someone else has yours, tell an officer: they can see who gets which (`/myraid list`) and undo it (`/myraid unlink`).")


class MyRaidCog(commands.Cog):
    group = app_commands.Group(name="myraid", description="Private summaries of your own raiding", guild_only=True)

    def __init__(self, bot: LootBot):
        self.bot = bot
        self.follows = [Follow(**f) for f in bot.store.raid_follows()]
        self._task: asyncio.Task | None = None
        self._pruned = 0.0
        self.waits = follows.Waits()
        self._quiet: dict[str, float] = {}  # reports of strangers, and when to look again

    async def cog_load(self) -> None:
        self._task = asyncio.create_task(self._keep_looking())

    async def cog_unload(self) -> None:
        if self._task is not None:
            self._task.cancel()

    @property
    def summaries(self) -> summaries.Summaries:
        return self.bot.summaries  # type: ignore[return-value]

    def owner_id(self) -> int:
        if self.bot.config.owner_id:
            return self.bot.config.owner_id
        app = self.bot.application
        if app is None:
            return 0
        return (app.team.owner_id if app.team else app.owner.id) or 0

    def may_join(self, user: discord.abc.User) -> bool:
        return self.bot.config.raid_summaries == "on" or user.id == self.owner_id()

    # ---- reading reports -----------------------------------------------------

    @commands.Cog.listener()
    async def on_message(self, message: discord.Message) -> None:
        config = self.bot.config
        if message.channel.id not in (config.ch_raid_logs, config.ch_raid_links) or message.author == self.bot.user:
            return
        # Warcraft Logs' own Discord posts have the link in an embed.
        text = " ".join([message.content, *(e.url or "" for e in message.embeds), *(e.description or "" for e in message.embeds)])
        for host, code in warcraftlogs.find_links(text):
            self.follow(host, code)

    def follow(self, host: str, code: str) -> None:
        if any(f.code == code for f in self.follows):
            return
        # One that has been looked at and kept is a raid that's going on, or has messages to send.
        kept, gone = follows.added(self.follows, Follow(host, code, int(time.time())),
                                   lambda f: f.sending or f.pulls >= 0 and not f.strangers)
        self._save(kept)
        for f in gone:
            log.warning("Too many reports at once: %s isn't read for the raid summaries", f.code)

    def _save(self, follows: list[Follow]) -> None:
        self.follows = follows
        self.bot.store.save_raid_follows([dataclasses.asdict(f) for f in follows])

    async def _keep_looking(self) -> None:
        await self.bot.wait_until_ready()
        while True:
            for follow in list(self.follows):
                if self.waits.waiting(follow.code) or time.monotonic() < self._quiet.get(follow.code, 0):
                    continue
                try:
                    await self.look(follow)
                except Exception:
                    log.exception("Could not read report %s for the raid summaries", follow.code)
                    self.waits.failed(follow.code)
                    if time.time() - follow.since > FOLLOW_FOR:
                        self._drop(follow)  # it won't get better: no more requests spent on it
            if time.time() - self._pruned > 86400:
                self._pruned = time.time()
                try:
                    await asyncio.to_thread(self.summaries.raw.prune)
                except Exception:  # old files lying about are no reason to stop
                    log.exception("Could not clear out old raid logs")
            await asyncio.sleep(LOOK_EVERY)

    async def look(self, follow: Follow) -> None:
        """One look at a followed report: its new pulls' messages, and the night's once the raid is over."""
        now = time.time()
        if follow.sending:
            return await self._finish(follow, now)
        try:
            ended_at, pulls = await self.summaries.wcl.progress(self.bot._session(), follow.host, follow.code)
            if now - ended_at >= LIVE_FOR:  # sure of it: with many reports the answer can be minutes old
                ended_at, pulls = await self.summaries.wcl.progress(self.bot._session(), follow.host, follow.code, fresh=True)
            over = now - ended_at >= LIVE_FOR or now - follow.since > FOLLOW_FOR
            if pulls != follow.pulls or over:
                new = await self.summaries.update(self.bot._session(), follow.host, follow.code)
                follow.strangers = new is None
                if new is None:
                    self._quiet[follow.code] = time.monotonic() + STRANGERS_EVERY
        except warcraftlogs.WclError as exc:
            log.warning("Could not read report %s for the raid summaries: %s", follow.code, exc)
            self.waits.failed(follow.code)
            if now - follow.since > FOLLOW_FOR:
                self._drop(follow)  # a private one, or gone
            return
        self.waits.worked(follow.code)
        await self.tell_owner()
        if over:
            follow.sending = True
            self._save(self.follows)
            return await self._finish(follow, now)
        await self.send_pulls(follow.code, now)
        follow.pulls = pulls
        self._save(self.follows)

    async def _finish(self, follow: Follow, now: float) -> None:
        """The night's messages; kept until they're out, without asking Warcraft Logs again."""
        if await self.send_nights(follow.code, now) or now - follow.since > FOLLOW_FOR + DELIVER_FOR:
            return self._drop(follow)
        self.waits.failed(follow.code)

    def _drop(self, follow: Follow) -> None:
        self.waits.worked(follow.code)
        self._quiet.pop(follow.code, None)
        self._save([f for f in self.follows if f.code != follow.code])

    # ---- the messages ----------------------------------------------------------

    async def direct(self, user_id: int, messages: list[str | discord.ui.LayoutView],
                     still: Callable[[], bool] = lambda: True) -> bool:
        """Sends someone direct messages. False if they don't take them. `still`: whether they may have
        them, asked right before each is sent."""
        try:
            user = self.bot.get_user(user_id) or await self.bot.fetch_user(user_id)
            channel = user.dm_channel or await user.create_dm()
            for message in messages:
                if not still():
                    break
                if isinstance(message, str):
                    await channel.send(message, allowed_mentions=NO_MENTIONS, suppress_embeds=True)
                else:
                    await channel.send(view=message, allowed_mentions=NO_MENTIONS)
            return True
        except (discord.Forbidden, discord.NotFound):
            return False

    async def _send_once(self, user_id: int, key: str, what: str, cards: list[discord.ui.LayoutView]) -> bool:
        """Sends them one after another, each once. False if Discord failed and the rest is to be tried again."""
        store = self.bot.store

        def theirs() -> bool:
            return store.raider_owner(key) == user_id
        if not cards or store.raid_was_sent(user_id, what):
            return True
        for n, card in enumerate(cards):
            if not theirs():
                return True  # they stopped, or an officer undid it, while others' were being sent
            page = f"{what}#{n}"
            if store.raid_was_sent(user_id, page):
                continue
            try:
                if not await self.direct(user_id, [card], theirs):
                    log.warning("A raider's direct messages are closed: their summary wasn't sent")
                    break
            except discord.HTTPException as exc:
                log.warning("Could not send a raid summary: %s", exc)
                return False
            if len(cards) > 1 and theirs():
                store.mark_raid_sent(user_id, page)
        if theirs():
            store.mark_raid_sent(user_id, what)
        return True

    def _characters(self) -> list[tuple[str, str, int, bool]]:
        """(key, name, user, whether they want every pull) of everyone who joined."""
        every = {u: bool(r["every"]) for _, _, u in self.bot.store.raider_characters() if (r := self.bot.store.raider(u))}
        return [(key, name, user, every.get(user, False)) for key, name, user in self.bot.store.raider_characters()]

    def _night(self, key: str, name: str, night: str, code: str | None = None) -> list[discord.ui.LayoutView]:
        said = self.summaries.about_night(key, night, code)
        return raidcards.night_cards(said.title, said.zones, said.notes, name)

    async def send_pulls(self, code: str, now: float) -> None:
        store = self.bot.store
        fresh: list[Pull] = [p for night in store.raid_nights_in(code) for p in store.raid_pulls_of(night)
                             if p.code == code and now * 1000 - p.end < FRESH_FOR * 1000
                             and (p.kill or p.length >= WORTH_A_MESSAGE_MS)]
        for pull in fresh:
            for key, name, user, every in self._characters():
                what = f"pull:{code}:{pull.fight}"
                if every and not store.raid_was_sent(user, what) and (note := self.summaries.about_pull(key, pull)):
                    zone = (store.raid_zones(store.raid_night_of_pull(code, pull.fight) or "", code) or [""])[0]
                    await self._send_once(user, key, what, [raidcards.pull_card(note, name, zone)])

    async def send_nights(self, code: str, now: float) -> bool:
        """False if some couldn't be sent and are to be tried again."""
        store, done = self.bot.store, True
        today = rules.night_of(int(now), self.bot.tz)
        for night in store.raid_nights_in(code):
            if (today - dt.date.fromisoformat(night)).total_seconds() > NIGHT_WITHIN:
                continue
            for key, name, user, _ in self._characters():
                what = f"night:{code}:{night}:{key}"
                if store.raider_owner(key) == user and not store.raid_was_sent(user, what):
                    done &= await self._send_once(user, key, what, self._night(key, name, night, code))
        return done

    async def tell_owner(self) -> None:
        """The bosses and specs met that there are no rules for, once each, by the log they were met in."""
        store = self.bot.store
        waiting = store.unknown_to_tell()
        known = [u for u in waiting if u["name"] in (bosses.BOSSES if u["kind"] == "boss" else specs.SPECS)]
        store.mark_unknown_told(known)  # taught in the meantime
        waiting = [u for u in waiting if u not in known]
        owner = self.owner_id()
        for code in dict.fromkeys(u["code"] for u in waiting):
            here = [u for u in waiting if u["code"] == code]
            night = store.raid_night_of_pull(code, here[0]["fight"])
            if not owner or night is None:
                continue
            text = summaries.lesson(here, here[0]["host"], code, dt.date.fromisoformat(night))
            try:
                if not await self.direct(owner, [text]):
                    log.warning("The owner's direct messages are closed: not told about %s",
                                ", ".join(u["name"] for u in here))
                    continue  # the next look tries again
            except discord.HTTPException as exc:
                log.warning("Could not tell the owner about %s: %s", ", ".join(u["name"] for u in here), exc)
                continue
            store.mark_unknown_told(here)

    # ---- joining ------------------------------------------------------------------

    async def answer_join(self, interaction: discord.Interaction, character: str) -> None:
        await interaction.response.defer(ephemeral=True, thinking=True)
        try:
            said = await self.join(interaction.user, character)
        except UserError as exc:
            said = str(exc)
        await interaction.followup.send(said, ephemeral=True, allowed_mentions=NO_MENTIONS)

    async def join(self, user: discord.abc.User, character: str) -> str:
        store = self.bot.store
        if not self.may_join(user):
            raise UserError("The raid summaries aren't open yet.")
        key = key_of(character)
        if len(key) < 2:
            raise UserError("Give me your character's full name, as in game.")
        names = store.raider_names()
        name = names.get(key) or " ".join(w[:1].upper() + w[1:] for w in character.split())
        owner = store.raider_owner(key)
        if owner is not None and owner != user.id:
            raise UserError(f"Someone already gets the summaries for **{render.md(name)}**. If that's your character, ask an "
                            "officer to undo it.")
        mine = store.raider_characters(user.id)
        if owner == user.id:
            return f"You already get the summaries for **{render.md(name)}**."
        if len(mine) >= MOST_CHARACTERS:
            raise UserError(f"That's {MOST_CHARACTERS} characters already; `/myraid stop` starts over.")
        if not await self.direct(user.id, [raidcards.joined_card(name)]):
            raise UserError("I can't send you direct messages, so nothing was set up. Turn on **Direct Messages** for this server "
                            "(right-click the server → Privacy Settings), then join again.")
        store.join_raider(user.id, user.display_name, key, name)
        self._quiet.clear()  # they may be in one of those: each is read at the next look
        for follow in self.follows:
            follow.pulls = -1 if follow.strangers else follow.pulls
        raids = await self.summaries.catch_up(key)
        said = f"Done: you'll get private summaries for **{render.md(name)}** from every guild raid that's logged. I've just sent you a test message."
        if raids:
            said += " Your last raids are in already: `/myraid last` shows the newest."
        elif key not in names and not store.seen_in_raid(key):
            said += ("\nI haven't seen that name in the guild or in a log yet. If it's misspelt, `/myraid stop` and join again.")
        return said

    @group.command(name="join", description="Get a private summary of your own play from every raid, from now on")
    @app_commands.describe(character="Your character's full name. Join again with another for an alt")
    async def join_command(self, interaction: discord.Interaction, character: app_commands.Range[str, 2, 40]) -> None:
        await self.answer_join(interaction, character)

    @join_command.autocomplete("character")
    async def _characters_like(self, interaction: discord.Interaction, current: str) -> list[app_commands.Choice[str]]:
        taken = {key for key, *_ in self.bot.store.raider_characters()}
        found = [name for key, name in self.bot.store.raider_names().items() if key_of(current) in key and key not in taken]
        return [app_commands.Choice(name=name, value=name) for name in found[:25]]

    @group.command(name="when", description="Choose how often your summaries come")
    @app_commands.describe(often="After each pull, or once for the night")
    @app_commands.choices(often=[app_commands.Choice(name="After each pull, and for the night", value="each"),
                                 app_commands.Choice(name="For the night only", value="night")])
    async def when(self, interaction: discord.Interaction, often: app_commands.Choice[str]) -> None:
        self._joined(interaction.user)
        self.bot.store.set_raider_every(interaction.user.id, often.value == "each")
        await reply(interaction, "You'll get one after each pull while the raid is being logged, and one for the night."
                    if often.value == "each" else "You'll get one message for the night.", ephemeral=True)

    @group.command(name="last", description="Your newest raid's summary again, shown only to you")
    async def last(self, interaction: discord.Interaction) -> None:
        characters = self._joined(interaction.user)
        await interaction.response.defer(ephemeral=True, thinking=True)
        newest = max(((nights[0], key, name) for key, name, _ in characters
                      if (nights := self.bot.store.raid_nights_of(key, "9999", 1))), default=None)
        if newest is None:
            raise UserError("There's no raid with your character in it yet. It starts with the next log that's posted.")
        night, key, name = newest
        for card in self._night(key, name, night):
            if self.bot.store.raider_owner(key) != interaction.user.id:
                raise UserError(f"You no longer get the summaries for {render.md(name)}.")
            await interaction.followup.send(view=card, ephemeral=True, allowed_mentions=NO_MENTIONS)

    @group.command(name="bests", description="Your personal best on each boss, shown only to you")
    async def bests(self, interaction: discord.Interaction) -> None:
        characters = self._joined(interaction.user)
        await interaction.response.defer(ephemeral=True, thinking=True)
        for key, name, _ in characters:
            for card in raidcards.bests_cards(name, performance.bests(self.bot.store.raid_kills(key))):
                if self.bot.store.raider_owner(key) != interaction.user.id:
                    raise UserError(f"You no longer get the summaries for {render.md(name)}.")
                await interaction.followup.send(view=card, ephemeral=True, allowed_mentions=NO_MENTIONS)

    @group.command(name="stop", description="No more summaries, and delete what was kept about you")
    async def stop(self, interaction: discord.Interaction) -> None:
        self._joined(interaction.user)
        self.bot.store.forget_raider(interaction.user.id)
        await reply(interaction, "Stopped: no more summaries, and what was kept about your play is deleted.", ephemeral=True)

    def _joined(self, user: discord.abc.User) -> list[tuple[str, str, int]]:
        characters = self.bot.store.raider_characters(user.id)
        if not characters:
            raise UserError("You don't get raid summaries yet: `/myraid join`.")
        return characters

    # ---- officers ------------------------------------------------------------------

    @group.command(name="panel", description="Post a message here with a button to join (officers)")
    @officer_only()
    async def panel(self, interaction: discord.Interaction) -> None:
        if self.bot.config.raid_summaries != "on":
            raise UserError("The raid summaries are only open to the bot's owner for now (RAID_SUMMARIES in its .env).")
        view = discord.ui.LayoutView(timeout=None)
        box = discord.ui.Container(accent_colour=0xC8A45C)
        box.add_item(discord.ui.TextDisplay(f"### Your own raid summaries\n{WHAT}"))
        view.add_item(box)
        view.add_item(discord.ui.ActionRow(JoinButton()))
        await interaction.response.send_message(view=view, allowed_mentions=NO_MENTIONS)

    @group.command(name="list", description="Who gets summaries for which character (officers)")
    @officer_only()
    async def list_command(self, interaction: discord.Interaction) -> None:
        rows = [f"{render.md(name)}: <@{user}>" for _, name, user in self.bot.store.raider_characters()]
        await reply(interaction, "\n".join(rows)[:1900] or "Nobody has joined yet.", ephemeral=True)

    @group.command(name="unlink", description="Undo a wrong character: whoever has it gets no more summaries for it (officers)")
    @app_commands.describe(character="The character's full name")
    @officer_only()
    async def unlink(self, interaction: discord.Interaction, character: app_commands.Range[str, 2, 40]) -> None:
        store, key = self.bot.store, key_of(character)
        user = store.raider_owner(key)
        if user is None:
            raise UserError(f"Nobody gets summaries for {render.md(character)}.")
        store.forget_raider_character(key)
        if not store.raider_characters(user):
            store.forget_raider(user)
        await reply(interaction, f"Undone: <@{user}> no longer gets summaries for {render.md(character)}.", ephemeral=True)


async def setup(bot: LootBot) -> None:
    bot.add_dynamic_items(JoinButton)
    await bot.add_cog(MyRaidCog(bot))
