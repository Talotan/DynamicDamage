# SPDX-License-Identifier: GPL-3.0-or-later
"""logic/Place.lua: where the Test all panel goes, given where the player frame is."""

from pathlib import Path

import pytest
from lupa.lua51 import LuaRuntime

SOURCE = (Path(__file__).resolve().parent.parent / "logic" / "Place.lua").read_text(encoding="utf-8")

SCREEN = (1366, 768)  # UIParent units: 1440p at the default UI scale is about this
PANEL = (280, 128)
MARGIN = 16
P = 60  # portrait size; the art is about 3.2 P wide and P tall
GAP = {"above": 1.25 * P, "below": 0.75 * P, "right": 0.75 * P, "left": 0.85 * P}


def frame(left, top):
    return {"l": left, "r": left + 192, "t": top, "b": top - P}


def beside(art, screen=SCREEN, avoid=None):
    lua = LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.eval("function(src, ns) assert(loadstring(src))('DynamicDamage', ns) end")(SOURCE, ns)
    t = lua.table_from
    x, y, side = ns.place.beside(
        t({"w": screen[0], "h": screen[1]}), t(art), t(GAP), *PANEL, MARGIN, t(avoid) if avoid else None
    )
    return x, y, side


def check_clear(art, x, y, screen=SCREEN):
    """On screen with its margin, and never inside the gap round the frame's art."""
    w, h = PANEL
    assert MARGIN <= x <= screen[0] - MARGIN - w
    assert MARGIN <= y <= screen[1] - MARGIN - h
    assert (
        y >= art["t"] + GAP["above"]
        or y + h <= art["b"] - GAP["below"]
        or x >= art["r"] + GAP["right"]
        or x + w <= art["l"] - GAP["left"]
    )


@pytest.mark.parametrize(
    ("art", "want"),
    [
        (frame(40, 728), "below"),  # the default spot, top left: no room left of it or above
        (frame(587, 414), "left"),  # centre of the screen
        (frame(587, 120), "left"),  # bottom, over the action bars
        (frame(1150, 414), "left"),  # right edge
        (frame(40, 414), "above"),  # left edge: above, slid right to stay on screen
        (frame(40, 120), "above"),  # bottom left
    ],
    ids=["top left", "centre", "bottom", "right edge", "left edge", "bottom left"],
)
def test_side(art, want):
    x, y, side = beside(art)
    assert side == want
    check_clear(art, x, y)


def test_right_when_nothing_else_fits():
    short = (1366, 260)
    art = frame(40, 170)
    x, y, side = beside(art, short)
    assert side == "right"
    check_clear(art, x, y, short)


def test_moves_off_the_options_window():
    art = frame(587, 414)
    window = {"l": 200, "r": 520, "t": 600, "b": 200}  # covers the space to the left
    x, y, side = beside(art, avoid=window)
    assert side == "above"
    check_clear(art, x, y)


def test_covers_the_window_rather_than_the_frame():
    art = frame(587, 414)
    everywhere = {"l": 0, "r": SCREEN[0], "t": SCREEN[1], "b": 0}
    assert beside(art, avoid=everywhere)[2] == "left"


def test_clamped_when_nothing_fits():
    tiny = (300, 200)
    x, y, side = beside(frame(50, 130), tiny)
    assert side == "clamped"
    assert (x, y) == (MARGIN, MARGIN)
