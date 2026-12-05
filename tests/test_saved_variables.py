# SPDX-License-Identifier: GPL-3.0-or-later
"""SavedVariables: defaults on a fresh install, values clamped and tidied on load, and the upgrade of a real older save."""

from pathlib import Path

import pytest

FIXTURES = Path(__file__).resolve().parent / "fixtures"


def db(addon):
    return addon.to_py(addon.G.DynamicDamageDB)


def login_with_fixture(addon, name):
    """Log in over a real saved file (Lua, as the client writes it)."""
    addon.load()
    addon.lua.execute((FIXTURES / name).read_text(encoding="utf-8"))
    return addon.login()


def test_fresh_install_defaults(addon):
    d = db(addon.login())
    assert d["schema"] == 2
    assert d["off"] == {}  # every school on
    assert d["style"] == "both" and d["shade"] is True and d["shadeAlways"] is True
    assert d["strength"] == 1 and d["duration"] == 1 and d["meleePulse"] == 0.9 and d["meleeSlash"] is True
    assert d["hideCombatGlow"] is True and d["barFlash"] is False and d["frameLook"] == "auto"
    assert d["numbers"] is True and d["numSize"] == 20 and d["numOutline"] == "THICKOUTLINE"
    assert d["minimap"] == {"hide": False, "minimapPos": 200}


def test_out_of_range_values_are_clamped(addon):
    d = db(addon.login({"DynamicDamageDB": {"schema": 2, "strength": 9, "duration": 0, "numSize": 99.6}}))
    assert d["strength"] == 3 and d["duration"] == 0.5 and d["numSize"] == 40


@pytest.mark.parametrize(
    ("saved", "kept"),
    [("blizzard", "blizzard"), ("easyframes", "easyframes"), ("nonsense", "auto"), (7, "auto")],
)
def test_unknown_frame_look_goes_back_to_auto(addon, saved, kept):
    d = db(addon.login({"DynamicDamageDB": {"schema": 2, "frameLook": saved}}))
    assert d["frameLook"] == kept


def test_tidy_drops_junk(addon):
    d = db(
        addon.login(
            {
                "DynamicDamageDB": {
                    "schema": 2,
                    "off": {"fire": True, "frost": "yes", "arcane": False},
                    "optPos": ["RIGHT", 5],
                    "numFont": "",
                    "numOutline": "GLOW",
                }
            }
        )
    )
    assert d["off"] == {"fire": True}  # only "school = true" entries stay
    assert d["optPos"] == ["RIGHT", "RIGHT", -160, 40]  # a broken position: the default
    assert d["numFont"] != "" and d["numOutline"] == "THICKOUTLINE"


def test_upgrade_from_0_15(addon):
    """A real 0.15 save: the boolean minimap and its angle become LibDBIcon's table, the hidden looks' settings go."""
    d = db(login_with_fixture(addon, "sv_0_15.lua"))
    assert d["schema"] == 2
    assert d["minimap"]["hide"] is False
    assert d["minimap"]["minimapPos"] == pytest.approx(350.344, abs=0.01)
    for gone in ("minimapAngle", "frostStyle", "shadowStyle"):
        assert gone not in d
    assert d["optPos"][:2] == ["RIGHT", "RIGHT"] and d["optPos"][2] == pytest.approx(-256.80, abs=0.01)
    assert d["strength"] == 2  # the player's own choices stay
    assert d["frame"] == "PlayerFrame"


def test_upgrade_keeps_a_hidden_minimap_button(addon):
    d = db(addon.login({"DynamicDamageDB": {"schema": 1, "minimap": False, "minimapAngle": -30}}))
    assert d["minimap"] == {"hide": True, "minimapPos": 330}
