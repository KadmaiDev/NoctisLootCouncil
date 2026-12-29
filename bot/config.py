import os
import pathlib
from dataclasses import dataclass

from dotenv import load_dotenv

ROOT = pathlib.Path(__file__).resolve().parent.parent


@dataclass(frozen=True)
class Config:
    token: str
    guild_id: int
    officer_role_id: int
    ch_officers: int
    ch_items: int
    ch_priorities: int
    ch_log: int
    api_host: str
    api_port: int
    votes_to_decide: int
    db_path: pathlib.Path
    timezone: str
    wowhead: bool = True  # look items up on Wowhead for icons and links (iteminfo.py)
    wcl_client_id: str = ""  # Warcraft Logs API client, for /loot wcl (warcraftlogs.py)
    wcl_client_secret: str = ""
    release_check: bool = True  # ask GitHub for the newest companion app, for its update notice (releases.py)
    revealed_watch: bool = False  # read a fan site for epics other players' games have seen (revealed.py)
    # The raids an item seen by other players can be put under when an officer imports it.
    raids: tuple[str, ...] = ("Barrow Deeps", "Hyjal Summit", "Onyxia's Lair")
    ch_raid_logs: int = 0  # where officers post logs for the raid check (cogs/raidcheck.py)
    # Personal raid summaries (summaries.py): "" off, "owner" only the bot's owner may join, "on" anyone.
    raid_summaries: str = ""
    ch_raid_links: int = 0  # another channel where logs get linked: read, never written in
    ch_progress: int = 0  # the raid progress post (cogs/progress.py); reads the logs linked in the two channels above
    ch_history: int = 0  # who got what, a post per raid night (history.py)
    owner_id: int = 0  # who hears about bosses and specs the summaries don't know (0: the Discord application's owner)
    # The loot page (web.py, auth.py): on once it has its public address and the application's client secret.
    web_url: str = ""                  # e.g. https://loot.example.org, as people type it
    client_secret: str = ""            # the Discord application's, for "Sign in with Discord"
    viewer_role_ids: tuple[int, ...] = ()  # who may open the page besides the officers
    # Discord says something happened and links to the page, instead of a post per item (notices.py).
    notices: bool = False

    @property
    def loot_list(self) -> bool:
        """The list the officers vote on, and #loot-log. A guild that wants neither (the raid check and the
        loot history alone, say) leaves all four loot channels blank."""
        return bool(self.ch_officers or self.ch_items or self.ch_priorities or self.ch_log)

    @property
    def page_on(self) -> bool:
        return bool(self.web_url and self.client_secret)

    @property
    def notices_on(self) -> bool:
        """Only with the page: without it the posts are the list."""
        return self.notices and self.page_on


def _int(name: str, default: int = 0) -> int:
    raw = os.getenv(name, "").strip()
    if not raw:
        return default
    if not raw.isdigit():
        raise SystemExit(f"{name} in .env must be a number (got {raw!r}).")
    return int(raw)


def _ids(name: str) -> tuple[int, ...]:
    parts = [p.strip() for p in os.getenv(name, "").split(",") if p.strip()]
    if not all(p.isdigit() for p in parts):
        raise SystemExit(f"{name} in .env must be role IDs separated by commas.")
    return tuple(int(p) for p in parts)


