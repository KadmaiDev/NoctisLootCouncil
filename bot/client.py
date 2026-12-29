"""The Discord client: starts the HTTP API, and keeps every post in step with the database.

Posting works from the database, not from events: anything that changes an item marks it dirty,
and `sync_pending` renders and edits (or first sends) its posts. So a restart, a failed send or
two uploads at once can't duplicate a post; at worst a post is a little late.
"""
from __future__ import annotations

import asyncio
import dataclasses
import hashlib
import io
import logging
import pathlib
import time
import traceback
from collections import defaultdict
from dataclasses import dataclass, field
from zoneinfo import ZoneInfo

import aiohttp
import discord
from aiohttp import web
from discord import app_commands
from discord.ext import commands

from . import (forecast, history, importer, iteminfo, milestones, notices, progress, releases, render, revealed, roster, titleimage,
               warcraftlogs)
from . import web as page
from .api import create_app
from .auth import Auth, Person
from .checks import NotOfficer
from .config import Config
from .db import connect
from .model import Post, RosterPost
from .rawlogs import RawLogs
from .store import Store
from .summaries import Summaries
from .views import DYNAMIC_ITEMS, board_embed, card_layout

log = logging.getLogger("noctis")

# How often the poster retries work that failed (a missing channel, Discord down) without a new event.
RETRY_SECONDS = 300
# After a failed Wowhead lookup, posts go out without icons for this long rather than wait on it each time.
LOOKUP_PAUSE_SECONDS = 600
# Epics seen by other players are shown to the officers this many a pass (as many as Wowhead is asked about).
REVEALED_PER_PASS = 25
NO_MENTIONS = discord.AllowedMentions.none()


class UserError(Exception):
    """Raised inside a command to show a friendly, ephemeral message."""


@dataclass
class ImportPlan:
    """What /loot import would do: items as (ID, name, source, quality)."""
    origin: str
    unread: int = 0
    new: list[tuple[int, str, str | None, int | None]] = field(default_factory=list)
    known: list[tuple[int, str, str | None, int | None]] = field(default_factory=list)  # already on the list
    unknown: list[int] = field(default_factory=list)  # no name: Wowhead doesn't know them and the paste didn't say
    wowhead_down: bool = False


