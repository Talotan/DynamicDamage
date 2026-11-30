-- SPDX-License-Identifier: GPL-3.0-or-later
-- preview_scenes.lua: the player frames of the high-resolution preview scenes (dev/scene/hires), loaded after
-- preview_stub.lua. Each builder makes the frames one look has in game, at the rects the in-game probe measured
-- (30 Nov 2026), so the addon finds and measures them as it would there. Nothing here is drawn: the art is the
-- scene's image. Scenes and parts: dev/scene/hires/scenes.json.

local PV = PV
PV.BUILD = {}

-- K: helpers over one scene. Parts are { x, y, w, h } in UIParent units from the frame's top left, y down.
function PV.kit(opts)
    local m = opts.hires
    local px, ox, oy, H = m.px, m.origin[1], m.origin[2], PV.H
    local K = { parts = m.parts, look = m.look, scale = opts.scale or 1 }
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
        if main then f._r.scale = K.scale end
        if part then K.fix(f, part) end
        return f
    end

    function K.texture(parent, part, layer)
        local t = PV.newTexture("Texture", nil, parent, layer or "ARTWORK")
        t._r.strict = true
        if part then K.fix(t, part) end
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
        b.GetStatusBarTexture = function() return fill end
        b.GetReverseFill = function() return reverse and true or false end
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
    PlayerFrame_GetHealthBar = function() return hb end
    local mana = K.bar("PlayerFrameManaBar", f, "power")
    mana._r.level = 3
    PlayerFrame_GetManaBar = function() return mana end
    local box = K.frame("Frame", nil, f, "box")
    PlayerFrame_GetHealthBarContainer = function() return box end
    local badge = K.texture(f, "badge")
    f.PlayerFrameContent = { PlayerFrameContentMain = { LevelBackgroundCircle = badge } }
end

-- EasyFrames: its own bars on PlayerFrame, Blizzard's still there underneath
function PV.BUILD.easyframes(K)
    local f = blizzardBase(K)
    local hb = K.bar("PlayerFrameHealthBar", f, "blizzHealth")
    PlayerFrame_GetHealthBar = function() return hb end
    local mana = K.bar("PlayerFrameManaBar", f, "blizzPower")
    PlayerFrame_GetManaBar = function() return mana end
    PlayerFrame_GetHealthBarContainer = nil
    local efHealth, fill = K.bar(nil, f, "health")
    efHealth._r.level = 3
    PV.healthBar, PV.fill = efHealth, fill
    local efMana = K.bar(nil, f, "power")
    f.EasyFrames = { healthbar = efHealth, manabar = efMana }
end