def load(require_discord: bool = True) -> Config:
    """Read .env. With require_discord=False (API-only mode, token commands) the Discord settings may be blank."""
    load_dotenv(ROOT / ".env")
    cfg = Config(
        token=os.getenv("DISCORD_TOKEN", "").strip(),
        guild_id=_int("GUILD_ID"),
        officer_role_id=_int("OFFICER_ROLE_ID"),
        ch_officers=_int("CHANNEL_LOOT_OFFICERS"),
        ch_items=_int("CHANNEL_LOOT_ITEMS"),
        ch_priorities=_int("CHANNEL_LOOT_PRIORITIES"),
        ch_log=_int("CHANNEL_LOOT_LOG"),
        api_host=os.getenv("API_HOST", "127.0.0.1").strip() or "127.0.0.1",
        api_port=_int("API_PORT", 8080),
        votes_to_decide=max(1, _int("VOTES_TO_DECIDE", 3)),
        db_path=ROOT / os.getenv("DB_PATH", "data/noctis-loot.db").strip(),
        timezone=os.getenv("TIMEZONE", "Europe/London").strip() or "Europe/London",
        wowhead=os.getenv("WOWHEAD_LOOKUP", "1").strip().lower() not in ("0", "no", "off", "false"),
        wcl_client_id=os.getenv("WCL_CLIENT_ID", "").strip(),
        wcl_client_secret=os.getenv("WCL_CLIENT_SECRET", "").strip(),
        release_check=os.getenv("RELEASE_CHECK", "1").strip().lower() not in ("0", "no", "off", "false"),
        revealed_watch=os.getenv("REVEALED_WATCH", "0").strip().lower() in ("1", "yes", "on", "true"),
        raids=tuple(r.strip()[:100] for r in os.getenv("RAIDS", "").split(",") if r.strip()) or Config.raids,
        ch_raid_logs=_int("CHANNEL_RAID_LOGS"),
        raid_summaries=os.getenv("RAID_SUMMARIES", "").strip().lower(),
        ch_raid_links=_int("CHANNEL_RAID_LINKS"),
        ch_progress=_int("CHANNEL_RAID_PROGRESS"),
        ch_history=_int("CHANNEL_LOOT_HISTORY"),
        owner_id=_int("OWNER_ID"),
        web_url=os.getenv("WEB_URL", "").strip().rstrip("/"),
        client_secret=os.getenv("DISCORD_CLIENT_SECRET", "").strip(),
        viewer_role_ids=_ids("VIEWER_ROLE_IDS"),
        notices=os.getenv("DISCORD_NOTICES", "0").strip().lower() in ("1", "yes", "on", "true"),
    )
    if cfg.raid_summaries not in ("", "owner", "on"):
        raise SystemExit("RAID_SUMMARIES in .env must be owner (only the bot's owner can join), on (anyone can) or empty (off).")
    if cfg.raid_summaries and not (cfg.wcl_client_id and cfg.wcl_client_secret):
        raise SystemExit("RAID_SUMMARIES in .env needs WCL_CLIENT_ID and WCL_CLIENT_SECRET: the summaries come from Warcraft Logs.")
    if cfg.ch_progress and not (cfg.wcl_client_id and cfg.wcl_client_secret):
        raise SystemExit("CHANNEL_RAID_PROGRESS in .env needs WCL_CLIENT_ID and WCL_CLIENT_SECRET: the progress comes from Warcraft Logs.")
    if cfg.web_url and not cfg.web_url.startswith(("https://", "http://")):
        raise SystemExit("WEB_URL in .env must start with https:// (the address of the loot page).")
    if cfg.notices and not cfg.page_on:
        raise SystemExit("DISCORD_NOTICES in .env needs the loot page (WEB_URL and DISCORD_CLIENT_SECRET): "
                         "without it the posts in Discord are the list.")
    if require_discord:
        needed = [("DISCORD_TOKEN", cfg.token), ("GUILD_ID", cfg.guild_id), ("OFFICER_ROLE_ID", cfg.officer_role_id)]
        # All four loot channels or none, and none only when another channel gives the bot something to do:
        # one left out is a slip, not a choice.
        if cfg.loot_list or not (cfg.ch_raid_logs or cfg.ch_history or cfg.ch_progress or cfg.raid_summaries):
            needed += [("CHANNEL_LOOT_OFFICERS", cfg.ch_officers), ("CHANNEL_LOOT_ITEMS", cfg.ch_items),
                       ("CHANNEL_LOOT_PRIORITIES", cfg.ch_priorities), ("CHANNEL_LOOT_LOG", cfg.ch_log)]
        missing = [name for name, value in needed if not value]
        if missing:
            raise SystemExit(f"Set {', '.join(missing)} in .env (copy .env.example to .env).")
        if not cfg.loot_list and (cfg.web_url or cfg.notices or cfg.revealed_watch):
            raise SystemExit("WEB_URL, DISCORD_NOTICES and REVEALED_WATCH in .env are parts of the loot list: "
                             "they need the four CHANNEL_LOOT_ channels (OFFICERS, ITEMS, PRIORITIES, LOG).")
    return cfg
