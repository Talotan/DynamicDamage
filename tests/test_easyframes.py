# SPDX-License-Identifier: GPL-3.0-or-later
"""With EasyFrames' own bars on the player frame (tests/dd.lua: STUB.addEasyFrames, before login): the effects fit that
look, a frame-look override switches to Blizzard's and back, and everything still draws and ends clean."""

import pytest
from helpers import BITS, SCHOOLS, assert_clean, ev, finish, fit, hit, login, number, play

# dd.lua: EasyFrames' bar is 124x22 at (187, 178), its power bar 124x12 at (187, 166); the portrait's top is 200 (P = 60).
PORTRAIT_TOP, MANA_BOTTOM, BAR_TOP = 200, 166, 200


@pytest.fixture
def easy(addon):
    addon.STUB.addEasyFrames()
    return addon


def test_the_easyframes_look_is_found_and_fitted(easy):
    login(easy)
    assert easy.run("return ns.fx.geo.profile, ns.fx.geo.detected, ns.fx.geo.provider") == (
        "easyframes",
        "easyframes",
        "easyframes",
    )
    assert fit(easy, "inner") == 0.8 and fit(easy, "from") == "bar"
    assert fit(easy, "badgeFrom") == "assumed", "EasyFrames' badge is not measurable: the look's own"


def test_its_bars_are_the_frames_edges(easy):
    login(easy)
    assert fit(easy, "tt") == fit(easy, "bt") == PORTRAIT_TOP - BAR_TOP, "no name box above the bar"
    assert fit(easy, "B") == 22 and fit(easy, "W") == 124
    assert fit(easy, "mb") == pytest.approx(PORTRAIT_TOP - MANA_BOTTOM) and fit(easy, "mb") > fit(easy, "bb")


@pytest.mark.parametrize("school", SCHOOLS)
def test_each_school_draws_and_ends_clean(easy, school):
    login(easy)
    hit(easy, BITS[school])
    assert play(easy)[1] > 0
    finish(easy)
    assert_clean(easy)


def test_numbers_show(easy):
    login(easy)
    hit(easy, 4, 321)
    assert number(easy) == "321"


def test_hide_combat_glow_is_live(easy):
    login(easy)
    easy.run("ns.OpenOptions()")
    assert not ev(easy, "STUB.rowDisabled(DynamicDamageOptions, 'Hide combat glow')")


# overriding the frame look -------------------------------------------------------------------------------------------------


@pytest.mark.parametrize("look", ["blizzard", "ellesmere", "flareui"])
def test_a_frame_look_override_applies_and_auto_goes_back(easy, look):
    login(easy)
    easy.run(f"ns.db.frameLook = {look!r} ns.resolve()")
    assert fit(easy, "profile") == look and fit(easy, "detected") == "easyframes", "what was found stays known"
    if look == "blizzard":
        assert fit(easy, "inner") == 0.87
    easy.run("ns.db.frameLook = 'auto' ns.resolve()")
    assert fit(easy, "profile") == "easyframes" and fit(easy, "inner") == 0.8


def test_the_override_can_be_saved_and_is_there_at_login(easy):
    login(easy, frameLook="blizzard")
    assert fit(easy, "profile") == "blizzard" and fit(easy, "detected") == "easyframes"


def test_an_override_that_arrives_after_login_through_the_options_dropdown(easy):
    login(easy)
    easy.run("ns.OpenOptions()")
    easy.run(
        "local dd for _, f in ipairs(STUB.frames) do local m = STUB.state(f).menu "
        "if m and m[1] and m[1].text:find('Auto', 1, true) == 1 then dd = f end end STUB.pick(dd, 'Blizzard')"
    )
    assert ev(easy, "ns.db.frameLook") == "blizzard" and fit(easy, "profile") == "blizzard"
