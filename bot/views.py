"""Buttons and the priority form. Thin: each one calls the store, has the posts refreshed, and replies.

The buttons are DynamicItems whose custom IDs carry the item ID, so they keep working on every
old post after a restart without the bot remembering any views.
"""
from __future__ import annotations

import logging
import re
from typing import TYPE_CHECKING

import discord

from . import importer, render, roster, titleimage
from .checks import is_officer
from .model import Post
from .rules import COUNCIL

if TYPE_CHECKING:
    from .client import LootBot

log = logging.getLogger("noctis.views")

STYLES = {"success": discord.ButtonStyle.success, "secondary": discord.ButtonStyle.secondary,
          "primary": discord.ButtonStyle.primary}


async def _officers_only(interaction: discord.Interaction) -> bool:
    bot: LootBot = interaction.client  # type: ignore[assignment]
    if is_officer(interaction.user, bot.config.officer_role_id):
        return True
    await interaction.response.send_message("Only officers can do that. Raiders can suggest council items in "
                                            f"<#{bot.config.ch_items}>.", ephemeral=True)
    return False


class VoteButton(discord.ui.DynamicItem[discord.ui.Button], template=r"nlc:vote:(?P<choice>council|roll):(?P<item>\d+)"):
    def __init__(self, item_id: int, choice: str, label: str | None = None, style: str = "secondary"):
        super().__init__(discord.ui.Button(label=label or choice.title(), style=STYLES[style],
                                           custom_id=f"nlc:vote:{choice}:{item_id}"))
        self.item_id = item_id
        self.choice = choice

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Button, match: re.Match[str], /):
        return cls(int(match["item"]), match["choice"])

    async def interaction_check(self, interaction: discord.Interaction) -> bool:
        return await _officers_only(interaction)

    async def callback(self, interaction: discord.Interaction) -> None:
        bot: LootBot = interaction.client  # type: ignore[assignment]
        await interaction.response.defer(ephemeral=True, thinking=True)
        if not bot.store.item_exists(self.item_id):
            await interaction.followup.send("That item isn't on the list any more.", ephemeral=True)
            return
        user = interaction.user
        t = bot.store.cast_vote(self.item_id, user.id, user.display_name, self.choice)
        await bot.sync_item(self.item_id)
        text = f"Your vote: **{self.choice.title()}**. Council {len(t.council)} · Roll {len(t.roll)}."
        if t.decided:
            text += f" Decided: {render.handling_name(t.decided)}."
        await interaction.followup.send(text, ephemeral=True)


class PriorityModal(discord.ui.Modal):
    def __init__(self, item_id: int, name: str, current: str | None):
        super().__init__(title=f"Priority for {name}"[:45])
        self.item_id = item_id
        self.text = discord.ui.TextInput(
            label="Priority (leave empty to clear it)", default=current, required=False, max_length=100,
            placeholder="e.g. Warlock priority. Shown in #loot-items, #loot-priorities and in game")
        self.add_item(self.text)

    async def on_submit(self, interaction: discord.Interaction) -> None:
        bot: LootBot = interaction.client  # type: ignore[assignment]
        await interaction.response.defer(ephemeral=True, thinking=True)
        bot.store.set_priority(self.item_id, self.text.value, interaction.user.display_name)
        await bot.sync_item(self.item_id)
        value = self.text.value.strip()
        await interaction.followup.send(f"Priority set: **{render.md(value)}**." if value else "Priority cleared.",
                                        ephemeral=True)


class PriorityButton(discord.ui.DynamicItem[discord.ui.Button], template=r"nlc:prio:(?P<item>\d+)"):
    def __init__(self, item_id: int, label: str = "Set priority", style: str = "secondary"):
        super().__init__(discord.ui.Button(label=label, style=STYLES[style], custom_id=f"nlc:prio:{item_id}"))
        self.item_id = item_id

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Button, match: re.Match[str], /):
        return cls(int(match["item"]))

    async def interaction_check(self, interaction: discord.Interaction) -> bool:
        return await _officers_only(interaction)

    async def callback(self, interaction: discord.Interaction) -> None:
        bot: LootBot = interaction.client  # type: ignore[assignment]
        state = bot.store.item_state(self.item_id)
        if state is None:
            await interaction.response.send_message("That item isn't on the list any more.", ephemeral=True)
            return
        await interaction.response.send_modal(PriorityModal(self.item_id, state.name, state.priority))


