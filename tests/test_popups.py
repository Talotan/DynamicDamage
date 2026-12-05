# SPDX-License-Identifier: GPL-3.0-or-later
"""The two small panels: /dd pick (which frame the effects sit on) and Test all (every damage type in turn). Both close on
Esc, their Close button and the start of combat, and the combat event is watched only while one is showing."""

import pytest
from helpers import OPTIONS, SCHOOLS, assert_clean, ev, finish, login

PICKER, RUNNER = "DynamicDamagePicker", "DynamicDamageTestRun"
UNIT_FRAME = (
    "MY = CreateFrame('Frame', 'MyUnitFrame', UIParent) MY:SetSize(232, 100) "
    "MY:SetPoint('BOTTOMLEFT', UIParent, 'BOTTOMLEFT', 600, 600) "
)


def shown(addon, name):
    return ev(addon, f"{name} ~= nil and {name}:IsShown()")


def status(addon):
    return ev(addon, f"{PICKER}.status:GetText()")


def pick(addon, over=None):
    """/dd pick with the mouse over a frame (a Lua expression) or over nothing."""
    addon.run(f"STUB.mouseOver = {over or 'nil'}")
    addon.slash("pick")


def watching(addon):
    return "PLAYER_REGEN_DISABLED" in addon.registered_events()


# /dd pick ---------------------------------------------------------------------------------------------------------------


def test_the_first_pick_only_opens_the_panel(addon):
    login(addon)
    addon.run(UNIT_FRAME)
    pick(addon, "MY")
    assert shown(addon, PICKER) and ev(addon, "ns.db.frame") == "PlayerFrame"
    assert "PlayerFrame" in ev(addon, f"{PICKER}.attached:GetText()")


def test_picking_again_over_a_frame_attaches_to_it(addon):
    login(addon)
    addon.run(UNIT_FRAME)
    pick(addon)
    pick(addon, "MY")
    assert ev(addon, "ns.db.frame") == "MyUnitFrame"
    assert status(addon) == "No known layout: using a plain fit."
    assert "MyUnitFrame" in ev(addon, f"{PICKER}.attached:GetText()")


def test_picking_over_nothing_changes_nothing(addon):
    login(addon)
    addon.run(UNIT_FRAME)
    pick(addon)
    pick(addon, "MY")
    pick(addon)
    assert ev(addon, "ns.db.frame") == "MyUnitFrame"
    assert "hover the unit frame first" in status(addon)


def test_the_panel_itself_is_not_a_frame_to_pick(addon):
    login(addon)
    pick(addon)
    pick(addon, PICKER)
    assert ev(addon, "ns.db.frame") == "PlayerFrame" and "hover the unit frame first" in status(addon)


@pytest.mark.parametrize(("easyframes", "name"), [(False, "Blizzard"), (True, "EasyFrames")])
def test_picking_the_player_frame_says_how_it_was_fitted(addon, easyframes, name):
    if easyframes:
        addon.STUB.addEasyFrames()
    login(addon)
    addon.run(UNIT_FRAME)
    pick(addon)
    pick(addon, "MY")
    pick(addon, "PlayerFrame")
    assert status(addon) == f"Fitted as {name}." and ev(addon, "ns.db.frame") == "PlayerFrame"


def test_reset_goes_back_to_the_default_player_frame(addon):
    login(addon)
    addon.run(UNIT_FRAME)
    pick(addon)
    pick(addon, "MY")
    addon.run(f"STUB.rowWidgets({PICKER}, 'Reset')[1]:Click()")
    assert ev(addon, "ns.db.frame") == "PlayerFrame" and status(addon) == "Back on the default player frame."


def test_close_and_escape_and_combat_close_the_picker(addon):
    login(addon)
    for how in ("close", "escape", "combat"):
        addon.slash("pick")
        assert shown(addon, PICKER)
        if how == "close":
            addon.run(f"STUB.rowWidgets({PICKER}, 'Close')[1]:Click()")
        elif how == "escape":
            addon.STUB.escape()
        else:
            addon.STUB.setCombat(True)
        assert not shown(addon, PICKER), f"{how} did not close the picker"
        addon.STUB.setCombat(False)


# Test all ---------------------------------------------------------------------------------------------------------------


def run_to_the_end(addon, limit=130):
    """Play the whole run at 60 fps; the labels shown on the way as 'School Step'."""
    seen = set()
    for _ in range(limit * 2):
        addon.tick(1 / 60, 30)
        if not shown(addon, RUNNER):
            break
        seen.add(ev(addon, f"{RUNNER}.school:GetText() .. ' ' .. {RUNNER}.kind:GetText()"))
    return seen


def record_hits(addon):
    addon.run(
        "HITS = {} local real = ns.TestHit ns.TestHit = function(s, ...) HITS[#HITS + 1] = s.key return real(s, ...) end"
    )


def test_test_all_starts_with_the_first_hit_and_a_progress_panel(addon):
    login(addon)
    record_hits(addon)
    addon.run("ns.Test('all')")
    assert shown(addon, RUNNER) and ev(addon, f"STUB.state({RUNNER}).scripts.OnUpdate") is not None
    assert ev(addon, "#HITS") == 1 and ev(addon, "HITS[1]") == "physical"
    assert ev(addon, f"{RUNNER}.school:GetText()") == "Physical"
    assert ev(addon, f"{RUNNER}.kind:GetText()") == "Single hit"
    assert ev(addon, f"{RUNNER}.count:GetText()") == "Step 1 of 14"
    assert addon.list(addon.STUB.sounds)[-1] == 841


