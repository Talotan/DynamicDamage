# SPDX-License-Identifier: GPL-3.0-or-later
"""The minimap button (LibDBIcon through the kit) and the addon compartment entry."""

from pathlib import Path

from helpers import OPTIONS, PREFIX, ev, login, says

REPO = Path(__file__).resolve().parents[1]

BUTTON = "STUB.icons.DynamicDamage"
HINTS = [
    "Dynamic Damage",
    "<Left-click: options>",
    "<Right-click: test every damage type>",
    "<Shift + right-click: hide this button>",
]


def tooltip(addon):
    return addon.list(addon.run("return STUB.tooltipLines(GameTooltip)"))


def click(addon, mouse, shift=False):
    addon.STUB.mods.shift = shift
    addon.run(f"{BUTTON}.object.OnClick(nil, '{mouse}')")
    addon.STUB.mods.shift = False


def button_shown(addon):
    return ev(addon, f"{BUTTON}.button:IsShown()")


def options_shown(addon):
    return ev(addon, f"{OPTIONS} ~= nil and {OPTIONS}:IsShown()")


def test_the_launcher_is_registered_with_its_icon_and_the_saved_table(addon):
    login(addon)
    assert ev(addon, f"{BUTTON}.object.type") == "launcher"
    assert ev(addon, f"{BUTTON}.db == ns.db.minimap")
    assert addon_file(ev(addon, f"{BUTTON}.object.icon")).with_suffix(".tga").is_file()
    assert button_shown(addon)


def addon_file(game_path: str) -> Path:
    """An `Interface\\AddOns\\DynamicDamage\\...` texture path as a file in this repo."""
    prefix = "Interface\\AddOns\\DynamicDamage\\"
    assert game_path.startswith(prefix), game_path
    return REPO.joinpath(*game_path[len(prefix) :].split("\\"))


def test_the_addons_list_icon_is_a_file_of_ours():
    toc = (REPO / "DynamicDamage.toc").read_text(encoding="utf-8")
    icon = next(line.split(":", 1)[1].strip() for line in toc.splitlines() if line.startswith("## IconTexture:"))
    assert addon_file(icon).with_suffix(".tga").is_file()


def test_the_saved_table_is_libdbicons_own(addon):
    login(addon)
    assert addon.to_py(ev(addon, "ns.db.minimap")) == {"hide": False, "minimapPos": 200}


def test_left_click_toggles_the_options(addon):
    login(addon)
    click(addon, "LeftButton")
    assert options_shown(addon)
    click(addon, "LeftButton")
    assert not options_shown(addon)


def test_right_click_tests_every_damage_type(addon):
    login(addon)
    click(addon, "RightButton")
    assert ev(addon, "DynamicDamageTestRun:IsShown()")
    assert not options_shown(addon)


def test_shift_right_click_hides_the_button_and_says_how_to_bring_it_back(addon):
    login(addon)
    click(addon, "RightButton", shift=True)
    assert ev(addon, "ns.db.minimap.hide") is True and not button_shown(addon)
    assert not ev(addon, "DynamicDamageTestRun ~= nil")
    assert says(addon, PREFIX + "minimap button hidden. Bring it back with /dd minimap on.")


def test_slash_brings_the_button_back_and_hides_it(addon):
    login(addon)
    click(addon, "RightButton", shift=True)
    addon.slash("minimap on")
    assert ev(addon, "ns.db.minimap.hide") is False and button_shown(addon)
    assert says(addon, PREFIX + "minimap button shown.")
    addon.slash("minimap off")
    assert ev(addon, "ns.db.minimap.hide") is True and not button_shown(addon)
    assert says(addon, PREFIX + "minimap button hidden.")


def test_minimap_without_an_argument_reports_the_state(addon):
    login(addon)
    addon.slash("minimap")
    assert says(addon, PREFIX + "minimap button shown.") and button_shown(addon)


def test_the_options_window_has_a_tickbox_for_it(addon):
    login(addon)
    addon.run("ns.OpenOptions()")
    box = f"STUB.rowWidgets({OPTIONS}, 'Minimap button')[1]"
    assert ev(addon, f"{box}:GetChecked()") is True
    addon.run(f"{box}:Click()")
    assert ev(addon, "ns.db.minimap.hide") is True and not button_shown(addon)
    addon.run(f"{box}:Click()")
    assert ev(addon, "ns.db.minimap.hide") is False and button_shown(addon)


def test_the_tickbox_follows_the_button_hidden_elsewhere(addon):
    login(addon)
    addon.run("ns.OpenOptions()")
    click(addon, "RightButton", shift=True)
    addon.run(f"{OPTIONS}:Hide() {OPTIONS}:Show()")
    assert ev(addon, f"STUB.rowWidgets({OPTIONS}, 'Minimap button')[1]:GetChecked()") is False


def test_the_button_keeps_its_position_and_hidden_state_across_sessions(addon):
    login(addon, minimap={"minimapPos": 196.26, "hide": True})
    assert not button_shown(addon)
    assert ev(addon, "ns.db.minimap.minimapPos") == 196.26


def test_the_button_tooltip(addon):
    login(addon)
    addon.run(f"GameTooltip:SetOwner(UIParent, 'ANCHOR_LEFT') {BUTTON}.object.OnTooltipShow(GameTooltip)")
    assert tooltip(addon) == HINTS


def test_compartment_click_toggles_the_options(addon):
    login(addon)
    addon.G.DynamicDamage_OnAddonCompartmentClick(None, "LeftButton")
    assert options_shown(addon)
    addon.G.DynamicDamage_OnAddonCompartmentClick(None, "LeftButton")
    assert not options_shown(addon)


def test_compartment_tooltip(addon):
    login(addon)
    addon.run("DynamicDamage_OnAddonCompartmentEnter(nil, UIParent)")
    assert ev(addon, "GameTooltip:IsShown()")
    assert tooltip(addon) == HINTS
    addon.run("DynamicDamage_OnAddonCompartmentLeave()")
    assert not ev(addon, "GameTooltip:IsShown()")


def test_without_the_minimap_libraries_the_compartment_still_works(addon):
    addon.STUB.libs["LibDBIcon-1.0"] = None
    login(addon)
    assert isinstance(ev(addon, "ns.kit.minimapError"), str)
    addon.G.DynamicDamage_OnAddonCompartmentClick(None, "LeftButton")
    assert options_shown(addon)
    addon.run("DynamicDamage_OnAddonCompartmentEnter(nil, UIParent)")
    assert tooltip(addon)[:2] == ["Dynamic Damage", "<Left-click: options>"]
    assert "<Shift + right-click: hide this button>" not in tooltip(addon)
    addon.slash("minimap on")
    assert any("button unavailable" in line for line in addon.chat)


def test_without_the_libraries_the_options_tickbox_is_off(addon):
    addon.STUB.libs["LibDBIcon-1.0"] = None
    login(addon)
    addon.run("ns.OpenOptions()")
    assert ev(addon, f"STUB.rowDisabled({OPTIONS}, 'Minimap button')")
