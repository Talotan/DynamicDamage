-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage effects engine: holders laid over the unit frame's visible art, texture helpers, the one-piece halo,
-- the backdrop shade and a small particle system. Schools.lua defines the looks; Core.lua drives them.
--
-- Holders (all ours; Blizzard's frames are only measured, never touched):
--   pf    portrait box: textures masked round with the portrait mask
--   bc    health bar, clipped; bf = the same box, unclipped
--   bfc   the health you have left: clipped on the right at the fill's end (anchored to it, never measured), a bar
--         tall above and below. Everything drawn inside the bar lives here (patterns, the hit tick, embers, rime),
--         so the empty part of the bar never takes a school's colour, whatever your health
--   art   portrait left to bar end, portrait top to bottom: particles and front effects; origin of art coords
--   back  BACKGROUND strata, the halo box (art plus margins): halo, shade and anything that should sit
--         behind the frame art (tentacles, rune halos), so the frame's own art always stays on top
--   backClip  BACKGROUND strata too, clipped on the left at the portrait's middle: things that slide out from
--         behind the portrait (nature's vines) can never show left of it
local ADDON, ns = ...
local fx = {}
ns.fx = fx

local M = "Interface\\AddOns\\" .. ADDON .. "\\media\\"
fx.M = M

local floor, min, max, sin, cos, exp, sqrt, random, pi, atan2 =
    math.floor, math.min, math.max, math.sin, math.cos, math.exp, math.sqrt, math.random, math.pi, math.atan2

local function secret(v) return issecretvalue ~= nil and issecretvalue(v) end
fx.secret = secret
-- a readable number, or nil (secret, missing)
local function num(v) if v ~= nil and not secret(v) and type(v) == "number" then return v end end

-- Baked-in look (the old "Bold" edge style): glow alpha, particle rate and size multipliers.
local LOOK = { glow = 1.35, rate = 1.7, size = 1.25 }
fx.LOOK = LOOK
-- The halo texture covers the art box plus these margins (portrait units). Must match tools/make_textures.py.
local HALO = { mx = 0.55, my = 0.55 }
-- The shade reaches further: left/right, top, bottom margins. Kept close to the halo's: wider ones (1.2, 0.9, 0.8,
-- 0.95 before 0.13) stretched the texture into a visible cloud beside the portrait on snow. Top and bottom are nearly
-- equal, so it sits centred on the frame (portrait and both bars).
local SHADE = { l = 0.85, r = 0.7, t = 0.65, b = 0.75 } -- l: still under the PvP icon and level badge
fx.SHADE = SHADE -- the Test all panel keeps clear of it

-- Holders -----------------------------------------------------------------------------------------------------

local root = CreateFrame("Frame", "DynamicDamageRoot", UIParent)
root:Hide()
local pf = CreateFrame("Frame", nil, root)
local bc = CreateFrame("Frame", nil, root)
local bf = CreateFrame("Frame", nil, root)
local bfc = CreateFrame("Frame", nil, root)
bfc:SetClipsChildren(true)
local art = CreateFrame("Frame", nil, root)
local back = CreateFrame("Frame", nil, root)
local backClip = CreateFrame("Frame", nil, back)
bc:SetClipsChildren(true)
backClip:SetClipsChildren(true)
local mask = pf:CreateMaskTexture()
mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
mask:SetAllPoints(pf)

-- Frame looks: what the art can't tell us in game, measured from in-game captures, in portrait units (P):
--   inner  the face window inside the metal ring, as a share of the portrait texture's width. Things that live on
--          the face (rim strikes, the frost) are masked to it, so they sit just inside the ring.
--   top    the frame's upper edge right of the portrait, down from the portrait's top; nil = the health bar's top
--   below  the frame's border under the mana bar (its lower edge = the mana bar's bottom + this)
--   vineIn nature's vines move this far in from the frame's edges, so their stems tuck behind a border
--   badge  the level badge (centre x, y from the portrait's centre, y up; radius), when it can't be measured
--   sil    suffix of the silhouette textures (dd-halo, dd-rim, dd-shade): the portrait disc plus the frame's band
-- EasyFrames (2560x1440 clip): the ring's inner edge at 0.83, a small badge low left, the name floats over the bar.
-- Blizzard's Forever frame (1.60.1 screenshot, P = 74 px; /dd geo in game agrees on the bars to 0.01P): a thinner
-- ring reaching past the portrait (window 0.87, outer edge 1.09), a bigger badge lower down, a framed name box on
-- top of the bars (its top 0.11P down) and a bronze border 0.06P under the mana bar.
local PROFILES = {
    easyframes = { inner = 0.8, badge = { -0.34, -0.35, 0.18 }, sil = "" },
    blizzard = { inner = 0.87, top = 0.11, below = 0.06, vineIn = 0.04, badge = { -0.35, -0.43, 0.25 }, sil = "-b" },
}
PROFILES.custom = PROFILES.easyframes -- another frame picked with /dd frame: the old look
fx.PROFILES = PROFILES

local maskIn = pf:CreateMaskTexture()
maskIn:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
maskIn:SetPoint("CENTER", pf, "CENTER", 0, 0)
maskIn:SetSize(32, 32)
-- The level badge sits on the portrait's lower left, over the ring and (on Blizzard's frame) into the face window.
-- Everything in front (pf, art) is masked off it, so the badge reads as in front of the effects. dd-badgehole.tga
-- is white with a soft hole of radius 1/BADGE_Q of its width (tools/make_textures.py); placeBadge() sizes it
-- BADGE_Q x the badge's radius, so it covers our holders whole and its edge wrap never matters.
local BADGE_Q = 48
local function badgeMask(holder)
    local m = holder:CreateMaskTexture()
    m:SetTexture(M .. "dd-badgehole.tga", "CLAMP", "CLAMP")
    return m
