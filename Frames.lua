-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage unit-frame providers: which player frame is showing (Blizzard's, EasyFrames', a UI suite's) and
-- where its parts are, as one neutral descriptor. Fx.lua lays the effects over the descriptor and knows no suite.
-- This file only reads other frames: never a hook, script, field or SetPoint on any of them.
--
-- provider = { key, label, layer, find() -> its player frame or nil, parts(frame) -> parts }
--   parts = { look, portrait, health (StatusBar), box (the visible part of the bar, if it isn't the bar), power,
--             badge (level badge art), nominal = { health = share } }
-- desc (from frames.get) = { key, label, look, layer, frame, portrait, health = { bar, anchor, from }, power, badge,
--   geo (logic/Layout.lua), sig }
local _, ns = ...
local frames = {}
ns.frames = frames
local layout = ns.layout

local function secret(v) return issecretvalue ~= nil and issecretvalue(v) end
-- a readable number, or nil (secret, missing)
local function num(v) if not secret(v) and type(v) == "number" then return v end end

-- o:method(...), or nil when it has no such method or it raises
local function call(o, method, ...)
    local fn = type(o) == "table" and o[method]
    if type(fn) ~= "function" then return end
    local ok, a, b, c, d = pcall(fn, o, ...)
    if ok then return a, b, c, d end
end
frames.call = call

-- only widgets count: a frame may keep something else under a name we look for
local function region(v)
    if type(v) == "table" and type(v.GetObjectType) == "function" then return v end
end
frames.region = region

local function visible(o) return region(o) ~= nil and call(o, "IsVisible") == true end
local function shown(o) return region(o) ~= nil and call(o, "IsShown") == true end
frames.visible = visible

local function at(o, path)
    for key in path:gmatch("[^.]+") do
        if type(o) ~= "table" then return nil end
        o = o[key]
    end
    return o
end

-- A region's rect in `ref`'s units (UIParent's by default), y up: { l, r, t, b }; or nil plus why: "secret" (it, or
-- what it is anchored to, reads as secret) or "unlaid" (not laid out yet, or not a region). The one place the addon
-- measures anyone's frame: GetLeft and the rest answer in the region's own scale, so mixing two scaled frames
-- without this is the 200% bug.
function frames.rect(o, ref)
    o = region(o)
    if not o then return nil, "unlaid" end
    if call(o, "IsAnchoringSecret") == true then return nil, "secret" end
    local s = call(o, "GetEffectiveScale")
    if s == nil then s = call(region(call(o, "GetParent")), "GetEffectiveScale") end
    local u = call(ref or UIParent, "GetEffectiveScale")
    local l, r, t, b = call(o, "GetLeft"), call(o, "GetRight"), call(o, "GetTop"), call(o, "GetBottom")
    if secret(s) or secret(u) or secret(l) or secret(r) or secret(t) or secret(b) then return nil, "secret" end
    s, u, l, r, t, b = num(s), num(u), num(l), num(r), num(t), num(b)
    if not (s and u and u > 0 and l and r and t and b and r > l and t > b) then return nil, "unlaid" end
    local k = s / u
    return { l = l * k, r = r * k, t = t * k, b = b * k }
end
local rect = frames.rect

-- Looks: what the art can't tell us in game, measured from captures, in portrait units (P):
--   inner  the face window inside the ring, as a share of the portrait's width (face effects are masked to it)
--   top    the frame's upper edge right of the portrait, down from the portrait's top; nil = the health bar's top
--   below  the frame's border under the mana bar   vineIn  nature's vines tuck this far behind a border
--   badge  the level badge (x, y from the portrait's centre, y up; radius) when it can't be measured; nil = none
--   sil    suffix of the silhouette textures (dd-halo, dd-rim, dd-shade)
-- EasyFrames (2560x1440 clip): the ring's inner edge at 0.83, a small badge low left. Blizzard's Forever frame
-- (1.60.1, P = 74 px; /dd geo agrees to 0.01P): a thinner ring past the portrait (window 0.87), a bigger badge lower
-- down, a framed name box on top of the bars (its top 0.11P down), a bronze border 0.06P under the mana bar.
local LOOKS = {
    easyframes = { inner = 0.8, badge = { -0.34, -0.35, 0.18 }, sil = "" },
    blizzard = { inner = 0.87, top = 0.11, below = 0.06, vineIn = 0.04, badge = { -0.35, -0.43, 0.25 }, sil = "-b" },
}
LOOKS.custom = LOOKS.easyframes -- a frame we have no provider for: the old look
frames.LOOKS = LOOKS

-- Providers --------------------------------------------------------------------------------------------------

local blizzard = { key = "blizzard", label = "Blizzard", layer = "above" }
function blizzard.find() return region(PlayerFrame) end
function blizzard.parts(f)
    local health = (PlayerFrame_GetHealthBar and PlayerFrame_GetHealthBar()) or PlayerFrameHealthBar
    return {
        look = "blizzard",
        portrait = f.portrait or at(f, "PlayerFrameContainer.PlayerPortrait"),
        health = health,
        -- the StatusBar is 20 tall, masked to its 15-tall container: the container is what shows
        box = PlayerFrame_GetHealthBarContainer and PlayerFrame_GetHealthBarContainer(),
        power = PlayerFrame_GetManaBar and PlayerFrame_GetManaBar(),
        badge = at(f, "PlayerFrameContent.PlayerFrameContentMain.LevelBackgroundCircle"),
        -- the container in a 232x100 PlayerFrame (probe, 30 Nov): when both it and the bar read as secret
        nominal = { health = { 87 / 232, 46 / 100, 124 / 232, 15 / 100 } },
    }
end

-- EasyFrames draws its own (taller, higher) bars on PlayerFrame and hides Blizzard's under them
local function efPart(key)
    local ef = PlayerFrame and PlayerFrame.EasyFrames
    local bar = type(ef) == "table" and region(ef[key])
    if bar and shown(bar) then return bar end
end
local easyframes = { key = "easyframes", label = "EasyFrames", layer = "above" }
function easyframes.find()
    if efPart("healthbar") then return region(PlayerFrame) end
end
function easyframes.parts(f)
    return {
        look = "easyframes",
        portrait = f.portrait or at(f, "PlayerFrameContainer.PlayerPortrait"),
        health = efPart("healthbar"),
        power = efPart("manabar") or (PlayerFrame_GetManaBar and PlayerFrame_GetManaBar()),
        nominal = { health = { 87 / 232, 40 / 100, 124 / 232, 24 / 100 } },
    }
end

-- Any other frame (picked with /dd frame or /dd pick): the usual field names, the old look
local generic = { key = "custom", label = "Picked frame", layer = "above" }
local function first(f, keys)
    for _, k in ipairs(keys) do
        local v = region(f[k])
        if v then return v end
    end
end
function generic.parts(f)
    return {
        look = "custom",
        portrait = first(f, { "portrait", "Portrait" }),
        health = first(f, { "healthbar", "healthBar", "HealthBar", "Health", "health" }),
        power = first(f, { "manabar", "manaBar", "ManaBar", "Power", "power" }),
    }
end

-- first that claims wins; suites go first, so a parked PlayerFrame (EasyFrames' field still on it) never wins
local ORDER = { easyframes, blizzard }
frames.ORDER, frames.generic = ORDER, generic
frames.byKey = { blizzard = blizzard, easyframes = easyframes, custom = generic }

-- Detection --------------------------------------------------------------------------------------------------

local last -- the last descriptor
local warned = {}
local shares = {} -- the last good rect of a part, as shares of its frame: [provider key .. part] = share

local function detect(pick)
    if pick and pick ~= "PlayerFrame" then
        local f = region(_G[pick])
        if f then
            for _, p in ipairs(ORDER) do
                if p.find() == f and p ~= blizzard then return p, f end
            end
            if f == region(PlayerFrame) then return blizzard, f end
            return generic, f
        end
    end
    for _, p in ipairs(ORDER) do
        local f = p.find()
        if f and visible(f) then return p, f end
    end
    -- nothing showing (a vehicle, a cinematic, Alt+Z): keep what we had while it exists
    if last and last.provider.find() == last.frame then return last.provider, last.frame end
    local f = region(PlayerFrame)
    if f then return (easyframes.find() and easyframes or blizzard), f end
end

-- cheap: no part is measured. A change means measure again.
local function signature(p, f, pick, forceLook)
    local fr = rect(f)
    return string.format("%s|%s|%s|%s|%s|%s", p.key, tostring(f), tostring(visible(f)),
        fr and string.format("%.1f,%.1f,%.1f,%.1f", fr.l, fr.r, fr.t, fr.b) or "-", tostring(pick),
        tostring(forceLook))
end

local function describe(p, f, forceLook, ref)
    local parts = p.parts(f)
    local look = parts.look
    local d = { provider = p, key = p.key, label = p.label, layer = p.layer, frame = f, detected = look }
    if LOOKS[forceLook] then look = forceLook end
    d.look = look
    local L = LOOKS[look] or LOOKS.custom
    d.sil = L.sil
    local fr = rect(f, ref)
    local portrait = region(parts.portrait)
    d.portrait = portrait
    local bar = region(parts.health)
    local fill = bar and call(bar, "GetStatusBarTexture")
    local health
    if fill then
        -- the visible box, else the bar, else the last good rect, else the probe's: never the fill (it follows your
        -- health, which is secret)
        local box = region(parts.box)
        local anchor, hr, why, from = box, nil, nil, "box"
        if box then hr, why = rect(box, ref) end
        if not hr and why ~= "unlaid" then -- no box, or a secret one: the bar itself
            local whyBar
            anchor, from = bar, "bar"
            hr, whyBar = rect(bar, ref)
            why = why == "secret" and why or whyBar
        end
        local key = p.key .. ".health"
        if hr and fr then shares[key] = layout.toShare(hr, fr) end
        -- secret, not just unlaid: an unlaid bar stays provisional and is measured again
        if not hr and fr and why == "secret" then
            local s = shares[key] or (parts.nominal and parts.nominal.health)
            from = shares[key] and "cached" or "nominal"
            if s then hr = layout.fromShare(s, fr) end
            anchor = box or bar
        end
        health = { bar = bar, fill = fill, anchor = anchor, from = hr and from or "none" }
        d.healthRect = hr
    end
    d.health = health
    local power = region(parts.power)
    d.power = power
    local geo = layout.geo({
        look = L,
        portrait = rect(portrait, ref),
        hasPortrait = portrait ~= nil,
        health = d.healthRect,
        hasBar = health ~= nil,
        power = shown(power) and rect(power, ref) or nil,
        frame = fr,
        badge = (look == "blizzard" and shown(parts.badge)) and rect(parts.badge, ref) or nil,
    })
    if health and health.from == "nominal" then geo.provisional = true end
    geo.profile, geo.detected, geo.provider = look, d.detected, p.key
    geo.from = health and health.from or "none"
    d.geo = geo
    return d
end

-- The descriptor for the frame the effects should fit. pick: the frame name saved by /dd frame ("PlayerFrame" =
-- automatic); forceLook: the /dd framelook override; ref: whose units (our root frame); force: measure even when
-- nothing seems to have changed. Returns desc, changed (false: the last one still holds, nothing was measured).
function frames.get(pick, forceLook, ref, force)
    local p, f = detect(pick)
    if not f then return nil, false end
    local sig = signature(p, f, pick, forceLook)
    if not force and last and last.sig == sig and not last.geo.provisional then return last, false end
    local ok, d = pcall(describe, p, f, forceLook, ref)
    if not ok then
        if not warned[p.key] then
            warned[p.key] = true
            if ns.say then ns.say(p.label .. " frame not understood, using the plain fit: " .. tostring(d)) end
        end
        ok, d = pcall(describe, generic, f, forceLook, ref)
        if not ok then return nil, false end
    end
    d.sig = sig
    last = d
    return d, true
end

function frames.last() return last end