class SuggestButton(discord.ui.DynamicItem[discord.ui.Button], template=r"nlc:suggest:(?P<item>\d+)"):
    def __init__(self, item_id: int, label: str = "Suggest for council", style: str = "primary"):
        super().__init__(discord.ui.Button(label=label, style=STYLES[style], custom_id=f"nlc:suggest:{item_id}"))
        self.item_id = item_id

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Button, match: re.Match[str], /):
        return cls(int(match["item"]))

    async def callback(self, interaction: discord.Interaction) -> None:
        bot: LootBot = interaction.client  # type: ignore[assignment]
        await interaction.response.defer(ephemeral=True, thinking=True)
        state = bot.store.item_state(self.item_id)
        if state is None:
            await interaction.followup.send("That item isn't on the list any more.", ephemeral=True)
            return
        if state.handling == COUNCIL:
            await interaction.followup.send("It's already a council item.", ephemeral=True)
            return
        on, count = bot.store.toggle_suggestion(self.item_id, interaction.user.id, interaction.user.display_name)
        await bot.sync_item(self.item_id)
        await interaction.followup.send(render.suggestion_reply(on, count), ephemeral=True)


async def _revealed_item(interaction: discord.Interaction):
    """The item the pressed post offers (revealed.py), or None after telling the officer why not."""
    bot: LootBot = interaction.client  # type: ignore[assignment]
    items = bot.store.revealed_on(interaction.message.id) if interaction.message else []
    if len(items) != 1:
        await interaction.response.send_message(
            "That post is being replaced by one per item." if items else "I no longer know what that post offered.",
            ephemeral=True)
        return None
    return items[0]


async def _drop_post(interaction: discord.Interaction) -> None:
    try:
        await interaction.message.delete()  # type: ignore[union-attr]
    except discord.HTTPException as exc:
        log.warning("Could not delete an answered post of a newly seen epic: %s", exc)


async def _import_revealed(interaction: discord.Interaction, raid: str | None) -> None:
    """Put the pressed post's item on the list (under `raid` when an officer picked one; otherwise
    its source is Wowhead's, if it has one) and turn the post into the item's vote."""
    bot: LootBot = interaction.client  # type: ignore[assignment]
    item = await _revealed_item(interaction)
    if item is None:
        return
    message, by = interaction.message, interaction.user.display_name
    if not bot.store.close_revealed(message.id, "imported", by):
        await interaction.response.send_message("Another officer has answered that one already.", ephemeral=True)
        return
    await interaction.response.defer(ephemeral=True, thinking=True)
    name = render.md(item.name)
    if bot.store.item_exists(item.item_id):  # put on the list another way since it was shown
        await _drop_post(interaction)
        await interaction.followup.send(f"**{name}** is on the list already.", ephemeral=True)
        return
    bot.store.import_items([(item.item_id, item.name, raid, item.quality)], importer.REVEALED, by=by)
    # This post becomes the item's officers' post: the poster edits it into the vote.
    bot.store.save_post(Post("officer", str(item.item_id), message.channel.id, message.id, None, ""))
    await bot.sync_item(item.item_id)
    bot.notify()
    where = bot.store.item_state(item.item_id).source_text
    await interaction.followup.send(
        f"**{name}** is on the list{f' under {render.md(where)}' if where else ''}: this post is now its vote, "
        f"and it's in {bot.channel_mention(bot.config.ch_items)}.", ephemeral=True)


class RevealedRaid(discord.ui.DynamicItem[discord.ui.Select], template=r"nlc:revealed:raid"):
    """The raid menu under a post of an epic other players' games have seen, when Wowhead doesn't
    say where it drops: picking a raid (or "Raid not known") puts the item on the list under it."""

    def __init__(self, placeholder: str = "Import", options: tuple[tuple[str, str], ...] = (("Raid not known", "?"),)):
        super().__init__(discord.ui.Select(
            custom_id="nlc:revealed:raid", placeholder=placeholder[:150], min_values=1, max_values=1,
            options=[discord.SelectOption(label=label[:100], value=value[:100]) for label, value in options[:25]]))

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Select, match: re.Match[str], /):
        return cls()

    async def interaction_check(self, interaction: discord.Interaction) -> bool:
        return await _officers_only(interaction)

    async def callback(self, interaction: discord.Interaction) -> None:
        bot: LootBot = interaction.client  # type: ignore[assignment]
        picked = ((interaction.data or {}).get("values") or [""])[0]
        if picked != render.RAID_UNKNOWN and picked not in bot.raid_choices():
            await interaction.response.send_message("I don't know that raid any more. Pick again.", ephemeral=True)
            return
        await _import_revealed(interaction, None if picked == render.RAID_UNKNOWN else picked)


