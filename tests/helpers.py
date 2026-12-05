# SPDX-License-Identifier: GPL-3.0-or-later
"""Shared helpers for Dynamic Damage's tests. `addon` is a kitharness Addon; Lua runs with `ns` and `STUB` in scope.

The Lua helpers they call (STUB.play, STUB.litTextures, STUB.rowWidgets ...) live in tests/dd.lua."""

PREFIX = "|cffffd100Dynamic Damage|r: "
OPTIONS = "DynamicDamageOptions"
ROOT = "ns.fx.root"

# the sounds the addon plays (SOUNDKIT ids)
SOUNDS = {"tab": 841, "tick_on": 856, "tick_off": 857}

# school name -> its mask bit (the UNIT_COMBAT school mask)
BITS = {"physical": 1, "holy": 2, "fire": 4, "nature": 8, "frost": 16, "shadow": 32, "arcane": 64}
SCHOOLS = list(BITS)


def ev(addon, expr):
    """Evaluate a Lua expression."""
    return addon.run(f"return {expr}")


def db(addon, key):
    return ev(addon, f"ns.db.{key}")


def says(addon, text):
    """True when a chat line holds the text."""
    return any(text in line for line in addon.chat)


def login(addon, **settings):
    """Log in (with these settings over the defaults), and note what is drawn at rest: the effect is 'over' when
    nothing outside that is lit."""
    saved = {"DynamicDamageDB": {"schema": 2, **settings}} if settings else None
    addon.login(saved)
    rest(addon)
    return addon


def rest(addon):
    addon.run(f"STUB.baseline = STUB.shownTextures({ROOT})")


def lit(addon):
    """How many effect textures are showing (not counting what shows at rest)."""
    return int(ev(addon, f"#STUB.litTextures({ROOT}, STUB.baseline)"))


def playing(addon):
    """True while the effect driver has an OnUpdate (a hit is playing)."""
    return ev(addon, f"STUB.state({ROOT}).scripts.OnUpdate") is not None


def play(addon):
    """Run the effect at 60 fps until it ends: (frames, the most textures lit at once)."""
    return addon.run(f"return STUB.play({ROOT}, STUB.baseline)")


def finish(addon):
    """Let everything that is playing run out (the effect, a number, a test run's timers)."""
    play(addon)
    addon.tick(1 / 60, 150)


def assert_clean(addon):
    """Nothing is playing and nothing but the resting shade shows."""
    assert not playing(addon), "the effect driver keeps an OnUpdate"
    assert lit(addon) == 0, f"{lit(addon)} effect textures are still showing"
    assert addon.on_update_count() == 0, "a frame keeps an OnUpdate script"


def hit(addon, mask, amount=1234, action="WOUND", flag=""):
    """What the client fires for damage taken by the player."""
    addon.fire("UNIT_COMBAT", "player", action, flag, amount, mask)


def number(addon):
    """The hit number's text (a secret stays a secret)."""
    return ev(addon, "ns.numText:GetText()")


def window(addon):
    return ev(addon, OPTIONS)


def open_options(addon):
    addon.run("ns.OpenOptions()")
    assert ev(addon, f"{OPTIONS}:IsShown()")


def row(addon, text):
    """The widgets on an options row, by its label (or a button's text)."""
    return f"STUB.rowWidgets({OPTIONS}, {text!r})"


def row_disabled(addon, text):
    return ev(addon, f"STUB.rowDisabled({OPTIONS}, {text!r})")


def widgets(addon, kind, frame=OPTIONS):
    """Every widget of a class ("CheckButton", "Slider" ...) under a frame, as a Lua expression for the list."""
    return f"STUB.widgets({frame}, {kind!r})"


def snapshot(addon):
    """The saved settings as plain Python values."""
    return addon.to_py(ev(addon, "ns.db"))


def fit(addon, field):
    return ev(addon, f"ns.fx.geo.{field}")
