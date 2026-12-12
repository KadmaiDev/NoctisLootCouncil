"""Discord once the list lives on the loot page (DISCORD_NOTICES): short lines that say something
happened and link to the page, in place of a post per item.

Pure: `build` says which notices should stand, from the bot's state; the client (sync_notices) sends,
edits and deletes posts until they do. Where raiders read, nothing names an item that hasn't dropped
for us.
"""
from __future__ import annotations

import datetime as dt
from dataclasses import dataclass
from zoneinfo import ZoneInfo

from . import rules
from .model import ItemState
from .render import handling_name, md, plural, small, with_emoji

ITEMS, OFFICERS = "items", "officers"  # the channel a notice goes in
LIMIT = 1900                           # a message holds 2000 characters
# A to-do line that has grown is sent afresh, so the channel shows something new, unless it was sent
# this recently: what arrives in the meantime is the same batch, and the line is edited where it is.
QUIET_SECONDS = 3600


@dataclass(frozen=True)
class Notice:
    key: str
    channel: str
    text: str
    # A to-do line (things waiting for the officers) counts these: one post that follows them, gone
    # when none are left. None: news, which stays where it was posted.
    waiting: frozenset[int] | None = None


def link(url: str, where: str = "") -> str:
    """The page's address, in the form Discord doesn't draw a preview for."""
    return f"<{url}/loot/{where}>"


def _item(state: ItemState, url: str) -> str:
    name = md(state.name).replace("[", "\\[").replace("]", "\\]")
    return with_emoji(state.emoji, f"[{name}]({link(url, f'#item={state.id}')})")


def _fit(head: str, lines: list[str], tail: str = "") -> str:
    """The heading, as many of the lines as a message holds, and the last line."""
    out, used = [head], len(head) + len(tail) + 40
    for i, line in enumerate(lines):
        if used + len(line) + 1 > LIMIT:
            out.append(f"and {len(lines) - i} more")
            break
        out.append(line)
        used += len(line) + 1
    return "\n".join(out + [tail] if tail else out)


def page(url: str) -> str:
    """The line that stays in #loot-items: where the list is now."""
    return (f"**The loot list is on the loot page:** {link(url)}\n"
            "Every item with its stats, filters for raid, boss, slot and class, and Suggest for council. "
            "Sign in with Discord. Items that haven't dropped for us stay hidden there until you ask to see them.")


def to_vote(waiting: frozenset[int], url: str) -> str:
    n = len(waiting)
    return (f"**{plural(n, 'item')}** {'has' if n == 1 else 'have'} no decision yet. "
            f"Vote on the loot page: {link(url, '#vote')}")


def newly_seen(waiting: frozenset[int], url: str) -> str:
    n = len(waiting)
    return (f"**{plural(n, 'epic')} seen by other players** {'is' if n == 1 else 'are'} waiting to go on "
            f"the list or be dismissed: {link(url, '#seen')}")


def first_drops(raid: str, night: dt.date, found: list[ItemState], url: str) -> str:
    where = f"{md(raid)}, " if raid else ""
    return _fit(f"**Dropped for the first time · {where}{rules.short_day_label(night)}**",
                [_item(s, url) for s in sorted(found, key=lambda s: (s.name, s.id))],
                small("Think one should go to the council? Suggest it on the loot page."))


def decided(day: dt.date, items: list[ItemState], url: str) -> str:
    """A day's decisions. Those that haven't dropped for us are only counted."""
    items = sorted(items, key=lambda s: (s.name, s.id))
    lines = [f"{_item(s, url)} · {handling_name(s.decision or '')}" for s in items if s.dropped]
    hidden = len(items) - len(lines)
    if hidden:
        lines.append(f"{'and ' if lines else ''}{plural(hidden, 'item')} that "
                     f"{'has' if hidden == 1 else 'have'}n't dropped for us yet")
    return _fit(f"**Decided by the officers · {rules.short_day_label(day)}**", lines,
                small(f"The whole list is on the loot page: {link(url)}"))


def build(states: list[ItemState], seen: list[int], since: int, tz: ZoneInfo, url: str) -> list[Notice]:
    """The notices that should stand. `seen`: the epics seen by other players that wait for an officer
    on the page. `since`: when notices began; drops and decisions from before aren't news."""
    out = [Notice("page", ITEMS, page(url))]
    undecided = frozenset(s.id for s in states if s.handling is None)
    if undecided:
        out.append(Notice("vote", OFFICERS, to_vote(undecided, url), undecided))
    if seen:
        out.append(Notice("seen", OFFICERS, newly_seen(frozenset(seen), url), frozenset(seen)))
    nights: dict[tuple[dt.date, str], list[ItemState]] = {}
    days: dict[dt.date, list[ItemState]] = {}
    for s in states:
        if s.first_drop_at is not None and s.first_drop_at >= since:
            nights.setdefault((rules.night_of(s.first_drop_at, tz), s.raid or ""), []).append(s)
        if s.decision and s.decided_at is not None and s.decided_at >= since:
            days.setdefault(dt.datetime.fromtimestamp(s.decided_at, tz).date(), []).append(s)
    for (night, raid), found in sorted(nights.items()):
        out.append(Notice(f"drops|{night.isoformat()}|{raid}", ITEMS, first_drops(raid, night, found, url)))
    for day, items in sorted(days.items()):
        out.append(Notice(f"decided|{day.isoformat()}", ITEMS, decided(day, items, url)))
    return out
