"""Boss pulls as fetched from Warcraft Logs, one compressed file each, in raid-logs/ beside the database.
A pull is asked for once (it costs a few of the hour's 1000 points): the raid check, the personal
summaries, and whoever teaches them a new boss or spec all read the saved copy. Files go after KEEP_DAYS;
what the summaries worked out from them stays in the database."""
from __future__ import annotations

import gzip
import json
import os
import pathlib
import re
import time

KEEP_DAYS = 30
_CODE = re.compile(r"[A-Za-z0-9]{16}")


class RawLogs:
    def __init__(self, folder: pathlib.Path):
        self.folder = folder

    def _path(self, code: str, fight: int) -> pathlib.Path:
        if not _CODE.fullmatch(code):
            raise ValueError(f"not a report code: {code!r}")
        return self.folder / f"{code}-{int(fight)}.json.gz"

    def save(self, code: str, fight: int, pull: dict) -> None:
        self.folder.mkdir(parents=True, exist_ok=True)
        path = self._path(code, fight)
        part = path.with_suffix(".part")  # a restart half-way leaves no broken file behind
        with gzip.open(part, "wt", encoding="utf-8", compresslevel=6) as f:
            json.dump(pull, f, separators=(",", ":"))
        os.replace(part, path)

    def load(self, code: str, fight: int) -> dict | None:
        path = self._path(code, fight)
        try:
            with gzip.open(path, "rt", encoding="utf-8") as f:
                return json.load(f)
        except (OSError, EOFError, ValueError):
            return None

    def events(self, code: str, fight: int) -> dict[str, list[dict]] | None:
        pull = self.load(code, fight)
        return pull["events"] if pull else None

    def prune(self, now: float | None = None) -> int:
        """Deletes what's older than KEEP_DAYS; how many went."""
        before, gone = (now or time.time()) - KEEP_DAYS * 86400, 0
        for path in self.folder.glob("*") if self.folder.is_dir() else ():
            if not path.name.endswith((".json.gz", ".part")):
                continue
            try:
                if path.stat().st_mtime < before:
                    path.unlink()
                    gone += 1
            except OSError:  # finished and renamed just now, or held open by something: the next time will do
                continue
        return gone
