# SPDX-License-Identifier: GPL-3.0-or-later
"""The options window: it opens and closes (with a sound, on combat, on X and Esc), every control edits its setting, reset
icons put defaults back, and rows under a "Show" tickbox go dead while it is off."""

import pytest
from helpers import OPTIONS, SCHOOLS, SOUNDS, ev, finish, login, open_options, row_disabled, snapshot, widgets

# Records which template each frame was made from (the stub keeps no record of that).
RECORD = (
    "STUB.templateOf = setmetatable({}, { __mode = 'k' }) local real = CreateFrame "
    "CreateFrame = function(kind, name, parent, template, id) local f = real(kind, name, parent, template, id) "
    "STUB.templateOf[f] = template return f end"
)

# the sliders by their range, which is how the window says which is which
SLIDERS = {
    (0.5, 3): "strength",
    (0.5, 2): "duration",
    (0.4, 2): "meleePulse",
    (0.2, 2): "shadeStrength",
    (10, 40): "numSize",
}
DEFAULTS = {"strength": 1, "duration": 1, "meleePulse": 0.9, "shadeStrength": 1, "numSize": 20}
SET = {
    "strength": (1.47, 1.5),
    "duration": (1.47, 1.5),
    "meleePulse": (1.47, 1.5),
    "shadeStrength": (1.77, 1.8),
    "numSize": (24.4, 24),
}

# the rows that go dead under a "Show" tickbox
SHADE_ROWS = ["Always on", "Intensity"]
NUMBER_ROWS = ["Scrolling", "Colours", "Font", "Size", "Outline", "Preview"]


def count(addon, kind):
    return ev(addon, f"#{widgets(addon, kind)}")


def boxes(addon):
    return count(addon, "CheckButton")


def click_box(addon, i):
    addon.run(f"{widgets(addon, 'CheckButton')}[{i}]:Click()")


def sliders(addon):
    """{setting: index} for every slider."""
    found = {}
    for i in range(1, count(addon, "Slider") + 1):
        lo, hi = addon.run(f"local s = STUB.state({widgets(addon, 'Slider')}[{i}]) return s.min, s.max")
        found[SLIDERS[(lo, hi)]] = i
    return found


def resets(addon):
    return (
        "(function() local out = {} "
        f"for _, b in ipairs({widgets(addon, 'Button')}) do if b.isReset then out[#out + 1] = b end end return out end)()"
    )


def box_for(addon, key):
    """The index of the tickbox whose click flips this setting (the click is undone)."""
    for i in range(1, boxes(addon) + 1):
        was = ev(addon, f"ns.db.{key}")
        click_box(addon, i)
        flipped = ev(addon, f"ns.db.{key}") != was
        click_box(addon, i)
        if flipped:
            return i
    raise AssertionError(f"no tickbox for {key}")


# opening and closing --------------------------------------------------------------------------------------------------


def test_the_window_is_not_built_until_it_is_asked_for(addon):
    login(addon)
    assert ev(addon, f"{OPTIONS} == nil")


def test_it_opens_with_a_sound_and_closes_with_one(addon):
    login(addon)
    open_options(addon)
    assert addon.list(addon.STUB.sounds)[-1] == SOUNDS["tab"], "no open sound"
    addon.run(f"{OPTIONS}:Hide()")
    sounds = addon.list(addon.STUB.sounds)
    assert sounds[-2:] == [SOUNDS["tab"]] * 2, "no close sound"


def test_the_options_window_is_a_dialog_in_the_escape_list_and_clamped(addon):
    login(addon)
    open_options(addon)
    state = addon.run(f"local s = STUB.state({OPTIONS}) return s.strata, s.clamped, s.movable")
    assert tuple(state) == ("DIALOG", True, True)
    assert OPTIONS in addon.list(addon.G.UISpecialFrames)


def test_toggling_shows_then_hides_it(addon):
    login(addon)
    addon.run("ns.ToggleOptions()")
    assert ev(addon, f"{OPTIONS}:IsShown()")
    addon.run("ns.ToggleOptions()")
    assert not ev(addon, f"{OPTIONS}:IsShown()")


