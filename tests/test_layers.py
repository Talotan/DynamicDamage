# SPDX-License-Identifier: GPL-3.0-or-later
"""Layering: the effects sit one strata above the player frame, whatever raising the frame does to its level, and follow
the frame's strata when it changes (a secret one keeps the last layering)."""

from helpers import ROOT, ev, finish, login

BACK = "ns.fx.back"


def strata(addon, frame=ROOT):
    return ev(addon, f"{frame}:GetFrameStrata()")


def levels(addon):
    return addon.run("return ns.fx.art:GetFrameLevel(), ns.fx.pf:GetFrameLevel()")


def hit_and_draw(addon):
    addon.run("ns.Test('fire')")
    addon.tick(1 / 60)


def test_the_front_is_one_strata_above_the_frame_and_the_halo_behind(addon):
    login(addon)
    hit_and_draw(addon)
    assert strata(addon) == "MEDIUM" and ev(addon, "PlayerFrame:GetFrameStrata()") == "LOW"
    assert strata(addon, BACK) == "BACKGROUND"
    assert levels(addon) == (4, 3), ev(addon, "ns.fx.describeLayers()")


def test_raising_the_frame_over_us_does_not_move_us(addon):
    login(addon)
    hit_and_draw(addon)
    addon.run("PlayerFrame:SetFrameLevel(9990)")  # PlayerFrame is toplevel: a click raises it like this
    addon.tick(1 / 60)
    assert strata(addon) == "MEDIUM" and levels(addon) == (4, 3), ev(addon, "ns.fx.describeLayers()")


def test_a_strata_change_is_followed(addon):
    login(addon)
    hit_and_draw(addon)
    addon.run("PlayerFrame:SetFrameStrata('MEDIUM')")
    addon.tick(1 / 60)
    assert strata(addon) == "HIGH", ev(addon, "ns.fx.describeLayers()")


def test_a_secret_strata_keeps_the_last_layering(addon):
    login(addon)
    hit_and_draw(addon)
    addon.run("PlayerFrame:SetFrameStrata('MEDIUM')")
    addon.tick(1 / 60)
    addon.run("PlayerFrame.GetFrameStrata = function() return STUB.secret('LOW') end")
    addon.tick(1 / 60)
    assert strata(addon) == "HIGH", "a secret strata changed the layering"


def test_it_settles_back_when_the_strata_is_readable_again(addon):
    login(addon)
    hit_and_draw(addon)
    addon.run("PlayerFrame:SetFrameStrata('MEDIUM')")
    addon.tick(1 / 60)
    addon.run("PlayerFrame.GetFrameStrata = function() return STUB.secret('LOW') end")
    addon.tick(1 / 60)
    addon.run("PlayerFrame.GetFrameStrata = nil PlayerFrame:SetFrameStrata('LOW')")
    addon.tick(1 / 60)
    assert strata(addon) == "MEDIUM", ev(addon, "ns.fx.describeLayers()")
    finish(addon)


def test_the_number_follows_the_effects_layer(addon):
    login(addon)
    addon.run("ns.Test('fire')")
    addon.tick(1 / 60, 3)
    assert ev(addon, "ns.numHolder:GetFrameStrata()") == "MEDIUM"
    assert ev(addon, "ns.numHolder:GetFrameLevel()") == 7  # the art's level (4) plus 3
