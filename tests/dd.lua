-- SPDX-License-Identifier: GPL-3.0-or-later
-- Test layer for Dynamic Damage: what its tests need that the kit's stub doesn't have. Run after the stub and before
-- the addon, as chunk(addonName, ns).
--   * Blizzard's PlayerFrame with one coherent layout at scale 1 (bottom-left origin, UIParent 1920x1080):
--       PlayerFrame 232x100 at (100, 100); the portrait 60x60 at (100, 140); the health bar's container 124x15 at
--       (187, 180), the 20-tall StatusBar centred on it; the mana bar 124x10 at (187, 166); the level badge 30x30 at
--       (94, 129); the status glow, the threat glow and the portrait hit text, which Blizzard only shows and hides.
--   * STUB.addEasyFrames(): EasyFrames' taller bars on PlayerFrame (a test calls it before logging in).
--   * the addon's own XML template (the harness never parses XML): the dropdown with steppers (the kit's stub gives
--     the host the client's SetEnabled; mask textures, the bit library and the window's sound are in the stub too);
--   * test helpers on STUB: shownTextures / litTextures / play (what the effect draws and when it ends), findTextures,
--     alphaTrace, widgets / texts / rowWidgets / rowDisabled (a row of the options window, found by its label or button text).

local function at(region, l, b, w, h)
    region:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l, b)
    region:SetSize(w, h)
end

PlayerFrame = CreateFrame("Frame", "PlayerFrame", UIParent)
at(PlayerFrame, 100, 100, 232, 100)
PlayerFrame:SetFrameStrata("LOW")
PlayerFrame:SetToplevel(true)
PlayerFrame.portrait = PlayerFrame:CreateTexture()
at(PlayerFrame.portrait, 100, 140, 60, 60)

local container = CreateFrame("Frame", nil, PlayerFrame)
at(container, 187, 180, 124, 15)
local health = CreateFrame("StatusBar", "PlayerFrameHealthBar", container)
health:SetPoint("CENTER", container, "CENTER")
health:SetSize(124, 20)
health:SetStatusBarTexture("health")
local mana = CreateFrame("StatusBar", nil, PlayerFrame)
at(mana, 187, 166, 124, 10)
mana:SetStatusBarTexture("mana")
function PlayerFrame_GetHealthBar()
    return health
end
function PlayerFrame_GetHealthBarContainer()
    return container
end
function PlayerFrame_GetManaBar()
    return mana
end

local badge = PlayerFrame:CreateTexture()
at(badge, 94, 129, 30, 30)
local status = PlayerFrame:CreateTexture()
status:Hide()
local flash = PlayerFrame:CreateTexture()
flash:Hide()
local hitText = PlayerFrame:CreateFontString()
hitText:Hide()
PlayerFrame.PlayerFrameContent = {
    PlayerFrameContentMain = {
        LevelBackgroundCircle = badge,
        StatusTexture = status,
        HitIndicator = { HitText = hitText },
    },
}
PlayerFrame.PlayerFrameContainer = { FrameFlash = flash, PlayerPortrait = PlayerFrame.portrait }
function PlayerFrame_UpdateStatus() end

-- EasyFrames: its own health and mana bars on PlayerFrame, taller and higher than Blizzard's (which it hides).
function STUB.addEasyFrames()
    local bar = CreateFrame("StatusBar", nil, PlayerFrame)
    at(bar, 187, 178, 124, 22)
    bar:SetStatusBarTexture("ef-health")
    local power = CreateFrame("StatusBar", nil, PlayerFrame)
    at(power, 187, 166, 124, 12)
    PlayerFrame.EasyFrames = { healthbar = bar, manabar = power }
end

function UnitHealthMax()
    return 1000
end

-- The addon's own XML template: a stepper host around a WowStyle2 dropdown (Templates.xml; the kit's copy in
-- Kit/Templates.xml the stub builds itself).
STUB.templates.DynamicDamageDropdownWithSteppersTemplate = function(f)
    f.Dropdown = CreateFrame("Button", nil, f, "WowStyle2DropdownTemplate")
    STUB.templates.DropdownWithSteppersTemplate(f)
end

-- Effect textures --------------------------------------------------------------------------------------------------

