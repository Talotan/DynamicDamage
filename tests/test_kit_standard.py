# SPDX-License-Identifier: GPL-3.0-or-later
"""The standard tests every forever-kit addon runs. Generated once by kit.py new; adjust ALLOWED_EVENTS."""

from conftest import ROOT
from kitharness import standard
from kitharness.check import check

# Events the addon may keep registered while idle (after login). Everything else must be released.
# UNIT_COMBAT is what the addon reacts to; the rest are the layout changes that move or resize the player frame
# (the effects refit to it).
ALLOWED_EVENTS: list[str] = [
    "UNIT_COMBAT",
    "PLAYER_ENTERING_WORLD",
    "EDIT_MODE_LAYOUTS_UPDATED",
    "UI_SCALE_CHANGED",
    "DISPLAY_SIZE_CHANGED",
]


def test_kit_structure():
    """The kit's rules: vendored files unedited, toc headers and load order, declared globals, configs."""
    assert [str(f) for f in check(ROOT) if f.level == "error"] == []


def test_loads_clean(addon):
    standard.assert_loads_clean(addon)


def test_no_stray_globals(addon):
    standard.assert_no_stray_globals(addon)


def test_nothing_at_rest(addon):
    """On the defaults: the shade's Always on keeps one 4 Hz ticker by design (test_shade covers what it does)."""
    standard.assert_nothing_at_rest(addon, allowed_events=ALLOWED_EVENTS, allowed_timers=1)


def test_nothing_at_rest_without_always_on(addon):
    """With Always on off, not even that ticker runs."""
    addon.login({"DynamicDamageDB": {"shadeAlways": False}})
    standard.assert_nothing_at_rest(addon, allowed_events=ALLOWED_EVENTS)


def test_privacy():
    """Public repos (a .public marker) carry no emails, local paths or private words."""
    if (ROOT / ".public").exists():
        assert standard.privacy_findings(ROOT) == []
