# SPDX-License-Identifier: GPL-3.0-or-later
"""Bar flash: off by default; on, one pulse per hit where health dropped, showing on the first frame even while a missile
or frostbolt is in flight, and never again as it lands."""

import pytest
from helpers import ROOT, ev, finish, login

BLINK, TICK = "dd-blink", "dd-tick"


def trace(addon, part, frames=90):
    """The strongest alpha among the shown textures of that art, frame by frame."""
    return addon.list(addon.run(f"return STUB.alphaTrace({ROOT}, {part!r}, {frames})"))


def pulses(alphas):
    """(how many times it rose, its first frame's alpha)."""
    rises, last = 0, 0
    for a in alphas:
        if a > last + 0.02:
            rises += 1
        last = a
    return rises, alphas[0]


def test_off_by_default(addon):
    login(addon)
    assert ev(addon, "ns.db.barFlash") is False


def test_off_nothing_blinks_or_ticks(addon):
    login(addon)
    addon.run("ns.Test('arcane')")
    assert pulses(trace(addon, BLINK))[0] == 0, "Bar flash off still blinks"
    finish(addon)
    addon.run("ns.Test('fire')")
    assert pulses(trace(addon, TICK))[0] == 0, "Bar flash off still ticks"


def test_the_flash_art_is_built_once_per_school(addon):
    login(addon)
    assert ev(addon, f"#STUB.findTextures({ROOT}, {BLINK!r})") == 1
    assert ev(addon, f"#STUB.findTextures({ROOT}, {TICK!r})") == 7


@pytest.mark.parametrize(
    ("what", "part", "school", "look"),
    [
        ("arcane blink", BLINK, "arcane", None),
        ("arcane tick", TICK, "arcane", None),
        ("frostbolt tick", TICK, "frost", "bolt"),
        ("frost strike tick", TICK, "frost", "slash"),
        ("fire tick", TICK, "fire", None),
    ],
)
def test_on_each_hit_pulses_once_from_the_first_frame(addon, what, part, school, look):
    login(addon, barFlash=True)
    lua_look = repr(look) if look else "nil"
    addon.run(f"ns.Test({school!r}, false, {lua_look})")
    rises, first = pulses(trace(addon, part))
    assert rises == 1 and first > 0.2, f"{what}: {rises} pulses, first frame {first}"
    finish(addon)
