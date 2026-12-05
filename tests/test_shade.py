# SPDX-License-Identifier: GPL-3.0-or-later
"""The background shade: on and staying by default, one strength however many hits stack, and measured only once the
frame is laid out (a stand-in width until then, corrected by the next frame, the ticker or a layout event)."""

import pytest
from helpers import ROOT, assert_clean, ev, finish, hit, login, play, playing

SHADE = f"STUB.findTextures({ROOT}, 'dd-shade')[1]"
BAR = "PlayerFrame_GetHealthBarContainer()"
LAID = "187, 180"  # where tests/dd.lua puts the health bar's container
TICKS_TO_REFIT = 8  # the ticker re-measures every 8th tick (2 s)


def shade(addon):
    """(shown, alpha, colour) of the shade texture."""
    return addon.run(f"local t = {SHADE} local s = STUB.state(t) return t:IsShown(), s.alpha, s.vertex")


def alpha(addon):
    return shade(addon)[1]


def shown(addon):
    return shade(addon)[0]


def art_width(addon):
    return ev(addon, "ns.fx.art:GetWidth()")


def provisional(addon):
    return ev(addon, "ns.fx.geo.provisional")


def unlay(addon):
    """The health bar's box is not laid out yet (no anchors: its edges read nil)."""
    addon.run(f"{BAR}:ClearAllPoints()")


def lay(addon):
    addon.run(f"{BAR}:SetPoint('BOTTOMLEFT', UIParent, 'BOTTOMLEFT', {LAID})")


def switch_off(addon):
    addon.run("ns.db.shadeAlways = false ns.UpdateShade()")
    addon.advance(0)


def switch_on(addon):
    addon.run("ns.db.shadeAlways = true ns.UpdateShade()")


def timers(addon):
    return addon.pending_timers()


# at rest -------------------------------------------------------------------------------------------------------------


def test_always_on_is_the_default_and_nothing_animates_at_rest(addon):
    login(addon)
    assert ev(addon, "ns.db.shadeAlways") is True
    on, a, colour = shade(addon)
    assert on and a == pytest.approx(0.3)
    assert [colour[1], colour[2], colour[3]] == [0, 0, 0], "the resting shade is black"
    assert ev(addon, "ns.fx.root:IsShown()")
    assert addon.on_update_count() == 0
    assert timers(addon) >= 1, "the ticker that keeps it with the frame is not running"
    assert {"EDIT_MODE_LAYOUTS_UPDATED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "PLAYER_ENTERING_WORLD"} <= set(
        addon.registered_events()
    )


def test_it_follows_the_intensity_setting(addon):
    login(addon)
    for strength, want in ((2, 0.6), (0.5, 0.15), (1, 0.3)):
        addon.run(f"ns.db.shadeStrength = {strength} ns.UpdateShade()")
        assert alpha(addon) == pytest.approx(want), f"intensity {strength}"


def test_a_hit_does_not_blink_it(addon):
    login(addon)
    lowest = 1
    hit(addon, 4)
    for _ in range(300):
        addon.tick(1 / 60)
        on, a, _ = shade(addon)
        lowest = min(lowest, a if on else 0)
    assert lowest > 0.299, f"the resting shade dipped to {lowest} during a hit"
    assert shown(addon) and not playing(addon)


def test_five_stacked_hits_are_no_darker_than_one(addon):
    login(addon)

    def peak(hits):
        top = 0
        for _ in range(hits):
            addon.run("ns.Test('fire')")
            for _ in range(30):
                addon.tick(1 / 60)
                on, a, _ = shade(addon)
                top = max(top, a if on else 0)
        finish(addon)
        return top

    one, five = peak(1), peak(5)
    assert one > 0.25 and five == pytest.approx(one, abs=0.005) and five <= 0.301, f"{one} then {five}"


def test_the_shade_is_one_texture_and_the_only_thing_left_showing(addon):
    login(addon)
    assert ev(addon, f"#STUB.findTextures({ROOT}, 'dd-shade')") == 1
    addon.run("ns.Test('fire')")
    finish(addon)
    assert_clean(addon)
    assert shown(addon)


def test_it_follows_the_frame_hiding_and_fading(addon):
    login(addon)
    addon.run("PlayerFrame:Hide()")
    addon.advance(0.25)
    assert not shown(addon) and not ev(addon, "ns.fx.root:IsShown()"), "shade over a hidden frame"
    addon.run("PlayerFrame:Show()")
    addon.advance(0.25 * TICKS_TO_REFIT)
    assert shown(addon), "the shade did not come back with the frame"
    addon.run("PlayerFrame:SetAlpha(0)")  # a UI-hiding addon fades it
    addon.advance(0.25)
    assert not shown(addon), "shade over a faded frame"
    addon.run("PlayerFrame:SetAlpha(1)")
    addon.advance(0.25)
    assert shown(addon)


