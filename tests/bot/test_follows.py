"""Which reports are let go when many are linked, and how long one that can't be read is left alone (bot/follows.py)."""
from bot import follows


def test_a_raid_going_on_is_never_let_go_for_new_links():
    reports, gone = ["live"], []
    for n in range(follows.MOST + 5):
        reports, out = follows.added(reports, f"old{n}", lambda r: r == "live")
        gone += out
    assert reports[0] == "live" and len(reports) == follows.MOST and gone == [f"old{n}" for n in range(6)]
    reports, gone = follows.added([f"live{n}" for n in range(follows.MOST)], "new", lambda r: r.startswith("live"))
    assert gone == ["new"] and len(reports) == follows.MOST


def test_waiting_longer_each_time():
    now = [0.0]
    waits = follows.Waits(lambda: now[0])
    assert not waits.waiting("a")
    for after in (60, 120, 240, 480, 960, 1800, 1800):
        waits.failed("a")
        now[0] += after - 1
        assert waits.waiting("a") and not waits.waiting("b")
        now[0] += 1
        assert not waits.waiting("a")
    waits.failed("a")
    waits.worked("a")
    assert not waits.waiting("a")
