-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage's two small panels, both ours, both closed by Esc, the Close button or the start of combat:
--   /dd pick   which frame the effects are attached to, Reset, and picking another by hovering it and running
--              /dd pick again (kept out of the options: the effects are shaped for Blizzard's frame and EasyFrames)
--   Test all   every damage type in turn, one hit then three in a row, with what's playing and how far along; it
--              opens beside the player frame (logic/Place.lua), with the cast bar's art for its progress bar
local _, ns = ...

local W = 280
local picker, runner -- built on first use

local function sound(kit)
    if PlaySound and SOUNDKIT and SOUNDKIT[kit] then
        pcall(PlaySound, SOUNDKIT[kit])
    end
end

local function text(f, font, y, str)
    local fs = f:CreateFontString(nil, "ARTWORK", font)
    fs:SetPoint("TOP", f, "TOP", 0, y)
    fs:SetWidth(W - 28)
    fs:SetJustifyH("CENTER")
    if str then
        fs:SetText(str)
    end
    return fs
end

local function button(f, str, w, point, x, y, onClick)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetPoint(point, f, point, x, y)
    b:SetText(str)
    b:SetScript("OnClick", function()
        pcall(onClick)
    end)
    return b
end

-- a small floating panel with the tooltip's bronze border, near the top of the screen
local function panel(name, h)
    local ok, f = pcall(CreateFrame, "Frame", name, UIParent, "TooltipBackdropTemplate")
    if not (ok and f) then
        f = CreateFrame("Frame", name, UIParent)
        local bg = f:CreateTexture(nil, "BACKGROUND")
        bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        bg:SetAllPoints(f)
    end
    f:Hide() -- new frames start shown
    f:SetSize(W, h)
    f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true) -- swallow clicks
    tinsert(UISpecialFrames, name) -- Esc closes it
    return f
end

-- /dd pick ------------------------------------------------------------------------------------------------------

local function refreshPicker(status)
    if not (picker and ns.db) then
        return
    end
    picker.attached:SetText("Attached to |cffffd100" .. tostring(ns.db.frame) .. "|r")
    picker.status:SetText(status or "")
end

local function buildPicker()
    picker = panel("DynamicDamagePicker", 150)
    text(picker, "GameFontNormal", -12, "Dynamic Damage: player frame")
    picker.attached = text(picker, "GameFontHighlight", -34)
    text(
        picker,
        "GameFontHighlightSmall",
        -54,
        "Hover another unit frame and type /dd pick again.\nA macro makes it one key."
    )
    picker.status = text(picker, "GameFontDisableSmall", -86)
    button(picker, "Reset", 110, "BOTTOMLEFT", 18, 12, function()
        ns.SetFrame("PlayerFrame")
        refreshPicker("Back on the default player frame.")
    end)
    button(picker, "Close", 110, "BOTTOMRIGHT", -18, 12, function()
        picker:Hide()
    end)
end

-- the named frame under the mouse, if it is something that could be a unit frame
local function hovered()
    local foci = GetMouseFoci and GetMouseFoci()
    local f = foci and foci[1]
    while f do
        if f == picker or f == runner or f == WorldFrame or f == UIParent then
            return
        end
        if f.IsForbidden and f:IsForbidden() then
            return
        end
        local name = f.GetName and f:GetName()
        if name then
            return name
        end
        f = f.GetParent and f:GetParent()
    end
end

-- The first /dd pick only opens the panel (the mouse may be anywhere while you type it); with the panel open,
-- running it again over a frame attaches to that frame.
function ns.Pick()
    if not ns.db then
        return
    end
    if not picker then
        buildPicker()
    end
    if not picker:IsShown() then
        picker:Show()
        refreshPicker()
        return
    end
    local name = hovered()
    if name and ns.SetFrame(name) then
        local desc = ns.fx and ns.fx.desc
        if desc and desc.key ~= "custom" then
            refreshPicker("Fitted as " .. tostring(desc.label) .. ".")
        elseif desc then
            refreshPicker("No known layout: using a plain fit.")
        else
            refreshPicker("Attached. Run a test to check the fit.")
        end
        ns.say("attached to " .. name)
    else
        refreshPicker("No frame under the mouse: hover the unit frame first.")
    end
end

