-- SPDX-License-Identifier: GPL-3.0-or-later
-- preview_scenes.lua: the player frames of the high-resolution preview scenes (dev/scenes), loaded after
-- preview_stub.lua. Each builder makes the frames one look has in game, at the rects the in-game probe measured
-- (30 Nov 2026), so the addon finds and measures them as it would there. Nothing here is drawn: the art is the
-- scene's image. Scenes and parts: dev/scenes/scenes.json.

local PV = PV
PV.BUILD = {}

-- K: helpers over one scene. Parts are { x, y, w, h } in UIParent units from the frame's top left, y down.
function PV.kit(opts)
    local m = opts.hires
    local px, ox, oy, H = m.px, m.origin[1], m.origin[2], PV.H
    local K = { parts = m.parts, look = m.look, scale = opts.scale or 1, late = opts.late }
    K.parts.frame = { 0, 0, m.frame[1], m.frame[2] }

    -- pin a region to a part (screen pixels, whatever its scale)
    function K.fix(o, part)
        local q = type(part) == "string" and K.parts[part] or part
        assert(q, "scene has no part " .. tostring(part))
        local x, y, w, h = q[1], q[2], q[3], q[4]
        o._r.fixed = { ox + x * px, ox + (x + w) * px, H - (oy + y * px), H - (oy + (y + h) * px) }
        return o
    end

    -- a frame at a part. The look's main frame gets the scene's scale (Edit Mode's size)
    function K.frame(kind, name, parent, part, main)
        local f = PV.newFrame(kind, name, parent, true)
        if main then
            f._r.scale = K.scale
        end
        if part then
            K.fix(f, part)
        end
        return f
    end

    function K.texture(parent, part, layer)
        local t = PV.newTexture("Texture", nil, parent, layer or "ARTWORK")
        t._r.strict = true
        if part then
            K.fix(t, part)
        end
        return t
    end

    -- a StatusBar at a part, its fill texture showing PV.health of it (reverse: from the right)
    function K.bar(name, parent, part, reverse)
        local b = K.frame("StatusBar", name, parent, part)
        local fill = K.texture(b, nil)
        local side = reverse and "RIGHT" or "LEFT"
        fill:SetPoint("TOP" .. side, b, "TOP" .. side, 0, 0)
        fill:SetPoint("BOTTOM" .. side, b, "BOTTOM" .. side, 0, 0)
        -- own units: scaled with the frame, the same share of the bar on screen
        fill:SetWidth(K.parts[part][3] * PV.health / b:GetEffectiveScale() * UIParent._r.scale)
        b.GetStatusBarTexture = function()
            return fill
        end
        b.GetReverseFill = function()
            return reverse and true or false
        end
        return b, fill
    end
    return K
end

-- Blizzard's own PlayerFrame (also EllesmereUI's and FlareUI's "Forever" presets)
local function blizzardBase(K)
    PlayerFrame = K.frame("Frame", "PlayerFrame", UIParent, "frame", true)
    PlayerFrame._r.strata, PlayerFrame._r.level = "LOW", 2
    PlayerFrame.portrait = K.texture(PlayerFrame, "portrait")
    return PlayerFrame
end

function PV.BUILD.blizzard(K)
    local f = blizzardBase(K)
    local hb, fill = K.bar("PlayerFrameHealthBar", f, "health")
    hb._r.level = 3
    PV.healthBar, PV.fill = hb, fill
    PlayerFrame_GetHealthBar = function()
        return hb
    end
    local mana = K.bar("PlayerFrameManaBar", f, "power")
    mana._r.level = 3
    PlayerFrame_GetManaBar = function()
        return mana
    end
    local box = K.frame("Frame", nil, f, "box")
    PlayerFrame_GetHealthBarContainer = function()
        return box
    end
    local badge = K.texture(f, "badge")
    f.PlayerFrameContent = { PlayerFrameContentMain = { LevelBackgroundCircle = badge } }
end

-- EasyFrames: its own bars on PlayerFrame, Blizzard's still there underneath
function PV.BUILD.easyframes(K)
    local f = blizzardBase(K)
    local hb = K.bar("PlayerFrameHealthBar", f, "blizzHealth")
    PlayerFrame_GetHealthBar = function()
        return hb
    end
    local mana = K.bar("PlayerFrameManaBar", f, "blizzPower")
    PlayerFrame_GetManaBar = function()
        return mana
    end
    PlayerFrame_GetHealthBarContainer = nil
    local efHealth, fill = K.bar(nil, f, "health")
    efHealth._r.level = 3
    PV.healthBar, PV.fill = efHealth, fill
    local efMana = K.bar(nil, f, "power")
    f.EasyFrames = { healthbar = efHealth, manabar = efMana }
end

-- UI suites ---------------------------------------------------------------------------------------------------
-- Each builds the frames the suite makes in game, under its global names and field names, at the scene's parts, and
-- the style API Frames.lua asks (K.look = what it answers: scenes.json "look"). PlayerFrame stays, parked and hidden,
-- as in game. Scene option late (preview.py --late): the suite's frame is hidden and PlayerFrame shown until
-- PLAYER_ENTERING_WORLD, as EllesmereUI's and FlareUI's are.

-- Blizzard's frame under the suite: the blizzard-hd rects, nothing drawn
local function parkedPlayerFrame(K)
    local f = PV.newFrame("Frame", "PlayerFrame", UIParent, true)
    K.fix(f, { 0, 0, 232, 100 })
    f._r.strata, f._r.level = "LOW", 2
    K.parts.pfPortrait, K.parts.pfHealth, K.parts.pfMana = { 24, 19, 60, 60 }, { 87, 43, 124, 20 }, { 87, 61, 124, 10 }
    f.portrait = K.texture(f, "pfPortrait")
    local hb = K.bar("PlayerFrameHealthBar", f, "pfHealth")
    PlayerFrame_GetHealthBar = function()
        return hb
    end
    local mana = K.bar("PlayerFrameManaBar", f, "pfMana")
    PlayerFrame_GetManaBar = function()
        return mana
    end
    f._r.shown = K.late and true or false
    return f
end

-- the suite's own player frame, shown (or, late, shown at PLAYER_ENTERING_WORLD instead of PlayerFrame)
local function suiteFrame(K, name, strata, level)
    local pf = parkedPlayerFrame(K)
    local f = K.frame("Frame", name, UIParent, "frame", true)
    f._r.strata, f._r.level = strata, level
    if K.late then
        f._r.shown = false
        PV.onFire.PLAYER_ENTERING_WORLD = function()
            f:Show()
            pf:Hide()
        end
    end
    return f
end

-- the suite's health bar is the one the fill follows
local function healthBar(K, f, name, part)
    local hb, fill = K.bar(name, f, part or "health")
    PV.healthBar, PV.fill = hb, fill
    return hb
end

-- EllesmereUI: Portrait is a texture with a backdrop frame (the portrait off hides only the backdrop)
function PV.BUILD.ellesmere(K)
    EllesmereUI = {
        _ModuleNS = {
            EllesmereUIUnitFrames = {
                UF_Style = function()
                    return K.look
                end,
            },
        },
    }
    local f = suiteFrame(K, "EllesmereUIUnitFrames_Player", "MEDIUM", 3)
    f.Portrait = K.texture(f, "portrait")
    f.Portrait.backdrop = K.frame("Frame", nil, f, "portrait")
    f.Health = healthBar(K, f, nil)
    f.Power = K.bar(nil, f, "power")
end

-- FlareUI: a ring portrait frame and its ring, none of either in the modern ("addon") style
function PV.BUILD.flareui(K)
    FlareUI = { UFRing = {
        Style = function()
            return K.look
        end,
    } }
    local f = suiteFrame(K, "FlareUI_UF_Player", "LOW", 190)
    if K.parts.portrait then
        f.Portrait = K.frame("Frame", nil, f, "portrait")
    end
    if K.parts.ring then
        f.RingFrame = K.frame("Frame", nil, f, "ring")
    end
    f.Health = healthBar(K, f, nil)
    f.Power = K.bar(nil, f, "power")
end

-- DaylightUI: lowercase fields; portrait is the ring's box, with the face icon and the ring art inside
function PV.BUILD.daylight(K)
    local f = suiteFrame(K, "DaylightUIFrame_player", "MEDIUM", 1)
    f.portrait = K.frame("Frame", nil, f, "portrait")
    f.portrait.icon = K.texture(f.portrait, "icon")
    f.portrait.ring = K.texture(f.portrait, "ring")
    f.health = healthBar(K, f, nil)
    f.power = K.bar(nil, f, "power")
end

-- EnhanceQoL: the bars are named globals; its portrait art is off
function PV.BUILD.enhanceqol(K)
    local f = suiteFrame(K, "EQOLUFPlayerFrame", "LOW", 1)
    f.portrait = K.texture(f, nil)
    f.portrait._r.shown = false
    healthBar(K, f, "EQOLUFPlayerHealth")
    K.bar("EQOLUFPlayerPower", f, "power")
end
