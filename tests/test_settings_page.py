# SPDX-License-Identifier: GPL-3.0-or-later
"""The page in the game's Settings (Esc > Options > AddOns > Dynamic Damage): one button that closes Settings and opens
the addon's own window; in combat the button is off, with the reason, and the combat events are watched only while the
page shows."""

from helpers import OPTIONS, ev, login

PAGE, BUTTON = "ns.settingsPage", "ns.settingsButton"


def show_page(addon):
    """The Settings panel opens, and shows the page."""
    addon.run(f"SettingsPanel:Show() {PAGE}:Hide() {PAGE}:Show()")


def reason(addon):
    return [t for t in addon.list(addon.run(f"return STUB.texts({PAGE})")) if "Not in combat" in t]


def test_the_page_is_registered_in_the_addons_settings(addon):
    login(addon)
    assert addon.STUB.settingsCategory.name == "Dynamic Damage"
    assert ev(addon, f"STUB.settingsCategory.frame == {PAGE}")


def test_the_page_has_one_button(addon):
    login(addon)
    assert ev(addon, f"{BUTTON}:GetText()") == "Open Dynamic Damage options"
    buttons = ev(addon, f"#STUB.widgets({PAGE}, 'Button')")
    assert buttons == 1
    assert ev(addon, f"#STUB.widgets({PAGE}, 'CheckButton')") == 0, "the page no longer copies the options"


def test_the_button_closes_settings_and_opens_the_window(addon):
    login(addon)
    show_page(addon)
    assert ev(addon, "SettingsPanel:IsShown()")
    addon.run(f"{BUTTON}:Click()")
    assert not ev(addon, "SettingsPanel:IsShown()"), "Settings stayed open over the window"
    assert ev(addon, f"{OPTIONS}:IsShown()")
    assert addon.taint == []


def test_the_button_does_not_close_the_window_if_it_is_already_open(addon):
    login(addon)
    addon.run("ns.OpenOptions()")
    show_page(addon)
    addon.run(f"{BUTTON}:Click()")
    assert ev(addon, f"{OPTIONS}:IsShown()")


def test_in_combat_the_button_is_off_and_says_why_and_comes_back_when_it_ends(addon):
    login(addon)
    show_page(addon)
    assert ev(addon, f"{BUTTON}:IsEnabled()") and reason(addon) == []
    addon.STUB.setCombat(True)
    assert not ev(addon, f"{BUTTON}:IsEnabled()")
    assert len(reason(addon)) == 1
    addon.STUB.setCombat(False)
    assert ev(addon, f"{BUTTON}:IsEnabled()")
    assert reason(addon) == []


def test_a_click_that_gets_through_in_combat_does_nothing(addon):
    login(addon)
    show_page(addon)
    addon.STUB.setCombat(True)
    addon.run(f"STUB.run({BUTTON}, 'OnClick')")
    assert ev(addon, "SettingsPanel:IsShown()"), "Settings was closed in combat (it taints)"
    assert ev(addon, f"{OPTIONS} == nil or not {OPTIONS}:IsShown()")
    assert addon.taint == []


def test_opening_the_page_in_combat_starts_with_the_button_off(addon):
    login(addon)
    addon.STUB.setCombat(True)
    show_page(addon)
    assert not ev(addon, f"{BUTTON}:IsEnabled()") and len(reason(addon)) == 1


def test_the_combat_events_are_watched_only_while_the_page_shows(addon):
    login(addon)
    events = addon.registered_events
    assert not {"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"} & set(events())
    show_page(addon)
    assert {"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"} <= set(events())
    addon.run(f"{PAGE}:Hide()")
    assert not {"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED"} & set(events())