end
local badgePf, badgeArt = badgeMask(pf), badgeMask(art)
-- Everything behind the frame (back, backClip) is masked off the bars. The frame art hides it on Blizzard's frame,
-- but EasyFrames' empty bar is a see-through background: the halo showed through right of the fill, so its edge
-- followed your health. dd-barhole.tga is white with a hole in the middle fifth each way (HOLE in
-- tools/make_textures.py); placeHoles() stretches it so the hole covers the bars and the rest covers the halo box.
local HOLE = 5
local function holeMask(holder)
    local m = holder:CreateMaskTexture()
    m:SetTexture(M .. "dd-barhole.tga", "CLAMP", "CLAMP")
    return m
end
local holeBack, holeClip = holeMask(back), holeMask(backClip)
local fallbackFill = bc:CreateTexture(nil, "BACKGROUND") -- stands in for a fill texture
fallbackFill:SetAllPoints(bc)
fx.root, fx.pf, fx.bc, fx.bf, fx.art, fx.back, fx.backClip = root, pf, bc, bf, art, back, backClip
fx.bfc = bfc

-- Sizes measured in resolve(). Never measure bc/bf/fill: the fill's rect follows your (secret) health, so anything
-- anchored to it measures as a secret number. bt/bb: health bar top/bottom, mb: the frame's lower edge (the mana
-- bar's bottom, else the health bar's), tt: the frame's upper edge right of the portrait (the name box on Blizzard's
-- frame, else bt), all measured down from the art's top. inner: the face window (P). bx, by, br: the level badge
-- (P, from the portrait's centre, y up); badgeFrom: "measured" or "assumed". profile: which look (PROFILES).
local geo = { P = 0, B = 0, W = 0, A = 0, H = 0, bt = 0, bb = 0, mb = 0, tt = 0, inner = 0.8, vineIn = 0,
    bx = -0.34, by = -0.35, br = 0.18, badgeFrom = "assumed", profile = "easyframes", provisional = false }
fx.geo = geo
fx.fill = fallbackFill
fx.target = nil

-- Textures that show the frame's silhouette (halo, rim, shade): their file follows the profile.
local silTex, silSuffix = {}, ""
local function silFile(base) return M .. base .. silSuffix .. ".tga" end
local function setSilhouette(suffix)
    if suffix == silSuffix then return end
    silSuffix = suffix
    for _, e in ipairs(silTex) do e.t:SetTexture(silFile(e.base)) end
end

-- The level badge on Blizzard's frame is plain art (LevelBackgroundCircle): safe to measure. Returns x, y, r in P
-- relative to the portrait's centre (y up), or nil. Its atlas has margin round the circle: in game it measured
-- r 0.32P where the drawn circle is 0.25P, so the radius is scaled by BADGE_ART.
local BADGE_ART = 0.78
local function measureBadge(f, p, P)
    local content = f.PlayerFrameContent
    local main = type(content) == "table" and content.PlayerFrameContentMain
    local lc = type(main) == "table" and main.LevelBackgroundCircle
    if not (type(lc) == "table" and lc.GetCenter and lc:IsShown() and p.GetCenter) then return end
    local cx, cy = lc:GetCenter()
    local px, py = p:GetCenter()
    cx, cy, px, py = num(cx), num(cy), num(px), num(py)
    local w, h = num(lc:GetWidth()), num(lc:GetHeight())
    if not (cx and cy and px and py and w and h) then return end
    local x, y, r = (cx - px) / P, (cy - py) / P, min(w, h) / 2 / P * BADGE_ART
    if x * x + y * y > 1 or r < 0.05 or r > 0.5 then return end -- not where a level badge would be
    return x, y, r
end

function fx.placeBadge()
    local P = geo.P
    local q = BADGE_Q * geo.br * P
    for _, m in ipairs({ badgePf, badgeArt }) do
        m:ClearAllPoints()
        m:SetPoint("CENTER", pf, "CENTER", geo.bx * P, geo.by * P)
        m:SetSize(q, q)
    end
end

-- forceLook: "blizzard" / "easyframes" (the /dd framelook override), else detected
function fx.resolve(frameName, forceLook)
    local f = _G[frameName] or PlayerFrame
    if not (f and f.GetCenter) then return false end
    fx.target = f
    local p, b, m, box
    local look = "custom"
    if f == PlayerFrame then
        p = PlayerFrame.portrait
            or (PlayerFrame.PlayerFrameContainer and PlayerFrame.PlayerFrameContainer.PlayerPortrait)
        -- EasyFrames draws its own (taller, higher) bar and hides Blizzard's under it
        local ef = PlayerFrame.EasyFrames
        local efBar = type(ef) == "table" and type(ef.healthbar) == "table" and ef.healthbar
        if efBar and efBar:IsShown() then
            b, look = efBar, "easyframes"
        else
            b, look = (PlayerFrame_GetHealthBar and PlayerFrame_GetHealthBar()) or PlayerFrameHealthBar, "blizzard"
            -- Blizzard's StatusBar is 20 tall, masked to its 15-tall container: the container is what shows
            box = PlayerFrame_GetHealthBarContainer and PlayerFrame_GetHealthBarContainer()
        end
        local efMana = type(ef) == "table" and type(ef.manabar) == "table" and ef.manabar
        m = (efMana and efMana:IsShown() and efMana) or (PlayerFrame_GetManaBar and PlayerFrame_GetManaBar())
    else
        p = f.portrait or f.Portrait
        b = f.healthbar or f.healthBar or f.HealthBar or f.Health
        m = f.manabar or f.manaBar or f.ManaBar or f.Power
        -- a picked frame may use these names for something else: only regions count
        if type(p) ~= "table" then p = nil end
        if type(b) ~= "table" then b = nil end
        if type(m) ~= "table" then m = nil end
    end
    geo.detected = look -- what Automatic would use (the options show it)
    if PROFILES[forceLook] then look = forceLook end
    local prof = PROFILES[look]
    geo.profile = look
    pf:ClearAllPoints(); bc:ClearAllPoints(); bf:ClearAllPoints()
    local pw = p and p.GetWidth and num(p:GetWidth())
    if pw and pw > 4 then
        pf:SetAllPoints(p)
        geo.P = pw
    else -- no portrait: a square at the frame's left end
        local h = max(20, num(f:GetHeight()) or 40)
        pf:SetPoint("LEFT", f, "LEFT", 0, 0)
        pf:SetSize(h, h)
        geo.P = h
    end
    local P = geo.P
    geo.inner = prof.inner
    maskIn:SetSize(P * geo.inner, P * geo.inner)
    local hasBar = b and b.GetStatusBarTexture and b:GetStatusBarTexture()
    if hasBar then
        fx.fill = b:GetStatusBarTexture() -- anchor to it, never measure it (follows secret health)
        -- the visible bar: EasyFrames' own one, Blizzard's container; geometry reads come from it too
        fx.bar = b -- the StatusBar, for /dd layers
        if not (type(box) == "table" and box.GetWidth and num(box:GetWidth())) then box = b end
        b = box
        bc:SetAllPoints(b)
        geo.W = max(8, num(b:GetWidth()) or 100)
        geo.B = max(4, num(b:GetHeight()) or 12)
    else -- no bar: a strip right of the portrait
        bc:SetPoint("LEFT", pf, "RIGHT", 4, 0)
        bc:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        geo.B = max(8, P * 0.3)
        bc:SetHeight(geo.B)
        local fr, pr = num(f:GetRight()), num(pf:GetRight())
        geo.W = (fr and pr and fr > pr) and (fr - pr - 4) or P * 3
        fx.fill = fallbackFill
        fx.bar = nil
    end
    bf:SetAllPoints(bc)
    bfc:ClearAllPoints()
    bfc:SetPoint("TOPLEFT", bc, "TOPLEFT", 0, geo.B)
    bfc:SetPoint("BOTTOMRIGHT", fx.fill, "BOTTOMRIGHT", 0, -geo.B) -- secret width from here on: never read it
    art:ClearAllPoints()
    art:SetPoint("TOPLEFT", pf, "TOPLEFT", 0, 0)
    art:SetPoint("BOTTOMLEFT", pf, "BOTTOMLEFT", 0, 0)
    local l, top = num(pf:GetLeft()), num(pf:GetTop())
    local r = hasBar and b.GetRight and num(b:GetRight()) -- the bar itself, not the fill
    geo.A = (l and r and r > l) and (r - l) or max(40, P * 4)
    -- not laid out yet (at login, or a replacement still building): these sizes are stand-ins, so Core measures again
    local noPortrait = (p and p.GetWidth and not (pw and pw > 4)) and true or false
    geo.provisional = noPortrait or not (l and top) or ((hasBar and not (r and l and r > l)) and true or false)
    fx.portrait, fx.barBox = p, hasBar and b or nil
    geo.H = P
    local bt = hasBar and b.GetTop and num(b:GetTop())
    local bb = hasBar and b.GetBottom and num(b:GetBottom())
    geo.bt = (top and bt and top - bt >= 0 and top - bt < P) and (top - bt) or P * 0.2
    geo.bb = (top and bb and top - bb > geo.bt and top - bb <= P * 1.2) and (top - bb) or P * 0.62
    -- the mana bar's own frame (never its fill: the player's power is secret too)
    local mbot = type(m) == "table" and m.GetBottom and m.IsShown and m:IsShown() and num(m:GetBottom())
    geo.mb = (top and mbot and top - mbot > geo.bb and top - mbot <= P * 1.4) and (top - mbot) or geo.bb
    geo.mb = geo.mb + (prof.below or 0) * P
    geo.tt = prof.top and min(geo.bt, prof.top * P) or geo.bt
    geo.vineIn = (prof.vineIn or 0) * P
    local bx, by, br
    if look == "blizzard" and p then bx, by, br = measureBadge(f, p, P) end
    if bx then
        geo.bx, geo.by, geo.br, geo.badgeFrom = bx, by, br, "measured"
    else
        geo.bx, geo.by, geo.br, geo.badgeFrom = prof.badge[1], prof.badge[2], prof.badge[3], "assumed"
    end
    setSilhouette(prof.sil)
    art:SetWidth(geo.A)
    back:ClearAllPoints()
    back:SetPoint("TOPLEFT", art, "TOPLEFT", -HALO.mx * P, HALO.my * P)
    back:SetPoint("BOTTOMRIGHT", art, "BOTTOMRIGHT", HALO.mx * P, -HALO.my * P)
    backClip:ClearAllPoints()
    backClip:SetPoint("TOPLEFT", art, "TOPLEFT", P * 0.5, HALO.my * P)
    backClip:SetPoint("BOTTOMRIGHT", art, "BOTTOMRIGHT", HALO.mx * P, -HALO.my * P)
    fx.placeHoles()
    fx.placeBadge()
    fx.layer(true)
    fx.placeShade()
    return true