local function collect(frame, all, masks)
    for _, c in ipairs(STUB.state(frame).children) do
        if STUB.isA(c, "Texture") then
            all[#all + 1] = c
            for _, m in ipairs(STUB.state(c).masks or {}) do
                masks[m] = true
            end
        elseif STUB.isA(c, "Frame") then
            collect(c, all, masks)
        end
    end
end

-- Every texture under a frame (through its child frames), masks left out.
function STUB.allTextures(frame)
    local all, masks, out = {}, {}, {}
    collect(frame, all, masks)
    for _, t in ipairs(all) do
        if not masks[t] then
            out[#out + 1] = t
        end
    end
    return out
end

-- The ones that are shown (their own flag: a hidden holder doesn't count, the addon hides each one itself).
function STUB.shownTextures(frame)
    local out = {}
    for _, t in ipairs(STUB.allTextures(frame)) do
        if t:IsShown() then
            out[#out + 1] = t
        end
    end
    return out
end

-- The shown ones that were not in `baseline` (a list from shownTextures taken at rest).
function STUB.litTextures(frame, baseline)
    local skip, out = {}, {}
    for _, t in ipairs(baseline or {}) do
        skip[t] = true
    end
    for _, t in ipairs(STUB.shownTextures(frame)) do
        if not skip[t] then
            out[#out + 1] = t
        end
    end
    return out
end

-- Textures under a frame whose file holds `part` (plain text), shown or not.
function STUB.findTextures(frame, part)
    local out = {}
    for _, t in ipairs(STUB.allTextures(frame)) do
        local file = STUB.state(t).file
        if type(file) == "string" and file:find(part, 1, true) then
            out[#out + 1] = t
        end
    end
    return out
end

-- Frames at 60 fps until `frame` has no OnUpdate left (the effect is over). Returns frames played, most textures lit
-- at once.
function STUB.play(frame, baseline, limit)
    local peak, n = 0, 0
    while STUB.state(frame).scripts.OnUpdate and n < (limit or 1800) do
        STUB.tick(1 / 60, 1)
        n = n + 1
        local c = #STUB.litTextures(frame, baseline)
        if c > peak then
            peak = c
        end
    end
    return n, peak
end

-- n frames of dt: per frame, the highest alpha among the shown textures whose file holds `part`.
function STUB.alphaTrace(frame, part, n, dt)
    local list, out = STUB.findTextures(frame, part), {}
    for i = 1, n do
        STUB.tick(dt or 1 / 60, 1)
        local a = 0
        for _, t in ipairs(list) do
            if t:IsShown() then
                a = math.max(a, STUB.state(t).alpha)
            end
        end
        out[i] = a
    end
    return out
end

-- The options window's rows -----------------------------------------------------------------------------------------

local function everything(frame, out)
    for _, c in ipairs(STUB.state(frame).children) do
        out[#out + 1] = c
        if STUB.isA(c, "Frame") then
            everything(c, out)
        end
    end
    return out
end

-- Every frame under `window` of a class (CheckButton, Slider, Button ...).
function STUB.widgets(window, kind)
    local out = {}
    for _, o in ipairs(everything(window, {})) do
        if STUB.isA(o, kind) then
            out[#out + 1] = o
        end
    end
    return out
end

-- The text of every FontString under a window (a secret one reads as nil).
function STUB.texts(window)
    local out = {}
    for _, o in ipairs(everything(window, {})) do
        if STUB.isA(o, "FontString") then
            local text = o:GetText()
            if type(text) == "string" then
                out[#out + 1] = text
            end
        end
    end
    return out
end

-- The widgets on the row labelled `text` (a FontString at the label column), or the button with that text.
function STUB.rowWidgets(window, text)
    local all, label = everything(window, {}), nil
    for _, o in ipairs(all) do
        if STUB.isA(o, "Button") and o:GetText() == text then
            return { o }
        end
        if label == nil and STUB.isA(o, "FontString") and o:GetText() == text then
            local p = STUB.state(o).points[1]
            if p and p.x == 24 then
                label = o
            end
        end
    end
    if not label then
        return {}
    end
    local y, col, out = STUB.state(label).points[1].y, STUB.state(label).parent, {}
    for _, o in ipairs(STUB.state(col).children) do
        local p = STUB.state(o).points[1]
        if STUB.isA(o, "Frame") and p and p.rel == col and p.y == y then
            out[#out + 1] = o
        end
    end
    return out
end

-- True when a widget on the row is switched off (the reset icon, which hides instead, doesn't count). A stepper host
-- has no IsEnabled, as in the client: its Dropdown answers.
function STUB.rowDisabled(window, text)
    for _, w in ipairs(STUB.rowWidgets(window, text)) do
        local probe = (w.IsEnabled and w) or w.Dropdown
        if not w.isReset and probe and probe.IsEnabled and not probe:IsEnabled() then
            return true
        end
    end
    return false
end