def test_test_all_plays_each_type_once_then_three_in_a_row_and_ends_by_itself(addon):
    login(addon)
    record_hits(addon)
    addon.run("ns.Test('all')")
    seen = run_to_the_end(addon)
    assert not shown(addon, RUNNER) and ev(addon, f"STUB.state({RUNNER}).scripts.OnUpdate") is None
    hits = addon.list(addon.run("return HITS"))
    assert len(hits) == 28
    for school in SCHOOLS:
        assert hits.count(school) == 4, f"{school} was hit {hits.count(school)} times"
    assert {"Frost Single hit", "Frost Three hits in a row", "Arcane Done"} <= seen, sorted(seen)
    finish(addon)
    assert_clean(addon)


def test_the_progress_bar_fills_as_it_goes(addon):
    login(addon)
    addon.run("ns.Test('all')")
    assert ev(addon, f"{RUNNER}.bar:GetValue()") == 0
    addon.tick(1 / 60, 60)
    first = ev(addon, f"{RUNNER}.bar:GetValue()")
    assert 0 < first < 1
    addon.tick(1 / 60, 60 * 4)
    assert ev(addon, f"{RUNNER}.bar:GetValue()") > first
    assert ev(addon, f"select(2, {RUNNER}.bar:GetMinMaxValues())") == 14


def test_the_bar_is_drawn_with_the_cast_bars_art(addon):
    login(addon)
    addon.run("ns.Test('all')")
    assert ev(addon, f"STUB.state({RUNNER}.bar:GetStatusBarTexture()).atlas") == "ui-castingbar-filling-standard"


def test_pressing_test_all_again_starts_over(addon):
    login(addon)
    record_hits(addon)
    addon.run("ns.Test('all')")
    addon.tick(1 / 60, 60 * 5)
    addon.run("ns.Test('all')")
    assert ev(addon, f"{RUNNER}.count:GetText()") == "Step 1 of 14"


def test_stop_cancels_the_run(addon):
    login(addon)
    record_hits(addon)
    addon.run("ns.Test('all')")
    addon.run(f"STUB.rowWidgets({RUNNER}, 'Stop')[1]:Click()")
    assert not shown(addon, RUNNER) and ev(addon, f"STUB.state({RUNNER}).scripts.OnUpdate") is None
    addon.tick(1 / 60, 60 * 20)
    assert ev(addon, "#HITS") == 1, "it kept hitting after Stop"
    finish(addon)
    assert_clean(addon)


def test_escape_and_combat_close_the_run(addon):
    login(addon)
    for how in ("escape", "combat"):
        addon.run("ns.Test('all')")
        assert shown(addon, RUNNER)
        if how == "escape":
            addon.STUB.escape()
        else:
            addon.STUB.setCombat(True)
        assert not shown(addon, RUNNER) and ev(addon, f"STUB.state({RUNNER}).scripts.OnUpdate") is None
        addon.STUB.setCombat(False)


# where the panel goes ---------------------------------------------------------------------------------------------------
# tests/dd.lua's layout: the portrait is (100..160, 140..200), the bar ends at 311, the screen is 1920x1080. The panel is
# 280x128; the gap above the art is 1.25 portraits (75), to its right 0.75 (45), the screen margin 16.


def panel_at(addon):
    p, _, rp, x, y = addon.run(f"return {RUNNER}:GetPoint(1)")
    return p, rp, x, y


def test_the_panel_goes_above_the_frame_clear_of_its_art_and_shade(addon):
    login(addon)
    addon.run("ns.Test('all')")
    point, rel, x, y = panel_at(addon)
    assert (point, rel) == ("BOTTOMLEFT", "BOTTOMLEFT")
    assert x == pytest.approx((100 + 311 - 280) / 2)  # centred on the art
    assert y == pytest.approx(200 + 75)  # the portrait's top, then the gap above


def test_the_panel_moves_off_the_options_window(addon):
    login(addon)
    addon.run("ns.OpenOptions()")
    addon.run(f"{OPTIONS}:ClearAllPoints() {OPTIONS}:SetPoint('BOTTOMLEFT', UIParent, 'BOTTOMLEFT', 0, 250)")
    addon.run("ns.Test('all')")
    point, _, x, y = panel_at(addon)
    assert point == "BOTTOMLEFT"
    assert x == pytest.approx(311 + 45) and y == pytest.approx((200 + 140 - 128) / 2)  # to the right, level with it


def test_a_frame_that_is_not_showing_leaves_the_panel_under_the_default_spot(addon):
    login(addon)
    addon.run("PlayerFrame:Hide()")
    addon.run("ns.Test('all')")
    assert panel_at(addon) == ("TOPLEFT", "TOPLEFT", 20, -170)


# the combat watch --------------------------------------------------------------------------------------------------------


def test_the_combat_event_is_watched_only_while_a_panel_shows(addon):
    login(addon)
    assert not watching(addon)
    addon.slash("pick")
    assert watching(addon)
    addon.run("ns.Test('all')")
    addon.run(f"{PICKER}:Hide()")
    assert watching(addon), "the run is still showing"
    addon.run(f"{RUNNER}:Hide()")
    assert not watching(addon), "the combat event is still watched with both panels closed"