def test_x_closes_it(addon):
    login(addon)
    open_options(addon)
    assert ev(addon, f"STUB.state({OPTIONS}.CloseButton).scripts.OnClick") is not None
    addon.run(f"{OPTIONS}.CloseButton:Click()")
    assert not ev(addon, f"{OPTIONS}:IsShown()")


def test_x_works_in_combat_without_the_panel_hider_the_client_refuses(addon):
    login(addon)
    addon.STUB.setCombat(True)
    open_options(addon)  # it can be opened and closed during the fight
    addon.run(f"{OPTIONS}.CloseButton:Click()")
    assert not ev(addon, f"{OPTIONS}:IsShown()")
    assert addon.list(addon.STUB.blocked) == []


def test_escape_closes_it(addon):
    login(addon)
    open_options(addon)
    addon.STUB.escape()
    assert not ev(addon, f"{OPTIONS}:IsShown()")


def test_combat_closes_it_and_the_combat_event_is_only_watched_while_it_shows(addon):
    login(addon)
    assert "PLAYER_REGEN_DISABLED" not in addon.registered_events()
    open_options(addon)
    assert "PLAYER_REGEN_DISABLED" in addon.registered_events()
    addon.STUB.setCombat(True)
    assert not ev(addon, f"{OPTIONS}:IsShown()"), "options stayed open in combat"
    assert addon.list(addon.STUB.sounds)[-1] == SOUNDS["tab"], "no close sound"
    assert "PLAYER_REGEN_DISABLED" not in addon.registered_events()


def test_a_drag_saves_where_it_ends(addon):
    login(addon)
    open_options(addon)
    addon.run(f"STUB.run({OPTIONS}.dragBar, 'OnDragStart')")
    assert ev(addon, f"STUB.state({OPTIONS}).moving")
    addon.run(f"{OPTIONS}:ClearAllPoints() {OPTIONS}:SetPoint('TOPLEFT', UIParent, 'TOPLEFT', 120, -90)")
    addon.run(f"STUB.run({OPTIONS}.dragBar, 'OnDragStop')")
    assert snapshot(addon)["optPos"] == ["TOPLEFT", "TOPLEFT", 120, -90]


def test_it_reopens_where_it_was_left(addon):
    login(addon, optPos=["TOPLEFT", "TOPLEFT", 120, -90])
    open_options(addon)
    assert addon.run(f"local p, _, rp, x, y = {OPTIONS}:GetPoint(1) return p, rp, x, y") == (
        "TOPLEFT",
        "TOPLEFT",
        120,
        -90,
    )


# tickboxes ------------------------------------------------------------------------------------------------------------


def test_every_tickbox_is_the_settings_panels_own_without_its_row_hover(addon):
    addon.run(RECORD)
    login(addon)
    open_options(addon)
    assert boxes(addon) == 16
    for i in range(1, 17):
        made = ev(addon, f"STUB.templateOf[{widgets(addon, 'CheckButton')}[{i}]]")
        assert made == "SettingsCheckboxTemplate", f"tickbox {i} built from {made}"
        assert ev(addon, f"STUB.state({widgets(addon, 'CheckButton')}[{i}]).scripts.OnEnter") is None, (
            "the Settings row hover is still on"
        )


def test_every_tickbox_toggles_its_setting_and_back(addon):
    login(addon)
    open_options(addon)
    for i in range(1, boxes(addon) + 1):
        before = snapshot(addon)
        click_box(addon, i)
        changed = snapshot(addon)
        assert changed != before, f"tickbox {i} changed nothing"
        click_box(addon, i)
        assert snapshot(addon) == before, f"tickbox {i} did not toggle back"
    heard = set(addon.list(addon.STUB.sounds))
    assert {856, 857} <= heard, "no tickbox sounds"


