import os

import pytest

from bot.rawlogs import RawLogs

CODE = "AbCd1234EfGh5678"


def test_a_pull_is_kept_for_a_month(tmp_path):
    raw = RawLogs(tmp_path / "raid-logs")
    assert raw.load(CODE, 3) is None and raw.prune() == 0
    raw.save(CODE, 3, {"fight": {"id": 3}, "events": {"casts": [{"timestamp": 1}]}})
    assert raw.load(CODE, 3)["fight"] == {"id": 3} and raw.events(CODE, 3) == {"casts": [{"timestamp": 1}]}
    assert [p.name for p in raw.folder.iterdir()] == [f"{CODE}-3.json.gz"]
    assert raw.prune() == 0
    old = os.path.getmtime(raw.folder / f"{CODE}-3.json.gz") + 31 * 86400
    assert raw.prune(old) == 1 and raw.load(CODE, 3) is None


def test_a_broken_file_is_as_good_as_none(tmp_path):
    raw = RawLogs(tmp_path)
    (tmp_path / f"{CODE}-1.json.gz").write_bytes(b"not a gzip")
    assert raw.load(CODE, 1) is None
    with pytest.raises(ValueError):
        raw.load("../../etc/passwd", 1)


def test_a_file_that_goes_while_old_ones_are_cleared_out(tmp_path, monkeypatch):
    raw = RawLogs(tmp_path)
    for n in (1, 2):
        raw.save(CODE, n, {"fight": {"id": n}, "events": {}})
    gone = tmp_path / f"{CODE}-3.part"  # renamed by a save between being listed and looked at
    monkeypatch.setattr(type(tmp_path), "glob", lambda self, pattern: iter([gone, *(raw._path(CODE, n) for n in (1, 2))]))
    assert raw.prune(os.path.getmtime(raw._path(CODE, 1)) + 31 * 86400) == 2
