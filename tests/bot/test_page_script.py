"""The loot page's own script, run in Node (tests/bot/loot_page.js); skipped where Node isn't installed."""
from __future__ import annotations

import pathlib
import shutil
import subprocess

import pytest

NODE = shutil.which("node")


@pytest.mark.skipif(NODE is None, reason="needs Node")
def test_the_pages_script():
    r = subprocess.run([NODE, str(pathlib.Path(__file__).with_name("loot_page.js"))], capture_output=True, text=True,
                       encoding="utf-8", timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