@pytest.mark.parametrize(
    ("key", "default"),
    [("meleeSlash", True), ("barFlash", False), ("hideCombatGlow", True), ("numScroll", True), ("numColours", True)],
)
def test_a_tickbox_edits_its_own_setting(addon, key, default):
    login(addon)
    open_options(addon)
    i = box_for(addon, key)
    assert ev(addon, f"{widgets(addon, 'CheckButton')}[{i}]:GetChecked()") is default
    click_box(addon, i)
    assert ev(addon, f"ns.db.{key}") is (not default)


def test_the_boxes_show_the_saved_settings_each_time_it_opens(addon):
    login(addon, barFlash=True)
    open_options(addon)
    i = box_for(addon, "barFlash")
    assert ev(addon, f"{widgets(addon, 'CheckButton')}[{i}]:GetChecked()") is True
    addon.run(f"{OPTIONS}:Hide() ns.db.barFlash = false {OPTIONS}:Show()")
    assert ev(addon, f"{widgets(addon, 'CheckButton')}[{i}]:GetChecked()") is False


def test_a_school_tickbox_switches_it_off_and_on(addon):
    login(addon)
    open_options(addon)
    for school in ("physical", "holy", "fire", "nature", "frost", "shadow", "arcane"):
        assert ev(addon, f"ns.IsEnabled({school!r})")
    for i in range(1, 8):  # the damage types come first
        click_box(addon, i)
    assert addon.to_py(ev(addon, "ns.db.off")) == dict.fromkeys(
        ["physical", "holy", "fire", "nature", "frost", "shadow", "arcane"], True
    )
    for i in range(1, 8):
        click_box(addon, i)
    assert addon.to_py(ev(addon, "ns.db.off")) == {}


@pytest.mark.parametrize("school", SCHOOLS)
def test_each_school_has_a_test_button_and_a_burst_button(addon, school):
    login(addon)
    open_options(addon)
    label = school.capitalize()
    texts = addon.list(
        addon.run(
            "local out = {} "
            f"for _, w in ipairs(STUB.rowWidgets({OPTIONS}, {label!r})) do "
            "if STUB.isA(w, 'Button') and w:GetText() then out[#out + 1] = w:GetText() end end return out"
        )
    )
    assert texts == ["Test", "x5"]
    press = (
        f"for _, w in ipairs(STUB.rowWidgets({OPTIONS}, {label!r})) do if w:GetText() == '%s' then w:Click() end end"
    )
    addon.run(press % "Test")
    assert ev(addon, f"ns.byKey({school!r}).flashAt") != -99, "Test did not hit"
    finish(addon)
    before = addon.pending_timers()
    addon.run(press % "x5")
    assert addon.pending_timers() == before + 5, "x5 did not queue five hits"


# sliders and reset icons ----------------------------------------------------------------------------------------------


def test_there_is_one_slider_per_numeric_setting(addon):
    login(addon)
    open_options(addon)
    assert set(sliders(addon)) == set(DEFAULTS)


def test_the_sliders_set_their_values(addon):
    login(addon)
    open_options(addon)
    for key, i in sliders(addon).items():
        raw, want = SET[key]
        addon.run(f"{widgets(addon, 'Slider')}[{i}]:SetValue({raw})")
        assert ev(addon, f"ns.db.{key}") == pytest.approx(want), key


def test_a_slider_is_clamped_to_its_range(addon):
    login(addon)
    open_options(addon)
    i = sliders(addon)["strength"]
    addon.run(f"{widgets(addon, 'Slider')}[{i}]:SetValue(99)")
    assert ev(addon, "ns.db.strength") == 3


def test_reset_icons_show_only_off_the_default_and_put_the_default_back(addon):
    login(addon)
    open_options(addon)
    icons = ev(addon, f"#{resets(addon)}")
    assert icons == 5
    assert not any(ev(addon, f"{resets(addon)}[{i}]:IsShown()") for i in range(1, icons + 1))
    for key, i in sliders(addon).items():
        addon.run(f"{widgets(addon, 'Slider')}[{i}]:SetValue({SET[key][0]})")
    assert all(ev(addon, f"{resets(addon)}[{i}]:IsShown()") for i in range(1, icons + 1))
    for i in range(1, icons + 1):
        addon.run(f"{resets(addon)}[{i}]:Click()")
    for key, default in DEFAULTS.items():
        assert ev(addon, f"ns.db.{key}") == default, key
    assert not any(ev(addon, f"{resets(addon)}[{i}]:IsShown()") for i in range(1, icons + 1))
    assert ev(addon, f"STUB.state({widgets(addon, 'Slider')}[{sliders(addon)['strength']}]).value") == 1