class LootBot(commands.Bot):
    def __init__(self, config: Config):
        intents = discord.Intents.default()
        # Privileged: Discord refuses the connection unless it's switched on for the application.
        intents.message_content = bool(config.ch_raid_logs
                                       or (config.raid_summaries or config.ch_progress) and config.ch_raid_links)
        super().__init__(command_prefix=commands.when_mentioned, intents=intents, help_command=None)
        self.config = config
        self.tz = ZoneInfo(config.timezone)
        self.store = Store(connect(config.db_path), self.tz, config.votes_to_decide)
        self.guild_obj = discord.Object(id=config.guild_id)
        self._wake = asyncio.Event()
        self._locks: defaultdict[str, asyncio.Lock] = defaultdict(asyncio.Lock)
        self._runner: web.AppRunner | None = None
        self._poster_task: asyncio.Task | None = None
        self._release_task: asyncio.Task | None = None
        self.fetch_newest_companion = releases.fetch_newest  # tests swap it
        self._revealed_task: asyncio.Task | None = None
        self.fetch_revealed = revealed.fetch  # tests swap it
        self._missing_channels: set[int] = set()
        # Item icons and links (iteminfo.py); tests swap these for fakes.
        self.lookup = iteminfo.fetch
        self.fetch_icon = iteminfo.fetch_icon
        self._http: aiohttp.ClientSession | None = None
        self._page_tasks: set[asyncio.Task] = set()
        self._lookup_paused_until = 0.0
        self._app_emojis: dict[str, str] | None = None
        self._emoji_failed: set[str] = set()
        # Warcraft Logs (warcraftlogs.py), for /loot wcl and the raid check: None until its client is in .env. Tests swap it.
        self.wcl = (warcraftlogs.Api(config.wcl_client_id, config.wcl_client_secret)
                    if config.wcl_client_id and config.wcl_client_secret else None)
        # Personal raid summaries (summaries.py, cogs/myraid.py): None unless RAID_SUMMARIES turns them on.
        self.summaries = (Summaries(self.store, RawLogs(pathlib.Path(config.db_path).parent / "raid-logs"), self.wcl, self.tz)
                          if config.raid_summaries else None)

    # ---- lifecycle ---------------------------------------------------------

    async def setup_hook(self) -> None:
        await self.load_extension("bot.cogs.loot")
        await self.load_extension("bot.cogs.milestones")
        await self.load_extension("bot.cogs.roster")
        await self.load_extension("bot.cogs.raidcheck")
        if self.summaries is not None:
            await self.load_extension("bot.cogs.myraid")
        if self.config.ch_progress:
            await self.load_extension("bot.cogs.progress")
        self.add_dynamic_items(*DYNAMIC_ITEMS)
        self.tree.error(self._on_app_error)
        self.tree.copy_global_to(guild=self.guild_obj)
        synced = await self.tree.sync(guild=self.guild_obj)
        log.info("Synced %d commands to guild %s", len(synced), self.config.guild_id)
        app = create_app(self.store, self.notify, self.is_officer_now)
        if self.config.page_on:
            self._add_page(app)
        self._runner = web.AppRunner(app, access_log=None)
        await self._runner.setup()
        await web.TCPSite(self._runner, self.config.api_host, self.config.api_port).start()
        log.info("API listening on http://%s:%d", self.config.api_host, self.config.api_port)
        # Recheck every post once: a new version may word or lay them out differently (posts that
        # come out the same are skipped by their digest).
        self.store.mark_all_dirty()
        self._poster_task = asyncio.create_task(self._poster())
        if self.config.release_check:
            self._release_task = asyncio.create_task(self._watch_releases())
        if self.config.revealed_watch:
            self._revealed_task = asyncio.create_task(self._watch_revealed())

    async def close(self) -> None:
        if self._poster_task:
            self._poster_task.cancel()
        if self._release_task:
            self._release_task.cancel()
        if self._revealed_task:
            self._revealed_task.cancel()
        if self._runner:
            await self._runner.cleanup()
        if self._http:
            await self._http.close()
        await super().close()

    # ---- the loot page (web.py, auth.py) --------------------------------------

    def _add_page(self, app: web.Application) -> None:
        """Serve the loot page from the bot's web app: Discord signs people in, the bot says who they are
        in the server, and what they do on the page reaches the posts as a button press would."""
        cfg = self.config
        auth = Auth(self.store, base_url=cfg.web_url, client_secret=cfg.client_secret,
                    client_id=lambda: self.application_id, api=lambda: discord.http.Route.BASE,
                    session=self._session, member=self.page_member,
                    viewer_roles=frozenset(cfg.viewer_role_ids), officer_role=cfg.officer_role_id)
        auth.add_routes(app)
        page.add_routes(app, page.Site(
            self.store, auth.viewer_of, raids=tuple(self.raid_choices()), changed=lambda item_id: self.notify(),
            answered=lambda channel_id, message_id: self._later(self._delete_message(channel_id, message_id)),
            thread_of=self.discussion_url, discuss=self.open_discussion))
        log.info("The loot page is on at %s/loot/", cfg.web_url)

    def _later(self, work) -> None:
        """Start something the page asked for without making its request wait for Discord."""
        task = asyncio.create_task(work)
        self._page_tasks.add(task)
        task.add_done_callback(self._page_tasks.discard)

    async def page_member(self, user_id: int) -> Person | None:
        """An account as a member of the server, asked of Discord each time: without the members
        intent the bot's own copy of someone's roles can be old."""
        guild = self.get_guild(self.config.guild_id)
        if guild is None:
            raise RuntimeError("not connected to the server yet")
        try:
            member = await guild.fetch_member(user_id)
        except discord.NotFound:
            return None
        return Person(member.id, member.display_name, frozenset(r.id for r in member.roles))

    async def is_officer_now(self, user_id: int) -> bool:
        """For the companion's tokens (api.py). Throws when Discord can't be asked."""
        person = await self.page_member(user_id)
        return person is not None and self.config.officer_role_id in person.roles

    async def _delete_message(self, channel_id: int, message_id: int) -> None:
        channel = self._text_channel(channel_id)
        if channel is None:
            return
        try:
            await channel.get_partial_message(message_id).delete()
        except discord.NotFound:
            pass
        except discord.HTTPException as exc:
            log.warning("Could not delete post %s: %s", message_id, exc)

    def discussion_url(self, item_id: int) -> str | None:
        """The officers' thread about an item, if one has been opened."""
        post = self.store.get_post("discuss", str(item_id))
        if post is None or not post.thread_id:
            return None
        return f"https://discord.com/channels/{self.config.guild_id}/{post.thread_id}"

    async def open_discussion(self, item_id: int, by: str) -> str | None:
        """A thread in #loot-officers about one item, started from the page when officers want to talk
        it over: one line in the channel with the thread on it, and nothing for items nobody
        discusses. Returns the thread's address; None if it couldn't be made."""
        async with self._locks[f"discuss:{item_id}"]:
            url = self.discussion_url(item_id)
            if url:
                return url
            state = self.store.item_state(item_id)
            channel = self._text_channel(self.config.ch_officers)
            if state is None or channel is None:
                return None
            line = (f"**{render.md(state.name)}**: discussion opened by {render.md(by)}. "
                    f"<{self.config.web_url}/loot/#item={item_id}>")
            message = None
            try:
                message = await channel.send(line, allowed_mentions=NO_MENTIONS)
                thread = await message.create_thread(name=state.name[:100])
            except discord.HTTPException as exc:
                log.warning("Could not open a discussion about %s: %s", state.name, exc)
                if message is not None:
                    await self._delete_message(channel.id, message.id)
                return None
            self.store.save_post(Post("discuss", str(item_id), channel.id, message.id, thread.id, ""))
            return self.discussion_url(item_id)

    async def on_raw_thread_delete(self, payload: discord.RawThreadDeleteEvent) -> None:
        """A discussion deleted in Discord: its line goes too, and the page offers to open one again."""
        key = self.store.post_with_thread("discuss", payload.thread_id)
        if key is None:
            return
        post = self.store.get_post("discuss", key)
        self.store.forget_post("discuss", key)
        if post is not None:
            await self._delete_message(post.channel_id, post.message_id)

    async def on_ready(self) -> None:
        log.info("Logged in as %s (%s)", self.user, self.user.id if self.user else "?")
        self.notify()

    async def _watch_releases(self) -> None:
        """The newest companion app on GitHub, about once an hour, for the companion's update notice."""
        while not self.is_closed():
            try:
                version = await self.fetch_newest_companion(self._session())
                if version and version != self.store.companion_latest():
                    self.store.set_companion_latest(version)
                    log.info("Newest companion app: %s", version)
            except Exception:  # noqa: BLE001 - a nicety: try again later
                log.exception("Checking for a new companion app failed")
            await asyncio.sleep(releases.CHECK_SECONDS)

    async def _watch_revealed(self) -> None:
        """Epics other players' games have seen, a few times a day, for the officers to import."""
        while not self.is_closed():
            try:
                await self.check_revealed()
            except Exception:  # noqa: BLE001 - a nicety: try again later
                log.exception("Checking for newly seen epics failed")
            await asyncio.sleep(revealed.CHECK_SECONDS)

    async def check_revealed(self) -> int:
        """Reads the list once and keeps the epics not read before; the poster shows them. Returns how many."""
        items = await self.fetch_revealed(self._session())
        if not items:
            return 0
        new = self.store.note_revealed(i for i in items if i.quality >= revealed.MIN_QUALITY)
        if new:
            log.info("%d newly seen epics to show the officers", new)
            self.notify()
        return new

    # ---- posting -----------------------------------------------------------

    def notify(self) -> None:
        """Something changed: wake the poster."""
        self._wake.set()

    async def _poster(self) -> None:
        await self.wait_until_ready()
        while not self.is_closed():
            try:
                await self.sync_pending()
            except Exception:  # noqa: BLE001 - the poster must keep running; the work stays dirty
                log.exception("Posting failed")
            try:
                await asyncio.wait_for(self._wake.wait(), timeout=RETRY_SECONDS)
            except asyncio.TimeoutError:
                pass
            self._wake.clear()

    async def sync_pending(self) -> None:
        try:
            await self.look_up_items()
        except Exception:  # noqa: BLE001 - icons are a nicety: post without them
            log.exception("Item lookup failed")
        await self.drop_materials()
        for item_id, generation in self.store.dirty_items():
            if await self.sync_item(item_id):
                self.store.clear_item_dirty(item_id, generation)
        for inst, night, generation in self.store.dirty_log_groups():
            if await self.sync_log_group(inst, night):
                self.store.clear_log_dirty(inst, night, generation)
        await self.post_milestones()
        await self.post_revealed()
        await self.sync_notices()
        await self.sync_progress()
        await self.sync_history()
        generation = self.store.roster_dirty()
        if generation:
            done = await self.sync_roster()
            if await self.sync_forecast() and done:
                self.store.clear_roster_dirty(generation)

    async def sync_progress(self) -> None:
        """The raid progress post (progress.py), edited when a pull or a raid changed it."""
        zones = self.store.progress_zones()
        if not self.config.ch_progress or not zones:
            return
        async with self._locks["progress"]:
            card = progress.card(self.store.milestone_settings().guild or "", zones, self.store.progress_pulls(),
                                 self.store.progress_live())
            await self._upsert_card("progress", "", self.config.ch_progress, card)

    async def sync_history(self) -> None:
        """The loot history (history.py): a post per raid night, oldest first; those no longer needed go."""
        if not self.config.ch_history:
            return
        async with self._locks["history"]:
            wanted = {f"{n.raid}|{n.night}|{i}": card for n in self.store.history_nights()
                      for i, card in enumerate(history.cards(n, self.class_icons()))}
            for key, card in wanted.items():
                if not await self._upsert_card("history", key, self.config.ch_history, card):
                    return  # tried again at the next pass, in order
            for key in self.store.post_keys("history", ""):
                if key not in wanted:
                    await self._delete_post("history", key)

    def class_icons(self) -> dict[str, str]:
        """Every class emoji the bot has, by the class's file name."""
        icons = {key: icon for key in milestones.CLASS_COLOURS if (icon := roster.class_icon(key))}
        emojis = self.store.icon_emojis(icons.values())
        return {key: emojis[icon] for key, icon in icons.items() if icon in emojis}

    def roster_ready(self) -> bool:
        """The roster channel is posted to while it's on with a channel and milestones (whose upload
        carries the roster) are on with a guild."""
        ms = self.store.milestone_settings()
        return self.store.roster_settings().ready and ms.on and bool(ms.guild)

    async def sync_roster(self) -> bool:
        """Make the roster channel's posts match the roster: the same posts in the same order are
        edited where they changed; otherwise (the roster grew into another message or shrank, the
        channel changed, a post deleted) the bot's roster posts are deleted and all sent again in
        order, as Discord can't reorder messages. While it's off the posts are left as they are.
        Returns False if something has to be retried."""
        async with self._locks["roster"]:
            if not self.roster_ready():
                return True
            s, ms = self.store.roster_settings(), self.store.milestone_settings()
            chars = self.store.roster_characters()
            boards = roster.boards(chars, s, ms.guild or "", self.store.roster_scanned(), self.class_emojis(chars, s))
            return await self._sync_boards("roster", s.channel_id, boards)

    async def sync_forecast(self) -> bool:
        """The same for the road to max level's channel (forecast.py), while it's on with a channel
        and milestones are on with a guild."""
        async with self._locks["roster"]:
            s, ms = self.store.forecast_settings(), self.store.milestone_settings()
            if not (s.ready and ms.on and ms.guild):
                return True
            chars, rs = self.store.roster_characters(), self.store.roster_settings()
            boards = forecast.boards(chars, rs, ms.guild, self.store.roster_scanned(), self.store.level_history(),
                                     max(ms.levels), self.tz, self.class_emojis(chars, rs))
            return await self._sync_boards("road", s.channel_id, boards)

    async def _sync_boards(self, kind: str, channel_id: int, boards: list[tuple[str, roster.Board]]) -> bool:
        posts = self.store.roster_posts(kind)
        channel = self._text_channel(channel_id)
        if channel is None:
            return False
        if [p.key for p in posts] == [k for k, _ in boards] and all(p.channel_id == channel.id for p in posts):
            rebuild = False
            for post, (_, board) in zip(posts, boards):
                digest = board.digest()
                if post.digest == digest:
                    continue
                try:
                    await channel.get_partial_message(post.message_id).edit(
                        embed=board_embed(board), allowed_mentions=NO_MENTIONS)
                except discord.NotFound:
                    log.info("A %s post (%s) was deleted; posting them again", kind, post.key)
                    rebuild = True
                    break
                except discord.HTTPException as exc:
                    log.warning("Could not edit the %s post %s: %s", kind, post.key, exc)
                    return False
                self.store.save_roster_post(dataclasses.replace(post, digest=digest))
            if not rebuild:
                return True
        for post in posts:
            if not await self._delete_roster_post(post):
                return False
        for position, (key, board) in enumerate(boards):
            try:
                msg = await channel.send(embed=board_embed(board), allowed_mentions=NO_MENTIONS)
            except discord.HTTPException as exc:
                log.warning("Could not post the %s (%s): %s", kind, key, exc)
                return False
            self.store.save_roster_post(RosterPost(key, position, channel.id, msg.id, board.digest()))
        return True

    def class_emojis(self, chars: list[roster.Character], s: roster.Settings) -> dict[str, str]:
        """The class emojis the bot has for the classes listed ({'WARRIOR': '<:class_warrior:...>'})."""
        icons = {key: icon for key in roster.classes(chars, s) if (icon := roster.class_icon(key))}
        emojis = self.store.icon_emojis(icons.values())
        return {key: emojis[icon] for key, icon in icons.items() if icon in emojis}

    async def _delete_roster_post(self, post: RosterPost) -> bool:
        channel = self._text_channel(post.channel_id)
        if channel is not None:
            try:
                await channel.get_partial_message(post.message_id).delete()
            except discord.NotFound:
                pass  # deleted already
            except discord.HTTPException as exc:
                log.warning("Could not delete the roster post %s: %s", post.key, exc)
                return False
        # A channel that's gone (or the bot can no longer see) takes its posts with it.
        self.store.forget_roster_post(post.key)
        return True

    async def post_milestones(self) -> None:
        """Congratulate each milestone waiting, oldest first, while milestones are on. One that waited
        past STALE_SECONDS (the channel was missing for a week) or from before milestones were last
        turned on is dropped instead. A failed send stays waiting for the next pass."""
        s = self.store.milestone_settings()
        if not s.ready:
            return
        now = self.store.now()
        for m in self.store.pending_milestones():
            if m.at < s.since or m.at < now - milestones.STALE_SECONDS:
                self.store.milestone_posted(m, s.channel_id, 0)
                continue
            channel = self._text_channel(s.channel_id)
            if channel is None:
                return
            try:
                msg = await channel.send(view=card_layout(milestones.card(m, s.levels, self.tz)),
                                         allowed_mentions=NO_MENTIONS)
            except discord.HTTPException as exc:
                log.warning("Could not post %s's level %d: %s", m.name, m.level, exc)
                return
            self.store.milestone_posted(m, channel.id, msg.id)

    def raid_choices(self) -> list[str]:
        """The raids an officer can put an imported item under (RAIDS in .env)."""
        return list(dict.fromkeys(self.config.raids))[:24]  # a menu holds 25 options: these and "Raid not known"

    async def post_revealed(self) -> None:
        """Show the officers each epic other players' games have seen that they haven't been shown, in a
        post of its own: Import where Wowhead says where it drops, else a menu to pick its raid, and
        Not this one. Not those Wowhead places outside our raids (RAIDS). A few each pass, once Wowhead has been asked about them (look_up_items), so
        they go out with icon, link and source. A failed send stays waiting for the next pass.
        With notices on they wait on the loot page instead (page_revealed)."""
        if not self.config.loot_list:
            return
        if self.config.notices_on:
            await self.page_revealed()
            return
        if self.store.revealed_off_page():  # notices were on: back to a post each
            log.info("Newly seen epics get a post each again")
        for channel_id, message_id in self.store.revealed_grouped():
            old = self._text_channel(channel_id)
            if old is not None:
                try:
                    await old.get_partial_message(message_id).delete()
                except discord.NotFound:
                    pass
                except discord.HTTPException as exc:
                    log.warning("Could not delete the post of several newly seen epics: %s", exc)
                    continue
            self.store.reopen_revealed(message_id)
        raids, items_channel = self.raid_choices(), self.channel_mention(self.config.ch_items)
        asking = self.config.wowhead and time.monotonic() >= self._lookup_paused_until
        # Only our raids' loot is shown (RAIDS). One left out comes back if its raid is added.
        for item in self.store.revealed_set_aside():
            if revealed.wanted(self.store.revealed_state(item).raid, raids) and not self.store.is_material(item.item_id):
                self.store.bring_back_revealed(item.item_id)
        # The posts still waiting for an officer follow what's known: where Wowhead says the item
        # drops (it's asked again daily), its stats and icon, the raids on the menu.
        for item, channel_id, message_id, digest in self.store.revealed_open():
            state = self.store.revealed_state(item)
            shown = self._text_channel(channel_id)
            if shown is None:
                continue
            # Wowhead has placed it in a raid that isn't ours, or calls it an enchanting material.
            if not revealed.wanted(state.raid, raids) or self.store.is_material(item.item_id):
                try:
                    await shown.get_partial_message(message_id).delete()
                except discord.NotFound:
                    pass
                except discord.HTTPException as exc:
                    log.warning("Could not delete the post of newly seen %s: %s", item.name, exc)
                    continue
                self.store.set_aside_revealed(item.item_id)
                continue
            card = render.revealed_card(item, state, raids, items_channel)
            # One Wowhead is about to be asked about again is redrawn with the answer, not before.
            if card.digest() == digest or (asking and self.store.item_info_due(item.item_id)):
                continue
            try:
                await shown.get_partial_message(message_id).edit(
                    view=card_layout(card, item.item_id), allowed_mentions=NO_MENTIONS,
                    attachments=title_files(self._title_image(card)))
            except discord.NotFound:  # an officer deleted the post: that's an answer too
                self.store.close_revealed(message_id, "deleted", "")
                continue
            except discord.HTTPException as exc:
                log.warning("Could not edit the post of newly seen %s: %s", item.name, exc)
                continue
            self.store.set_revealed_digest(message_id, card.digest())
        waiting = self.store.revealed_waiting()
        if not waiting:
            return
        channel = self._text_channel(self.config.ch_officers)
        if channel is None:
            return
        posted = 0
        for item in waiting:
            if posted >= REVEALED_PER_PASS or (asking and self.store.item_info_due(item.item_id)):
                if posted:  # only after posting some: a lookup that keeps failing mustn't spin the poster
                    self.notify()
                return
            state = self.store.revealed_state(item)
            if not revealed.wanted(state.raid, raids) or self.store.is_material(item.item_id):
                self.store.set_aside_revealed(item.item_id)
                continue
            posted += 1
            card = render.revealed_card(item, state, raids, items_channel)
            try:
                msg = await channel.send(view=card_layout(card, item.item_id), allowed_mentions=NO_MENTIONS,
                                         files=title_files(self._title_image(card)))
            except discord.HTTPException as exc:
                log.warning("Could not post newly seen %s: %s", item.name, exc)
                return
            self.store.revealed_shown([item.item_id], channel.id, msg.id, card.digest())

    async def page_revealed(self) -> None:
        """With notices on, the epics other players' games have seen wait for the officers on the loot
        page, with no post each: the posts from before go, and new ones join the page once Wowhead has
        been asked about them. As with posts, not those Wowhead places outside our raids, nor
        enchanting materials."""
        store, raids = self.store, self.raid_choices()
        asking = self.config.wowhead and time.monotonic() >= self._lookup_paused_until

        def ours(item: revealed.Revealed) -> bool:
            return revealed.wanted(store.revealed_state(item).raid, raids) and not store.is_material(item.item_id)

        for item in store.revealed_set_aside():
            if ours(item):
                store.bring_back_revealed(item.item_id)
        gone: set[int] = set()
        for item, channel_id, message_id, _ in store.revealed_open():
            if message_id not in gone:
                shown = self._text_channel(channel_id)
                if shown is None:
                    continue
                try:
                    await shown.get_partial_message(message_id).delete()
                except discord.NotFound:
                    pass
                except discord.HTTPException as exc:
                    log.warning("Could not delete the post of newly seen %s: %s", item.name, exc)
                    continue
                gone.add(message_id)
            store.show_revealed_on_page(item.item_id)
        for item in store.revealed_on_page():
            if not ours(item):
                store.set_aside_revealed(item.item_id)
        for item in store.revealed_waiting():
            if asking and store.item_info_due(item.item_id):
                continue  # shown with its icon, stats and source, once Wowhead has been asked
            if ours(item):
                store.show_revealed_on_page(item.item_id)
            else:
                store.set_aside_revealed(item.item_id)

    # ---- notices (notices.py) ---------------------------------------------------

    async def sync_notices(self) -> bool:
        """With notices on (DISCORD_NOTICES), Discord's loot channels hold short lines that link to the
        loot page: where the list is, what waits for the officers, a night's first drops, a day's
        decisions. Brings them up to date; turned off again, they go. False if something is to retry."""
        store = self.store
        async with self._locks["notices"]:
            if not self.config.notices_on:
                ok = True
                for post in store.posts_of("notice"):
                    ok &= await self._delete_post("notice", post.key)
                if ok and store.notices_since(start=False) is not None:
                    store.end_notices()
                return ok
            wanted = notices.build(store.item_states(), [i.item_id for i in store.revealed_on_page()],
                                   store.notices_since(), self.tz, self.config.web_url)
            channels = {notices.ITEMS: self.config.ch_items, notices.OFFICERS: self.config.ch_officers}
            ok = True
            for notice in wanted:
                ok &= await self._upsert_notice(notice, channels[notice.channel])
            standing = {n.key for n in wanted}
            for post in store.posts_of("notice"):
                if post.key not in standing:  # nothing waits any more; a decision or a night was taken back
                    if await self._delete_post("notice", post.key):
                        store.set_notice_sent(post.key, None)
                    else:
                        ok = False
            return ok

    async def _upsert_notice(self, notice: notices.Notice, channel_id: int) -> bool:
        store, waiting = self.store, notice.waiting
        digest = hashlib.sha256(repr((notice.text, sorted(waiting or ()))).encode()).hexdigest()
        post = store.get_post("notice", notice.key)
        here = post is not None and post.channel_id == channel_id
        if here and post.digest == digest:
            return True
        channel = self._text_channel(channel_id)
        if channel is None:
            return False
        now = store.now()
        counted, sent_at = store.notice_sent(notice.key)
        # More is waiting than when the line was sent, and that was a while ago: said afresh, so the
        # channel shows something new. Otherwise the line is edited where it stands.
        afresh = here and waiting is not None and bool(waiting - counted) and now - sent_at >= notices.QUIET_SECONDS
        if here and not afresh:
            try:
                await channel.get_partial_message(post.message_id).edit(content=notice.text, allowed_mentions=NO_MENTIONS)
            except discord.NotFound:
                log.info("The %s notice was deleted; posting it again", notice.key)
                post = None
            except discord.HTTPException as exc:
                log.warning("Could not edit the %s notice: %s", notice.key, exc)
                return False
            else:
                store.save_post(dataclasses.replace(post, digest=digest))
                if waiting is not None:
                    store.set_notice_sent(notice.key, waiting, sent_at)
                return True
        try:
            msg = await channel.send(notice.text, allowed_mentions=NO_MENTIONS)
        except discord.HTTPException as exc:
            log.warning("Could not post the %s notice: %s", notice.key, exc)
            return False
        store.save_post(Post("notice", notice.key, channel.id, msg.id, None, digest))
        if waiting is not None:
            store.set_notice_sent(notice.key, waiting, now)
        if post is not None:  # the line it replaces, or one in a channel that isn't its any more
            await self._delete_message(post.channel_id, post.message_id)
        return True

    def _session(self) -> aiohttp.ClientSession:
        """The bot's own web session (Wowhead, Warcraft Logs), made when first needed."""
        if self._http is None:
            self._http = aiohttp.ClientSession(headers={"User-Agent": "NoctisLootBot (guild loot bot)"})
        return self._http

    async def wowhead_info(self, item_id: int) -> iteminfo.ItemInfo | None:
        """Wowhead's details for an item (kept for its posts); None when lookups are off or Wowhead isn't answering."""
        if not self.config.wowhead:
            return None
        info = await self.lookup(self._session(), item_id)
        if info is not None:
            self.store.save_item_info(item_id, info)
        return info

    async def plan_import(self, parsed: importer.Parsed) -> ImportPlan:
        """/loot import's preview: names and qualities from Wowhead (or the CSV), what's new, what isn't known."""
        plan = ImportPlan(origin=parsed.origin, unread=parsed.unread)
        for f in parsed.items:
            state = self.store.item_state(f.item_id)
            if state is not None:
                plan.known.append((f.item_id, state.name, f.source, None))
                continue
            info = await self.wowhead_info(f.item_id)
            if info is None and self.config.wowhead:
                plan.wowhead_down = True
            name = (info.name if info and info.found else None) or f.name
            if name:
                plan.new.append((f.item_id, name, f.source, info.quality if info else None))
            else:
                plan.unknown.append(f.item_id)
        return plan

    async def link_report(self, link: str, by: str) -> tuple[warcraftlogs.Report, list[tuple[str, str]]]:
        """/loot wcl: fetch a Warcraft Logs report and keep it. Returns it and the #loot-log posts
        (raid, night) that now link to it; they're edited by the poster."""
        parsed = warcraftlogs.parse_link(link)
        if parsed is None:
            raise UserError("That isn't a Warcraft Logs report link; they look like "
                            "https://classic.warcraftlogs.com/reports/AbCd1234EfGh5678.")
        if self.wcl is None:
            raise UserError("Warcraft Logs isn't set up: add WCL_CLIENT_ID and WCL_CLIENT_SECRET to the bot's .env.")
        try:
            report = await self.wcl.report(self._session(), *parsed)
        except warcraftlogs.WclError as exc:
            raise UserError(str(exc)) from exc
        linked = self.store.save_report(report, by)
        self.notify()
        return report, linked

    async def look_up_items(self) -> None:
        """Icons, slots and links from Wowhead for the items about to be posted, and the icons as
        the bot's emojis for list lines. Done before posting, so the posts go out with them."""
        if not self.config.wowhead or time.monotonic() < self._lookup_paused_until:
            return
        for item_id in self.store.items_to_look_up():
            info = await self.lookup(self._session(), item_id)
            if info is None:  # Wowhead or the network is down
                self._lookup_paused_until = time.monotonic() + LOOKUP_PAUSE_SECONDS
                return
            self.store.save_item_info(item_id, info)
        for icon in self.store.icons_without_image():
            image = await self.fetch_icon(self._session(), icon)
            if image is None:
                self._lookup_paused_until = time.monotonic() + LOOKUP_PAUSE_SECONDS
                return
            self.store.save_icon_image(icon, image)
        for icon in self.store.icons_without_emoji():
            if icon not in self._emoji_failed:
                emoji = await self._icon_emoji(icon)
                if emoji:
                    self.store.save_icon_emoji(icon, emoji)
                else:
                    self._emoji_failed.add(icon)  # not again until a restart
        await self._look_up_class_icons()

    async def _look_up_class_icons(self) -> None:
        """The pictures of the classes the roster lists, as the bot's emojis for its headings. The
        roster never waits for them: a heading goes without until its emoji is made, and the roster
        is edited then (save_icon_emoji marks it). Only the game's classes are asked for."""
        if not self.roster_ready():
            return
        chars = self.store.roster_characters()
        icons = [icon for key in roster.classes(chars, self.store.roster_settings()) if (icon := roster.class_icon(key))]
        have = self.store.icon_emojis(icons)
        for icon in icons:
            if icon in have or icon in self._emoji_failed:
                continue
            if self.store.icon_image(icon) is None:
                image = await self.fetch_icon(self._session(), icon)
                if image is None:
                    self._lookup_paused_until = time.monotonic() + LOOKUP_PAUSE_SECONDS
                    return
                self.store.save_icon_image(icon, image)
            emoji = await self._icon_emoji(icon, roster.emoji_name(icon))
            if emoji:
                self.store.save_icon_emoji(icon, emoji)
            else:
                self._emoji_failed.add(icon)  # not again until a restart

    async def _icon_emoji(self, icon: str, name: str | None = None) -> str | None:
        """The bot's own (application) emoji for an icon, uploading it the first time."""
        name = (name or icon)[:32]
        try:
            if self._app_emojis is None:
                self._app_emojis = {e.name: str(e) for e in await self.fetch_application_emojis()}
            if name not in self._app_emojis:
                image = self.store.icon_image(icon)
                if image is None:
                    return None
                self._app_emojis[name] = str(await self.create_application_emoji(name=name, image=image))
        except discord.HTTPException as exc:
            log.warning("Could not make an emoji for %s: %s", icon, exc)
            return None
        return self._app_emojis[name]

    def _text_channel(self, channel_id: int) -> discord.TextChannel | None:
        ch = self.get_channel(channel_id)
        if not isinstance(ch, discord.TextChannel):
            # Once per channel, not once per post: a wrong ID would otherwise flood the log.
            if channel_id not in self._missing_channels:
                log.warning("Channel %s not found (or not a text channel): check .env and the bot's access",
                            channel_id)
                self._missing_channels.add(channel_id)
            return None
        self._missing_channels.discard(channel_id)
        return ch

    def channel_mention(self, channel_id: int) -> str:
        return f"<#{channel_id}>"

    def item_links(self, item_id: int) -> str:
        """Where to look at an item: the loot page with notices on, else its two posts."""
        if self.config.notices_on:
            return notices.link(self.config.web_url, f"#item={item_id}")
        return " · ".join(u for u in (self.jump_url("officer", str(item_id)),
                                      self.jump_url("items", str(item_id))) if u)

    def jump_url(self, kind: str, key: str) -> str | None:
        post = self.store.get_post(kind, key)
        if post is None:
            return None
        return f"https://discord.com/channels/{self.config.guild_id}/{post.channel_id}/{post.message_id}"

    async def sync_item(self, item_id: int) -> bool:
        """Bring an item's two posts up to date. Returns False if something has to be retried."""
        if not self.config.loot_list:
            return True  # no channels for it; posts from before are left alone
        async with self._locks[f"item:{item_id}"]:
            if self.config.notices_on:
                # The list is on the loot page: an item has no posts of its own, and those from before go.
                gone = await self._delete_post("officer", str(item_id))
                return await self._delete_post("items", str(item_id)) and gone
            state = self.store.item_state(item_id)
            if state is None:
                return True
            officer = render.officer_card(state, self.tz, self.channel_mention(self.config.ch_items))
            ok = await self._upsert_card("officer", str(item_id), self.config.ch_officers, officer, item_id)
            ok &= await self._upsert_card("items", str(item_id), self.config.ch_items,
                                          render.items_card(state, self.tz), item_id)
            return ok

    async def drop_materials(self) -> None:
        """Enchanting materials that got on the list from a game's loot chat (someone disenchanted a
        drop) are taken off again, before they're posted where Wowhead was asked in time."""
        for item_id in self.store.materials_listed():
            state = self.store.item_state(item_id)
            if await self.remove_item(item_id, "the bot: an enchanting material", material=True):
                log.info("%s (%s) is an enchanting material: taken off the list", state.name if state else "?", item_id)

    async def remove_item(self, item_id: int, by: str | None = None, *, material: bool = False,
                          not_loot: bool = False) -> bool:
        """Take an item off the list (/loot remove): its two posts are deleted, then it's forgotten.
        False, with nothing forgotten, if a post couldn't be deleted or the item can't be removed.
        `material`: an enchanting material, which goes even if a game took it for a drop.
        `not_loot`: an officer says it drops but isn't loot: it goes unless one was handed out, and
        the game's uploads leave it off from then on."""
        async with self._locks[f"item:{item_id}"]:
            store = self.store
            if not store.item_exists(item_id) or (store.was_awarded(item_id) if not_loot
                                                  else store.has_dropped(item_id) and not material):
                return False
            for post in self.store.item_posts(item_id):
                channel = self._text_channel(post.channel_id)
                if channel is None:
                    continue
                try:
                    await channel.get_partial_message(post.message_id).delete()
                except discord.NotFound:
                    pass  # deleted by hand already
                except discord.HTTPException as exc:
                    log.warning("Could not delete the %s post for %s: %s", post.kind, item_id, exc)
                    return False
            return store.remove_item(item_id, by, material=material, not_loot=not_loot)

    async def _upsert_card(self, kind: str, key: str, channel_id: int, card: render.Card,
                           item_id: int | None = None) -> bool:
        # No thread per post (they were dropped 2026-10-28 as clutter): officers start one with
        # Discord's own Create Thread when an item needs discussing.
        digest = card.digest()
        post = self.store.get_post(kind, key)
        if post and post.channel_id == channel_id and post.digest == digest:
            return True
        channel = self._text_channel(channel_id)
        if channel is None:
            return False
        view = card_layout(card, item_id)
        title_png = self._title_image(card)
        if post and post.channel_id == channel_id:
            message = channel.get_partial_message(post.message_id)
            try:
                # An item's attachments replace the post's: the drawn title, or none. Other posts have no
                # pictures, and naming attachments at all, even none, needs the Attach Files permission.
                files = {} if item_id is None else {"attachments": title_files(title_png)}
                await message.edit(content=None, embed=None, view=view, allowed_mentions=NO_MENTIONS, **files)
                self.store.save_post(dataclasses.replace(post, digest=digest))
                return True
            except discord.NotFound:
                log.info("The %s post for %s was deleted; posting it again", kind, key)
            except discord.HTTPException as exc:
                if exc.status != 400:
                    log.warning("Could not edit the %s post for %s: %s", kind, key, exc)
                    return False
                # A post from before the layout redesign that Discord won't convert: replace it.
                log.info("Replacing the %s post for %s (old format): %s", kind, key, exc)
                try:
                    await message.delete()
                except discord.HTTPException:
                    pass
        try:
            msg = await channel.send(view=view, allowed_mentions=NO_MENTIONS, files=title_files(title_png))
        except discord.HTTPException as exc:
            log.warning("Could not post %s %s: %s", kind, key, exc)
            return False
        self.store.save_post(Post(kind, key, channel.id, msg.id, None, digest))
        return True

    def _title_image(self, card: render.Card) -> bytes | None:
        """The card's title drawn in the item's quality colour, when the card asks for one."""
        if card.title_colour is None:
            return None
        icon = self.store.icon_image(card.icon) if card.icon else None
        return titleimage.render(card.title, card.title_colour, icon)

    async def sync_log_group(self, inst: str, night: str) -> bool:
        """One #loot-log post per raid and night, edited as more awards arrive (split if it gets long).
        Awards taken back in game can shorten it: parts no longer needed are deleted, and every part
        once the night has no awards left."""
        if not self.config.loot_list:
            return True
        async with self._locks[f"log:{inst}|{night}"]:
            group = self.store.log_group(inst, night)
            parts = render.log_cards(group) if group.awards else []
            for i, card in enumerate(parts):
                if not await self._upsert_card("log", f"{inst}|{night}|{i}", self.config.ch_log, card):
                    return False
            # Every stored part past the last one needed, gaps and all (an earlier pass may have
            # deleted some before one failed); a failure leaves the group to try again.
            prefix, ok = f"{inst}|{night}|", True
            for key in self.store.post_keys("log", prefix):
                part = key[len(prefix):]
                if part.isdigit() and int(part) >= len(parts):
                    ok &= await self._delete_post("log", key)
            return ok

    async def _delete_post(self, kind: str, key: str) -> bool:
        post = self.store.get_post(kind, key)
        if post is None:
            return True
        channel = self._text_channel(post.channel_id)
        if channel is None:
            return False
        try:
            await channel.get_partial_message(post.message_id).delete()
        except discord.NotFound:
            pass  # someone deleted it already
        except discord.HTTPException as exc:
            log.warning("Could not delete the %s post for %s: %s", kind, key, exc)
            return False
        self.store.forget_post(kind, key)
        return True

    async def post_priorities(self, day: str, raid: str | None) -> int:
        channel = self._text_channel(self.config.ch_priorities)
        if channel is None:
            raise UserError("I can't find the #loot-priorities channel: check CHANNEL_LOOT_PRIORITIES in .env.")
        parts = render.priorities_cards(self.store.item_states(), day, raid,
                                        self.channel_mention(self.config.ch_items))
        for card in parts:
            await channel.send(view=card_layout(card), allowed_mentions=NO_MENTIONS)
        return len(parts)

    # ---- errors ------------------------------------------------------------

    async def _on_app_error(self, interaction: discord.Interaction, error: app_commands.AppCommandError) -> None:
        original = getattr(error, "original", error)
        if isinstance(original, NotOfficer):
            msg = "That's for officers."
        elif isinstance(original, UserError):
            msg = str(original)
        elif isinstance(original, app_commands.CheckFailure):
            msg = "You can't use that here."
        else:
            name = interaction.command.qualified_name if interaction.command else "?"
            log.error("Error in /%s: %s", name, "".join(traceback.format_exception(original)))
            msg = "Something went wrong; it's in the bot's log."
        await reply(interaction, msg, ephemeral=True)


def title_files(png: bytes | None) -> list[discord.File]:
    """A fresh File each time: discord.py reads one only once."""
    return [discord.File(io.BytesIO(png), filename=titleimage.FILENAME)] if png else []


async def reply(interaction: discord.Interaction, content: str | None = None, *, embed: discord.Embed | None = None,
                ephemeral: bool = False) -> None:
    kwargs: dict = {"ephemeral": ephemeral, "allowed_mentions": NO_MENTIONS}
    if content is not None:
        kwargs["content"] = content
    if embed is not None:
        kwargs["embed"] = embed
    try:
        if interaction.response.is_done():
            await interaction.followup.send(**kwargs)
        else:
            await interaction.response.send_message(**kwargs)
    except discord.HTTPException as exc:
        log.warning("Reply failed: %s", exc)
