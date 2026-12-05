# SPDX-License-Identifier: GPL-3.0-or-later
"""The slash command: /dd and /dynamicdamage (the kit's standard set plus test, pick and frame)."""

import pytest
from helpers import OPTIONS, PREFIX, ev, finish, login, says

TEST_HELP = "/dd test <physical|holy|fire|nature|frost|shadow|arcane|all|mix> [big|burst], /dd test frost bolt|slash"


def options_shown(addon):
    return ev(addon, f"{OPTIONS} ~= nil and {OPTIONS}:IsShown()")


def status_lines(addon):
    return addon.list(addon.run("return ns.kit.StatusLines()"))


def recording(addon):
    """Note every ns.Test call (what `/dd test` ends up asking for)."""
    addon.run("TESTS = {} local real = ns.Test ns.Test = function(...) TESTS[#TESTS + 1] = {...} return real(...) end")


def tests(addon):
    return addon.to_py(addon.run("return TESTS"))


def test_command_names(addon):
    login(addon)
    assert addon.G.SLASH_DYNAMICDAMAGE1 == "/dd"
    assert addon.G.SLASH_DYNAMICDAMAGE2 == "/dynamicdamage"
    assert ev(addon, "SlashCmdList.DYNAMICDAMAGE ~= nil")


def test_bare_command_toggles_the_options(addon):
    login(addon)
    addon.slash("")
    assert options_shown(addon)
    addon.slash("")
    assert not options_shown(addon)


def test_status_opens_the_status_window_with_the_settings(addon):
    login(addon)
    addon.slash("status")
    assert ev(addon, "DynamicDamageStatusFrame:IsShown()")
    lines = status_lines(addon)
    assert lines[1] == "Look: both, strength 100%, duration 100%, shade on (always), numbers on, bar flash off"
    assert "Schools off: none" in lines
    assert any(line.startswith("Frame: blizzard, P 60.0") for line in lines)
    assert any(line.startswith("Layers: frame PlayerFrame LOW/") for line in lines)
    assert "Errors this session: 0" in lines and "Minimap button: shown" in lines


def test_status_follows_the_settings(addon):
    login(addon)
    addon.run("ns.db.style, ns.db.strength, ns.db.barFlash = 'glow', 1.5, true")
    addon.run("ns.SetEnabled('fire', false) ns.SetEnabled('frost', false)")
    lines = status_lines(addon)
    assert lines[1] == "Look: glow, strength 150%, duration 100%, shade on (always), numbers on, bar flash on"
    assert "Schools off: fire, frost" in lines


def test_status_goes_to_chat_without_the_text_box_template(addon):
    addon.STUB.missing["ScrollingEditBoxTemplate"] = True
    login(addon)
    addon.slash("status")
    assert says(addon, "Schools off: none")


def test_help_lists_the_commands(addon):
    login(addon)
    addon.slash("help")
    assert addon.chat[0] == PREFIX + "commands:"
    for line in (
        "  /dd - open or close the options",
        "  /dd help - this list",
        "  /dd status - a copyable status report",
        "  /dd debug - on|off: the debug log (status shows it)",
        "  /dd pick - pick the frame the effects sit on (hover it, then /dd pick again)",
        "  /dd frame - <FrameName>: attach to a frame by its name",
        "  /dd minimap - on|off: show or hide the minimap button",
    ):
        assert PREFIX + line in addon.chat
    assert any(line.startswith(PREFIX + "  /dd test - ") for line in addon.chat)


@pytest.mark.parametrize("gone", ["log", "geo", "layers", "framelook", "shadowstyle", "froststyle"])
def test_the_old_diagnostic_commands_are_gone(addon, gone):
    login(addon)
    addon.slash(gone)
    assert addon.chat == [PREFIX + f"unknown command '{gone}'. Try /dd help."]


def test_commands_are_case_insensitive_and_trimmed(addon):
    login(addon)
    addon.slash("  STATUS ")
    assert ev(addon, "DynamicDamageStatusFrame:IsShown()")


def test_debug_switch(addon):
    login(addon)
    addon.slash("debug on")
    assert ev(addon, "ns.db.debug") is True and says(addon, PREFIX + "debug log on.")
    addon.slash("debug off")
    assert ev(addon, "ns.db.debug") is False and says(addon, PREFIX + "debug log off.")


# /dd test --------------------------------------------------------------------------------------------------------------


@pytest.mark.parametrize("school", ["physical", "holy", "fire", "nature", "frost", "shadow", "arcane"])
def test_test_hits_one_school(addon, school):
    login(addon)
    recording(addon)
    addon.slash(f"test {school}")
    assert tests(addon) == [[school, False]]  # (school, big)
    assert ev(addon, f"ns.byKey({school!r}).flashAt") != -99
    finish(addon)


def test_test_big_and_the_frost_looks(addon):
    login(addon)
    recording(addon)
    addon.slash("test fire big")
    addon.slash("test frost bolt")
    addon.slash("test frost slash")
    assert addon.run("return TESTS[1][1], TESTS[1][2]") == ("fire", True)
    assert addon.run("return TESTS[2][1], TESTS[2][3]") == ("frost", "bolt")
    assert addon.run("return TESTS[3][1], TESTS[3][3]") == ("frost", "slash")


def test_test_burst_plays_five_hits_in_a_row_the_third_a_frostbolt(addon):
    login(addon)
    recording(addon)
    addon.slash("test frost burst")
    addon.advance(3)
    assert ev(addon, "#TESTS") == 5
    assert addon.run("return TESTS[3][1], TESTS[3][3]") == ("frost", "bolt")
    finish(addon)


def test_test_mix_and_test_all(addon):
    login(addon)
    addon.slash("test mix")
    assert ev(addon, "ns.byKey('fire').flashAt") != -99 and ev(addon, "ns.byKey('frost').flashAt") != -99
    finish(addon)
    addon.slash("test all")
    assert ev(addon, "DynamicDamageTestRun:IsShown()")
    addon.slash("test")  # no school: every type
    assert ev(addon, "DynamicDamageTestRun:IsShown()")


@pytest.mark.parametrize("args", ["bogus", "bogus big", "fir"])
def test_a_bad_test_argument_prints_the_help(addon, args):
    login(addon)
    recording(addon)
    addon.slash(f"test {args}")
    assert addon.chat == [PREFIX + TEST_HELP]
    assert ev(addon, "#TESTS") == 0


# /dd pick and /dd frame ------------------------------------------------------------------------------------------------


def test_pick_opens_the_picker(addon):
    login(addon)
    addon.slash("pick")
    assert ev(addon, "DynamicDamagePicker:IsShown()")


def test_frame_attaches_to_a_named_frame(addon):
    login(addon)
    addon.run("CreateFrame('Frame', 'MyUnitFrame', UIParent)")
    addon.slash("frame MyUnitFrame")
    assert ev(addon, "ns.db.frame") == "MyUnitFrame" and says(addon, PREFIX + "attached to MyUnitFrame")
    addon.slash("frame PlayerFrame")
    assert ev(addon, "ns.db.frame") == "PlayerFrame"


def test_frame_with_an_unknown_name_says_so_and_changes_nothing(addon):
    login(addon)
    addon.slash("frame Nope")
    assert says(addon, PREFIX + "no frame named Nope") and ev(addon, "ns.db.frame") == "PlayerFrame"


def test_frame_without_a_name_explains_itself(addon):
    login(addon)
    addon.slash("frame")
    assert says(addon, "/dd frame <FrameName>: attach to that frame")
