"""Reports being read minute by minute: which to let go when there are too many, and how long to leave
one alone that can't be read. Shared by the cogs that follow Warcraft Logs reports. Pure."""
from __future__ import annotations

import time
from typing import Callable, Sequence, TypeVar

# Links waiting for their first look come in batches; a finished report is gone after one. However many there
# are, Warcraft Logs is asked no more often than Api.progress allows.
MOST = 20
T = TypeVar("T")


def added(follows: Sequence[T], new: T, live: Callable[[T], bool]) -> tuple[list[T], list[T]]:
    """The reports with one more, and those let go for it: the oldest of the ones not yet known to be a
    raid that's going on (`live`), never one that is."""
    out, gone = [*follows, new], []
    while len(out) > MOST:
        oldest = next((f for f in out if not live(f)), None)
        if oldest is None:
            break
        out.remove(oldest)
        gone.append(oldest)
    return out, gone


class Waits:
    """Something that failed is left alone for a minute, then two, four ... up to half an hour."""
    FIRST, LONGEST = 60, 30 * 60

    def __init__(self, now: Callable[[], float] = time.monotonic):
        self._now = now
        self._failed: dict[object, tuple[int, float]] = {}  # times in a row, and when to try again

    def failed(self, key: object) -> None:
        n = self._failed.get(key, (0, 0.0))[0] + 1
        self._failed[key] = n, self._now() + min(self.LONGEST, self.FIRST * 2 ** (n - 1))

    def worked(self, key: object) -> None:
        self._failed.pop(key, None)

    def waiting(self, key: object) -> bool:
        return self._now() < self._failed.get(key, (0, 0.0))[1]
