-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage's seven looks. Each school has:
--   color   its name colour in the options, and the hit tick
--   glow    the halo colour (rimColor: the outline's), dark: its shadow tint, darkMain: darkness is the look
--   Build   makes its own textures (collected by Fx, so "Glow only" can hide them)
--   Draw(s, I, F, age, clock, P, B, W, dt): I = linger 0..1, F = hit flash 0..1, age = time since the hit
--   pulse(s, clock, age) -> the halo's modulation (flicker, throb, jitter); 1 = steady
--   emit    its particles (see Fx.lua)
--   tempo   animation pace: its timings are in school seconds, played at tempo x real time (default 1);
--           styleTempo overrides it per style. Nature, frost Ice, shadow grip and arcane are written at 2.
-- Rules of thumb: light is ADD (vanishes on bright ground, so the shade sits under it); solid things (vines, shards,
-- tentacles, smoke) are BLEND so they read on any ground.
local _, ns = ...
local fx = ns.fx
local M = fx.M
local tex, tile, drift, show, centre, rooted = fx.tex, fx.tile, fx.drift, fx.show, fx.centre, fx.rooted
local lin, pop, easeOut = fx.lin, fx.pop, fx.easeOut
local pf, bc, bfc, art, back, backClip = fx.pf, fx.bc, fx.bfc, fx.art, fx.back, fx.backClip
local min, max, sin, cos, random, pi = math.min, math.max, math.sin, math.cos, math.random, math.pi
local atan2, sqrt = math.atan2, math.sqrt
local geo = fx.geo -- geo.inner: the portrait's window inside its ring (P); what lives on the face stays inside it

local SCHOOLS = {}
ns.SCHOOLS = SCHOOLS
local LANCE_TILT = 0.3 -- holy's strike comes in from the upper left
local function school(def)
    SCHOOLS[#SCHOOLS + 1] = def
    return def
end

-- grows to 1 over `secs` while the school lingers, falls back with it
local function grow(s, I, dt, secs)
    if I > 0.02 then
        s.grown = min(1, (s.grown or 0) + dt / secs)
    else
        s.grown = 0
    end
    return easeOut(s.grown) * min(1, I * 2.5)
end

-- a fast random flicker in [lo, 1], re-rolled every `every` seconds
local function flicker(s, clock, lo, every)
    if clock - (s.flickAt or 0) > every then
        s.flick, s.flickAt = lo + (1 - lo) * random(), clock
    end
    return s.flick or 1
end

local function hideAll(s, names)
    for _, k in ipairs(names) do
        s[k]:Hide()
    end
end

-- Rim strikes (shadow's veins, fire's magma, frost Ice's frost): an atlas of STRIKE_FRAMES rows, each reaching
-- further in from the rim of the portrait's window (tools/make_textures.py). Drawn a hair over the window and
-- masked to it, so they start at the ring's inner edge and never cover the ring. A strike shoots in over t.IN,
-- holds t.HOLD and recedes over t.OUT (school seconds).
local STRIKE_FRAMES = 8

local function strikeReach(age, t)
    if age < t.IN then
        return easeOut(age / t.IN)
    end
    if age < t.IN + t.HOLD then
        return 1
    end
    return 1 - min(1, (age - t.IN - t.HOLD) / t.OUT)
end

local function strikeRow(t, row)
    t:SetTexCoord(0, 1, (row - 1) / STRIKE_FRAMES, row / STRIKE_FRAMES)
end

-- reach 0..1 at alpha a, crossfading two rows (A, B; BLEND, tint cr/cg/cb); `lit` (ADD) shows the leading row at
-- litA, tint lr/lg/lb
local function rimStrike(A, B, lit, reach, a, litA, P, cr, cg, cb, lr, lg, lb)
    local f = max(0, min(1, reach)) * (STRIKE_FRAMES - 1) + 1
    local row = min(STRIKE_FRAMES - 1, fx.floor(f))
    local frac = f - row
    local size = P * geo.inner * 1.04 -- the rim itself: stays on the window's edge
    centre(A, pf, "CENTER", 0, 0, size)
    strikeRow(A, row)
    show(A, a * (1 - frac), cr, cg, cb)
    centre(B, pf, "CENTER", 0, 0, size)
    strikeRow(B, row + 1)
    show(B, a * frac, cr, cg, cb)
    centre(lit, pf, "CENTER", 0, 0, size)
    strikeRow(lit, row + 1)
    show(lit, litA, lr, lg, lb)
end

-- Blades (frost's strike, physical's cut) -------------------------------------------------------------------
-- A curved slash (dd-slash / dd-cut, 1.5P square over the portrait) wipes across in BLADE.WIPE, holds and fades,
-- in real seconds whatever the school's tempo. Each hit turns it: as drawn (upper left to lower right), mirrored
-- left-right, both, or upside down (physical in turn, frost at random). A dark copy just
-- outside its curve gives it an edge on bright ground; a bright tip rides the wipe's leading edge (hiding its
-- seam). The turns that cross the lower left are nudged up and right, off the level badge. A blade with TAIL is
-- eaten from where it started after the wipe, like a weapon's trail.

local BLADE = { WIPE = 0.07, SIZE = 1.5, EDGE = 0.025, BADGE = 0.17, TIP = 0.22 }
local TURNS = { 1, 1, -1, 1, -1, -1, 1, -1 } -- (sx, sy) per turn: the two diagonals alternate
-- The blade's curve in the textures' pixels (y down; tools/make_textures.py SLASH_*)
local SLASH = { x0 = 22, y0 = 48, cx = 176, cy = 34, x1 = 232, y1 = 214, n = 256 }
local FROST_BLADE = { HOLD = 0.12, FADE = 0.25, dr = 0.17, dg = 0.44, db = 0.66, da = 0.6, tr = 0.8, tg = 0.93, tb = 1 }
local CUT_BLADE = {
    HOLD = 0.03,
    FADE = 0.15,
    TAIL0 = 0.04,
    TAIL = 0.12,
    dr = 0.22,
    dg = 0.01,
    db = 0.01,
    da = 0.75,
    tr = 1,
    tg = 0.75,
    tb = 0.7,
}

-- the blade's turn for this hit: steps on whenever a new hit lands (flashAt moves), from a random first one
local function bladeTurn(s)
    if s.bladeAt ~= s.flashAt then
        s.bladeAt = s.flashAt
        -- frost picks any of the four each time; physical steps round them, so its cuts alternate diagonals
        s.turn = s.anyTurn and random(0, 3) or ((s.turn or random(0, 3)) + 1) % 4
    end
    return TURNS[2 * s.turn + 1], TURNS[2 * s.turn + 2]
end

-- the blade's centre offset: the two turns that sweep the lower left move off the level badge (geo.bx, by, br),
-- each away from the side it passes: the upside-down one runs just under the badge (move it down), the mirrored one
-- just left of it (move it left). BLADE.BADGE is for EasyFrames' badge (r 0.18P); a bigger one moves them further.
-- The badge mask (Fx.lua) hides whatever still crosses it.
local function bladeShift(P, sx, sy)
    local k = P * BLADE.BADGE * min(1.5, max(0.5, geo.br / 0.18))
    if sx > 0 and sy < 0 then
        return 0, -k
    end
    if sx < 0 and sy > 0 then
        return -k * 0.75, 0
    end
    return 0, 0
end

-- a point of the curve (texture pixels) at texture x `px` (the curve's x rises monotonically along it)
local function curveAtX(px)
    local S = SLASH
    local A, B, C = S.x0 - 2 * S.cx + S.x1, 2 * (S.cx - S.x0), S.x0 - px
    local t = (-B + sqrt(max(0, B * B - 4 * A * C))) / (2 * A)
    t = max(0, min(1, t))
    return px, (1 - t) * (1 - t) * S.y0 + 2 * (1 - t) * t * S.cy + t * t * S.y1
end

-- texture pixels -> art coords for this turn
local function bladePoint(px, py, P, sx, sy, ox, oy)
    local w = P * BLADE.SIZE
    return P * 0.5 + sx * (px / SLASH.n - 0.5) * w + ox, -P * 0.5 - sy * (py / SLASH.n - 0.5) * w + oy
end

-- lit (ADD), its dark edge (BLEND) and a tip flare (ADD), for blade spec `b`, `real` seconds after the hit
local function drawBlade(b, lit, dark, tip, real, amp, P, sx, sy)
    local a = amp * (real < b.HOLD and 1 or lin(real - b.HOLD, b.FADE))
    local u1 = min(1, max(0.01, real / BLADE.WIPE))
    local u0 = b.TAIL and u1 * 0.98 * max(0, min(1, (real - b.TAIL0) / b.TAIL)) or 0
    local w = P * BLADE.SIZE
    local ox, oy = bladeShift(P, sx, sy)
    local cx = P * 0.5 + sx * w * ((u0 + u1) / 2 - 0.5) + ox -- the wipe grows from the side the blade starts on
    local wv = w * (u1 - u0)
    local l, r, v0, v1 = u0, u1, 0, 1
    if sx < 0 then
        l, r = u1, u0
    end
    if sy < 0 then
        v0, v1 = 1, 0
    end
    centre(dark, art, "TOPLEFT", cx + sx * P * BLADE.EDGE, -P * 0.5 + oy + sy * P * BLADE.EDGE, wv, w) -- outer side
    dark:SetTexCoord(l, r, v0, v1)
    show(dark, b.da * a, b.dr, b.dg, b.db)
    centre(lit, art, "TOPLEFT", cx, -P * 0.5 + oy, wv, w)
    lit:SetTexCoord(l, r, v0, v1)
    show(lit, a, 1, 1, 1)
    local tipLife = BLADE.WIPE * 1.4
    if real < tipLife then
        local px, py = curveAtX(max(SLASH.x0, min(SLASH.x1, SLASH.n * real / BLADE.WIPE))) -- the wipe front
        local x, y = bladePoint(px, py, P, sx, sy, ox, oy)
        centre(tip, art, "TOPLEFT", x, y, P * BLADE.TIP)
        show(tip, amp * (1 - real / tipLife), b.tr, b.tg, b.tb)
    else
        tip:Hide()
    end
end

-- an angle (y up) mirrored with the blade's turn
local function turnAngle(a, sx, sy)
    if sx < 0 then
        a = pi - a
    end
    if sy < 0 then
        a = -a
    end
    return a
end

-- Physical: a dark-red bruise, a thump, a weapon's cut ----------------------------------------------------------
-- No linger: the whole look is the pulse, written as 0.45 school seconds. `pulseKey` stretches it to the Melee
-- pulse setting (seconds) instead of the Duration slider, which only trims lingers. The cut runs in real seconds
-- (Melee slash in the options turns it off): a blood-red blade sweeps across the portrait and its trail dies from
-- the tail, while long thin streaks of displaced air rush on past its outer side, as if a weapon swept by.

-- Each wind streak sits `off` pixels off the curve at `t` (+ = its outer side), starts as the wipe passes it and
-- rushes on along the curve. All on the outer side: one swept wake, not scattered ticks.
local GUSTS = {
    { t = 0.2, off = 16, len = 0.55 },
    { t = 0.36, off = 25, len = 0.45 },
    { t = 0.5, off = 14, len = 0.65 },
    { t = 0.66, off = 22, len = 0.5 },
    { t = 0.82, off = 15, len = 0.55 },
}
local GUST = { LIFE = 0.14, HOLD = 0.05, RUSH = 0.55, W = 0.06, A = 1, DARK = 0.015 } -- real seconds; P units

do -- where each streak sits (texture pixels), its direction and outer normal, and when the wipe reaches it
    local S = SLASH
    for _, g in ipairs(GUSTS) do
        local t = g.t
        local bx = (1 - t) ^ 2 * S.x0 + 2 * (1 - t) * t * S.cx + t * t * S.x1
        local by = (1 - t) ^ 2 * S.y0 + 2 * (1 - t) * t * S.cy + t * t * S.y1
        local tx = 2 * (1 - t) * (S.cx - S.x0) + 2 * t * (S.x1 - S.cx)
        local ty = 2 * (1 - t) * (S.cy - S.y0) + 2 * t * (S.y1 - S.cy)
        local l = sqrt(tx * tx + ty * ty)
        tx, ty = tx / l, ty / l
        g.px, g.py, g.tx, g.ty = bx + ty * g.off, by - tx * g.off, tx, ty -- outer normal (y down): (ty, -tx)
        g.at = BLADE.WIPE * bx / S.n
    end
end

local function drawGusts(s, real, P, sx, sy)
    local ox, oy = bladeShift(P, sx, sy)
    for i, g in ipairs(GUSTS) do
        local t, d = s.gusts[i], s.gustsDark[i]
        local la = real - g.at
        if la < 0 or la > GUST.LIFE then
            t:Hide()
            d:Hide()
        else
            local e = easeOut(la / GUST.LIFE)
            local dx, dy = sx * g.tx, -sy * g.ty -- along the blade, art coords (y up)
            local nx, ny = sx * g.ty, sy * g.tx -- its outer side, art coords
            local x, y = bladePoint(g.px, g.py, P, sx, sy, ox, oy)
            x, y = x + dx * GUST.RUSH * P * e, y + dy * GUST.RUSH * P * e
            local ang, h = atan2(dy, dx), P * g.len * (0.6 + 0.4 * e)
            local held = la < GUST.HOLD and 1 or lin(la - GUST.HOLD, GUST.LIFE - GUST.HOLD)
            local a = GUST.A * s.amp * min(1, la / 0.02) * held
            fx.along(d, x + nx * P * GUST.DARK, y + ny * P * GUST.DARK, ang, P * GUST.W, h, 0.86)
            show(d, 0.5 * a, 0.25, 0.02, 0.02)
            fx.along(t, x, y, ang, P * GUST.W, h, 0.86)
            show(t, a, 1, 0.85, 0.8)
        end
    end
end

local CUT_TEX = { "cut", "cutDark", "cutTip" }

school({
    bit = 1,
    key = "physical",
    color = { 0.9, 0.15, 0.1 },
    glow = { 0.85, 0.12, 0.08 },
    linger = 0,
    dark = { 0.35, 0.03, 0.03 },
    darkMain = true,
    haloA = 0.8,
    pulseKey = "meleePulse",
    Build = function(s)
        s.thump = tex(pf, M .. "dd-hole.tga", "BLEND", "inner")
        s.cutDark = tex(art, M .. "dd-cut.tga", "BLEND", false, "OVERLAY", 3)
        s.cut = tex(art, M .. "dd-cut.tga", "ADD", false, "OVERLAY", 4)
        s.cutTip = tex(art, M .. "dd-glow.tga", "ADD", false, "OVERLAY", 7)
        s.gusts, s.gustsDark = {}, {}
        for i = 1, #GUSTS do
            s.gustsDark[i] = tex(art, M .. "dd-swish.tga", "BLEND", false, "OVERLAY", 5)
            s.gusts[i] = tex(art, M .. "dd-swish.tga", "ADD", false, "OVERLAY", 6)
        end
    end,
    Draw = function(s, I, F, age, clock, P)
        local real = GetTime() - s.flashAt
        local j = real < 0.12 and (random(3) - 2) or 0 -- a 1 px jolt, always real-time short
        centre(s.thump, pf, "CENTER", j, -j, P * geo.face * 1.15)
        show(s.thump, 0.5 * s.amp * lin(age, 0.45), 0.45, 0.02, 0.02)
        if not ns.db.meleeSlash then -- off in the options: melee hits can come fast
            hideAll(s, CUT_TEX)
            for i, t in ipairs(s.gusts) do
                t:Hide()
                s.gustsDark[i]:Hide()
            end
            return
        end
        local sx, sy = bladeTurn(s)
        drawBlade(CUT_BLADE, s.cut, s.cutDark, s.cutTip, real, s.amp, P, sx, sy)
        drawGusts(s, real, P, sx, sy)
    end,
})

-- Holy: harmful light. A lance of light strikes down, a sunburst and a shock ring blow outward; while it lingers,
-- more lances keep striking the frame and throw sparks. White-gold, hard edged, everything moves down or out.

school({
    bit = 2,
    key = "holy",
    color = { 1, 0.9, 0.55 },
    glow = { 1, 0.85, 0.5 },
    rimColor = { 1, 0.97, 0.85 },
    dark = { 0.25, 0.18, 0.02 },
    Build = function(s)
        s.lance = tex(art, M .. "dd-lance.tga", "ADD", false, "OVERLAY", 2)
        s.rays = tex(back, M .. "dd-rays.tga", "ADD", false, "BORDER")
        s.shock = tex(back, M .. "dd-ring.tga", "ADD", false, "BORDER", 1)
        s.sear = tex(pf, M .. "dd-glow.tga", "ADD", true)
    end,
    pulse = function(s, clock)
        return flicker(s, clock, 0.85, 0.06)
    end, -- a searing shimmer
    Draw = function(s, I, F, age, clock, P)
        -- the strike: a spear of light flies in at an angle and hits the portrait in 0.09 s, then burns out
        local travel = (1 - easeOut(age / 0.09)) * P * 1.6
        rooted(
            s.lance,
            P * 0.5 - sin(LANCE_TILT) * travel,
            -P * 0.3 + cos(LANCE_TILT) * travel,
            P * 0.3,
            P * 1.0,
            LANCE_TILT,
            1
        )
        show(s.lance, 1.0 * s.amp * (age < 0.09 and 1 or lin(age - 0.09, 0.3)), 1, 0.96, 0.82)
        -- impact: sunburst and shock ring from behind the portrait, blowing outward
        local hitAge = age - 0.07
        centre(s.rays, pf, "CENTER", 0, 0, P * (1.4 + 1.4 * easeOut(hitAge / 0.35)))
        s.rays:SetRotation(0.3 + hitAge * 0.4)
        local held = hitAge < 0.12 and 1 or lin(hitAge - 0.12, 0.4) -- holds, then fades
        show(s.rays, 0.9 * s.amp * (hitAge > 0 and held or 0), 1, 0.92, 0.65)
        centre(s.shock, pf, "CENTER", 0, 0, P * (1.1 + 1.1 * easeOut(hitAge / 0.4)))
        show(s.shock, 0.8 * s.amp * (hitAge > 0 and lin(hitAge, 0.4) or 0), 1, 0.95, 0.8)
        -- the face sears white, then keeps a hot shimmer
        centre(s.sear, pf, "CENTER", 0, 0, P * 1.1)
        show(s.sear, 0.35 * F + 0.18 * I * (s.flick or 1), 1, 0.97, 0.85)
    end,
    emit = {
        {
            file = "dd-lance.tga",
            n = 6,
            rate = 0,
            burst = 3,
            life = 0.28,
            w = 0.16,
            h = 0.5,
            alpha = 0.95,
            at = "top",
            y0 = 0.9,
            vx = 0.8,
            vy = -3.4,
            align = true,
            layer = "back",
            env = "fade",
            color = { 1, 0.95, 0.8 },
        }, -- strikes only with a hit; the linger is the shimmer and sparks
        {
            file = "dd-flare.tga",
            n = 12,
            rate = 5,
            burst = 6,
            life = 0.4,
            w = 0.12,
            h = 0.12,
            alpha = 0.9,
            at = "top",
            y0 = 0.02,
            vy = 0.9,
            vyr = 0.5,
            vxr = 0.9,
            grav = 3,
            spin = 4,
            env = "fade",
            color = { 1, 0.9, 0.6 },
        },
    },
})

-- Fire: red-orange, flickering. Each hit, magma cracks split in from the portrait's rim, white-hot, then cool to a
-- dull red and close; while it lingers flames lick the top edge, sparks fly, embers glow at the fill end.

local MAGMA = { IN = 0.08, HOLD = 0.1, OUT = 0.4 } -- fire runs at tempo 1: these are real seconds

school({
    bit = 4,
    key = "fire",
    color = { 1, 0.4, 0.08 },
    glow = { 1, 0.3, 0.04 },
    rimColor = { 1, 0.5, 0.12 },
    dark = { 0.25, 0.04, 0.0 },
    Build = function(s)
        s.embers = tex(bfc, M .. "dd-embers.png", "ADD", false, "OVERLAY")
        s.under = tex(pf, M .. "dd-glow.tga", "ADD", true)
        s.singe = tile(M .. "dd-crust.png", "BLEND")
        s.scorch = tex(pf, M .. "dd-glow.tga", "BLEND", "inner", "ARTWORK", 7) -- the face scorches under the cracks
        s.magmaA = tex(pf, M .. "dd-magma.tga", "BLEND", "inner", "OVERLAY", 1)
        s.magmaB = tex(pf, M .. "dd-magma.tga", "BLEND", "inner", "OVERLAY", 2)
        s.magmaLit = tex(pf, M .. "dd-magma.tga", "ADD", "inner", "OVERLAY", 3)
    end,
    pulse = function(s, clock)
        return flicker(s, clock, 0.75, 0.1)
    end,
    Draw = function(s, I, F, age, clock, P, B, W)
        s.embers:ClearAllPoints()
        s.embers:SetPoint("RIGHT", fx.fill, "RIGHT", 0, 0)
        s.embers:SetSize(8 * B, fx.geo.B) -- full bar height: B is capped on tall bars
        local n = fx.floor(clock / 3.2 * 128) % 128
        local c, r = n % 4, fx.floor(n / 4)
        s.embers:SetTexCoord(c / 4, (c + 1) / 4, r / 32, (r + 1) / 32)
        show(s.embers, 0.7 * I, 1, 0.75, 0.6)
        s.under:ClearAllPoints()
        s.under:SetPoint("BOTTOM", pf, "BOTTOM", 0, -P * 0.15)
        s.under:SetSize(P, P)
        show(s.under, 0.3 * I * (s.flick or 1) + 0.35 * F, 1, 0.3, 0.04)
        drift(s.singe, clock, 3, W, B)
        -- the hit: magma cracks split in from the rim, glow white-hot, then cool (darker, redder) and close
        local rp = strikeReach(age, MAGMA)
        local cool = min(1, max(0, (age - MAGMA.IN) / (MAGMA.HOLD + MAGMA.OUT)))
        centre(s.scorch, pf, "CENTER", 0, 0, P * geo.face * 1.3)
        show(s.scorch, 0.35 * rp, 0.35, 0.16, 0.06)
        rimStrike(
            s.magmaA,
            s.magmaB,
            s.magmaLit,
            rp,
            min(1, 2 * rp) * (0.7 + 0.3 * s.amp),
            0.8 * s.amp * rp * (1 - cool),
            P,
            1,
            1 - 0.45 * cool,
            1 - 0.75 * cool,
            1,
            0.55,
            0.15
        )
        show(s.singe, 0.3 * I, 0.3, 0.06, 0.01)
    end,
    emit = {
        {
            file = "dd-flame.tga",
            n = 11,
            rate = 7,
            burst = 4,
            life = 0.55,
            w = 0.26,
            h = 0.5,
            alpha = 0.8,
            at = "top",
            y0 = 0.15,
            vy = 0.55,
            sway = 0.03,
            color = { 1, 0.36, 0.06 },
        },
        {
            file = "dd-flare.tga",
            n = 14,
            rate = 6,
            burst = 5,
            life = 0.9,
            w = 0.11,
            h = 0.11,
            alpha = 0.95,
            at = "top",
            y0 = 0.08,
            vy = 1.2,
            vxr = 0.25,
            sway = 0.08,
            spin = 2,
            color = { 1, 0.55, 0.15 },
        },
        -- the cracks spit sparks up off the portrait
        {
            file = "dd-flare.tga",
            n = 8,
            rate = 0,
            burst = 6,
            delay = 0.04,
            life = 0.5,
            w = 0.1,
            h = 0.1,
            alpha = 1,
            at = "portrait",
            r = 0.3,
            arc = { 0.2 * pi, 0.8 * pi },
            vy = 1.9,
            vyr = 0.6,
            vxr = 0.6,
            grav = 1.5,
            spin = 3,
            env = "fade",
            color = { 1, 0.7, 0.25 },
        },
    },
})

-- Nature: rot and constriction. Thorn vines slide out from behind the portrait along the frame's outer edges (the
-- health bar's top, the mana bar's bottom), rot spreads through the bar, and poison drips off the frame's underside.
-- The vines live behind the frame art: half of each one is tucked under the frame's edge, and both ends taper and
-- curl down behind it (the left one behind the portrait, the tip at the bar's far end), so they look woven into
-- the frame. Each slides out from behind the portrait (backClip hides anything left of the portrait's middle).
-- Olive and brown-green, not bright magic green. Nothing sits on the portrait's border (level, PvP badges).

local VINE_LEN = 16 -- dd-vine.png's length in vine heights (tools/make_textures.py)
local VINE_PERIOD = 4 -- its body repeats every 4 vine heights, so two pieces of whole periods meet seamlessly
local VINE_GROW = 0.7 -- school seconds for the vines to slide out (eased in and out)

-- grows to 1 over VINE_GROW while the school lingers (smooth both ends), slides back in as it fades
local function vineGrow(s, I, dt)
    if I > 0.02 then
        s.grown = min(1, (s.grown or 0) + dt / VINE_GROW)
    else
        s.grown = 0
    end
    local x = s.grown
    return x * x * (3 - 2 * x) * min(1, I * 2.5)
end

school({
    bit = 8,
    key = "nature",
    color = { 0.55, 0.85, 0.25 },
    glow = { 0.38, 0.45, 0.06 },
    rimColor = { 0.5, 0.6, 0.12 },
    dark = { 0.07, 0.12, 0.0 },
    darkMain = true,
    haloA = 0.8,
    tempo = 2,
    Build = function(s)
        s.sick = tex(pf, M .. "dd-hole.tga", "BLEND", true)
        s.rot = tile(M .. "dd-rot.png", "BLEND")
        s.vines = {}
        for i = 1, 4 do
            s.vines[i] = tex(backClip, M .. "dd-vine.png", "BLEND", false, "ARTWORK")
        end
    end,
    pulse = function(s, clock)
        return 0.85 + 0.15 * sin(clock * 2 * pi * 0.5)
    end,
    Draw = function(s, I, F, age, clock, P, B, W, dt)
        local g = vineGrow(s, I, dt)
        -- the hit: sickness closes in over the face
        centre(s.sick, pf, "CENTER", 0, 0, P * (1.25 - 0.25 * easeOut(age / 0.3)))
        show(s.sick, 0.4 * I + 0.35 * F, 0.12, 0.2, 0.02)
        -- each hit makes them swell a little, as if they tighten
        local vh = B * (0.9 + 0.1 * F)
        local xl = P * 0.55 -- fully out, the left end sits behind the portrait
        local a = g > 0.02 and min(1, 1.4 * I) or 0
        for i = 1, 2 do
            -- the tip ends just inside the bar's far end; the lower vine a little shorter, so the two differ
            local Lf = max(vh, geo.A - vh * (i == 1 and 0.15 or 0.6) - xl)
            -- drawn as two pieces, the texture's left and right ends, each a whole number of body periods long, so
            -- both tapered ends show on any bar (stretched up to ~12% to fit)
            local n = max(2, min(VINE_LEN / VINE_PERIOD, fx.floor(Lf / (vh * VINE_PERIOD) + 0.5)))
            local half, span = Lf / 2, n * VINE_PERIOD / VINE_LEN / 2 -- each piece's width and texcoord span
            local x = xl - (1 - g) * (Lf + vh) -- slides out from behind the portrait
            -- centred just outside the edge; the texture's bottom (where the ends curl) faces the frame
            local y = i == 1 and (-geo.tt + vh * 0.3 - geo.vineIn) or (-geo.mb - vh * 0.22 + geo.vineIn)
            local v0, v1 = i == 1 and 0 or 1, i == 1 and 1 or 0
            local lp, rp = s.vines[2 * i - 1], s.vines[2 * i]
            centre(lp, art, "TOPLEFT", x + (half + 1) / 2, y, half + 1, vh) -- 1 px overlap: no hairline
            lp:SetTexCoord(0, span * (1 + 1 / half), v0, v1)
            centre(rp, art, "TOPLEFT", x + half * 1.5, y, half, vh)
            rp:SetTexCoord(1 - span, 1, v0, v1)
            show(lp, a, 1, 1, 1)
            show(rp, a, 1, 1, 1)
        end
        drift(s.rot, clock, 2, W, B, g)
        show(s.rot, 0.55 * I * g, 1, 1, 1)
    end,
    emit = {
        -- the hit: thorn splinters burst off the portrait, away from the bars
        {
            file = "dd-shard.tga",
            n = 5,
            rate = 0,
            burst = 4,
            life = 0.35,
            w = 0.18,
            h = 0.18,
            alpha = 1,
            blend = "BLEND",
            at = "portrait",
            r = 0.4,
            arc = { 0.5 * pi, 1.5 * pi },
            radial = 1.4,
            grav = 3,
            spinr = 6,
            rows = 4,
            env = "fade",
            color = { 0.35, 0.45, 0.08 },
        },
        -- poison drips off the frame's underside: each bead hangs from the lower edge (never up over the mana bar),
        -- then falls a short way: solid until `full` seconds of fall, gone by `gone` (about 0.26 and 0.47 P down).
        -- tip: dd-drip's point is 6 of its 64 rows down (tools/make_textures.py)
        {
            file = "dd-drip.tga",
            n = 8,
            rate = 1.5,
            burst = 4,
            w = 0.13,
            h = 0.24,
            alpha = 1,
            blend = "BLEND",
            at = "bottom",
            hang = 0.35,
            full = 0.45,
            gone = 0.6,
            tip = 0.406,
            grav = 2.6,
            env = "drip",
            color = { 1, 1, 1 },
        },
        {
            file = "dd-glow.tga",
            n = 6,
            rate = 2,
            burst = 1,
            life = 1.6,
            w = 0.09,
            h = 0.09,
            alpha = 0.55,
            at = "top",
            y0 = 0.05,
            vy = 0.3,
            sway = 0.1,
            color = { 0.55, 0.7, 0.15 },
        },
    },
})

-- Frost: Ice. The portrait's window frosts over like a pane of glass (fern crystals and a matte haze creep in from
-- the rim, inside the ring), rime creeps in from the bar's edges, and every hit slashes a frost strike across the
-- portrait. The strike turns a new way each hit (see Blades); now and then a frostbolt hits instead (see BOLT).
-- Shatter (0.7, hidden: /dd froststyle shatter): the ice cracks and bursts into shards thrown up-left.

local SHATTER = 0.36 -- effect seconds from the hit to the portrait's ice breaking (style shatter)
local RIME_FRAMES = 8 -- rows in dd-rime.tga, each a little thicker (tools/make_textures.py)
local FROST_GROW = 0.5 -- school seconds (frost runs at tempo 2) for the frost and rime to creep in
local FLECK_ARC = { -0.2 * pi, 0.6 * pi } -- the strike's ice flecks fly off its outer side (as drawn: up and right)
local FLECKS = {
    styles = { ice = true },
    file = "dd-flare.tga",
    n = 7,
    rate = 0,
    burst = 6,
    delay = 0.05,
    life = 0.4,
    w = 0.11,
    h = 0.11,
    alpha = 1,
    at = "portrait",
    r = 0.25,
    arc = { FLECK_ARC[1], FLECK_ARC[2] },
    radial = 1.5,
    grav = 1,
    spin = 4,
    env = "fade",
    color = { 0.85, 0.95, 1 },
}

local function rimeRow(t, row)
    t:SetTexCoord(0, 1, (row - 1) / RIME_FRAMES, row / RIME_FRAMES)
end

local function drawRime(s, I, g) -- rime grows in from the bar's edges toward the middle
    local f = g * (RIME_FRAMES - 1) + 1
    local row = min(RIME_FRAMES - 1, fx.floor(f))
    local frac = f - row
    rimeRow(s.rimeA, row)
    rimeRow(s.rimeB, row + 1)
    show(s.rimeA, 0.7 * I * (1 - frac), 1, 1, 1)
    show(s.rimeB, 0.7 * I * frac, 1, 1, 1)
end

-- the 0.7 look: frozen at once, cracked a beat later, then it bursts (the shards are the "shatter" emitters)
local function drawShatter(s, age, P)
    local held = age < SHATTER and min(1, age / 0.04) or lin(age - SHATTER, 0.1)
    local burst = age > SHATTER and 0.1 * min(1, (age - SHATTER) / 0.1) or 0
    local k = 0.6 + 0.4 * s.amp
    centre(s.freeze, pf, "CENTER", 0, 0, P * geo.face * (1 + burst))
    show(s.freeze, 0.95 * k * held, 1, 1, 1)
    centre(s.crack, pf, "CENTER", 0, 0, P * geo.face * (1 + burst))
    show(s.crack, k * held * min(1, max(0, (age - 0.1) / 0.06)), 1, 1, 1)
    centre(s.flare, pf, "CENTER", 0, 0, P * geo.face * 1.2)
    show(s.flare, 0.5 * pop(age, 0.14) + 0.6 * pop(age - SHATTER, 0.14), 0.8, 0.93, 1)
end

-- Ice: the frost (dd-frost, an atlas like the rim strikes) creeps in from the window's rim as the school starts and
-- holds while it lingers; as it fades the frost thaws back to the rim. Each hit, the frost flashes cold-white.
-- punch (0..1): a frostbolt's impact floods the window with frost for a moment
local function drawIce(s, I, age, P, g, punch)
    local hit = age < 0 and 0 or s.amp * min(1, age / 0.03) * lin(age, 0.6)
    rimStrike(
        s.frostA,
        s.frostB,
        s.frostLit,
        max(g, punch),
        max(min(1, 1.5 * I), punch),
        max(0.4 * hit, 0.6 * punch),
        P,
        1,
        1,
        1,
        0.7,
        0.88,
        1
    )
end

-- the frost strike; its ice flecks fly off the side the blade's curve bulges to
local function drawSlash(s, P)
    local real = GetTime() - s.flashAt
    local sx, sy = bladeTurn(s)
    FLECKS.arc[1], FLECKS.arc[2] = turnAngle(FLECK_ARC[1], sx, sy), turnAngle(FLECK_ARC[2], sx, sy)
    drawBlade(FROST_BLADE, s.slash, s.slashDark, s.slashTip, real, s.amp, P, sx, sy)
    centre(s.flare, pf, "CENTER", 0, 0, P * geo.face * 1.2)
    show(s.flare, 0.5 * pop(real - 0.03, 0.18), 0.8, 0.93, 1)
end

-- Frost's spell hit: instead of the strike, a frostbolt. An ice crystal with a cold trail flies in
-- from above or the side, bursts on the face (the Ice look's frost floods the window for a moment), and a spray of
-- ice spikes punches out from behind the portrait on the far side, shards splashing on past it. The hit's flash and
-- number wait for it to land (BOLT.FLY, via OnHit). Real seconds, like the blades. Each hit is a strike or a bolt
-- with equal chance, then takes a random direction; `/dd test frost bolt|slash` forces one or the other.
local BOLT = {
    CHANCE = 0.5,
    FLY = 0.15,
    FROM = 1.05,
    ANG = { 0.3 * pi, 0.9 * pi },
    NOVA_IN = 0.12,
    NOVA_HOLD = 0.08,
    NOVA_OUT = 0.28,
    PUNCH = 0.5,
}
local BOLT_TEX = { "boltTrail", "boltTrailDark", "boltIce", "nova", "novaLit" }
local BOLT_SHARDS = {
    variant = "bolt",
    styles = { ice = true },
    file = "dd-shard.tga",
    n = 8,
    rate = 0,
    burst = 7,
    delay = 0.22,
    life = 0.4,
    w = 0.2,
    h = 0.2,
    alpha = 1,
    blend = "BLEND",
    at = "portrait",
    r = 0.3,
    arc = { 0, 1 },
    radial = 2.6,
    grav = 3,
    spinr = 9,
    rows = 4,
    env = "fade",
    color = { 1, 1, 1 },
}
FLECKS.variant = "slash"

-- each new hit: its look (s.variant "slash" or "bolt"); returns how long until it lands (real seconds)
local function frostOnHit(s)
    local bolt
    if s.force then
        bolt = s.force == "bolt"
    else
        bolt = random() < BOLT.CHANCE
    end
    s.force = nil
    s.variant = bolt and "bolt" or "slash"
    if not bolt or ns.db.frostStyle == "shatter" then
        return 0
    end
    s.boltAng = BOLT.ANG[1] + (BOLT.ANG[2] - BOLT.ANG[1]) * random()
    return BOLT.FLY
end

-- the frostbolt; returns how strongly it frosts the face right now (0..1), for the Ice look
local function drawBolt(s, P, tempo)
    local real = GetTime() - s.flashAt
    local th = s.boltAng
    local ux, uy = cos(th), sin(th) -- from the portrait's centre toward where the bolt comes from (y up)
    -- the shards splash on past the face, away from where it came from; they wait for the impact (school seconds)
    BOLT_SHARDS.arc[1], BOLT_SHARDS.arc[2] = th + pi - 0.55 * pi, th + pi + 0.55 * pi
    BOLT_SHARDS.delay = BOLT.FLY * tempo
    local cx, cy = P * 0.5, -P * 0.5
    if real < BOLT.FLY then
        local u = (real / BOLT.FLY) ^ 1.5 -- speeding up into the face
        local d = P * (BOLT.FROM * (1 - u) + 0.12)
        local x, y, ang = cx + ux * d, cy + uy * d, th + pi
        local a = s.amp * min(1, real / 0.02)
        fx.along(s.boltTrailDark, x, y, ang, P * 0.45, P * 1.6, 0.84)
        show(s.boltTrailDark, 0.6 * a, 0.04, 0.12, 0.28)
        fx.along(s.boltTrail, x, y, ang, P * 0.37, P * 1.45, 0.84)
        show(s.boltTrail, 0.9 * a, 0.6, 0.85, 1)
        fx.along(s.boltIce, x, y, ang, P * 0.36, P * 1.42, 0.96)
        show(s.boltIce, a, 1, 1, 1)
    else
        s.boltTrail:Hide()
        s.boltTrailDark:Hide()
        s.boltIce:Hide()
    end
    local n = real - BOLT.FLY -- since the impact
    if n < 0 then
        s.nova:Hide()
        s.novaLit:Hide()
        s.flare:Hide()
        return 0
    end
    -- ice spikes punch out from behind the portrait on the far side (dd-nova's spray points right: turned to
    -- face away from where the bolt came from), hold, fade; a faint cold ring blows past them
    local held = n < BOLT.NOVA_IN + BOLT.NOVA_HOLD and 1 or lin(n - BOLT.NOVA_IN - BOLT.NOVA_HOLD, BOLT.NOVA_OUT)
    centre(s.nova, pf, "CENTER", 0, 0, P * (1.35 + 0.55 * easeOut(n / BOLT.NOVA_IN)))
    s.nova:SetRotation(th + pi)
    show(s.nova, s.amp * min(1, n / 0.03) * held, 1, 1, 1)
    centre(s.novaLit, pf, "CENTER", 0, 0, P * (1.1 + 1.0 * easeOut(n / 0.3)))
    show(s.novaLit, 0.35 * s.amp * lin(n, 0.3), 0.7, 0.9, 1)
    centre(s.flare, pf, "CENTER", 0, 0, P * geo.face * 1.2)
    show(s.flare, 0.7 * pop(n, 0.2), 0.8, 0.93, 1)
    return s.amp * min(1, n / 0.03) * lin(n, BOLT.PUNCH)
end

local ICY = { ice = true, shatter = true }
local ICE_TEX = { "frostA", "frostB", "frostLit" }
local SHATTER_TEX = { "freeze", "crack" }
local SLASH_TEX = { "slash", "slashDark", "slashTip" }

school({
    bit = 16,
    key = "frost",
    color = { 0.45, 0.75, 1 },
    glow = { 0.38, 0.68, 1 },
    rimColor = { 0.75, 0.9, 1 },
    dark = { 0.02, 0.08, 0.2 },
    styleKey = "frostStyle",
    tempo = 2,
    anyTurn = true,
    Build = function(s)
        s.rimGlow = tex(pf, M .. "dd-hole.tga", "ADD", "inner")
        s.chill = bfc:CreateTexture(nil, "ARTWORK")
        s.chill:SetColorTexture(1, 1, 1)
        s.chill:SetBlendMode("ADD")
        s.chill:SetAllPoints(bc)
        s.chill:Hide()
        fx.collect[#fx.collect + 1] = s.chill
        s.freeze = tex(pf, M .. "dd-icedisc.tga", "BLEND", "inner", "OVERLAY", 1)
        s.crack = tex(pf, M .. "dd-icecrack.tga", "BLEND", "inner", "OVERLAY", 2)
        s.frostA = tex(pf, M .. "dd-frost.tga", "BLEND", "inner", "OVERLAY", 1)
        s.frostB = tex(pf, M .. "dd-frost.tga", "BLEND", "inner", "OVERLAY", 2)
        s.frostLit = tex(pf, M .. "dd-frost.tga", "ADD", "inner", "OVERLAY", 3)
        s.flare = tex(pf, M .. "dd-glow.tga", "ADD", "inner", "OVERLAY", 7)
        s.slashDark = tex(art, M .. "dd-slash.tga", "BLEND", false, "OVERLAY", 3)
        s.slash = tex(art, M .. "dd-slash.tga", "ADD", false, "OVERLAY", 4)
        s.slashTip = tex(art, M .. "dd-glow.tga", "ADD", false, "OVERLAY", 7)
        s.boltTrailDark = tex(art, M .. "dd-bolt.tga", "BLEND", false, "OVERLAY", 3)
        s.boltTrail = tex(art, M .. "dd-bolt.tga", "ADD", false, "OVERLAY", 4)
        s.boltIce = tex(art, M .. "dd-icebolt.tga", "BLEND", false, "OVERLAY", 5)
        s.nova = tex(back, M .. "dd-nova.tga", "BLEND", false, "BORDER", 2) -- erupts from behind the portrait
        s.novaLit = tex(back, M .. "dd-ring.tga", "ADD", false, "BORDER", 3)
        s.rimeA = tex(bfc, M .. "dd-rime.tga", "BLEND", false, "ARTWORK", 1)
        s.rimeB = tex(bfc, M .. "dd-rime.tga", "BLEND", false, "ARTWORK", 2)
        s.rimeA:SetAllPoints(bc)
        s.rimeB:SetAllPoints(bc)
    end,
    OnHit = frostOnHit,
    Draw = function(s, I, F, age, clock, P, B, W, dt)
        local style = ns.db.frostStyle
        local bolt = style ~= "shatter" and s.variant == "bolt"
        local punch = 0
        if bolt then
            hideAll(s, SLASH_TEX)
            punch = drawBolt(s, P, s.tempo)
            -- nothing frosts until it lands: the frost's growth and its hit flash wait for the bolt
            local flying = BOLT.FLY * s.tempo
            if age < flying then
                dt = 0
            end
            age = age - flying
        else
            hideAll(s, BOLT_TEX)
        end
        show(s.chill, 0.06 * I, 0.6, 0.85, 1) -- light: the health numbers keep their contrast
        if style ~= "ice" then
            hideAll(s, ICE_TEX)
        end
        if style ~= "shatter" then
            hideAll(s, SHATTER_TEX)
        end
        if style == "ice" then
            s.rimGlow:Hide()
        else
            centre(s.rimGlow, pf, "CENTER", 0, 0, P * geo.face * (1.05 + 0.2 * lin(age, 0.25)))
            show(s.rimGlow, 0.35 * I, 0.6, 0.85, 1)
        end
        local g = grow(s, I, dt, FROST_GROW)
        drawRime(s, I, g)
        if style == "shatter" then
            hideAll(s, SLASH_TEX)
            drawShatter(s, age, P)
        else
            drawIce(s, I, age, P, g, punch)
            if not bolt then
                drawSlash(s, P)
            end
        end
    end,
    emit = {
        -- shatter: shards burst off the portrait, away from the bars (left, up, down), and off the bar's end
        {
            style = "shatter",
            file = "dd-shard.tga",
            n = 12,
            rate = 0,
            burst = 10,
            delay = SHATTER,
            life = 0.5,
            w = 0.36,
            h = 0.36,
            alpha = 1,
            blend = "BLEND",
            at = "portrait",
            r = 0.35,
            arc = { 0.45 * pi, 1.2 * pi },
            radial = 3.4,
            grav = 3.5,
            spinr = 9,
            rows = 4,
            env = "fade",
            color = { 1, 1, 1 },
        },
        {
            style = "shatter",
            file = "dd-shard.tga",
            n = 3,
            rate = 0.5,
            burst = 1,
            delay = SHATTER,
            life = 0.5,
            w = 0.2,
            h = 0.2,
            alpha = 1,
            blend = "BLEND",
            at = "end",
            vx = 0.8,
            vxr = 0.3,
            vy = 0.6,
            grav = 5,
            spinr = 6,
            rows = 4,
            env = "fade",
            color = { 1, 1, 1 },
        },
        -- shatter: while it lingers, splinters fall from the frame's underside
        {
            style = "shatter",
            file = "dd-shard.tga",
            n = 6,
            rate = 1.2,
            burst = 0,
            life = 0.6,
            w = 0.2,
            h = 0.2,
            alpha = 1,
            blend = "BLEND",
            at = "bottom",
            y0 = -0.06,
            vxr = 0.3,
            grav = 4,
            spinr = 6,
            rows = 4,
            env = "fade",
            color = { 1, 1, 1 },
        },
        -- ice and shatter: frost glints round the face
        {
            styles = ICY,
            file = "dd-flare.tga",
            n = 6,
            rate = 2.5,
            burst = 2,
            life = 0.35,
            w = 0.16,
            h = 0.16,
            alpha = 0.9,
            at = "portrait",
            r = 0.66,
            arc = { 0.4 * pi, 1.6 * pi },
            spin = 3,
            color = { 0.8, 0.93, 1 },
        },
        FLECKS, -- ice: the frost strike throws ice flecks off its outer side
        BOLT_SHARDS, -- ice: a frostbolt's shards splash on past the face
    },
})

-- Shadow: corruption. Each hit, dark veins shoot in from the portrait's rim toward the face, flare violet and
-- recede; the face darkens. A slow vortex of void smoke turns behind the frame's far end, by the health bar, and
-- sheds wisps. Heavy, dark, almost no sparkle (that's arcane's).
-- Hidden styles, kept for later (/dd shadowstyle): "grip" (0.7, tendrils wrapping the portrait) and "tentacles"
-- (0.6, four clawed tentacles rising from behind the frame).

local VEIN = { IN = 0.1, HOLD = 0.3, OUT = 0.8 } -- school seconds: shoot in, hold, recede

local function drawCorruption(s, I, F, age, clock, P, dt)
    local rp = strikeReach(age, VEIN) -- this hit's veins; a little corruption stays at the rim while it lingers
    rimStrike(
        s.veinA,
        s.veinB,
        s.veinLit,
        max(rp, 0.25 * min(1, I * 2)),
        max(rp, 0.45 * I),
        0.7 * F * rp,
        P,
        1,
        1,
        1,
        0.7,
        0.4,
        1
    ) -- the veins flare violet as they bite
    centre(s.voidIn, pf, "CENTER", 0, 0, P * geo.face * 1.15) -- the window's edge darkens, inside the ring
    show(s.voidIn, 0.45 * I + 0.4 * F, 0.06, 0, 0.12)
    centre(s.dim, pf, "CENTER", 0, 0, P * geo.face * 1.1)
    show(s.dim, 0.45 * F + 0.15 * I, 0.05, 0, 0.1)
    -- the vortex: centred on the bar's far end, behind the frame, so only the part outside the frame shows
    local g = grow(s, I, dt, 0.4)
    local sz = (geo.mb - geo.bt) * 2.6 * (0.6 + 0.4 * g) * (1 + 0.1 * F)
    local cx, cy = geo.A, -(geo.tt + geo.mb) / 2
    local spin = clock * 1.1 -- counter-clockwise: it flows up and over the end, into the bar's top
    centre(s.swirl, art, "TOPLEFT", cx, cy, sz)
    s.swirl:SetTexCoord(0, 1, 0, 0.5)
    s.swirl:SetRotation(spin)
    show(s.swirl, 0.95 * I * g, 0.1, 0.02, 0.18)
    centre(s.swirlLit, art, "TOPLEFT", cx, cy, sz) -- a violet rim on each arm: reads on dark ground
    s.swirlLit:SetTexCoord(0, 1, 0.5, 1)
    s.swirlLit:SetRotation(spin)
    show(s.swirlLit, 0.5 * I * g + 0.35 * F, 0.69, 0.49, 1)
end

local TENTACLES = { -- base x, y (art coords, in P / bar units), lean (rad), size, writhe phase
    { x = 0.08, y = -0.55, lean = 0.75, h = 1.15, ph = 0.0 },
    { x = 0.35, y = -0.15, lean = 0.25, h = 0.9, ph = 1.9 },
    { bar = 0.55, lean = -0.12, h = 1.0, ph = 3.1 },
    { bar = 0.98, lean = -0.7, h = 1.1, ph = 4.4 },
}
local GRIP = 1.6 -- dd-grip.tga's size in P: its tendrils lie on the portrait's border

local function drawTentacles(s, I, clock, P, g)
    for i, d in ipairs(TENTACLES) do
        local t = s.tents[i]
        local x, y
        if d.bar then
            x, y = P * 0.5 + (geo.A - P * 0.5) * d.bar, -geo.tt - geo.P * 0.05
        else
            x, y = d.x * P, d.y * P
        end
        local writhe = 0.2 * sin(clock * 1.4 + d.ph) + 0.08 * sin(clock * 3.1 + d.ph * 2)
        local gi = max(0, min(1, g * 1.25 - (i - 1) * 0.08)) -- they rise one after another
        rooted(t, x, y, P * 0.55 * d.h, P * 1.1 * d.h, d.lean + writhe, gi)
        show(t, gi > 0.03 and min(1, 1.3 * I) or 0, 1, 1, 1)
    end
end

local GRIP_TEX = { "grip", "gripLit" }
local CORRUPT_TEX = { "veinA", "veinB", "veinLit", "swirl", "swirlLit", "voidIn" }

school({
    bit = 32,
    key = "shadow",
    color = { 0.6, 0.35, 1 },
    glow = { 0.32, 0.05, 0.7 },
    rimColor = { 0.55, 0.25, 1 },
    dark = { 0.05, 0.0, 0.1 },
    darkMain = true,
    haloA = 0.6,
    rimA = 0.45,
    styleKey = "shadowStyle",
    tempo = 2,
    styleTempo = { tentacles = 1 },
    Build = function(s)
        s.void = tex(pf, M .. "dd-hole.tga", "BLEND", true)
        s.smoke = tile(M .. "dd-smoke.png", "BLEND")
        s.voidIn = tex(pf, M .. "dd-hole.tga", "BLEND", "inner")
        s.dim = tex(pf, M .. "dd-glow.tga", "BLEND", "inner") -- the face darkens as it bites
        s.veinA = tex(pf, M .. "dd-veins.tga", "BLEND", "inner", "OVERLAY", 1)
        s.veinB = tex(pf, M .. "dd-veins.tga", "BLEND", "inner", "OVERLAY", 2)
        s.veinLit = tex(pf, M .. "dd-veins.tga", "ADD", "inner", "OVERLAY", 3)
        s.swirl = tex(back, M .. "dd-swirl.tga", "BLEND", false, "ARTWORK", 5)
        s.swirlLit = tex(back, M .. "dd-swirl.tga", "ADD", false, "ARTWORK", 6)
        s.grip = tex(pf, M .. "dd-grip.tga", "BLEND", false, "OVERLAY", 4)
        s.gripLit = tex(pf, M .. "dd-grip.tga", "ADD", false, "OVERLAY", 5)
        s.tents = {}
        for i = 1, #TENTACLES do
            s.tents[i] = tex(back, M .. "dd-tentacle.tga", "BLEND", false, "ARTWORK", i)
        end
    end,
    pulse = function(s, clock)
        return 0.8 + 0.2 * sin(clock * 2 * pi * 0.6)
    end,
    Draw = function(s, I, F, age, clock, P, B, W, dt)
        local style = ns.db.shadowStyle
        drift(s.smoke, clock, 5, W, B)
        show(s.smoke, 0.25 * I, 0.1, 0.0, 0.2)
        if style ~= "tentacles" then
            for _, t in ipairs(s.tents) do
                t:Hide()
            end
        end
        if style ~= "grip" then
            hideAll(s, GRIP_TEX)
        end
        if style ~= "corruption" then
            hideAll(s, CORRUPT_TEX)
        end
        if style == "tentacles" then
            s.dim:Hide()
            centre(s.void, pf, "CENTER", 0, 0, P * (1.4 - 0.4 * easeOut(age / 0.7))) -- closing in
            show(s.void, 0.6 * I + 0.3 * F, 0.06, 0, 0.12)
            drawTentacles(s, I, clock, P, grow(s, I, dt, 0.7))
            return
        end
        if style == "corruption" then
            s.void:Hide()
            drawCorruption(s, I, F, age, clock, P, dt)
            return
        end
        -- a new grip (nothing held yet) winds forward into place from wide; a grip already held squeezes. With
        -- no new hit it lets go: loosens and slithers back the way it came while it fades.
        if age < (s.prevAge or 1e9) then
            s.fresh = (s.held or 0) < 0.3
        end
        s.prevAge = age
        local wind = s.fresh and (1 - easeOut(age / 0.22)) or 0
        local let = age > 0.5 and min(1, (age - 0.5) / 1.2) or 0
        local squeeze = 0.12 * (1 - easeOut(age / 0.08)) - 0.08 * pop(age - 0.06, 0.3)
        local breathe = 0.015 * sin(clock * 2 * pi * 0.7)
        local size = P * GRIP * (1 + squeeze + breathe - 0.03 * s.heat) * (1 + 0.3 * wind + 0.12 * let)
        -- positive = counter-clockwise: the tendrils wind clockwise, so they start behind their rest spot
        local twist = 0.9 * wind + 0.3 * let + 0.04 * sin(clock * 1.1)
        local a = min(1, 0.7 * I + F) * (s.fresh and min(1, age / 0.06) or 1)
        s.held = a
        centre(s.grip, pf, "CENTER", 0, 0, size)
        s.grip:SetRotation(twist)
        show(s.grip, a, 1, 1, 1)
        centre(s.gripLit, pf, "CENTER", 0, 0, size)
        s.gripLit:SetRotation(twist)
        show(s.gripLit, 0.55 * F, 0.5, 0.2, 1) -- a violet flare along the tendrils as they bite
        centre(s.void, pf, "CENTER", 0, 0, P * (1.15 + squeeze))
        show(s.void, 0.55 * I + 0.5 * F, 0.06, 0, 0.12)
        centre(s.dim, pf, "CENTER", 0, 0, P * 0.9)
        show(s.dim, 0.5 * F + 0.2 * I, 0.05, 0, 0.1)
    end,
    emit = {
        -- corruption: void wisps shed off the vortex at the frame's far end, a few violet motes
        {
            style = "corruption",
            file = "dd-glow.tga",
            n = 8,
            rate = 2.2,
            burst = 3,
            life = 1.1,
            w = 0.32,
            h = 0.32,
            alpha = 0.75,
            blend = "BLEND",
            at = "end",
            vx = 0.35,
            vy = 0.12,
            vyr = 0.25,
            sway = 0.1,
            grow = 0.9,
            layer = "back",
            color = { 0.1, 0.02, 0.18 },
        },
        {
            style = "corruption",
            file = "dd-glow.tga",
            n = 4,
            rate = 1.4,
            burst = 1,
            life = 1.0,
            w = 0.1,
            h = 0.1,
            alpha = 0.55,
            at = "end",
            vx = 0.3,
            vy = 0.3,
            sway = 0.1,
            color = { 0.55, 0.25, 1 },
        },
        -- grip: void smoke puffs off the portrait as it squeezes, a few motes rise
        {
            style = "grip",
            file = "dd-glow.tga",
            n = 8,
            rate = 1,
            burst = 5,
            delay = 0.06,
            life = 0.7,
            w = 0.5,
            h = 0.5,
            alpha = 0.85,
            blend = "BLEND",
            at = "portrait",
            r = 0.5,
            radial = 1.0,
            grow = 0.9,
            layer = "back",
            color = { 0.18, 0.04, 0.3 },
        },
        {
            style = "grip",
            file = "dd-glow.tga",
            n = 4,
            rate = 1.2,
            burst = 1,
            life = 1.2,
            w = 0.12,
            h = 0.12,
            alpha = 0.5,
            at = "portrait",
            r = 0.55,
            arc = { 0.15 * pi, 0.85 * pi },
            vy = 0.35,
            sway = 0.12,
            color = { 0.45, 0.15, 0.9 },
        },
        -- tentacles (0.6)
        {
            style = "tentacles",
            file = "dd-glow.tga",
            n = 10,
            rate = 4,
            burst = 3,
            life = 1.5,
            w = 0.45,
            h = 0.45,
            alpha = 0.6,
            blend = "BLEND",
            at = "top",
            y0 = -0.05,
            vy = 0.45,
            sway = 0.08,
            grow = 0.8,
            layer = "back",
            color = { 0.08, 0.0, 0.15 },
        },
        {
            style = "tentacles",
            file = "dd-glow.tga",
            n = 5,
            rate = 1.5,
            burst = 1,
            life = 1.4,
            w = 0.12,
            h = 0.12,
            alpha = 0.5,
            at = "top",
            y0 = 0.1,
            vy = 0.35,
            sway = 0.12,
            color = { 0.45, 0.15, 0.9 },
        },
    },
})

-- Arcane: one arcane missile per hit curves in and strikes the portrait, as the spell's ticks do: never a formation.
-- Smooth pink-violet light (no jagged arcs: those read as lightning, which is nature's): as it lands, light closes in
-- from the portrait's rim onto the face (holy's ring blows outward; arcane's falls in), the face flares, motes fly. The
-- hit's flash and number wait for the missile to land (OnHit); the bar flash doesn't, as health has already dropped.
-- While it lingers the glow breathes.

local ARRIVE = 0.24 -- effect seconds from the missile's launch to it landing
-- its path in P: start, bend, end (art coords). It starts half a portrait outside the ring, so it doesn't pull the eye
local MISSILE = { x0 = -0.28, y0 = 0.12, cx = 0.08, cy = 0.3, x1 = 0.45, y1 = -0.44 }
-- each hit takes the other side (mirrored: from the upper right) and turns the path about the portrait's centre: on the
-- left up to TURN radians either way, on the right only upward (RIGHT, radians), or it would start over the name and
-- health text. It always comes from above or the side, never from under the frame
local MISSILE_TURN = 0.5
local MISSILE_RIGHT = { 0.25, 0.65 }
-- light closing in on the face: P (TO >= 1: dd-hole is square), school seconds (IN < ARRIVE)
local COLLAPSE = { FROM = 1.7, TO = 1.05, IN = 0.16, OUT = 0.2 }

-- each new hit: the missile's side (mirror, 1 or -1) and turn; returns how long until it lands (real seconds)
local function missileTurn(s)
    s.mir = s.mir and -s.mir or (random() < 0.5 and -1 or 1)
    local turn = s.mir > 0 and (2 * random() - 1) * MISSILE_TURN
        or MISSILE_RIGHT[1] + (MISSILE_RIGHT[2] - MISSILE_RIGHT[1]) * random()
    s.mirC, s.mirS = cos(turn), sin(turn)
    return ARRIVE / s.tempo
end

-- the missile's head position and heading at effect age `age`; nil before it launches or after it lands
local function missile(s, age, P)
    local u = age / ARRIVE
    if u < 0 or u > 1 then
        return
    end
    u = u ^ 1.6 -- accelerating into the portrait
    local m, v = MISSILE, 1 - u
    -- mirrored, then turned about the portrait's centre (0.5, -0.5)
    local x = (v * v * m.x0 + 2 * v * u * m.cx + u * u * m.x1 - 0.5) * s.mir
    local y = v * v * m.y0 + 2 * v * u * m.cy + u * u * m.y1 + 0.5
    local dx = (2 * v * (m.cx - m.x0) + 2 * u * (m.x1 - m.cx)) * s.mir
    local dy = 2 * v * (m.cy - m.y0) + 2 * u * (m.y1 - m.cy)
    local c, n = s.mirC, s.mirS
    return (0.5 + x * c - y * n) * P, (-0.5 + x * n + y * c) * P, fx.atan2(dx * n + dy * c, dx * c - dy * n)
end

local ARCANE = { 0.85, 0.6, 1 } -- the light's tint: pink-violet, not electric blue

school({
    bit = 64,
    key = "arcane",
    color = { 0.8, 0.55, 1 },
    glow = { 0.62, 0.36, 1 },
    rimColor = { 0.95, 0.62, 1 },
    dark = { 0.1, 0.03, 0.18 },
    tempo = 2,
    Build = function(s)
        s.under = tex(art, M .. "dd-bolt.tga", "BLEND", false, "OVERLAY", 1) -- dark underlay: reads on snow
        s.missile = tex(art, M .. "dd-bolt.tga", "ADD", false, "OVERLAY", 2)
        -- light closing in from the portrait's rim onto the face (a thin ring was 1-2 px at real size: unseen)
        s.shockDark = tex(pf, M .. "dd-hole.tga", "BLEND", true, "OVERLAY", 3) -- reads on a pale face
        s.shock = tex(pf, M .. "dd-hole.tga", "ADD", true, "OVERLAY", 4)
        s.core = tex(pf, M .. "dd-glow.tga", "ADD", true)
        s.blink = tex(bfc, M .. "dd-blink.png", "ADD", false, "OVERLAY")
    end,
    pulse = function(s, clock)
        return 0.82 + 0.18 * sin(clock * 2 * pi * 1.1)
    end, -- breathes, never stutters
    OnHit = missileTurn,
    Draw = function(s, I, F, age, clock, P, B)
        if not s.mir then
            missileTurn(s)
        end
        local k = 0.82 + 0.18 * sin(clock * 2 * pi * 1.1)
        local x, y, ang = missile(s, age, P)
        if x then
            local a = s.amp * min(1, age / 0.03)
            fx.along(s.under, x, y, ang, P * 0.44, P * 1.36, 0.84) -- a wide dark bed: the head reads on snow
            show(s.under, a, 0.18, 0.04, 0.3)
            fx.along(s.missile, x, y, ang, P * 0.28, P * 1.12, 0.84) -- dd-bolt is 1:4: keep its head round
            show(s.missile, a, ARCANE[1], ARCANE[2], ARCANE[3])
        else
            s.missile:Hide()
            s.under:Hide()
        end
        -- impact: light closes in from the rim onto the face (it gets there as the missile does), then the face flares
        local hit = age - ARRIVE
        local flare = hit > 0 and 0.9 * lin(hit, 0.3) or 0
        centre(s.core, pf, "CENTER", 0, 0, P)
        show(s.core, 0.22 * I * k + flare * s.amp, 0.75, 0.5, 1)
        local c = hit + COLLAPSE.IN -- since the light started closing in
        if c > 0 and hit < COLLAPSE.OUT then
            local size = P * (COLLAPSE.FROM - (COLLAPSE.FROM - COLLAPSE.TO) * easeOut(min(1, c / COLLAPSE.IN)))
            local ra = s.amp * min(1, c / 0.08) * (hit < 0 and 1 or lin(hit, COLLAPSE.OUT))
            centre(s.shockDark, pf, "CENTER", 0, 0, size)
            show(s.shockDark, 0.35 * ra, 0.15, 0.02, 0.25)
            centre(s.shock, pf, "CENTER", 0, 0, size)
            show(s.shock, 0.95 * ra, ARCANE[1], ARCANE[2], ARCANE[3])
        else
            s.shock:Hide()
            s.shockDark:Hide()
        end
        -- the bar flash: one pulse as the damage arrives, decaying like the hit tick (Bar flash option)
        s.blink:ClearAllPoints()
        s.blink:SetPoint("RIGHT", fx.fill, "RIGHT", 0, 0)
        s.blink:SetSize(4 * B, fx.geo.B) -- full bar height: B is capped on tall bars
        local pulse = (ns.db.barFlash and age < 0.45) and fx.exp(-age / 0.15) or 0
        show(s.blink, 0.5 * s.amp * pulse, 0.8, 0.55, 1)
    end,
    emit = {
        -- the strike: motes are flung off the portrait, away from the bars
        {
            file = "dd-flare.tga",
            n = 10,
            rate = 0,
            burst = 6,
            delay = ARRIVE,
            life = 0.5,
            w = 0.12,
            h = 0.12,
            alpha = 0.95,
            at = "portrait",
            r = 0.45,
            arc = { 0.4 * pi, 1.6 * pi },
            radial = 1.6,
            spin = 3,
            env = "fade",
            color = { 0.9, 0.62, 1 },
        },
        {
            file = "dd-glow.tga",
            n = 8,
            rate = 0,
            burst = 6,
            delay = ARRIVE,
            life = 0.6,
            w = 0.14,
            h = 0.14,
            alpha = 0.9,
            at = "portrait",
            r = 0.4,
            arc = { 0.35 * pi, 1.65 * pi },
            radial = 1.0,
            env = "fade",
            color = { 0.85, 0.5, 1 },
        },
    },
})

-- Shared per school: the hit tick at the fill end, the big-hit ring, the halo, the particles.
for _, s in ipairs(SCHOOLS) do
    s.heat, s.last, s.flashAt, s.bigAt, s.amp, s.alive, s.beat, s.preHeat = 0, -99, -99, -99, 0, 0, 0, 0
    s.own = {}
    fx.collect = s.own
    if s.Build then
        s:Build()
    end
    fx.collect = nil
    s.tick = tex(bfc, M .. "dd-tick.png", "ADD", false, "OVERLAY")
    s.big = tex(pf, M .. "dd-ring.tga", "ADD", false, "OVERLAY")
    fx.buildHalo(s)
    fx.buildEmitters(s, s.emit)
end
