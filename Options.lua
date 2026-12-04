-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage options. The same controls in two places: a small movable window (so the player frame stays visible
-- while testing; the minimap button, the compartment and /dd open it) and a copy in the game's Settings, under
-- AddOns. Both are built from the same Forever widgets as XPOrbs' Settings page: MinimalSliderWithSteppers sliders,
-- a stepper dropdown, SettingsCheckboxTemplate ticks, UIPanelButtonTemplate buttons. The window lays the sections out
-- in two columns inside a ButtonFrameTemplate border; the Settings copy stacks them in one scrolling column. Every
-- control refreshes both. Rows under a section's "Show" tickbox grey out while it's off. The window closes when
-- combat starts (it can be reopened, and closed, during the fight); it drags by the title bar only and can never
-- stay stuck to the cursor.
local _, ns = ...

local W, ROW = 420, 30 -- W: one column's width
local NUM = ns.NUM
local LABEL_X, CTRL_X = 24, 150
local BOX_X = CTRL_X + 8 -- a tickbox's centre
local NAMES = {
    physical = "Physical",
    holy = "Holy",
    fire = "Fire",
    nature = "Nature",
    frost = "Frost",
    shadow = "Shadow",
    arcane = "Arcane",
}
local STYLE_CHOICES = { { "both", "Glow & effects" }, { "glow", "Glow only" }, { "effects", "Effects only" } }

local function sound(kit)
    if PlaySound and SOUNDKIT and SOUNDKIT[kit] then
        pcall(PlaySound, SOUNDKIT[kit])
    end
end

local f -- built on first open
local refreshers = {}

local function refreshAll()
    for _, r in ipairs(refreshers) do
        pcall(r)
    end
end

-- Widgets ---------------------------------------------------------------------------

local function label(parent, str, x, y, font)
    local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
    fs:SetPoint("LEFT", parent, "TOPLEFT", x, y)
    fs:SetJustifyH("LEFT")
    fs:SetText(str)
    return fs
end

local function header(parent, str, y)
    local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, y)
    fs:SetText(str)
    local rule = parent:CreateTexture(nil, "ARTWORK")
    rule:SetColorTexture(1, 1, 1, 0.12)
    rule:SetHeight(1)
    rule:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, y - 18)
    rule:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -16, y - 18)
    return fs
end

-- The Settings panel's own tickbox; else the same art on a plain CheckButton; else the old Classic box.
local BOX = { normal = "checkbox-minimal", tick = "checkmark-minimal", off = "checkmark-minimal-disabled" }
local BOX_W, BOX_H = 30, 29

local function atlasBox(parent)
    for _, name in pairs(BOX) do
        local ok, info = pcall(function()
            return C_Texture.GetAtlasInfo(name)
        end)
        if not (ok and info) then
            return
        end
    end
    local cb = CreateFrame("CheckButton", nil, parent)
    cb:SetNormalAtlas(BOX.normal)
    cb:SetPushedAtlas(BOX.normal)
    local function part(name)
        local t = cb:CreateTexture(nil, "ARTWORK")
        t:SetAtlas(name)
        t:SetAllPoints(cb)
        return t
    end
    cb:SetCheckedTexture(part(BOX.tick))
    cb:SetDisabledCheckedTexture(part(BOX.off))
    return cb
end

local function newBox(parent)
    local ok, cb = pcall(CreateFrame, "CheckButton", nil, parent, "SettingsCheckboxTemplate")
    if ok and cb then
        -- its hover scripts belong to a Settings row: a band across the row and the panel's tooltip
        cb:SetScript("OnEnter", nil)
        cb:SetScript("OnLeave", nil)
        cb:SetSize(BOX_W, BOX_H)
        return cb
    end
    ns.missing("SettingsCheckboxTemplate")
    local made
    made, cb = pcall(atlasBox, parent)
    if made and cb then
        cb:SetSize(BOX_W, BOX_H)
        return cb
    end
    cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    for _, k in ipairs({ "Text", "text" }) do
        local fs = cb[k]
        if type(fs) == "table" and fs.Hide then
            if fs.SetText then
                fs:SetText("")
            end
            fs:Hide()
        end
    end
    return cb
end

