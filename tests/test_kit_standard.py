# SPDX-License-Identifier: GPL-3.0-or-later
"""The standard tests every forever-kit addon runs. Generated once by kit.py new; adjust ALLOWED_EVENTS."""

from conftest import ROOT
from kitharness import standard
from kitharness.check import check

# Events the addon may keep registered while idle (after login). Everything else must be released.
ALLOWED_EVENTS: list[str] = []


def test_kit_structure():
    """The kit's rules: vendored files unedited, toc headers and load order, declared globals, configs."""
    assert [str(f) for f in check(ROOT) if f.level == "error"] == []


def test_loads_clean(addon):
    standard.assert_loads_clean(addon)


def test_no_stray_globals(addon):
    standard.assert_no_stray_globals(addon)


def test_nothing_at_rest(addon):
    standard.assert_nothing_at_rest(addon, allowed_events=ALLOWED_EVENTS)


def test_privacy():
    """Public repos (a .public marker) carry no emails, local paths or private words."""
    if (ROOT / ".public").exists():
        assert standard.privacy_findings(ROOT) == []
