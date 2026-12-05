# SPDX-License-Identifier: GPL-3.0-or-later
"""The seven damage types: each draws on a hit and ends clean, and the looks that vary hit by hit (frostbolt or strike,
the arcane missile's side) do vary."""

import math

import pytest
from helpers import BITS, SCHOOLS, assert_clean, ev, finish, hit, lit, login, play, playing


@pytest.mark.parametrize("school", SCHOOLS)
def test_each_school_draws_and_ends_clean(addon, school):
    login(addon)
    hit(addon, BITS[school])
    frames, peak = play(addon)
    assert peak > 0, f"{school} drew nothing"
    assert frames < 600
    finish(addon)
    assert_clean(addon)


@pytest.mark.parametrize("school", SCHOOLS)
def test_a_big_hit_and_a_test_hit_end_clean(addon, school):
    login(addon)
    addon.run(f"ns.Test({school!r}, true)")
    assert play(addon)[1] > 0
    finish(addon)
    assert_clean(addon)


def test_a_school_switched_off_draws_nothing(addon):
    login(addon)
    addon.run("ns.SetEnabled('fire', false)")
    hit(addon, BITS["fire"])
    addon.tick(1 / 60, 30)
    assert not playing(addon) and lit(addon) == 0
    addon.run("ns.SetEnabled('fire', true)")
    hit(addon, BITS["fire"])
    assert play(addon)[1] > 0


def test_a_hit_in_two_schools_draws_both(addon):
    login(addon)
    hit(addon, BITS["fire"] | BITS["frost"])
    addon.tick(1 / 60, 10)
    assert ev(addon, "ns.byKey('fire').heat > 0 and ns.byKey('frost').heat > 0")


def test_unreadable_action_and_school_draw_nothing(addon):
    login(addon)
    hit(addon, addon.secret(4), action=addon.secret("WOUND"))
    hit(addon, addon.secret(4))
    hit(addon, 4, action=addon.secret("WOUND"))
    addon.tick(1 / 60, 30)
    assert not playing(addon) and lit(addon) == 0


def test_avoided_hits_draw_nothing(addon):
    login(addon)
    hit(addon, BITS["fire"], 0, "DODGE")
    hit(addon, BITS["fire"], 0, "PARRY")
    addon.tick(1 / 60, 30)
    assert not playing(addon) and lit(addon) == 0


def test_only_hits_on_the_player_count(addon):
    login(addon)
    addon.fire("UNIT_COMBAT", "target", "WOUND", "", 1234, 4)
    addon.tick(1 / 60, 30)
    assert not playing(addon)


@pytest.mark.parametrize("style", ["both", "glow", "effects"])
@pytest.mark.parametrize("shade", [True, False])
def test_every_style_ends_clean(addon, style, shade):
    login(addon)
    addon.run(f"ns.db.style, ns.db.shade = {style!r}, {str(shade).lower()}")
    addon.run("ns.UpdateShade()")
    for school in SCHOOLS:
        addon.run(f"ns.Test({school!r}, {str(school == 'holy').lower()})")
    assert play(addon)[1] > 0
    finish(addon)
    assert_clean(addon)


# frost -----------------------------------------------------------------------------------------------------------------


def test_the_frostbolt_can_be_forced_and_ends_clean(addon):
    login(addon)
    addon.run("ns.Test('frost', false, 'bolt')")
    assert ev(addon, "ns.byKey('frost').variant") == "bolt"
    assert play(addon)[1] > 0
    finish(addon)
    assert_clean(addon)


def test_the_frost_strike_can_be_forced(addon):
    login(addon)
    addon.run("ns.Test('frost', false, 'slash')")
    assert ev(addon, "ns.byKey('frost').variant") == "slash"
    finish(addon)
    assert_clean(addon)


