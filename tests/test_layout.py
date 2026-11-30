# SPDX-License-Identifier: GPL-3.0-or-later
"""logic/Layout.lua (rects in, geo out) and Frames.rect (the one measuring function), on numbers from the in-game
probes of 30 Nov 2026 (frame-relative rects in UIParent units, y down, as the probe prints them)."""

from pathlib import Path

import pytest
from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parent.parent
LAYOUT = (ROOT / "logic" / "Layout.lua").read_text(encoding="utf-8")
FRAMES = (ROOT / "Frames.lua").read_text(encoding="utf-8")

BLIZZARD = {"inner": 0.87, "top": 0.11, "below": 0.06, "vineIn": 0.04, "badge": [-0.35, -0.43, 0.25]}
EASYFRAMES = {"inner": 0.8, "badge": [-0.34, -0.35, 0.18]}
LENGTHS = ("P", "A", "W", "B", "bt", "bb", "mb", "tt", "vineIn")


def runtime():
    lua = LuaRuntime(unpack_returned_tuples=True)
    ns = lua.table()
    lua.execute("function issecretvalue(v) return v == 'SECRET' end")
    lua.eval("function(src, ns) assert(loadstring(src))('DynamicDamage', ns) end")(LAYOUT, ns)
    return lua, ns


def box(x, y, w, h, left=500.0, top=400.0, k=1.0):
    """A probe rect (offsets from the frame's top left, y down) placed on screen, times k."""
    return {"l": (left + x) * k, "r": (left + x + w) * k, "t": (top - y) * k, "b": (top - y - h) * k}


def geo(parts, look):
    lua, ns = runtime()
    t = {"look": lua.table_from({key: lua.table_from(v) if isinstance(v, list) else v for key, v in look.items()})}
    for key, v in parts.items():
        t[key] = lua.table_from(v) if isinstance(v, dict) else v
    return dict(ns.layout.geo(lua.table_from(t)).items())


def blizzard_parts(k=1.0):
    # PlayerFrame 232x100: portrait 24,19 60x60; the health container 87,46 124x15; mana 87,65 124x10; the badge art
    return {
        "frame": box(0, 0, 232, 100, k=k),
        "portrait": box(24, 19, 60, 60, k=k),
        "health": box(87, 46, 124, 15, k=k),
        "power": box(87, 65, 124, 10, k=k),
        "badge": box(14, 55, 32, 32, k=k),
        "hasPortrait": True,
        "hasBar": True,
    }


def test_blizzard_numbers():
    g = geo(blizzard_parts(), BLIZZARD)
    assert g["P"] == 60 and g["B"] == 15 and g["W"] == 124 and g["A"] == 211 - 24
    assert g["bt"] == 27 and g["bb"] == 42 and g["mb"] == pytest.approx(56 + 0.06 * 60)
    assert g["tt"] == pytest.approx(0.11 * 60) and g["badgeFrom"] == "measured" and not g["provisional"]


@pytest.mark.parametrize("k", [2.0, 1.5, 0.75])
def test_scaled_frame_same_shape(k):
    """The 200% bug: a frame at another scale, measured in our units, has the same geometry in P."""
    one, scaled = geo(blizzard_parts(), BLIZZARD), geo(blizzard_parts(k), BLIZZARD)
    for key in LENGTHS:
        assert scaled[key] == pytest.approx(one[key] * k), key
    for key in ("bx", "by", "br"):
        assert scaled[key] == pytest.approx(one[key]), key
    assert not scaled["provisional"]


def test_badge_not_where_a_badge_would_be():
    parts = blizzard_parts()
    parts["badge"] = box(200, 0, 30, 30)  # far right: not the level badge
    g = geo(parts, BLIZZARD)
    assert g["badgeFrom"] == "assumed" and g["bx"] == -0.35


def test_no_badge_look():
    parts = blizzard_parts()
    del parts["badge"]
    g = geo(parts, {"inner": 0.8})
    assert g["badgeFrom"] == "none" and g["br"] == 0


def test_easyframes_bar_above_portrait_top():
    # EasyFrames' bar top sits level with the portrait's top: bt = 0
    parts = blizzard_parts()
    parts["health"] = box(87, 19, 124, 24)
    del parts["badge"]
    g = geo(parts, EASYFRAMES)
    assert g["bt"] == 0 and g["bb"] == 24 and g["tt"] == 0 and g["badgeFrom"] == "assumed"


