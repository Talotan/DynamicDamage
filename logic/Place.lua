-- SPDX-License-Identifier: GPL-3.0-or-later
-- Where to put a small panel beside a frame. Pure: rects in, point out, no WoW globals (tests/test_place.py).
-- Rects are { l, r, t, b } in one coordinate space, y up, the screen's bottom left at 0, 0.
local _, ns = ...
local place = {}
ns.place = place

local SIDES = { "left", "above", "below", "right" } -- in the order they're tried

local function clamp(v, lo, hi)
    if v > hi then
        v = hi
    end
    if v < lo then
        v = lo
    end
    return v
end

local function overlaps(x, y, w, h, o)
    return o ~= nil and x < o.r and x + w > o.l and y < o.t and y + h > o.b
end

-- screen: { w, h }; art: the frame's visible art; gap: { above, below, right, left }, kept clear on that side;
-- w, h: the panel's size; margin: kept from every screen edge; avoid: a rect to stay off if another side can, or nil.
-- A panel slides along its side to stay on screen, never toward the frame.
-- Returns the panel's bottom left x, y and the side ("clamped" when no side has room).
function place.beside(screen, art, gap, w, h, margin, avoid)
    local loX, hiX = margin, screen.w - margin - w
    local loY, hiY = margin, screen.h - margin - h
    local cx = clamp((art.l + art.r - w) / 2, loX, hiX)
    local cy = clamp((art.t + art.b - h) / 2, loY, hiY)
    local at = {
        above = { x = cx, y = art.t + gap.above },
        below = { x = cx, y = art.b - gap.below - h },
        right = { x = art.r + gap.right, y = cy },
        left = { x = art.l - gap.left - w, y = cy },
    }
    local covering
    for _, side in ipairs(SIDES) do
        local p = at[side]
        if p.x >= loX and p.x <= hiX and p.y >= loY and p.y <= hiY then
            if not overlaps(p.x, p.y, w, h, avoid) then
                return p.x, p.y, side
            end
            covering = covering or side
        end
    end
    if covering then
        return at[covering].x, at[covering].y, covering
    end
    return clamp(at.below.x, loX, hiX), clamp(at.below.y, loY, hiY), "clamped"
end