class RevealedButton(discord.ui.DynamicItem[discord.ui.Button], template=r"nlc:revealed:(?P<action>import|skip)"):
    """Under a post of an epic other players' games have seen: Import (shown when Wowhead says where
    it drops) puts it on the list; Not this one leaves it off, and the post goes."""

    def __init__(self, action: str = "skip", label: str | None = None, style: str = "secondary"):
        super().__init__(discord.ui.Button(label=label or ("Import" if action == "import" else "Not this one"),
                                           style=STYLES[style], custom_id=f"nlc:revealed:{action}"))
        self.action = action

    @classmethod
    async def from_custom_id(cls, interaction: discord.Interaction, item: discord.ui.Button, match: re.Match[str], /):
        return cls(match["action"])

    async def interaction_check(self, interaction: discord.Interaction) -> bool:
        return await _officers_only(interaction)

    async def callback(self, interaction: discord.Interaction) -> None:
        bot: LootBot = interaction.client  # type: ignore[assignment]
        if self.action == "import":
            await _import_revealed(interaction, None)
            return
        item = await _revealed_item(interaction)
        if item is None:
            return
        if not bot.store.close_revealed(interaction.message.id, "skipped", interaction.user.display_name):
            await interaction.response.send_message("Another officer has answered that one already.", ephemeral=True)
            return
        await interaction.response.send_message(
            f"**{render.md(item.name)}** stays off the list. `/loot import text:{item.item_id}` adds it after all.",
            ephemeral=True)
        await _drop_post(interaction)


DYNAMIC_ITEMS = (VoteButton, PriorityButton, SuggestButton, RevealedButton, RevealedRaid)


def card_button(b: render.Button, item_id: int) -> discord.ui.Item:
    if b.action in ("revealed_import", "revealed_skip"):
        return RevealedButton(b.action.removeprefix("revealed_"), b.label, b.style)
    if b.action in ("council", "roll"):
        return VoteButton(item_id, b.action, b.label, b.style)
    if b.action == "priority":
        return PriorityButton(item_id, b.label, b.style)
    return SuggestButton(item_id, b.label, b.style)


def card_layout(card: render.Card, item_id: int | None = None) -> discord.ui.LayoutView:
    """The card as a Discord layout message: a container in the card's colour holding the heading
    (and an item's stats, quoted), a divider, the body, a little space and the footer; the menu and
    the buttons in rows under the container, as in the mockups."""
    view = discord.ui.LayoutView(timeout=None)
    head, footer = card.head(), render.small(card.footer)
    box = discord.ui.Container(accent_colour=card.colour)
    if card.title_colour is None:
        box.add_item(discord.ui.TextDisplay(head))
    else:
        # The title is the drawn picture uploaded with the post (client.title_files).
        kicker, _, sub = card.head_parts()
        if kicker:
            box.add_item(discord.ui.TextDisplay(kicker))
        box.add_item(discord.ui.MediaGallery(
            discord.MediaGalleryItem(f"attachment://{titleimage.FILENAME}", description=card.title,
                                     spoiler=card.spoiler)))
        if sub:
            box.add_item(discord.ui.TextDisplay(sub))
    stats = card.stats_text()
    if stats:
        box.add_item(discord.ui.TextDisplay(stats))
    if card.body or footer and not card.sections:
        box.add_item(discord.ui.Separator())
    if card.body:
        box.add_item(discord.ui.TextDisplay(card.body[: 4000 - len(head) - len(stats) - len(footer)]))
    for section in card.sections:
        box.add_item(discord.ui.Separator())
        box.add_item(discord.ui.TextDisplay(section))
    if footer and card.sections:
        box.add_item(discord.ui.Separator())
        box.add_item(discord.ui.TextDisplay(footer))
    elif footer:
        if card.body:  # space, no line: the footer's grey facts apart from the body's grey details
            box.add_item(discord.ui.Separator(visible=False))
        box.add_item(discord.ui.TextDisplay(footer))
    view.add_item(box)
    if card.menu and item_id is not None:
        view.add_item(discord.ui.ActionRow(RevealedRaid(card.menu.placeholder, card.menu.options)))
    if card.buttons and item_id is not None:
        view.add_item(discord.ui.ActionRow(*(card_button(b, item_id) for b in card.buttons)))
    return view


def board_embed(board: roster.Board) -> discord.Embed:
    """A roster board as a classic embed (not a layout: inline fields give Raid-Helper's columns)."""
    embed = discord.Embed(title=board.title or None, description=board.description or None, colour=board.colour)
    for name, value, inline in board.fields:
        embed.add_field(name=name, value=value, inline=inline)
    return embed
