# SPDX-License-Identifier: GPL-3.0-or-later
"""A client that lacks a template or an atlas the addon prefers: the options still build and work, the missing piece is
logged once (in the debug log: players can't act on it), and nothing errors."""

import pytest
from helpers import OPTIONS, ev, finish, login, open_options

LISTED = "(function() local n = 0 for _, line in ipairs(ns.kit.LogLines()) do if line:find('MISSING what=%s', 1, true) then n = n + 1 end end return n end)()"
# the tickboxes that work: the stub leaves a half-built frame behind a template that raises (the client makes none)
BOXES = (
    "(function() local out = {} "
    f"for _, f in ipairs(STUB.widgets({OPTIONS}, 'CheckButton')) do "
    "if STUB.state(f).scripts.OnClick then out[#out + 1] = f end end return out end)()"
)
SLIDERS = f"STUB.widgets({OPTIONS}, 'Slider')"

FALLBACKS = {
    "no-settings-checkbox": ["SettingsCheckboxTemplate"],
    "no-slider-template": ["MinimalSliderWithSteppersTemplate"],
    "no-steppers": ["DynamicDamageDropdownWithSteppersTemplate"],
    "no-dropdowns": ["DynamicDamageDropdownWithSteppersTemplate", "WowStyle1DropdownTemplate"],
    "basic-window": ["ButtonFrameTemplate"],
    "plain-window": ["ButtonFrameTemplate", "BasicFrameTemplateWithInset"],
    "no-close-button": ["ButtonFrameTemplate", "BasicFrameTemplateWithInset", "UIPanelCloseButton"],
    "no-tooltip-border": ["TooltipBackdropTemplate"],
    "everything-optional": [
        "SettingsCheckboxTemplate",
        "MinimalSliderWithSteppersTemplate",
        "DynamicDamageDropdownWithSteppersTemplate",
        "WowStyle1DropdownTemplate",
        "ButtonFrameTemplate",
        "BasicFrameTemplateWithInset",
        "UIPanelCloseButton",
        "TooltipBackdropTemplate",
        "ScrollingEditBoxTemplate",
    ],
}


def missing(addon, what):
    return ev(addon, LISTED % what)


def work_through_the_options(addon):
    """Open it, click every tickbox twice, move every slider, open the panels, close with X or Esc."""
    open_options(addon)
    for i in range(1, ev(addon, f"#{BOXES}") + 1):
        addon.run(f"{BOXES}[{i}]:Click()")
        addon.run(f"{BOXES}[{i}]:Click()")
    for i in range(1, ev(addon, f"#{SLIDERS}") + 1):
        addon.run(f"local s = {SLIDERS}[{i}] local lo, hi = s:GetMinMaxValues() s:SetValue((lo + hi) / 2)")
    addon.run("ns.Test('all')")
    addon.tick(1 / 60, 120)
    addon.slash("pick")
    addon.slash("status")
    addon.STUB.escape()
    assert not ev(addon, f"{OPTIONS}:IsShown()")
    finish(addon)


@pytest.mark.parametrize("gone", FALLBACKS.values(), ids=FALLBACKS.keys())
def test_a_missing_template_still_works(addon, gone):
    for template in gone:
        addon.STUB.missing[template] = True
    login(addon)
    addon.slash("debug on")
    work_through_the_options(addon)
    if ev(addon, f"{OPTIONS}.CloseButton") is not None:
        addon.STUB.setCombat(True)  # the stock X would call HideUIPanel, which the client refuses in combat
        open_options(addon)
        addon.run(f"{OPTIONS}.CloseButton:Click()")
        assert addon.list(addon.STUB.blocked) == []
    assert addon.on_update_count() == 0


def test_a_client_with_the_settings_tickbox_logs_nothing_missing(addon):
    login(addon)
    addon.slash("debug on")
    open_options(addon)
    assert missing(addon, "SettingsCheckboxTemplate") == 0


def test_without_the_settings_tickbox_the_options_still_build_and_one_line_says_so(addon):
    addon.STUB.missing["SettingsCheckboxTemplate"] = True
    login(addon)
    addon.slash("debug on")
    open_options(addon)
    assert ev(addon, f"#{BOXES}") == 16, "every tickbox was built from the atlas art instead"
    assert missing(addon, "SettingsCheckboxTemplate") == 1, "one line, not one per tickbox"


def test_without_the_atlases_either_the_classic_tickbox_is_used(addon):
    addon.STUB.missing["SettingsCheckboxTemplate"] = True
    addon.run("for k in pairs(STUB.atlases) do STUB.atlases[k] = nil end")
    login(addon)
    addon.slash("debug on")
    work_through_the_options(addon)
    open_options(addon)
    assert ev(addon, f"#{BOXES}") == 16
    assert missing(addon, "SettingsCheckboxTemplate") == 1


def test_without_the_cast_bars_atlases_the_test_runs_bar_is_a_plain_one(addon):
    addon.run("for k in pairs(STUB.atlases) do STUB.atlases[k] = nil end")
    login(addon)
    addon.slash("debug on")
    addon.run("ns.Test('all')")
    assert (
        ev(addon, "STUB.state(DynamicDamageTestRun.bar:GetStatusBarTexture()).file") == "Interface\\Buttons\\WHITE8X8"
    )
    assert missing(addon, "ui-castingbar-frame") == 1
    addon.tick(1 / 60, 60)


def test_with_the_cast_bars_atlases_nothing_is_missing(addon):
    login(addon)
    addon.slash("debug on")
    addon.run("ns.Test('all')")
    assert missing(addon, "ui-castingbar-frame") == 0


def test_without_dropdowns_the_choices_cycle_on_a_button(addon):
    addon.STUB.missing["DynamicDamageDropdownWithSteppersTemplate"] = True
    addon.STUB.missing["WowStyle1DropdownTemplate"] = True
    login(addon)
    open_options(addon)
    style = f"STUB.rowWidgets({OPTIONS}, 'Style')[1]"
    assert ev(addon, f"{style}:GetText()") == "Glow & effects"
    addon.run(f"{style}:Click()")
    assert ev(addon, f"{style}:GetText()") == "Glow only" and ev(addon, "ns.db.style") == "glow"
    addon.run(f"{style}:Click() {style}:Click()")
    assert ev(addon, "ns.db.style") == "both"


def test_without_the_slider_template_a_plain_slider_sets_the_value(addon):
    addon.STUB.missing["MinimalSliderWithSteppersTemplate"] = True
    login(addon)
    open_options(addon)
    addon.run(f"STUB.rowWidgets({OPTIONS}, 'Strength')[1]:SetValue(1.47)")
    assert ev(addon, "ns.db.strength") == 1.5


def test_without_the_status_text_box_status_goes_to_chat(addon):
    addon.STUB.missing["ScrollingEditBoxTemplate"] = True
    login(addon)
    addon.slash("status")
    assert any("Schools off: none" in line for line in addon.chat)