def test_a_changed_size_is_kept_whole(addon):
    login(addon)
    open_options(addon)
    addon.run(f"{widgets(addon, 'Slider')}[{sliders(addon)['numSize']}]:SetValue(24.6)")
    assert ev(addon, "ns.db.numSize") == 25


# dropdowns ------------------------------------------------------------------------------------------------------------


def dropdowns(addon):
    """The menu buttons: (their Lua expressions, their entries)."""
    out = []
    n = ev(
        addon,
        "#(function() local out = {} for _, f in ipairs(STUB.frames) do if STUB.state(f).menu then "
        "out[#out + 1] = f end end return out end)()",
    )
    for i in range(1, n + 1):
        expr = (
            "(function() local out = {} for _, f in ipairs(STUB.frames) do if STUB.state(f).menu then "
            f"out[#out + 1] = f end end return out end)()[{i}]"
        )
        out.append((expr, addon.list(addon.run(f"return STUB.menuTexts({expr})"))))
    return out


def test_the_dropdowns_are_the_steppers_kind_with_a_menu_button(addon):
    addon.run(RECORD)
    login(addon)
    open_options(addon)
    hosts = ev(
        addon,
        "(function() local n = 0 for f, t in pairs(STUB.templateOf) do "
        "if t == 'DynamicDamageDropdownWithSteppersTemplate' then n = n + 1 end end return n end)()",
    )
    assert hosts == 4, "Style, Player frame type, Font and Outline"
    assert len(dropdowns(addon)) == 4


def test_the_style_dropdown_picks_the_look(addon):
    login(addon)
    open_options(addon)
    style = next(expr for expr, texts in dropdowns(addon) if "Glow only" in texts)
    assert [*dict.fromkeys(addon.list(addon.run(f"return STUB.menuTexts({style})")))] == [
        "Glow & effects",
        "Glow only",
        "Effects only",
    ]
    addon.run(f"STUB.pick({style}, 'Glow only')")
    assert ev(addon, "ns.db.style") == "glow"


def test_the_outline_dropdown_picks_an_outline(addon):
    login(addon)
    open_options(addon)
    outline = next(expr for expr, texts in dropdowns(addon) if "Thick outline" in texts)
    addon.run(f"STUB.pick({outline}, 'Outline')")
    assert ev(addon, "ns.db.numOutline") == "OUTLINE"


def test_the_font_dropdown_lists_the_clients_fonts(addon):
    login(addon)
    open_options(addon)
    fonts = next(texts for _, texts in dropdowns(addon) if "Friz Quadrata" in texts)
    assert fonts == ["Friz Quadrata", "Arial Narrow", "Skurri", "Morpheus"]


FRAME_TYPES = [
    "Blizzard",
    "Easy Frames",
    "EllesmereUI",
    "EllesmereUI, Blizzard style",
    "EllesmereUI, Classic",
    "FlareUI",
    "FlareUI, Modern",
    "FlareUI, Modern, no portrait",
    "DaylightUI",
    "EnhanceQoL",
]


@pytest.mark.parametrize("easyframes", [False, True], ids=["blizzard", "easyframes"])
def test_the_frame_type_dropdown_names_what_it_found_then_lists_every_look(addon, easyframes):
    if easyframes:
        addon.STUB.addEasyFrames()
    login(addon)
    open_options(addon)
    entries = next(texts for _, texts in dropdowns(addon) if texts[0].startswith("Auto"))
    assert entries == [("Auto (Easy Frames)" if easyframes else "Auto (Blizzard)"), *FRAME_TYPES]


