# SPDX-License-Identifier: GPL-3.0-or-later
"""Blizzard's player frame, as tests/dd.lua lays it out: the effects fit it from its measured parts (a profile, the bar's
container rather than the 20-tall bar, the real level badge), keep the last good fit while the bar reads as secret, and
say where each number came from. Provider geometry against real captures is test_providers.py / test_layout.py."""

import pytest
from helpers import ev, fit, login

# dd.lua: portrait 60x60 at (100, 140) so its top is 200 and P = 60; the bar's container 124x15 at (187, 180); the mana
# bar's bottom at 166; the level badge 30x30 at (94, 129).
P = 60
BAR_TOP, BAR_BOTTOM, MANA_BOTTOM, PORTRAIT_TOP = 195, 180, 166, 200


def secret_bar(addon, on):
    addon.run(f"STUB.state(PlayerFrame_GetHealthBarContainer()).secretAnchor = {'true' if on else 'nil'}")


def test_it_fits_blizzards_frame(addon):
    login(addon)
    assert addon.run("return ns.fx.geo.profile, ns.fx.geo.detected, ns.fx.geo.provider") == (
        "blizzard",
        "blizzard",
        "blizzard",
    )
    assert fit(addon, "P") == P and fit(addon, "inner") == 0.87
    assert fit(addon, "from") == "box" and fit(addon, "provisional") is False


def test_the_bar_is_its_15_tall_container_not_the_20_tall_bar(addon):
    login(addon)
    assert fit(addon, "B") == 15, "B is the container's 15, as the bar's 20 is masked to it"
    assert fit(addon, "W") == 124
    assert fit(addon, "bt") == PORTRAIT_TOP - BAR_TOP and fit(addon, "bb") == PORTRAIT_TOP - BAR_BOTTOM


def test_the_frames_top_is_the_bar_or_the_name_box_whichever_is_higher(addon):
    login(addon)
    assert fit(addon, "tt") == min(fit(addon, "bt"), 0.11 * P)


def test_the_frames_lower_edge_is_the_mana_bars_bottom_plus_the_border(addon):
    login(addon)
    assert fit(addon, "mb") == pytest.approx(PORTRAIT_TOP - MANA_BOTTOM + 0.06 * P)
    assert fit(addon, "mb") > fit(addon, "bb")


def test_the_level_badge_is_measured_from_its_art(addon):
    login(addon)
    assert fit(addon, "badgeFrom") == "measured"
    assert fit(addon, "bx") == pytest.approx(-0.35) and fit(addon, "by") == pytest.approx(-26 / 60)
    assert fit(addon, "br") == pytest.approx(0.25 * 0.78)


def test_the_badge_is_assumed_when_it_cannot_be_measured(addon):
    login(addon)
    addon.run("PlayerFrame.PlayerFrameContent.PlayerFrameContentMain.LevelBackgroundCircle:Hide() ns.resolve()")
    assert fit(addon, "badgeFrom") == "assumed" and fit(addon, "bx") == -0.35


def test_a_secret_bar_keeps_the_last_good_fit_and_a_readable_one_measures_again(addon):
    login(addon)
    secret_bar(addon, True)
    addon.run("ns.resolve()")
    assert fit(addon, "from") == "cached" and fit(addon, "B") == 15
    assert fit(addon, "provisional") is False
    secret_bar(addon, False)
    addon.run("ns.resolve()")
    assert fit(addon, "from") == "box" and fit(addon, "B") == 15


def test_a_bar_that_was_never_readable_uses_the_known_shares_and_is_provisional(addon):
    addon.load()
    secret_bar(addon, True)
    addon.login()
    assert fit(addon, "from") == "nominal" and fit(addon, "provisional") is True
    secret_bar(addon, False)
    addon.advance(0)
    assert fit(addon, "from") == "box" and fit(addon, "provisional") is False


def test_the_status_report_names_the_provider_and_where_the_bar_came_from(addon):
    login(addon)
    line = next(line for line in addon.list(addon.run("return ns.kit.StatusLines()")) if line.startswith("Frame:"))
    assert ", blizzard, bar from box" in line and "not laid out yet" not in line


def test_the_status_report_says_when_it_was_not_laid_out(addon):
    addon.load()
    addon.run("PlayerFrame_GetHealthBarContainer():ClearAllPoints()")
    addon.login()
    line = next(line for line in addon.list(addon.run("return ns.kit.StatusLines()")) if line.startswith("Frame:"))
    assert line.endswith("not laid out yet")


# the saved frame type ----------------------------------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("saved", "kept"),
    [("flareui-modern", "flareui-modern"), ("ellesmere", "ellesmere"), ("custom", "auto"), ("x", "auto")],
)
def test_a_known_saved_frame_type_stays_and_anything_else_goes_back_to_auto(addon, saved, kept):
    login(addon, frameLook=saved)
    assert ev(addon, "ns.db.frameLook") == kept


def test_a_forced_look_applies_to_the_fit_without_changing_what_was_detected(addon):
    login(addon)
    for look in ("easyframes", "ellesmere", "flareui", "blizzard"):
        addon.run(f"ns.db.frameLook = {look!r} ns.resolve()")
        assert fit(addon, "profile") == look and fit(addon, "detected") == "blizzard", look
    addon.run("ns.db.frameLook = 'auto' ns.resolve()")
    assert fit(addon, "profile") == "blizzard"
