"""What .env must hold: the loot list's four channels are all or nothing."""
from __future__ import annotations

import pytest

from bot import config

LIST = {"CHANNEL_LOOT_OFFICERS": "11", "CHANNEL_LOOT_ITEMS": "12", "CHANNEL_LOOT_PRIORITIES": "13", "CHANNEL_LOOT_LOG": "14"}


@pytest.fixture
def env(monkeypatch):
    """Only what the test sets, whatever .env this PC has."""
    monkeypatch.setattr(config, "load_dotenv", lambda path: None)
    for name in ("WEB_URL", "DISCORD_CLIENT_SECRET", "DISCORD_NOTICES", "REVEALED_WATCH", "RAID_SUMMARIES", "CHANNEL_RAID_LOGS",
                 "CHANNEL_RAID_PROGRESS", "CHANNEL_LOOT_HISTORY", "WCL_CLIENT_ID", "WCL_CLIENT_SECRET", *LIST):
        monkeypatch.delenv(name, raising=False)
    for name, value in {"DISCORD_TOKEN": "x", "GUILD_ID": "1", "OFFICER_ROLE_ID": "2"}.items():
        monkeypatch.setenv(name, value)
    return lambda **values: [monkeypatch.setenv(k, v) for k, v in values.items()]


def test_with_its_channels_the_loot_list_is_on(env):
    env(**LIST)
    assert config.load().loot_list


@pytest.mark.parametrize("other", ["CHANNEL_RAID_LOGS", "CHANNEL_LOOT_HISTORY"])
def test_all_four_blank_leaves_the_list_off_when_another_channel_is_set(env, other):
    env(**{other: "21"})
    assert not config.load().loot_list


def test_nothing_set_at_all_still_asks_for_the_loot_channels(env):
    with pytest.raises(SystemExit, match="CHANNEL_LOOT_OFFICERS, CHANNEL_LOOT_ITEMS, CHANNEL_LOOT_PRIORITIES, CHANNEL_LOOT_LOG"):
        config.load()


@pytest.mark.parametrize("left_out", LIST)
def test_one_loot_channel_left_out_is_a_slip(env, left_out):
    env(CHANNEL_LOOT_HISTORY="21", **{k: v for k, v in LIST.items() if k != left_out})
    with pytest.raises(SystemExit, match=f"Set {left_out} in"):
        config.load()


@pytest.mark.parametrize("part", [{"WEB_URL": "https://loot.example.org"}, {"REVEALED_WATCH": "1"},
                                  {"WEB_URL": "https://loot.example.org", "DISCORD_CLIENT_SECRET": "s", "DISCORD_NOTICES": "1"}])
def test_a_guild_with_the_page_that_loses_its_channels_isnt_started_without_the_list(env, part):
    env(CHANNEL_LOOT_HISTORY="21", CHANNEL_RAID_LOGS="22", **part)
    with pytest.raises(SystemExit, match="parts of the loot list"):
        config.load()