end

-- The hole spans the frame's band right of the portrait: from its upper edge (the name box on Blizzard's frame, else
-- the health bar's top) down to its lower edge (the mana bar's bottom). Anchored to bc, never measured (bc follows
-- the bar, not its fill).
function fx.placeHoles()
    local above, below = max(0, geo.bt - geo.tt), max(0, geo.mb - geo.bb)
    local w, h = geo.W, geo.B + above + below
    local mx, my = w * (HOLE - 1) / 2, h * (HOLE - 1) / 2
    for _, m in ipairs({ holeBack, holeClip }) do
        m:ClearAllPoints()
        m:SetPoint("TOPLEFT", bc, "TOPLEFT", -mx, above + my)
        m:SetPoint("BOTTOMRIGHT", bc, "BOTTOMRIGHT", mx, -below - my)
    end
end

-- Layering. The front holders sit one strata ABOVE the frame's (PlayerFrame: LOW, ours: MEDIUM), at low levels.
-- Frame levels inside its own strata can't be relied on: PlayerFrame is toplevel, so clicking it raises it and all
-- its children over anything there (0.8.1 chased its level every frame; effects still ended up behind it). A higher
-- strata wins whatever the levels do, and the low levels keep us under the game's windows that share it.
local NEXT_STRATA = {
    BACKGROUND = "LOW", LOW = "MEDIUM", MEDIUM = "HIGH", HIGH = "DIALOG", DIALOG = "FULLSCREEN",
    FULLSCREEN = "FULLSCREEN_DIALOG", FULLSCREEN_DIALOG = "TOOLTIP", TOOLTIP = "TOOLTIP",
}
local LEVELS = { root = 0, bar = 1, barFree = 2, pf = 3, art = 4 }
local laid = { strata = nil, ours = nil }
fx.laid = laid