-- x is the box's centre
local function check(parent, x, y, get, set)
    local cb = newBox(parent)
    cb:SetPoint("CENTER", parent, "TOPLEFT", x, y)
    cb:SetScript("OnClick", function(self)
        local on = self:GetChecked() and true or false
        sound(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
        set(on)
    end)
    refreshers[#refreshers + 1] = function()
        cb:SetChecked(get() and true or false)
    end
    return cb
end

-- a grey note from (x, y) to the column's right edge: wraps rather than running out of the frame
local function note(parent, str, x, y)
    local fs = label(parent, str, x, y, "GameFontDisableSmall")
    fs:SetWidth(W - x - 16)
    if fs.SetWordWrap then
        fs:SetWordWrap(true)
    end
    return fs
end

-- Rows under a section's "Show" tickbox grey out and stop working while it's off, as the Settings panel's dependent
-- rows do. Each row builder below returns enable(on); dependsOn ties a section's rows to the setting.
local WHITE, GOLD, GREY = { 1, 1, 1 }, { 1, 0.82, 0 }, { 0.5, 0.5, 0.5 }

local function tint(fs, on, colour)
    local c = on and colour or GREY
    fs:SetTextColor(c[1], c[2], c[3])
end

local function enableWidget(w, on)
    -- grey the art first: a widget's own SetEnabled then sets its arrows as it wants them
    if w.DesaturateHierarchy then
        pcall(w.DesaturateHierarchy, w, on and 0 or 1)
    end
    if w.SetEnabled then
        pcall(w.SetEnabled, w, on)
    end
end

-- call after the rows are built: refreshers run in order, so this has the last word over theirs
local function dependsOn(key, rows)
    refreshers[#refreshers + 1] = function()
        local on = ns.db[key] and true or false
        for _, enable in ipairs(rows) do
            enable(on)
        end
    end
end

-- a ticked row: its name, the box, and a short note beside it
local function checkRow(parent, y, text, key, hint, onSet)
    local name = label(parent, text, LABEL_X, y)
    local cb = check(parent, BOX_X, y, function()
        return ns.db[key]
    end, function(on)
        ns.db[key] = on
        if onSet then
            pcall(onSet, on)
        end
    end)
    local extra
    if hint then
        extra = note(parent, hint, CTRL_X + 24, y)
    end
    return function(on)
        tint(name, on, WHITE)
        enableWidget(cb, on)
        if extra then
            extra:SetAlpha(on and 1 or 0.5)
        end
    end
end

local function button(parent, str, w, x, y, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetPoint("LEFT", parent, "TOPLEFT", x, y)
    b:SetText(str)
    b:SetScript("OnClick", function()
        pcall(onClick)
    end)
    return b
end

-- XPOrbs' slider adapter: dresses MinimalSliderWithSteppersTemplate (the Settings panel's slider, arrows either
-- side) as a plain Slider: SetMinMaxValues / SetValueStep / SetValue / GetValue / OnValueChanged.
local function dressMinimalSlider(host)
    local inner, mixin = host.Slider, MinimalSliderWithSteppersMixin
    if
        not (
            inner
            and inner.SetValue
            and inner.GetValue
            and mixin
            and mixin.Event
            and host.Init
            and host.RegisterCallback
        )
    then
        return false
    end
    for _, k in ipairs({ "LeftText", "RightText", "TopText", "MinText", "MaxText" }) do
        if type(host[k]) == "table" and host[k].Hide then
            host[k]:Hide()
        end
    end
    local noLabels, rebuilding, onChanged = {}, false, nil
    local function rebuild()
        if not (host.minV and host.maxV and host.step and host.step > 0) then
            return
        end
        local steps = math.max(1, math.floor((host.maxV - host.minV) / host.step + 0.5))
        local v = math.max(host.minV, math.min(host.maxV, host.value or host.minV))
        rebuilding = true
        local ok = pcall(host.Init, host, v, host.minV, host.maxV, steps, noLabels)
        rebuilding = false
        host.value = ok and inner:GetValue() or v
    end
    host:RegisterCallback(mixin.Event.OnValueChanged, function(_, v)
        host.value = v
        if onChanged and not rebuilding then
            onChanged(host, v)
        end
    end, host)
    function host:SetMinMaxValues(lo, hi)
        self.minV, self.maxV = lo, hi
        rebuild()
    end
    function host:SetValueStep(step)
        self.step = step
        rebuild()
    end
    function host:SetValue(v)
        inner:SetValue(v)
        self.value = inner:GetValue()
    end
    function host:GetValue()
        return inner:GetValue()
    end
    local setScript = host.SetScript
    function host:SetScript(name, fn)
        if name == "OnValueChanged" then
            onChanged = fn
        else
            setScript(self, name, fn)
        end
    end
    return true
end

local function newSlider(parent)
    local ok, host = pcall(CreateFrame, "Frame", nil, parent, "MinimalSliderWithSteppersTemplate")
    if ok and host then
        local dressed, usable = pcall(dressMinimalSlider, host)
        if dressed and usable then
            return host
        end
        pcall(host.Hide, host)
    end
    local s
    ok, s = pcall(CreateFrame, "Slider", nil, parent, "OptionsSliderTemplate")
    if ok and s then
        for _, k in ipairs({ "Text", "Low", "High" }) do
            if type(s[k]) == "table" and s[k].Hide then
                s[k]:Hide()
            end
        end
        return s
    end
    s = CreateFrame("Slider", nil, parent)
    s:SetOrientation("HORIZONTAL")
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    local bg = s:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(0, 0, 0, 0.5)
    bg:SetPoint("LEFT")
    bg:SetPoint("RIGHT")
    bg:SetHeight(6)
    return s
end

-- XPOrbs' revert icon: shown only while the row differs from its default.
local RESET_ATLAS, RESET_FALLBACK = "transmog-icon-revert", "Interface\\Buttons\\UI-RefreshButton"
local function resetIcon(parent, x, y, tip, isDefault, onClick)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(20, 20)
    btn:SetPoint("LEFT", parent, "TOPLEFT", x, y)
    btn.isReset = true
    local t = btn:CreateTexture(nil, "ARTWORK")
    t:SetAllPoints(btn)
    local okInfo, info = false, nil
    if C_Texture and C_Texture.GetAtlasInfo then
        okInfo, info = pcall(C_Texture.GetAtlasInfo, RESET_ATLAS)
    end
    if not (okInfo and info and pcall(t.SetAtlas, t, RESET_ATLAS)) then
        t:SetTexture(RESET_FALLBACK)
    end
    pcall(btn.SetHighlightTexture, btn, "Interface\\Buttons\\ButtonHilight-Square", "ADD")
    btn:SetAlpha(0.75)
    btn:SetScript("OnEnter", function(self)
        self:SetAlpha(1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(tip)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetAlpha(0.75)
        GameTooltip:Hide()
    end)
    btn:SetScript("OnClick", function()
        pcall(onClick)
        GameTooltip:Hide()
        refreshAll()
    end)
    refreshers[#refreshers + 1] = function()
        btn:SetShown(not isDefault())
    end
    return btn
end

-- A slider for a SavedVariables number, with a revert icon (shown off the default `def`). fmt(v) -> its value text.
-- step: 0.1 unless given (1 = whole numbers); onSet(v) runs after a change.
local function sliderRow(parent, y, text, key, lo, hi, def, fmt, resetTip, step, onSet)
    step = step or 0.1
    local name = label(parent, text, LABEL_X, y)
    local s = newSlider(parent)
    s:SetSize(150, 20)
    s:SetPoint("LEFT", parent, "TOPLEFT", CTRL_X - 6, y)
    s:SetMinMaxValues(lo, hi)
    s:SetValueStep(step)
    local value = label(parent, "", CTRL_X + 156, y, "GameFontNormal")
    local refreshing, icon = false, nil
    s:SetScript("OnValueChanged", function(_, v)
        if step >= 1 then
            v = math.floor(v + 0.5)
        else
            v = math.floor(v * 10 + 0.5) / 10
        end
        value:SetText(fmt(v))
        if not refreshing then
            ns.db[key] = v
            if icon then
                icon:SetShown(v ~= def)
            end
            if onSet then
                pcall(onSet, v)
            end
        end
    end)
    refreshers[#refreshers + 1] = function()
        refreshing = true
        pcall(s.SetValue, s, ns.db[key])
        refreshing = false
        value:SetText(fmt(ns.db[key]))
    end
    icon = resetIcon(parent, W - 24 - 20, y, resetTip, function()
        return ns.db[key] == def
    end, function()
        ns.db[key] = def
        if onSet then
            pcall(onSet, def)
        end
    end)
    return function(on)
        tint(name, on, WHITE)
        tint(value, on, GOLD)
        enableWidget(s, on)
        if not on then
            icon:Hide()
        end -- nothing to revert while the row is off
    end
end

local function percent(v)
    return string.format("%d%%", math.floor(v * 100 + 0.5))
end
local function seconds(v)
    return string.format("%.1f s", v)
end
local function percentRow(parent, y, text, key, lo, hi)
    sliderRow(parent, y, text, key, lo, hi, 1, percent, "Reset to 100%")
end

-- A dropdown with stepper arrows (XPOrbs' template), else a plain WowStyle1 dropdown, else a cycling button.
-- choices: { {value, text}, ... } or a function returning one (read again each time the menu opens); key: the
-- SavedVariables field it edits; onPick(v) runs after a pick.
local function dropdownRow(parent, y, text, choices, key, onPick)
    local name = label(parent, text, LABEL_X, y)
    local function enabler(w)
        return function(on)
            tint(name, on, WHITE)
            enableWidget(w, on)
        end
    end
    local list = type(choices) == "function" and choices or function()
        return choices
    end
    local function current()
        return ns.db[key]
    end
    local function pick(v)
        ns.db[key] = v
        if onPick then
            pcall(onPick, v)
        end
        refreshAll()
    end
    local function setup(_, root)
        local items = list()
        if #items > 20 and root.SetScrollMode then
            pcall(root.SetScrollMode, root, 20 * 20)
        end
        for _, c in ipairs(items) do
            root:CreateRadio(c[2], function()
                return current() == c[1]
            end, function()
                pick(c[1])
            end)
        end
    end
    local tiers = {
        function()
            local host = CreateFrame("Frame", nil, parent, "DynamicDamageDropdownWithSteppersTemplate")
            local dd = host.Dropdown
            if not (dd and dd.SetupMenu) then
                pcall(host.Hide, host)
                error("no inner dropdown")
            end
            host:SetPoint("LEFT", parent, "TOPLEFT", CTRL_X - 8, y)
            host:SetSize(150 + 56, 26)
            dd:SetWidth(150)
            return dd, host
        end,
        function()
            local dd = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
            dd:SetPoint("LEFT", parent, "TOPLEFT", CTRL_X, y)
            dd:SetSize(150, 26)
            return dd, dd
        end,
    }
    for _, build in ipairs(tiers) do
        local made, dd, host = pcall(build)
        if made and dd and pcall(dd.SetupMenu, dd, setup) then
            refreshers[#refreshers + 1] = function()
                if dd.GenerateMenu then
                    dd:GenerateMenu()
                end
            end
            return enabler(host) -- the stepper frame enables its dropdown and arrows together
        end
        if made and host then
            pcall(host.Hide, host)
        end
    end
    -- last resort: a button that cycles
    local b = button(parent, "", 150, CTRL_X, y, function()
        local items = list()
        for i, c in ipairs(items) do
            if c[1] == current() then
                pick(items[i % #items + 1][1])
                return
            end
        end
        pick(items[1][1])
    end)
    refreshers[#refreshers + 1] = function()
        for _, c in ipairs(list()) do
            if c[1] == current() then
                b:SetText(c[2])
            end
        end
    end
    return enabler(b)
end

-- Sections -------------------------------------------------------------------------
-- Each builds into a column frame (W wide) from y down, and returns where it ended.

local function schoolsSection(col, y)
    header(col, "Damage types", y)
    label(col, "Show", CTRL_X - 6, y - 8, "GameFontDisableSmall")
    y = y - 38
    for _, s in ipairs(ns.SCHOOLS) do
        local key, c = s.key, s.color
        local name = label(col, NAMES[key] or key, LABEL_X, y)
        name:SetTextColor(c[1] * 0.45 + 0.55, c[2] * 0.45 + 0.55, c[3] * 0.45 + 0.55)
        check(col, BOX_X, y, function()
            return ns.IsEnabled(key)
        end, function(on)
            ns.SetEnabled(key, on)
        end)
        button(col, "Test", 72, CTRL_X + 60, y, function()
            ns.Test(key)
        end)
        button(col, "x5", 52, CTRL_X + 136, y, function()
            ns.TestBurst(key)
        end)
        y = y - ROW
    end
    y = y - 6
    button(col, "Test all", 110, LABEL_X - 4, y, function()
        ns.Test("all")
    end)
    button(col, "Fire + Frost", 110, LABEL_X + 112, y, function()
        ns.Test("mix")
    end)
    button(col, "Big hit", 110, LABEL_X + 228, y, function()
        ns.Test("fire", true)
    end)
    y = y - 22
    note(col, "x5 plays five hits in a row: how it looks in a real fight.", LABEL_X, y)
    return y - 12
end

local function lookSection(col, y)
    header(col, "Look", y)
    y = y - 38
    percentRow(col, y, "Strength", "strength", 0.5, 3)
    y = y - ROW - 4
    percentRow(col, y, "Duration", "duration", 0.5, 2)
    y = y - ROW - 4
    -- physical has no linger to trim: its one pulse gets its own length
    sliderRow(col, y, "Melee pulse", "meleePulse", 0.4, 2, 0.9, seconds, "Reset to 0.9 s")
    y = y - ROW - 4
    checkRow(col, y, "Melee slash", "meleeSlash", "a red cut on each physical hit")
    y = y - ROW
    checkRow(col, y, "Bar flash", "barFlash", "a flash where your health just dropped")
    y = y - ROW
    dropdownRow(col, y, "Style", STYLE_CHOICES, "style")
    y = y - ROW - 2
    checkRow(col, y, "Minimap button", "minimap", nil, function()
        if ns.UpdateMinimapButton then
            ns.UpdateMinimapButton()
        end
    end)
    return y - 22
end

local function shadeSection(col, y)
    local function apply()
        if ns.UpdateShade then
            ns.UpdateShade()
        end
    end
    header(col, "Background shade", y)
    y = y - 38
    checkRow(col, y, "Show", "shade", "darkens the ground behind the frame", function()
        apply()
        refreshAll()
    end)
    y = y - ROW
    local rows = { checkRow(col, y, "Always on", "shadeAlways", "stays on between hits too", apply) }
    y = y - ROW - 2
    rows[2] = sliderRow(col, y, "Intensity", "shadeStrength", 0.2, 2, 1, percent, "Reset to 100%", 0.1, function()
        apply()
        if ns.PreviewShade then
            ns.PreviewShade()
        end
    end)
    dependsOn("shade", rows)
    return y - 22
end

-- "Auto" says which look it has picked; the rest force one, for frames it can't tell apart
local LOOK_NAMES = {
    blizzard = "Blizzard",
    easyframes = "Easy Frames",
    ellesmere = "EllesmereUI",
    ["ellesmere-blizzard"] = "EllesmereUI, Blizzard style",
    ["ellesmere-classic"] = "EllesmereUI, Classic",
    flareui = "FlareUI",
    ["flareui-square"] = "FlareUI, Modern",
    ["flareui-modern"] = "FlareUI, Modern, no portrait",
    daylight = "DaylightUI",
    enhanceqol = "EnhanceQoL",
}
local LOOK_ORDER = {
    "blizzard",
    "easyframes",
    "ellesmere",
    "ellesmere-blizzard",
    "ellesmere-classic",
    "flareui",
    "flareui-square",
    "flareui-modern",
    "daylight",
    "enhanceqol",
}
local function frameChoices()
    local detected = ns.fx.geo.detected
    local found = LOOK_NAMES[detected] or (detected == "custom" and "Picked frame") or nil
    local list = { { "auto", found and ("Auto (" .. found .. ")") or "Auto" } }
    for _, key in ipairs(LOOK_ORDER) do
        list[#list + 1] = { key, LOOK_NAMES[key] }
    end
    return list
end

-- Hide combat glow only acts on Blizzard's own frame art (CombatGlow.lua): Blizzard's and EasyFrames' (which keeps it)
local GLOW_FRAMES = { blizzard = true, easyframes = true }
local function glowNote(desc)
    if not desc or GLOW_FRAMES[desc.key] then
        return ""
    end
    if desc.ownGlow then
        return desc.ownGlow .. " draws its own combat glow: turn it off in " .. desc.ownGlow .. "."
    end
    return "Your frame has no combat glow to hide."
end

local function frameSection(col, y)
    header(col, "Player frame", y)
    y = y - 38
    dropdownRow(col, y, "Player frame type", frameChoices, "frameLook", function()
        if ns.resolve then
            ns.resolve()
        end
        if ns.UpdateShade then
            ns.UpdateShade()
        end
    end)
    y = y - 22
    note(col, "Auto follows the frame on screen. Force a look only if the effects don't fit.", LABEL_X, y - 2)
    y = y - ROW + 2
    local enable = checkRow(
        col,
        y,
        "Hide combat glow",
        "hideCombatGlow",
        "the frame's red pulse and threat glow",
        function()
            if ns.UpdateCombatGlow then
                ns.UpdateCombatGlow()
            end
        end
    )
    local why = note(col, "", LABEL_X, y - 22)
    -- after the row's own refresh (it has the last word): off, with the reason, on a frame it can't act on
    refreshers[#refreshers + 1] = function()
        local desc = ns.fx and ns.fx.desc
        local text = glowNote(desc)
        enable(text == "")
        why:SetText(text)
    end
    return y - 34
end

local function numbersSection(col, y)
    local function preview()
        if ns.RefreshNumberFont then
            ns.RefreshNumberFont()
        end
        if ns.PreviewNumber then
            ns.PreviewNumber()
        end
    end
    header(col, "Hit numbers", y)
    y = y - 38
    checkRow(col, y, "Show", "numbers", "on the portrait, in place of the frame's own", function()
        if ns.UpdateBlizzardNumbers then
            ns.UpdateBlizzardNumbers()
        end
        refreshAll()
    end)
    y = y - ROW
    local rows = {}
    local function add(enable)
        rows[#rows + 1] = enable
    end
    add(checkRow(col, y, "Scrolling", "numScroll", "the number drifts upward", preview))
    y = y - ROW
    add(checkRow(col, y, "Colours", "numColours", "damage tinted by its school", preview))
    y = y - ROW
    local fonts = function()
        return ns.FontChoices and ns.FontChoices() or {}
    end
    add(dropdownRow(col, y, "Font", fonts, "numFont", preview))
    y = y - ROW - 2
    add(sliderRow(col, y, "Size", "numSize", NUM.SIZE_MIN, NUM.SIZE_MAX, NUM.SIZE_DEF, function(v)
        return string.format("%d", v)
    end, "Reset to " .. NUM.SIZE_DEF, 1, preview))
    y = y - ROW - 4
    add(dropdownRow(col, y, "Outline", NUM.OUTLINES, "numOutline", preview))
    y = y - ROW - 2
    local show = button(col, "Preview", 110, LABEL_X - 4, y, preview)
    y = y - 22
    local hint = note(col, "Each press shows the next one: a hit, a crit, a dodge, a parry.", LABEL_X, y)
    add(function(on)
        if show.SetEnabled then
            show:SetEnabled(on)
        end
        hint:SetAlpha(on and 1 or 0.5)
    end)
    dependsOn("numbers", rows)
    return y - 12
end

-- the window's two columns, side by side; the Settings copy stacks them
local COLUMNS = { { schoolsSection, shadeSection, frameSection }, { lookSection, numbersSection } }

-- builds one column's sections into a new frame on `parent`; returns it and its height
local function column(parent, sections)
    local col = CreateFrame("Frame", nil, parent)
    col:SetWidth(W)
    local y = -16
    for _, make in ipairs(sections) do
        y = make(col, y) - 16
    end
    col:SetHeight(-y)
    return col, -y
end

-- Window ----------------------------------------------------------------------------

local function stopMoving()
    if f and f.moving then
        f.moving = false
        pcall(f.StopMovingOrSizing, f)
        local point, _, relPoint, x, y = f:GetPoint()
        ns.db.optPos = { point, relPoint, x, y }
    end
end

local function makeDragBar()
    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, 0) -- leave the close button alone
    bar:SetHeight(24)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function()
        f.moving = true
        f:StartMoving()
    end)
    bar:SetScript("OnDragStop", stopMoving)
    bar:SetScript("OnMouseUp", stopMoving)
    -- belt and braces: if the button-up never reaches us (combat, a loading screen), stop anyway
    bar:SetScript("OnUpdate", function()
        if f.moving and not IsMouseButtonDown("LeftButton") then
            stopMoving()
        end
    end)
end

local TITLE_H = 24

local function build()
    local ok
    ok, f = pcall(CreateFrame, "Frame", "DynamicDamageOptions", UIParent, "ButtonFrameTemplate")
    if not ok then
        f = CreateFrame("Frame", "DynamicDamageOptions", UIParent, "BasicFrameTemplateWithInset")
    end
    f:Hide() -- new frames start shown; ToggleOptions shows it
    if ButtonFrameTemplate_HidePortrait then
        pcall(ButtonFrameTemplate_HidePortrait, f)
    end
    if ButtonFrameTemplate_HideButtonBar then
        pcall(ButtonFrameTemplate_HideButtonBar, f)
    end
    if f.SetTitle then
        f:SetTitle("Dynamic Damage")
    elseif f.TitleText then
        f.TitleText:SetText("Dynamic Damage")
    end
    local pos = ns.db.optPos
    if pos then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("RIGHT", UIParent, "RIGHT", -160, 40)
    end -- right side: the player frame stays in view
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true) -- swallow clicks; dragging is the title bar's job
    -- the Settings panel's soft tab click, not the game menu's heavier open/close
    f:SetScript("OnShow", function()
        refreshAll()
        sound("IG_CHARACTER_INFO_TAB")
    end)
    f:SetScript("OnHide", function()
        stopMoving()
        sound("IG_CHARACTER_INFO_TAB")
    end)
    tinsert(UISpecialFrames, "DynamicDamageOptions") -- Esc closes it
    -- the template's X calls HideUIPanel, which the client refuses addon code in combat; this window is only ours
    if f.CloseButton then
        f.CloseButton:SetScript("OnClick", function()
            f:Hide()
        end)
    end
    makeDragBar()
    local h = 0
    for i, sections in ipairs(COLUMNS) do
        local col, ch = column(f, sections)
        col:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * W, -TITLE_H)
        h = math.max(h, ch)
    end
    f:SetSize(W * #COLUMNS, h + TITLE_H + 8)
end

function ns.RefreshOptions()
    if (f and f:IsShown()) or (ns.canvas and ns.canvas:IsVisible()) then
        refreshAll()
    end
end

function ns.ToggleOptions()
    if not ns.db then
        return
    end
    if not f then
        build()
    end
    f:SetShown(not f:IsShown())
end

-- Close as combat starts. PLAYER_REGEN_DISABLED fires just before lockdown, and this window isn't protected
-- anyway, so hiding it is always allowed. It stays closed; reopen it after the fight.
local combat = CreateFrame("Frame")
combat:RegisterEvent("PLAYER_REGEN_DISABLED")
combat:SetScript("OnEvent", function()
    if f and f:IsShown() then
        stopMoving()
        f:Hide()
    end
end)

-- The Settings copy (Esc > Options > AddOns > Dynamic Damage) ----------------------------------------------------
-- Registered at load, built the first time it's shown: the same sections stacked in one scrolling column. The
-- player opens it; nothing here opens or closes the Settings panel (that taints in combat).

local function newScroll(panel)
    for _, tpl in ipairs({ "ScrollFrameTemplate", "UIPanelScrollFrameTemplate" }) do
        local ok, sf = pcall(CreateFrame, "ScrollFrame", nil, panel, tpl)
        if ok and sf then
            return sf
        end
    end
    local sf = CreateFrame("ScrollFrame", nil, panel) -- no template: the mouse wheel scrolls it
    pcall(sf.EnableMouseWheel, sf, true)
    sf:SetScript("OnMouseWheel", function(self, delta)
        local cur, range = self:GetVerticalScroll() or 0, self:GetVerticalScrollRange() or 0
        self:SetVerticalScroll(math.max(0, math.min(range, cur - (delta or 0) * 40)))
    end)
    return sf
end

local function buildCanvas(panel)
    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightLarge")
    title:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -16)
    title:SetText("Dynamic Damage")
    local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    sub:SetText("The same options as the minimap button's window.")
    local sf = newScroll(panel)
    sf:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -56)
    sf:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -28, 8)
    local child = CreateFrame("Frame", nil, sf)
    local h = 0
    for _, sections in ipairs(COLUMNS) do
        local col, ch = column(child, sections)
        col:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -h)
        h = h + ch
    end
    child:SetSize(W, h)
    sf:SetScrollChild(child)
end

if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    local ok, err = pcall(function()
        local panel, built = CreateFrame("Frame"), false
        panel:Hide()
        panel:SetScript("OnShow", function(self)
            if not ns.db then
                return
            end
            if not built then
                built = true
                buildCanvas(self)
            end
            refreshAll()
        end)
        ns.canvas = panel
        ns.category = Settings.RegisterCanvasLayoutCategory(panel, "Dynamic Damage")
        Settings.RegisterAddOnCategory(ns.category)
    end)
    if not ok then
        ns.canvasError = tostring(err)
    end
end