def test_switching_it_off_stops_the_ticker_and_hides_it(addon):
    login(addon)
    addon.advance(4)  # the login's own timers have run: the ticker is all that is left
    assert timers(addon) == 1
    switch_off(addon)
    assert timers(addon) == 0, "the ticker is still running"
    assert not shown(addon) and not ev(addon, "ns.fx.root:IsShown()")
    assert addon.on_update_count() == 0
    switch_on(addon)
    assert shown(addon) and timers(addon) == 1


def test_shade_off_draws_no_shade_during_a_hit(addon):
    login(addon, shade=False)
    assert not shown(addon)
    addon.run("ns.Test('fire')")
    play(addon)
    assert not shown(addon)


def test_dragging_intensity_shows_the_shade_for_a_moment_without_always_on(addon):
    login(addon, shadeAlways=False)
    assert not shown(addon)
    addon.run("ns.db.shadeStrength = 2")
    addon.run("ns.PreviewShade()")
    assert shown(addon) and alpha(addon) == pytest.approx(0.6)
    addon.advance(1.0)
    addon.run("ns.PreviewShade()")  # still dragging
    addon.advance(0.6)  # the first press's timer is due: it must not hide the shade mid-drag
    assert shown(addon), "an earlier timer hid the preview"
    addon.advance(1.0)
    assert not shown(addon) and not ev(addon, "ns.fx.root:IsShown()"), "the preview stayed"


# measured before the frame is laid out ----------------------------------------------------------------------------------


def test_laid_out_the_shade_is_the_frames_width(addon):
    login(addon)
    assert not provisional(addon)
    assert art_width(addon) == ev(addon, "ns.fx.geo.A") != 240


def test_before_the_bar_is_laid_out_a_stand_in_width_then_the_real_one(addon):
    login(addon, shadeAlways=False)
    real = art_width(addon)
    unlay(addon)
    addon.run("ns.resolve()")
    assert provisional(addon) and art_width(addon) == 240, "a stand-in: four portraits wide"
    lay(addon)
    addon.run("ns.db.shadeAlways = true ns.UpdateShade()")
    assert not provisional(addon) and art_width(addon) == real, "switching it on kept the stale width"


@pytest.mark.parametrize("how", ["next frame", "ticker", "layout event"])
def test_still_not_laid_out_when_switched_on_the_next_frame_the_ticker_or_a_layout_event_puts_it_right(addon, how):
    login(addon, shadeAlways=False)
    real = art_width(addon)
    unlay(addon)
    addon.run("ns.resolve()")
    switch_on(addon)
    assert art_width(addon) == 240, "expected the stand-in first"
    if how != "next frame":
        addon.advance(0)  # the frame after: still not laid out
        assert art_width(addon) == 240
    lay(addon)
    if how == "next frame":
        addon.advance(0)
    elif how == "ticker":
        addon.advance(0.25)
    else:
        addon.fire("EDIT_MODE_LAYOUTS_UPDATED")
        addon.advance(0)
    assert art_width(addon) == real and not provisional(addon), f"{how} did not correct it: {art_width(addon)}"


def test_the_login_path_nothing_laid_out_at_login_laid_out_by_the_next_frame(addon):
    addon.load()
    unlay(addon)
    addon.login()
    assert provisional(addon) and art_width(addon) == 240
    lay(addon)
    addon.advance(0)
    assert not provisional(addon) and art_width(addon) != 240, "login kept the stand-in width"


def test_a_layout_event_during_a_hit_leaves_its_anchors_alone(addon):
    login(addon)
    addon.run(
        "RESOLVES = 0 local resolve = ns.fx.resolve "
        "ns.fx.resolve = function(...) RESOLVES = RESOLVES + 1 return resolve(...) end"
    )
    addon.run("ns.Test('fire')")
    started = ev(addon, "RESOLVES")
    addon.fire("UI_SCALE_CHANGED")
    addon.advance(0)
    assert ev(addon, "RESOLVES") == started, "re-anchored in the middle of a hit"
    finish(addon)
    addon.fire("UI_SCALE_CHANGED")
    addon.advance(0)
    assert ev(addon, "RESOLVES") > started, "a layout event between hits does not measure again"
