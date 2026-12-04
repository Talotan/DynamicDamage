# SPDX-License-Identifier: GPL-3.0-or-later
"""Test setup for DynamicDamage: the forever-kit harness (tests/kitharness, vendored by kit.py sync).

Each test gets a fresh Lua 5.1 runtime over the strict WoW stub with the addon's .toc files ready to load:
`addon.login()` loads them and fires ADDON_LOADED, PLAYER_LOGIN and PLAYER_ENTERING_WORLD.
"""

from pathlib import Path

import pytest
from kitharness import Addon

ROOT = Path(__file__).resolve().parent.parent


@pytest.fixture
def addon():
    return Addon(ROOT)