-- The driver calls this every frame while an effect plays; it only re-applies when the frame's strata has moved.
function fx.layer(force)
    local f = fx.target
    if not f then return end
    local strata = f:GetFrameStrata()
    if secret(strata) or type(strata) ~= "string" then -- unreadable: keep what we have, else assume LOW
        if laid.ours then return end
        strata = "LOW"
    end
    if not force and strata == laid.strata then return end
    local ours = NEXT_STRATA[strata] or "MEDIUM"
    laid.strata, laid.ours = strata, ours
    root:SetFrameStrata(ours) -- before the levels: a strata change can re-level children
    back:SetFrameStrata("BACKGROUND")
    backClip:SetFrameStrata("BACKGROUND")
    root:SetFrameLevel(LEVELS.root)
    bc:SetFrameLevel(LEVELS.bar)
    bfc:SetFrameLevel(LEVELS.bar)
    bf:SetFrameLevel(LEVELS.barFree)
    pf:SetFrameLevel(LEVELS.pf)
    art:SetFrameLevel(LEVELS.art)
end

-- A region's rect in UIParent units (y up), or nil when any of it can't be read (unlaid, secret).
function fx.uiRect(o)
    if not (o and o.GetLeft) then return end
    -- a texture's scale is its frame's
    local scaled = o.GetEffectiveScale and o or (o.GetParent and o:GetParent())
    if not scaled then return end
    local ui, s = num(UIParent:GetEffectiveScale()), num(scaled:GetEffectiveScale())
    local l, r, t, b = num(o:GetLeft()), num(o:GetRight()), num(o:GetTop()), num(o:GetBottom())
    if not (ui and ui > 0 and s and l and r and t and b and r > l and t > b) then return end
    local k = s / ui
    return { l = l * k, r = r * k, t = t * k, b = b * k }
