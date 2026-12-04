-- SPDX-License-Identifier: GPL-3.0-or-later
-- The frame's measurements for the effects. Pure: rects in, numbers out, no WoW globals (tests/test_layout.py).
-- Every rect is { l, r, t, b } in our own units (Frames.rect converts each region by its effective scale), y up.
-- Results are in those units too, except where noted as P (portrait units):
--   P      portrait size; A the art's width (portrait left to the bar's right end); W, B the bar's width and height
--   bt, bb the health bar's top and bottom, mb the frame's lower edge, tt its upper edge right of the portrait,
--          all measured down from the portrait's top
--   bx, by, br  the level badge in P from the portrait's centre (y up), measured or the look's own
local _, ns = ...
local layout = {}
ns.layout = layout

local max, min = math.max, math.min

-- The level badge from its art's rect: x, y, r in P from the portrait's centre, or nil when it isn't where a badge
-- would be. The atlas has margin round the circle: it measured r 0.32P in game where the drawn circle is 0.25P.
local BADGE_ART = 0.78
layout.BADGE_ART = BADGE_ART
function layout.badge(badge, portrait, P)
    if not (badge and portrait and P and P > 0) then
        return
    end
    local cx, cy = (badge.l + badge.r) / 2, (badge.t + badge.b) / 2
    local px, py = (portrait.l + portrait.r) / 2, (portrait.t + portrait.b) / 2
    local x, y = (cx - px) / P, (cy - py) / P
    local r = min(badge.r - badge.l, badge.t - badge.b) / 2 / P * BADGE_ART
    if x * x + y * y > 1 or r < 0.05 or r > 0.5 then
        return
    end
    return x, y, r
end

-- i: portrait, health, power, frame, badge (rects or nil); hasPortrait (a portrait region exists), hasBar (a health
-- bar exists); look { inner, top, below, vineIn, badge = { x, y, r } }.
-- Returns the geo table plus box = the portrait box used ({ l, t } may be nil) and stand = the portrait stand-in
-- size when there was no measurable portrait.
function layout.geo(i)
    local look = i.look
    local g = { inner = look.inner }
    local p, h, f = i.portrait, i.health, i.frame
    local pw = p and (p.r - p.l)
    local l, top, pr
    if pw and pw > 4 then
        g.P = pw
        l, top, pr = p.l, p.t, p.r
    else -- no portrait: a square at the frame's left end (session 4 replaces this with bar-only effects)
        local fh = f and (f.t - f.b)
        g.P = max(20, fh or 40)
        g.stand = g.P
        if f then
            l, top, pr = f.l, (f.t + f.b) / 2 + g.P / 2, f.l + g.P
        end
    end
    local P = g.P
    local r
    if i.hasBar then
        g.W = max(8, h and (h.r - h.l) or 100)
        g.B = max(4, h and (h.t - h.b) or 12)
        r = h and h.r
    else -- no bar: a strip right of the portrait
        g.B = max(8, P * 0.3)
        local fr = f and f.r
        g.W = (fr and pr and fr > pr) and (fr - pr - 4) or P * 3
    end
    -- a bar that runs on under the portrait (FlareUI's ring): its effects start at the portrait's right edge
    g.clipL = 0
    if h and pw and pw > 4 and p.r > h.l and p.r < h.r then
        g.clipL = p.r - h.l
        g.W = max(8, g.W - g.clipL)
    end
    g.A = (l and r and r > l) and (r - l) or max(40, P * 4)
    local noPortrait = (i.hasPortrait and not (pw and pw > 4)) and true or false
    g.provisional = noPortrait or not (l and top) or ((i.hasBar and not (r and l and r > l)) and true or false)
    g.H = P
    local bt, bb = h and h.t, h and h.b
    g.bt = (top and bt and top - bt >= 0 and top - bt < P) and (top - bt) or P * 0.2
    g.bb = (top and bb and top - bb > g.bt and top - bb <= P * 1.2) and (top - bb) or P * 0.62
    local mbot = i.power and i.power.b
    g.mb = (top and mbot and top - mbot > g.bb and top - mbot <= P * 1.4) and (top - mbot) or g.bb
    g.mb = g.mb + (look.below or 0) * P
    g.tt = look.top and min(g.bt, look.top * P) or g.bt
    g.vineIn = (look.vineIn or 0) * P
    local bx, by, br = layout.badge(i.badge, pw and pw > 4 and p or nil, P)
    if bx then
        g.bx, g.by, g.br, g.badgeFrom = bx, by, br, "measured"
    elseif look.badge then
        g.bx, g.by, g.br, g.badgeFrom = look.badge[1], look.badge[2], look.badge[3], "assumed"
    else
        g.bx, g.by, g.br, g.badgeFrom = 0, 0, 0, "none"
    end
    return g
end

-- A part's rect as fractions of its frame's rect, and back: a part that was measured once survives the frame moving
-- or being rescaled while the part itself reads as secret.
function layout.toShare(part, frame)
    local fw, fh = frame.r - frame.l, frame.t - frame.b
    if not (fw > 0 and fh > 0) then
        return
    end
    return { (part.l - frame.l) / fw, (frame.t - part.t) / fh, (part.r - part.l) / fw, (part.t - part.b) / fh }
end

function layout.fromShare(s, frame)
    local fw, fh = frame.r - frame.l, frame.t - frame.b
    local l, t = frame.l + s[1] * fw, frame.t - s[2] * fh
    return { l = l, r = l + s[3] * fw, t = t, b = t - s[4] * fh }
end

return layout