-- Test all ------------------------------------------------------------------------------------------------------
-- Real seconds. A triple's hits are TRIPLE_GAP apart (as x5's are); between steps the effect gets REST plus its
-- linger (which the Duration setting scales) to play out.

local RUN = { TRIPLE_GAP = 0.7, REST = 0.4, LINGER = 1.4, DONE = 1.5 }
local STEP_NAMES = { [1] = "Single hit", [3] = "Three hits in a row" }
local NAMES = {
    physical = "Physical",
    holy = "Holy",
    fire = "Fire",
    nature = "Nature",
    frost = "Frost",
    shadow = "Shadow",
    arcane = "Arcane",
}
local steps = {} -- { school, hits }
local state = { i = 0, t = 0, len = 0, fired = 0, done = false }

local function stepLength(st)
    return (st.hits - 1) * RUN.TRIPLE_GAP + RUN.REST + RUN.LINGER * (ns.db.duration or 1)
end

local function showStep()
    local st = steps[state.i]
    local s, c = st.school, st.school.color
    runner.school:SetText(NAMES[s.key] or s.key)
    runner.school:SetTextColor(c[1] * 0.45 + 0.55, c[2] * 0.45 + 0.55, c[3] * 0.45 + 0.55)
    runner.kind:SetText(STEP_NAMES[st.hits])
    runner.count:SetText(string.format("Step %d of %d", state.i, #steps))
end

local function setBar(done)
    runner.bar:SetValue(done)
end

local function fire(st)
    -- frost's middle hit of three is its frostbolt, so a run shows both its looks
    if st.school.key == "frost" and st.hits == 3 and state.fired == 1 then
        st.school.force = "bolt"
    end
    ns.TestHit(st.school, 1, false)
    state.fired = state.fired + 1
end

-- The panel: beside the player frame, clear of its art and shade (and of the options window when a side allows)
-- Gaps are in portrait sizes, at least; the shade's own reach where that is wider. ABOVE clears the tall effects: fire
-- and frost rise about 1.05 (holy's falling streaks start higher still, and pass behind the panel for an instant).
local PLACE = { MARGIN = 16, GAP = 0.75, ABOVE = 1.25 }
local SHADE_SIDE = { above = "t", below = "b", right = "r", left = "l" }
local RUN_H = 128

local function besideFrame()
    if ns.resolve then
        ns.resolve()
    end
    if not ns.frameSeen() then
        return
    end
    local art = ns.fx.artRect()
    local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
    if not (art and sw and sh) then
        return
    end
    local gap = {}
    for side, k in pairs(SHADE_SIDE) do
        gap[side] = math.max(side == "above" and PLACE.ABOVE or PLACE.GAP, ns.fx.SHADE[k]) * art.p
    end
    local opt = _G.DynamicDamageOptions
    local avoid = opt and opt:IsShown() and ns.fx.uiRect(opt) or nil
    return ns.place.beside({ w = sw, h = sh }, art, gap, W, RUN_H, PLACE.MARGIN, avoid)
end

local function placeRunner()
    local ok, x, y = pcall(besideFrame)
    runner:ClearAllPoints()
    if ok and x and y then
        runner:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
    else -- the frame can't be read or isn't showing: under the default player frame's spot
        runner:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 20, -170)
    end
end

local function stop()
    if not runner then
        return
    end
    runner:SetScript("OnUpdate", nil)
    state.i, state.done = 0, false
end

local function advance()
    state.i, state.t, state.fired = state.i + 1, 0, 0
    if state.i > #steps then
        state.done, state.len = true, RUN.DONE
        runner.kind:SetText("Done")
        setBar(#steps)
        return
    end
    state.len = stepLength(steps[state.i])
    showStep()
    fire(steps[state.i])
end

local function onUpdate(self, dt)
    local ok, err = pcall(function()
        state.t = state.t + dt
        if state.done then
            if state.t >= state.len then
                self:Hide()
            end
            return
        end
        local st = steps[state.i]
        while state.fired < st.hits and state.t >= state.fired * RUN.TRIPLE_GAP do
            fire(st)
        end
        setBar(state.i - 1 + math.min(1, state.t / state.len))
        if state.t >= state.len then
            advance()
        end
    end)
    if not ok then
        ns.say("test run stopped: " .. tostring(err))
        self:Hide()
    end
end

-- the cast bar's art, as the client draws its own; each piece has a plain stand-in
local CAST = { bg = "ui-castingbar-background", fill = "ui-castingbar-filling-standard", edge = "ui-castingbar-frame" }

local function atlas(name)
    local ok, info = pcall(function()
        return C_Texture.GetAtlasInfo(name)
    end)
    if ok and info then
        return name
    end
    ns.missing(name)
end

-- a one-unit bronze edge just outside the bar: point, relative point, x and y of two opposite corners, per side
local EDGES = {
    { "BOTTOMLEFT", "TOPLEFT", -1, 0, "BOTTOMRIGHT", "TOPRIGHT", 1, 0 },
    { "TOPLEFT", "BOTTOMLEFT", -1, 0, "TOPRIGHT", "BOTTOMRIGHT", 1, 0 },
    { "TOPRIGHT", "TOPLEFT", 0, 0, "BOTTOMRIGHT", "BOTTOMLEFT", 0, 0 },
    { "TOPLEFT", "TOPRIGHT", 0, 0, "BOTTOMLEFT", "BOTTOMRIGHT", 0, 0 },
}

local function progressBar(parent)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetSize(W - 40, 11) -- the cast bar's height
    bar:SetPoint("TOP", parent, "TOP", 0, -72)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(bar)
    local back, fill, edge = atlas(CAST.bg), atlas(CAST.fill), atlas(CAST.edge)
    if back then
        bg:SetAtlas(back)
    else
        bg:SetColorTexture(0, 0, 0, 0.6)
    end
    if fill then
        bar:SetStatusBarTexture(fill)
        bar:SetStatusBarColor(1, 1, 1)
    else
        bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
        bar:SetStatusBarColor(1, 0.82, 0)
    end
    if edge then
        local t = bar:CreateTexture(nil, "OVERLAY")
        t:SetAtlas(edge)
        t:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 2)
        t:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -2)
        return bar
    end
    for i, e in ipairs(EDGES) do
        local t = bar:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(0.6, 0.5, 0.32, 1)
        t:SetPoint(e[1], bar, e[2], e[3], e[4])
        t:SetPoint(e[5], bar, e[6], e[7], e[8])
        if i <= 2 then
            t:SetHeight(1)
        else
            t:SetWidth(1)
        end
    end
    return bar
end

local function buildRunner()
    runner = panel("DynamicDamageTestRun", RUN_H) -- placed by placeRunner each run (the picker stays top centre)
    text(runner, "GameFontNormal", -12, "Dynamic Damage: testing every type")
    runner.school = text(runner, "GameFontNormalLarge", -32)
    runner.kind = text(runner, "GameFontHighlight", -52)
    runner.bar = progressBar(runner)
    runner.count = runner:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    runner.count:SetPoint("BOTTOMLEFT", runner, "BOTTOMLEFT", 20, 16)
    button(runner, "Stop", 80, "BOTTOMRIGHT", -18, 10, function()
        runner:Hide()
    end)
    runner:SetScript("OnHide", function(self)
        if not self:IsShown() then
            stop()
        end -- really closed, not just Alt+Z hiding the interface
    end)
end

-- every type in turn: a single hit, then three in a row; pressing it again starts over
function ns.RunTestAll()
    if not (ns.db and ns.TestHit) then
        return
    end
    if not runner then
        buildRunner()
    end
    wipe(steps)
    for _, s in ipairs(ns.SCHOOLS) do
        steps[#steps + 1] = { school = s, hits = 1 }
        steps[#steps + 1] = { school = s, hits = 3 }
    end
    state.i, state.done = 0, false
    runner.bar:SetMinMaxValues(0, #steps)
    setBar(0)
    placeRunner()
    runner:Show()
    sound("IG_CHARACTER_INFO_TAB")
    advance()
    runner:SetScript("OnUpdate", onUpdate)
end

-- close as combat starts: tests mustn't be mistaken for real hits
local combat = CreateFrame("Frame")
combat:RegisterEvent("PLAYER_REGEN_DISABLED")
combat:SetScript("OnEvent", function()
    if picker then
        picker:Hide()
    end
    if runner then
        runner:Hide()
    end
end)