def test_unlaid_bar_is_provisional():
    parts = blizzard_parts()
    del parts["health"]  # the bar exists but couldn't be measured
    g = geo(parts, BLIZZARD)
    assert g["provisional"] and g["A"] == 4 * 60 and g["W"] == 100


def test_no_portrait_region_uses_the_frame():
    # EnhanceQoL: 221.6x41.6, health 220x24 on top, power 220x16 under it, no portrait
    parts = {
        "frame": box(0, 0, 221.6, 41.6),
        "health": box(1.2, 0.8, 220, 24),
        "power": box(1.2, 24.8, 220, 16),
        "hasPortrait": False,
        "hasBar": True,
    }
    g = geo(parts, {"inner": 0.8})
    assert g["P"] == pytest.approx(41.6) and g["stand"] == pytest.approx(41.6) and not g["provisional"]


def test_share_round_trip_survives_move_and_scale():
    lua, ns = runtime()
    lay = ns.layout
    frame, part = box(0, 0, 232, 100), box(87, 46, 124, 15)
    share = lay.toShare(lua.table_from(part), lua.table_from(frame))
    back = lay.fromShare(share, lua.table_from(box(0, 0, 232, 100, left=900, top=700, k=2)))
    want = box(87, 46, 124, 15, left=900, top=700, k=2)
    for key in "lrtb":
        assert back[key] == pytest.approx(want[key])


# Frames.rect -----------------------------------------------------------------------------------------------


def frames_runtime():
    lua, ns = runtime()
    lua.execute("""
    UIParent = { GetObjectType = function() return "Frame" end, GetEffectiveScale = function() return 0.667 end }
    function REGION(l, r, t, b, scale, extra)
      local o = { GetObjectType = function() return "Frame" end }
      o.GetLeft = function() return l end o.GetRight = function() return r end
      o.GetTop = function() return t end o.GetBottom = function() return b end
      o.GetEffectiveScale = function() return scale end
      for k, v in pairs(extra or {}) do o[k] = v end
      return o
    end
    """)
    lua.eval("function(src, ns) assert(loadstring(src))('DynamicDamage', ns) end")(FRAMES, ns)
    return lua, ns


def test_rect_converts_by_effective_scale():
    lua, ns = frames_runtime()
    # Blizzard at 200%: its own units are UIParent's x 2 (effective 1.333 against 0.667)
    r = ns.frames.rect(lua.eval("REGION(100, 332, 500, 400, 1.334)"))
    assert r.l == pytest.approx(200, rel=1e-3) and r.r - r.l == pytest.approx(464, rel=1e-3)
    assert r.t - r.b == pytest.approx(200, rel=1e-3)


@pytest.mark.parametrize(
    "region, why",
    [
        ("REGION(100, 'SECRET', 500, 400, 1)", "secret"),
        ("REGION(100, 300, 500, 400, 1, { IsAnchoringSecret = function() return true end })", "secret"),
        ("REGION(100, nil, 500, 400, 1)", "unlaid"),
        ("REGION(100, 300, 500, 400, 1, { GetLeft = function() error('restricted') end })", "unlaid"),
        ("{}", "unlaid"),
    ],
)
def test_rect_refuses_and_says_why(region, why):
    lua, ns = frames_runtime()
    r, reason = ns.frames.rect(lua.eval(region))
    assert r is None and reason == why


def test_bar_under_the_portrait_is_clipped():
    # FlareUI: the 72 portrait hangs left of the 200x60 frame and the health bar starts under it
    parts = {
        "frame": box(0, 0, 200, 60),
        "portrait": box(-58.5, -6, 72, 72),
        "health": box(4, 4, 192, 37),
        "hasPortrait": True,
        "hasBar": True,
    }
    g = geo(parts, {"inner": 0.9})
    assert g["clipL"] == pytest.approx(13.5 - 4) and g["W"] == pytest.approx(192 - 9.5)


def test_bar_clear_of_the_portrait_is_not_clipped():
    assert geo(blizzard_parts(), BLIZZARD)["clipL"] == 0