def test_picking_a_frame_type_forces_that_look(addon):
    login(addon)
    open_options(addon)
    frame_type = next(expr for expr, texts in dropdowns(addon) if texts[0].startswith("Auto"))
    addon.run(f"STUB.pick({frame_type}, 'Easy Frames')")
    assert ev(addon, "ns.db.frameLook") == "easyframes"
    assert ev(addon, "ns.fx.geo.profile") == "easyframes" and ev(addon, "ns.fx.geo.detected") == "blizzard"
    addon.run(f"STUB.pick({frame_type}, 'Auto (Blizzard)')")
    assert ev(addon, "ns.db.frameLook") == "auto" and ev(addon, "ns.fx.geo.profile") == "blizzard"


# rows that go dead ----------------------------------------------------------------------------------------------------


def dead(addon, rows):
    return [r for r in rows if row_disabled(addon, r)]


@pytest.mark.parametrize(
    ("key", "rows"),
    [("shade", SHADE_ROWS), ("numbers", NUMBER_ROWS)],
    ids=["background shade", "hit numbers"],
)
def test_rows_under_a_show_tickbox_go_dead_while_it_is_off(addon, key, rows):
    login(addon)
    open_options(addon)
    assert dead(addon, rows) == [], "rows are dead with everything on"
    box = box_for(addon, key)
    click_box(addon, box)
    assert ev(addon, f"ns.db.{key}") is False
    assert dead(addon, rows) == rows
    click_box(addon, box)
    assert ev(addon, f"ns.db.{key}") is True
    assert dead(addon, rows) == [], "rows are still dead with it on again"


def test_dead_rows_stay_dead_when_the_window_is_reopened_with_the_setting_off(addon):
    login(addon, shade=False)
    open_options(addon)
    assert dead(addon, SHADE_ROWS) == SHADE_ROWS
    addon.run(f"{OPTIONS}:Hide() ns.db.shade = true {OPTIONS}:Show()")
    assert dead(addon, SHADE_ROWS) == []


def test_a_row_that_is_not_under_a_show_tickbox_stays_alive(addon):
    login(addon, shade=False, numbers=False)
    open_options(addon)
    assert dead(addon, ["Strength", "Duration", "Melee pulse", "Melee slash", "Bar flash", "Style"]) == []


# hide combat glow on frames that cannot use it ---------------------------------------------------------------------------


def glow_notes(addon):
    texts = addon.list(addon.run(f"return STUB.texts({OPTIONS})"))
    return [t for t in texts if "combat glow" in t and ("draws its own" in t or "no combat glow" in t)]


def test_hide_combat_glow_is_live_on_blizzards_and_easyframes_frames(addon):
    login(addon)
    open_options(addon)
    assert not row_disabled(addon, "Hide combat glow") and glow_notes(addon) == []


def test_hide_combat_glow_greys_out_on_a_suite_that_draws_its_own_glow(addon):
    login(addon)
    open_options(addon)
    addon.run(
        "ns.fx.desc = { key = 'flareui', provider = { key = 'flareui' }, ownGlow = 'FlareUI' } ns.RefreshOptions()"
    )
    assert row_disabled(addon, "Hide combat glow")
    assert glow_notes(addon) == ["FlareUI draws its own combat glow: turn it off in FlareUI."]


def test_hide_combat_glow_says_when_the_frame_has_none(addon):
    login(addon)
    open_options(addon)
    addon.run("ns.fx.desc = { key = 'ellesmere', provider = { key = 'ellesmere' } } ns.RefreshOptions()")
    assert row_disabled(addon, "Hide combat glow")
    assert glow_notes(addon) == ["Your frame has no combat glow to hide."]


def test_hide_combat_glow_comes_back_when_the_frame_does(addon):
    login(addon)
    open_options(addon)
    addon.run(
        "REAL = ns.fx.desc ns.fx.desc = { key = 'ellesmere', provider = { key = 'ellesmere' } } ns.RefreshOptions()"
    )
    assert row_disabled(addon, "Hide combat glow")
    addon.run("ns.fx.desc = REAL ns.RefreshOptions()")
    assert not row_disabled(addon, "Hide combat glow") and glow_notes(addon) == []