end

-- The frame's visible art (portrait and bars) in UIParent units, with p = the portrait's size; nil when unreadable.
-- For placing our own panels beside it. Without a portrait, the whole frame.
function fx.artRect()
    local box = fx.uiRect(fx.portrait)
    if not box then
        box = fx.uiRect(fx.target)
        if box then box.p = box.t - box.b end
        return box
    end
    box.p = box.t - box.b
    local bar = fx.uiRect(fx.barBox)
    if bar then box.l, box.r, box.b = min(box.l, bar.l), max(box.r, bar.r), min(box.b, bar.b) end
    return box
end

-- `/dd geo`: which look and what was measured, in P (the badge from the portrait's centre, y up)
function fx.describeGeo()
    local P = geo.P
    local function u(v) return P > 0 and string.format("%.2f", v / P) or "-" end
    return string.format("%s, P %.1f, window %.2f, top %s, bar %s-%s, mana bottom %s, bar end %s, "
        .. "badge %.2f,%.2f r%.2f (%s)%s", geo.profile, P, geo.inner, u(geo.tt), u(geo.bt), u(geo.bb), u(geo.mb),
        u(geo.A), geo.bx, geo.by, geo.br, geo.badgeFrom, geo.provisional and ", not laid out yet" or "")
end

-- `/dd layers`: what the frame and our holders are on, for a bug report
function fx.describeLayers()
    local f, bar = fx.target, fx.bar
    local function lvl(fr) return fr and tostring(fr:GetFrameLevel()) or "-" end
    return string.format("frame %s %s/%s, bar %s; ours %s, bar fx %s/%s, front %s/%s",
        f and tostring(f:GetName()) or "none", f and tostring(f:GetFrameStrata()) or "-", lvl(f), lvl(bar),
        tostring(root:GetFrameStrata()), lvl(bc), lvl(bf), lvl(pf), lvl(art))
end

-- Texture helpers ---------------------------------------------------------------------------------------------

-- While a school builds, every texture it makes is collected here, so the driver can hide a school's own art
-- (style "Glow only") without touching the shared halo, tick and particles.
fx.collect = nil

-- masked: true = round to the portrait, "inner" = round to its window (inside the ring)
local function tex(parent, file, blend, masked, layer, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetTexture(file)
    t:SetBlendMode(blend or "ADD")
    if masked then t:AddMaskTexture(masked == "inner" and maskIn or mask) end
    if parent == back then t:AddMaskTexture(holeBack) elseif parent == backClip then t:AddMaskTexture(holeClip) end
    if parent == pf then t:AddMaskTexture(badgePf) elseif parent == art then t:AddMaskTexture(badgeArt) end
    t:Hide()
    if fx.collect then fx.collect[#fx.collect + 1] = t end
    return t
end
fx.tex = tex

-- A horizontally repeating pattern filling the bar (or `parent`); drift() scrolls it.
function fx.tile(file, blend, parent, layer)
    local t = (parent or bfc):CreateTexture(nil, layer or "ARTWORK") -- the bar's size, shown where the fill is
    t:SetTexture(file, "REPEAT", "CLAMP")
    t:SetBlendMode(blend)
    t:SetAllPoints(parent or bc)
    t:Hide()
    if fx.collect then fx.collect[#fx.collect + 1] = t end
    return t
end

-- tile: 256x64 art scaled to the bar height. `upto` (0..1): the pattern covers only that share of the bar, from
-- the left (it grows in rather than stretching).
function fx.drift(t, clock, pxPerSec, W, B, upto)
    local tileW = 4 * B
    local off = (clock * pxPerSec / tileW) % 1
    local w = W
    if upto then
        w = max(1, W * upto)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", bc, "TOPLEFT", 0, 0)
        t:SetPoint("BOTTOMLEFT", bc, "BOTTOMLEFT", 0, 0)
        t:SetWidth(w)
    end
    t:SetTexCoord(-off, -off + w / tileW, 0, 1)
end

fx.gain = 1 -- strength; set per frame by the driver
local function show(t, a, r, g, b)
    a = a * fx.gain
    if a <= 0.005 then t:Hide() return end
    if r then t:SetVertexColor(r, g, b) end
    t:SetAlpha(min(1, a))
    t:Show()
end
fx.show = show

local function centre(t, rel, relPoint, x, y, w, h)
    t:ClearAllPoints()
    t:SetPoint("CENTER", rel, relPoint, x, y)
    t:SetSize(max(1, w), max(1, h or w))
end
fx.centre = centre

-- Place a texture by its base (bottom centre) in art coords, rotated by `rot` around that base. Used for things
-- that grow out of the frame (tentacles): `g` (0..1) shows that much of the texture's tip end, so the tip rises
-- first from behind the frame art.
function fx.rooted(t, x, y, w, h, rot, g)
    g = max(0.02, min(1, g or 1))
    local hh = h * g
    t:SetTexCoord(0, 1, 0, g)
    centre(t, art, "TOPLEFT", x - sin(rot) * hh / 2, y + cos(rot) * hh / 2, w, hh)
    t:SetRotation(rot)
end

-- Place a projectile texture (its art points down, the head `head` of the way down from its top) so the head is at
-- (x, y) in art coords, travelling in direction `ang` (radians, 0 = right, y up).
function fx.along(t, x, y, ang, w, h, head)
    local off = h * (head - 0.5) -- head to texture centre
    centre(t, art, "TOPLEFT", x - cos(ang) * off, y - sin(ang) * off, w, h)
    t:SetRotation(ang + pi / 2)
end

function fx.lin(age, dur) return age < dur and 1 - age / dur or 0 end
function fx.pop(age, dur) return (age >= 0 and age < dur) and sin(age / dur * pi) or 0 end
function fx.easeOut(x) x = min(1, max(0, x)) return 1 - (1 - x) * (1 - x) end

-- Outline of the frame art, in art coords (x right, y up, 0 = art top): the portrait disc, the frame's upper edge
-- (the name box on Blizzard's frame, else the health bar's top) and its lower edge (the mana bar's bottom).
local function topY(x)
    local r, y = geo.P / 2, -geo.tt
    local dx = x - r
    if dx > -r and dx < r then y = max(y, -r + sqrt(r * r - dx * dx)) end
    return y
end
local function botY(x)
    local r, y = geo.P / 2, -geo.mb
    local dx = x - r
    if dx > -r and dx < r then y = min(y, -r - sqrt(r * r - dx * dx)) end
    return y
end
fx.topY, fx.botY = topY, botY

-- Halo and shade --------------------------------------------------------------------------------------------

-- One silhouette glow for the whole frame: one texture, so the portrait and bar glow as one shape.
function fx.buildHalo(s)
    s.halo = tex(back, silFile("dd-halo"), "ADD", false, "BACKGROUND", -2)
    s.rim = tex(back, silFile("dd-rim"), "ADD", false, "BACKGROUND", 0)
    s.halod = tex(back, silFile("dd-halo"), "BLEND", false, "BACKGROUND", -5)
    silTex[#silTex + 1] = { t = s.halo, base = "dd-halo" }
    silTex[#silTex + 1] = { t = s.rim, base = "dd-rim" }
    silTex[#silTex + 1] = { t = s.halod, base = "dd-halo" }
    for _, t in ipairs({ s.halo, s.rim, s.halod }) do t:SetAllPoints(back) end
end

-- The darkness under things has one strength, however many hits are stacked: a single hit's (its linger, I, starts at
-- 0.6 ^ 0.7). Only the light above it grows with repeats.
local ONE_HIT = 0.6 ^ 0.7
local UNDER = 0.3 -- the underlay's ceiling, the same for the dark schools as for the rest

-- k: this school's own modulation (flicker, throb, jitter), 1 = steady; under: draw the dark underlay (one school's
-- only, so two lingering schools don't darken twice)
function fx.drawHalo(s, I, F, k, under)
    local g = s.glow
    local a = min(0.9, (0.6 * I + 0.75 * F) * LOOK.glow) * k
    show(s.halo, a * (s.haloA or 1), g[1], g[2], g[3])
    local rc = s.rimColor or g
    show(s.rim, a * (s.rimA or 0.55), rc[1], rc[2], rc[3])
    local i = min(I, ONE_HIT)
    if not under then
        s.halod:Hide()
    elseif s.darkMain then -- shadow, physical, nature: the darkness is part of the look
        local d = s.dark
        show(s.halod, min(UNDER, (0.75 * i + 0.6 * F) * LOOK.glow), d[1], d[2], d[3])
    else -- a mid-tone tint under the light: ADD can't show on sand or snow, this can
        show(s.halod, min(UNDER, (0.4 * i + 0.45 * F) * LOOK.glow), g[1] * 0.6, g[2] * 0.6, g[3] * 0.6)
    end
end

function fx.hideHalo(s) s.halo:Hide(); s.rim:Hide(); s.halod:Hide() end

-- The shade: one soft dark silhouette under everything, so effects keep their contrast on busy or bright ground.
local shade = tex(back, silFile("dd-shade"), "BLEND", false, "BACKGROUND", -8)
silTex[#silTex + 1] = { t = shade, base = "dd-shade" }
function fx.placeShade()
    local P = geo.P
    shade:ClearAllPoints()
    shade:SetPoint("TOPLEFT", art, "TOPLEFT", -SHADE.l * P, SHADE.t * P)
    shade:SetPoint("BOTTOMRIGHT", art, "BOTTOMRIGHT", SHADE.r * P, -SHADE.b * P)
end
-- shadeLevel: how far in it is (0..1); sr, sg, sb: its colour now, eased so it never jumps between schools or back
-- to black when it stays on between hits
local shadeLevel, sr, sg, sb = 0, 0, 0, 0
local SHADE_ALPHA = 0.3 -- its strength at 100% intensity: repeated hits must not deepen it
fx.shadeGain = 1 -- the Shade intensity setting; set by the driver

local function ease(v, goal, k)
    v = v + (goal - v) * k
    if v - goal < 0.005 and goal - v < 0.005 then return goal end
    return v
end

local function paintShade()
    shade:SetVertexColor(sr, sg, sb)
    shade:SetAlpha(min(1, SHADE_ALPHA * fx.shadeGain * shadeLevel))
    shade:Show()
end

-- target: 0..1, 1 while a glow or effect is showing (or always, with Always on), falling with the last of it;
-- tint: the leading school's dark colour (umber, navy, violet: not grey soot), nil = black
function fx.drawShade(target, dt, tint)
    local r, g, b = 0, 0, 0
    if tint then r, g, b = tint[1], tint[2], tint[3] end
    if shadeLevel == 0 then sr, sg, sb = r, g, b end
    -- quick in, a little slower out (no blink between hits), but never trailing far behind the glow
    local rate = target > shadeLevel and 20 or 9
    shadeLevel = ease(shadeLevel, target, min(1, dt * rate))
    if target == 0 and shadeLevel < 0.01 then shadeLevel = 0 end
    if shadeLevel == 0 then shade:Hide() return end
    local k = min(1, dt * 12)
    sr, sg, sb = ease(sr, r, k), ease(sg, g, k), ease(sb, b, k)
    paintShade()
end

-- nothing left to animate: gone, or (resting = Always on) fully in and back to black
function fx.shadeSettled(resting)
    if resting then return shadeLevel == 1 and sr == 0 and sg == 0 and sb == 0 end
    return shadeLevel == 0
end
-- Always on, between hits: no animation, just there
function fx.restShade()
    shadeLevel, sr, sg, sb = 1, 0, 0, 0
    paintShade()
end
function fx.hideShade() shade:Hide(); shadeLevel, sr, sg, sb = 0, 0, 0, 0 end

-- Particles ---------------------------------------------------------------------------------------------------
-- An emitter is a table; sizes and speeds are in portrait units (P), y up:
--   file, n (pool), rate (per s while lingering), burst (on a hit), life (s), w, h, alpha, color, blend,
--   layer ("front" over the art, "back" behind it), at = where they start:
--     "top" the frame's upper outline, "bottom" its lower outline, "rim" anywhere on the outline, "end" the bar's
--     right end, "portrait" on a circle of radius r around the portrait, "orbit" circling the portrait;
--   arc = {lo, hi}: "portrait"/"orbit" only start between these angles (radians, 0 = right, y up),
--   radial (outward speed from the portrait's centre), alignR (lie along that radius),
--   y0 (start offset up), vx/vy (+ vxr/vyr random spread), grav, sway/swayHz, spin/spinr, grow (size gain over life),
--   env ("sin" in-out, "fade" out, "flash" fast in, slow out), rows (atlas rows, one picked per particle),
--   align (rotate with velocity; the art points down), orbitR/orbitW/orbitFlat, style (only when that style is on;
--   styles = a set of them), variant (only when the school's current hit has that s.variant: frost's bolt or slash),
--   delay (the hit's burst waits this long: a shatter after the freeze, sparks when the bolt lands),
--   hang (a drop: it swells for `hang` seconds with its tip held where it spawned, then falls; `tip` is the share of
--   the texture's height from its centre up to that tip, so nothing of it ever sits above the spawn point. Its life
--   ends with the fall, not by `life`: solid until `full` seconds of fall, gone by `gone`).
-- All times are school seconds (see `tempo` in Core.lua).

function fx.buildEmitters(s, emit)
    s.emit, s.parts, s.acc, s.pend, s.alive = emit or {}, {}, {}, {}, 0
    for ei, e in ipairs(s.emit) do
        e.idx, s.acc[ei] = ei, 0
        local parent, layer = art, "OVERLAY"
        if e.layer == "back" then parent, layer = back, "ARTWORK" end
        for _ = 1, e.n do
            local t = parent:CreateTexture(nil, layer)
            if parent == back then t:AddMaskTexture(holeBack) else t:AddMaskTexture(badgeArt) end
            t:SetTexture(M .. e.file)
            t:SetBlendMode(e.blend or "ADD")
            t:Hide()
            s.parts[#s.parts + 1] = { t = t, e = e, age = 0, life = 0, x = 0, y = 0, vx = 0, vy = 0, sc = 1, ph = 0 }
        end
    end
end

function fx.hideParticles(s)
    for _, p in ipairs(s.parts) do p.t:Hide(); p.age = p.life end
    for ei in ipairs(s.acc) do s.acc[ei] = 0; s.pend[ei] = nil end
    s.alive = 0
end

local function spawn(p, e, P, A)
    local at = e.at or "top"
    local x, y
    if at == "rim" then
        local u = random()
        if u < 0.55 then at = "top"
        elseif u < 0.8 then at = "bottom"
        elseif u < 0.9 then -- left of the portrait
            local a = pi * (0.6 + 0.8 * random())
            x, y = P / 2 + cos(a) * P / 2, -P / 2 + sin(a) * P / 2
        else
            at = "end"
        end
    end
    if at == "end" then -- the frame's right end, its upper edge to its lower edge
        x, y = A, -(geo.tt + (geo.mb - geo.tt) * random())
    end
    if at == "top" then
        x = A * (0.03 + 0.94 * random()); y = topY(x)
    elseif at == "bottom" then
        x = P * 0.5 + (A - P * 0.5) * (0.04 + 0.92 * random()); y = botY(x)
    elseif at == "portrait" or at == "orbit" then
        local arc = e.arc
        local a = arc and (arc[1] + (arc[2] - arc[1]) * random()) or 2 * pi * random()
        p.ph = a
        local r = (e.r or 0.6) * P
        x, y = P / 2 + cos(a) * r, -P / 2 + sin(a) * r
    end
    p.x, p.y = x, y + (e.y0 or 0) * P
    p.vx = (e.vx or 0) + (e.vxr or 0) * (2 * random() - 1)
    p.vy = (e.vy or 0) + (e.vyr or 0) * (2 * random() - 1)
    if e.radial then
        local v = e.radial * (0.7 + 0.6 * random())
        p.vx, p.vy = p.vx + cos(p.ph) * v, p.vy + sin(p.ph) * v
    end
    p.sc = 0.7 + 0.6 * random()
    if e.at ~= "orbit" and e.at ~= "portrait" then p.ph = random() * 2 * pi end
    p.spin = (e.spin or 0) + (e.spinr or 0) * (2 * random() - 1)
    p.age = 0
    if e.hang then
        p.hang = e.hang * (0.6 + 0.9 * random()) -- beads let go one by one, not in step
        p.life = p.hang + e.gone
    else
        p.life = e.life * (0.8 + 0.4 * random())
    end
    if e.rows then
        local row = random(e.rows)
        p.t:SetTexCoord(0, 1, (row - 1) / e.rows, row / e.rows)
    end
end

local function envelope(p, k, age)
    local e = p.e
    local env = e.env
    if env == "fade" then return min(1, age / 0.05) * (1 - k) end
    if env == "flash" then return k < 0.15 and k / 0.15 or (1 - k) / 0.85 end
    if env == "drip" then -- in as it swells; the fade follows the fall, since every drop hangs its own while
        local fall = age - p.hang
        return min(1, age / 0.18) * (fall <= e.full and 1 or max(0, (e.gone - fall) / (e.gone - e.full)))
    end
    return sin(k * pi)
end

-- I: linger level; style: this school's current style key (or nil)
function fx.drawParticles(s, I, dt, style)
    local P, A = geo.P, geo.A
    for ei, e in ipairs(s.emit) do
        local on = ((e.style == nil and e.styles == nil) or e.style == style or (e.styles ~= nil and e.styles[style]))
            and (e.variant == nil or e.variant == s.variant)
        local add = 0
        if s.burst then
            if e.delay then s.pend[ei] = e.delay else add = e.burst or 0 end
        end
        local wait = s.pend[ei]
        if wait then
            wait = wait - dt
            if wait <= 0 then add, wait = add + (e.burst or 0), nil end
            s.pend[ei] = wait
        end
        s.acc[ei] = on and min(e.n, s.acc[ei] + dt * e.rate * LOOK.rate * I + add) or 0
    end
    s.burst = nil
    local alive = 0
    for _, p in ipairs(s.parts) do
        local e = p.e
        if p.age >= p.life and s.acc[e.idx] >= 1 then
            s.acc[e.idx] = s.acc[e.idx] - 1
            spawn(p, e, P, A)
        end
        if p.age < p.life then
            p.age = p.age + dt
            local age = p.age
            local k = min(1, age / p.life)
            local x, y
            if e.at == "orbit" then
                local a = p.ph + (e.orbitW or 2) * age
                local r = (e.r or 0.6) * P
                x = P / 2 + cos(a) * r
                y = -P / 2 + sin(a) * r * (e.orbitFlat or 0.35) + (e.vy or 0) * age * P
            else
                x = p.x + p.vx * age * P
                y = p.y + p.vy * age * P - 0.5 * (e.grav or 0) * P * age * age
            end
            if e.sway then x = x + P * e.sway * sin(p.ph + age * (e.swayHz or 3)) end
            local sz = P * p.sc * LOOK.size * (1 + (e.grow or 0) * k)
            if e.hang then -- swell with the tip held at the spawn point, then fall: never above it
                sz = sz * (0.4 + 0.6 * min(1, age / p.hang))
                local fall = max(0, age - p.hang)
                x, y = p.x, p.y - e.tip * e.h * sz - 0.5 * (e.grav or 0) * P * fall * fall
            end
            centre(p.t, art, "TOPLEFT", x, y, e.w * sz, e.h * sz)
            if e.alignR then
                p.t:SetRotation(p.ph)
            elseif e.align then
                p.t:SetRotation(atan2(p.vy - (e.grav or 0) * age, p.vx) + pi / 2)
            elseif p.spin ~= 0 then
                p.t:SetRotation(p.ph + age * p.spin)
            end
            local c = e.color
            show(p.t, e.alpha * envelope(p, k, age), c[1], c[2], c[3])
            alive = alive + 1
        else
            p.t:Hide()
        end
    end
    s.alive = alive
end

fx.floor, fx.exp, fx.atan2 = floor, exp, atan2
