# SPDX-License-Identifier: GPL-3.0-or-later
"""Nature's drips: never above the frame's lower edge, a short fall, solid at first and gone soon after."""

from helpers import ROOT, ev, finish, login

# One hit at a time, a frame at a time: for each drip showing, where its tip is (art coordinates, y up; dd-drip's tip is
# 0.406 of its height above its centre), how far it has fallen in portraits, and its alpha.
SAMPLE = f"""
local P, drips = ns.fx.geo.P, STUB.findTextures({ROOT}, 'dd-drip')
local out = {{ count = #drips, drawn = 0, highest = -1e9, deepest = 0, solid = 0, faded = 0, earlyFade = 0, lateSolid = 0 }}
for _ = 1, 6 do
    ns.Test('nature')
    for _ = 1, 240 do
        if not STUB.state(ns.fx.root).scripts.OnUpdate then break end
        STUB.tick(1 / 60, 1)
        for _, t in ipairs(drips) do
            if t:IsShown() then
                local s = STUB.state(t)
                local tip = s.points[1].y + 0.406 * s.height
                local fall = (ns.fx.botY(s.points[1].x) - tip) / P
                out.drawn = out.drawn + 1
                out.highest = math.max(out.highest, tip)
                out.deepest = math.max(out.deepest, fall)
                if fall > 0.05 and fall < 0.25 then
                    out.solid = out.solid + 1
                    if s.alpha ~= 1 then out.earlyFade = out.earlyFade + 1 end
                elseif fall > 0.36 then
                    out.faded = out.faded + 1
                    if s.alpha >= 1 then out.lateSolid = out.lateSolid + 1 end
                end
            end
        end
    end
    STUB.play(ns.fx.root, STUB.baseline)
end
return out
"""


def test_drips_stay_inside_the_frame_and_fall_a_short_way(addon):
    login(addon)
    out = addon.to_py(addon.run(SAMPLE))
    assert out["count"] == 8
    assert out["drawn"] > 0
    below_edge = -ev(addon, "ns.fx.geo.mb")
    assert out["highest"] <= below_edge + 0.001, f"a drip reaches {out['highest']}, above the frame's edge {below_edge}"
    assert out["deepest"] <= 1.3 * 0.6**2 + 0.005, f"a drip fell {out['deepest']} portraits"
    assert out["solid"] > 0 and out["earlyFade"] == 0, "a drip faded early"
    assert out["faded"] > 0 and out["lateSolid"] == 0, "a drip was still solid late in its fall"
    finish(addon)
