r"""Shows the loot page (bot/web.py) on this PC, on a copy of a database, with nobody to sign in:

    python tools/web_preview.py path\to\copy-of-noctis-loot.db [port]

then open http://127.0.0.1:8090/loot/. The page has a Raider / Officer switch; votes and suggestions
are written to the copy and go nowhere else (no Discord, no game). Only this PC can reach it.
Never point it at the live database: it opens the file for writing.
"""
import os
import sys
from zoneinfo import ZoneInfo

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

from aiohttp import web  # noqa: E402

from bot import config, db  # noqa: E402
from bot.store import Store  # noqa: E402
from bot.web import Site, Viewer, add_routes  # noqa: E402

# Stand-ins, with IDs no Discord account has.
VIEWERS = {"raider": Viewer(1, "A raider (preview)"), "officer": Viewer(2, "An officer (preview)", officer=True)}


async def viewer_of(request: web.Request) -> Viewer:
    return VIEWERS.get(request.cookies.get("preview_as", ""), VIEWERS["raider"])


def main() -> None:
    if len(sys.argv) not in (2, 3) or not os.path.isfile(sys.argv[1]):
        sys.exit(__doc__)
    port = int(sys.argv[2]) if len(sys.argv) == 3 else 8090
    store = Store(db.connect(sys.argv[1]), ZoneInfo(os.getenv("TIMEZONE", "Europe/London")))
    app = web.Application()
    raids = tuple(r.strip() for r in os.getenv("RAIDS", "").split(",") if r.strip()) or config.Config.raids
    threads: set[int] = set()  # "Open discussion" pressed here; in the bot it starts a Discord thread

    async def discuss(item_id: int, by: str) -> str:
        threads.add(item_id)
        return "https://discord.com/channels/0/0"

    add_routes(app, Site(store, viewer_of, raids=raids, preview=True, discuss=discuss,
                         thread_of=lambda item_id: "https://discord.com/channels/0/0" if item_id in threads else None))
    print("The loot page, on a copy: http://127.0.0.1:%d/loot/" % port)
    web.run_app(app, host="127.0.0.1", port=port, print=None)


if __name__ == "__main__":
    main()