def test_about_half_of_frost_hits_are_the_frostbolt_and_the_strike_turns_every_way(addon):
    """Each hit is a bolt or a strike by an even chance (so two bolts can come in a row), and a strike takes any of the
    four diagonals, the same one again included."""
    login(addon)
    bolts, bolt_twice, turns, same_turn = 0, False, set(), False
    previous, last_turn = None, None
    for _ in range(200):
        addon.run("ns.Test('frost')")
        addon.advance(0.5)
        addon.run("STUB.run(ns.fx.root, 'OnUpdate', 1 / 60)")  # draws it: the strike picks its turn
        variant, turn = addon.run("local f = ns.byKey('frost') return f.variant, f.turn")
        if variant == "bolt":
            bolts += 1
            bolt_twice = bolt_twice or previous == "bolt"
        else:
            turns.add(turn)
            same_turn = same_turn or last_turn == turn
            last_turn = turn
        previous = variant
    finish(addon)
    assert 75 < bolts < 125, f"{bolts} frostbolts in 200 hits"
    assert bolt_twice, "a frostbolt never came twice in a row: it is not an even chance"
    assert turns == {0, 1, 2, 3}, f"strike turns {sorted(turns)}"
    assert same_turn, "the strike never repeated a direction: it is not random"


# arcane ----------------------------------------------------------------------------------------------------------------


def test_the_arcane_missile_alternates_sides(addon):
    """On the left (mirror -1) it turns up to a quarter to two thirds of a radian, on the right either way up to half."""
    login(addon)
    side = None
    for _ in range(8):
        addon.run("ns.Test('arcane')")
        addon.advance(0.5)
        mirror, sin, cos = addon.run("local a = ns.byKey('arcane') return a.mir, a.mirS, a.mirC")
        assert mirror != side, "the arcane missile came from the same side twice"
        side = mirror
        turn = math.atan2(sin, cos)
        if mirror > 0:
            assert abs(turn) <= 0.5 + 1e-9, f"right-side missile turn {turn}"
        else:
            assert 0.25 - 1e-9 <= turn <= 0.65 + 1e-9, f"left-side missile turn {turn}"
    finish(addon)
    assert_clean(addon)


# how long it lasts -----------------------------------------------------------------------------------------------------


def length(addon, school):
    addon.run(f"ns.Test({school!r})")
    frames, peak = play(addon)
    assert peak > 0
    finish(addon)
    return frames


@pytest.mark.parametrize("school", ["shadow", "frost", "holy"])
def test_duration_trims_and_extends_the_linger(addon, school):
    login(addon)
    lasted = []
    for duration in (0.5, 1, 2):
        addon.run(f"ns.db.duration = {duration}")
        lasted.append(length(addon, school))
    assert lasted[0] < lasted[1] < lasted[2], f"how long {school} lasts at 50%, 100%, 200%: {lasted}"
    assert_clean(addon)


def test_melee_pulse_sets_how_long_physical_lasts_and_duration_does_not(addon):
    login(addon)
    lasted = []
    for pulse, duration in ((0.4, 1), (0.9, 1), (0.9, 2), (2, 1)):
        addon.run(f"ns.db.meleePulse, ns.db.duration = {pulse}, {duration}")
        lasted.append(length(addon, "physical"))
    assert lasted[0] < lasted[1] and abs(lasted[1] - lasted[2]) <= 1 and lasted[2] < lasted[3], lasted  # +-1 frame
    assert_clean(addon)


def test_melee_slash_off_draws_less_and_still_ends_clean(addon):
    login(addon)
    assert ev(addon, "ns.db.meleeSlash") is True
    peaks = []
    for on in (True, False):
        addon.run(f"ns.db.meleeSlash = {str(on).lower()}")
        addon.run("ns.Test('physical')")
        peaks.append(play(addon)[1])
        finish(addon)
        assert_clean(addon)
    assert peaks[0] > peaks[1], f"textures lit with the slash on and off: {peaks}"


def test_stacked_hits_all_end_clean(addon):
    login(addon)
    for _ in range(5):
        addon.run("ns.Test('mix')")
        addon.advance(0.1)
    addon.run("ns.TestBurst('arcane')")
    addon.advance(4)
    finish(addon)
    assert_clean(addon)
