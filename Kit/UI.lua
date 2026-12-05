-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: UI.lua. Value-agnostic widgets in the client's own look: every control reads and writes through
-- callbacks (get / set), nothing here knows about kit.db. Each client template is created behind a pcall with a
-- fallback, and a missing one is logged once with kit.Missing. Set callbacks run under pcall (kit.Error), never throw.
--
-- Rows (Checkbox, Slider, Dropdown) are frames of a fixed height that the caller lays out (UI.Stack does it); each
-- has row:Refresh() (re-read get(), never calls set) and row:SetEnabled(on) (dims the label, disables the control),
-- row.label (the FontString) and row.tier (which template tier was built). spec.rowWidth overrides UI.ROW_WIDTH.
--
--   UI.Checkbox(parent, { label, tooltip, get, set })     -> row, 30 high; tier settings|atlas|classic
--   UI.Slider(parent, { label, min, max, step, get, set, format, tooltip, width })  -> row; tier template|plain
--   UI.Dropdown(parent, { label, choices, get, set, tooltip, steppers, width })     -> row; tier steppers|menu|cycle
--       choices = { { value =, text = }, ... } or a function returning that
--   UI.Button(parent, text, onClick, width)       -> UIPanelButtonTemplate button (onClick runs under kit.Call)
--   UI.ResetIcon(row, { isDefault, reset, tooltip }) -> small icon button, shown only while not isDefault()
--   UI.Heading(parent, text) / UI.Note(parent, text, width)   -> FontStrings (gold / grey wrapped), unanchored
--   UI.Stack(parent, x, y, pitch)   -> stack:Add(row, height) top-down, stack:Refresh(), stack:Height()
--   UI.ProgressBar(parent, width, height)   -> StatusBar in the cast bar's atlases (accepts secret values)
--   UI.FloatingPanel(name, width, height)   -> small hidden tooltip-style frame, dragged by the panel itself
--   UI.Tooltip(owner, title, lines) / UI.HideTooltip() / UI.Bind(frame, title, lines)
--       line = "grey text" | "<green click hint>" | { "left", "right" }
--   UI.RegisterSettings(frame, name) -> category; UI.OpenSettings() / CloseSettings() / ToggleSettings()
local ADDON, ns = ...
local kit = ns.kit

local UI = {}
kit.UI = UI

UI.ROW_WIDTH = 500

local ROW_H, GUTTER = 30, 28 -- a row's height, and the space kept free at its right for the reset icon
local BOX_W, BOX_H = 30, 29
local CTRL_X, VALUE_W = 190, 60
local SLIDER_W, DROPDOWN_W = 180, 150
local STEPPER_PAD, STEPPER_ARROW = 8, 28
local GREY, GREEN = { 0.7, 0.7, 0.7 }, { 0.1, 1, 0.1 }

local CHECK_ATLAS = { "checkbox-minimal", "checkmark-minimal", "checkmark-minimal-disabled" }
local RESET_ATLAS = { "transmog-icon-revert", "common-icon-undo", "talents-button-undo" }
local CAST = { bg = "ui-castingbar-background", fill = "ui-castingbar-filling-standard", edge = "ui-castingbar-frame" }
local WHITE = "Interface\\Buttons\\WHITE8X8"
local HILITE = "Interface\\Buttons\\ButtonHilight-Square"

-- helpers -----------------------------------------------------------------------------------------------------------

local function hasAtlas(name)
    if not (C_Texture and C_Texture.GetAtlasInfo) then
        return false
    end
    local ok, info = pcall(C_Texture.GetAtlasInfo, name)
    return ok and info ~= nil and info ~= false
end

-- A guarded CreateFrame: the frame, or nil (and one kit.Missing line) when the client lacks the template.
local function create(kind, parent, template)
    local ok, frame = pcall(CreateFrame, kind, nil, parent, template)
    if ok and frame then
        return frame
    end
    kit.Missing(template)
end

-- Run a callback now; false (and kit.Error) when it threw.
local function attempt(where, fn, ...)
    if type(fn) ~= "function" then
        return true
    end
    local ok, err = pcall(fn, ...)
    if not ok then
        kit.Error(where, err)
    end
    return ok
end

local function sound(name)
    if PlaySound and SOUNDKIT and SOUNDKIT[name] then
        pcall(PlaySound, SOUNDKIT[name])
    end
end

local function hideTemplateText(frame)
    for _, key in ipairs({ "Text", "text" }) do
        local fs = frame[key]
        if type(fs) == "table" and fs.Hide then
            if fs.SetText then
                fs:SetText("")
            end
            fs:Hide()
        end
    end
end

local function defaultFormat(v)
    if v == math.floor(v) then
        return string.format("%d", v)
    end
    return string.format("%.2f", v)
end

-- tooltips ----------------------------------------------------------------------------------------------------------

local function addLine(tip, line)
    if type(line) == "table" then
        tip:AddDoubleLine(tostring(line[1]), tostring(line[2]), 1, 1, 1, 1, 1, 1)
    elseif type(line) == "string" and line:sub(1, 1) == "<" then
        tip:AddLine(line, GREEN[1], GREEN[2], GREEN[3])
    else
        tip:AddLine(tostring(line), GREY[1], GREY[2], GREY[3], true)
    end
end

function UI.Tooltip(owner, title, lines)
    local tip = GameTooltip
    if not tip then
        return
    end
    kit.Call("tooltip", function()
        tip:SetOwner(owner, "ANCHOR_RIGHT")
        if title then
            tip:SetText(title, 1, 1, 1)
        end
        for i = 1, #(lines or {}) do
            addLine(tip, lines[i])
        end
        tip:Show()
    end)
end

function UI.HideTooltip()
    if GameTooltip then
        pcall(GameTooltip.Hide, GameTooltip)
    end
end

-- lines: a table of lines, or a function returning one (read on every hover).
function UI.Bind(frame, title, lines)
    frame:SetScript("OnEnter", function(self)
        local list = lines
        if type(list) == "function" then
            local ok, result = pcall(list)
            list = ok and result or nil
        end
        UI.Tooltip(self, title, list)
    end)
    frame:SetScript("OnLeave", UI.HideTooltip)
end

-- A widget's spec.tooltip: a string, a table of lines or a function returning either.
local function tipLines(tip)
    if type(tip) == "function" then
        local ok, result = pcall(tip)
        tip = ok and result or nil
    end
    if type(tip) == "string" then
        return { tip }
    end
    return type(tip) == "table" and tip or {}
end

local function attachTip(frame, title, tip, hook)
    if tip == nil then
        return
    end
    local function enter(self)
        UI.Tooltip(self, title, tipLines(tip))
    end
    if hook and frame.HookScript then
        frame:HookScript("OnEnter", enter) -- keeps whatever highlight the template's own OnEnter does
        frame:HookScript("OnLeave", UI.HideTooltip)
    else
        frame:SetScript("OnEnter", enter)
        frame:SetScript("OnLeave", UI.HideTooltip)
    end
end

-- rows --------------------------------------------------------------------------------------------------------------

-- A row frame with its label. row.hooks run after every refresh and every user change (the reset icon uses them).
local function newRow(parent, spec, labelX, labelW)
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(spec.rowWidth or UI.ROW_WIDTH, ROW_H)
    local label = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    label:SetPoint("LEFT", row, "LEFT", labelX, 0)
    label:SetWidth(labelW)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetText(spec.label or "")
    row.label, row.hooks, row.enabled = label, {}, true
    return row
end

local function settle(row)
    for i = 1, #row.hooks do
        kit.Call("ui row", row.hooks[i])
    end
end

-- Gives the row its Refresh and SetEnabled, then reads the first values.
local function finish(row, refresh, enable)
    function row:Refresh()
        kit.Call("ui refresh", refresh)
        settle(self)
    end
    function row:SetEnabled(on)
        on = on and true or false
        self.enabled = on
        self.label:SetFontObject(on and "GameFontNormal" or "GameFontDisable")
        kit.Call("ui enable", enable, on)
        if self.resetButton then
            self.resetButton:SetEnabled(on)
        end
    end
    row:Refresh()
    return row
end

-- checkbox ----------------------------------------------------------------------------------------------------------

local function atlasBox(row)
    local complete = true
    for _, name in ipairs(CHECK_ATLAS) do
        if not hasAtlas(name) then
            kit.Missing(name)
            complete = false
        end
    end
    if not complete then
        return
    end
    local box = CreateFrame("CheckButton", nil, row)
    box:SetNormalAtlas(CHECK_ATLAS[1])
    box:SetPushedAtlas(CHECK_ATLAS[1])
    local function part(name)
        local t = box:CreateTexture(nil, "ARTWORK")
        t:SetAtlas(name)
        t:SetAllPoints(box)
        return t
    end
    box:SetCheckedTexture(part(CHECK_ATLAS[2]))
    box:SetDisabledCheckedTexture(part(CHECK_ATLAS[3]))
    box:SetSize(BOX_W, BOX_H)
    return box
end

-- The Settings panel's own tickbox (30x29, not scaled), else its atlases on a plain CheckButton, else the classic one.
local function newBox(row)
    local box = create("CheckButton", row, "SettingsCheckboxTemplate")
    if box then
        box:SetSize(BOX_W, BOX_H)
        return box, "settings"
    end
    box = atlasBox(row)
    if box then
        return box, "atlas"
    end
    box = create("CheckButton", row, "UICheckButtonTemplate")
    if not box then
        box = CreateFrame("CheckButton", nil, row)
    end
    box:SetSize(24, 24)
    hideTemplateText(box)
    return box, "classic"
end

function UI.Checkbox(parent, spec)
    local labelX = BOX_W + 6
    local row = newRow(parent, spec, labelX, (spec.rowWidth or UI.ROW_WIDTH) - labelX - GUTTER)
    local box, tier = newBox(row)
    row.tier, row.box = tier, box
    box:SetPoint("LEFT", row, "LEFT", tier == "classic" and 3 or 0, 0)
    -- the template's mixin scripts open an empty Settings tooltip and a row band: replace them with ours (or nothing)
    box:SetScript("OnEnter", nil)
    box:SetScript("OnLeave", nil)
    attachTip(box, spec.label, spec.tooltip)

    box:SetScript("OnClick", function(self)
        local on = self:GetChecked() and true or false
        sound(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
        if attempt("checkbox set", spec.set, on) then
            settle(row)
        else
            row:Refresh()
        end
    end)

    local hit = CreateFrame("Button", nil, row) -- the label toggles it too
    hit:SetPoint("TOPLEFT", box, "TOPRIGHT", 0, 0)
    hit:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -GUTTER, 0)
    hit:SetScript("OnClick", function()
        box:Click()
    end)
    attachTip(hit, spec.label, spec.tooltip)
    row.hit = hit

    return finish(row, function()
        box:SetChecked(spec.get and spec.get() and true or false)
    end, function(on)
        box:SetEnabled(on)
        hit:SetEnabled(on)
    end)
end

-- slider ------------------------------------------------------------------------------------------------------------

local function decimalsOf(step)
    local d = 0
    while d < 6 and math.abs(step * 10 ^ d - math.floor(step * 10 ^ d + 0.5)) > 1e-9 do
        d = d + 1
    end
    return d
end

-- The template slider (the one the Settings panel uses). Returns a control { frame, slider, set(v), enable(on) }.
local function templateSlider(row, w, lo, hi, step, changed)
    local host = create("Frame", row, "MinimalSliderWithSteppersTemplate")
    if not host then
        return
    end
    local mixin = MinimalSliderWithSteppersMixin
    local inner = host.Slider
    if not (inner and inner.SetValue and host.Init and host.RegisterCallback and mixin and mixin.Event) then
        kit.Missing("MinimalSliderWithSteppersTemplate")
        host:Hide()
        return
    end
    for _, key in ipairs({ "LeftText", "RightText", "TopText", "MinText", "MaxText" }) do
        if host[key] and host[key].Hide then
            host[key]:Hide() -- our own label and value text sit beside it
        end
    end
    host:SetSize(w, 16)
    host:RegisterCallback(mixin.Event.OnValueChanged, function(_, v)
        changed(v)
    end, host)
    local steps = math.max(1, math.floor((hi - lo) / step + 0.5))
    local ok = pcall(host.Init, host, lo, lo, hi, steps, {})
    if not ok then
        kit.Missing("MinimalSliderWithSteppersTemplate")
        host:Hide()
        return
    end
    return {
        frame = host,
        slider = inner,
        set = function(v)
            inner:SetValue(v)
        end,
        enable = function(on)
            if host.SetEnabled then
                host:SetEnabled(on)
            else
                inner:SetEnabled(on)
            end
        end,
    }
end

local function plainSlider(row, w, lo, hi, step, changed)
    local s = CreateFrame("Slider", nil, row)
    s:SetOrientation("HORIZONTAL")
    s:SetSize(w, 16)
    s:SetMinMaxValues(lo, hi)
    s:SetValueStep(step)
    s:SetObeyStepOnDrag(true)
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    local bg = s:CreateTexture(nil, "BACKGROUND")
    bg:SetColorTexture(0, 0, 0, 0.5)
    bg:SetPoint("LEFT", s, "LEFT", 0, 0)
    bg:SetPoint("RIGHT", s, "RIGHT", 0, 0)
    bg:SetHeight(6)
    s:SetScript("OnValueChanged", function(_, v)
        changed(v)
    end)
    return {
        frame = s,
        slider = s,
        set = function(v)
            s:SetValue(v)
        end,
        enable = function(on)
            s:SetEnabled(on)
        end,
    }
end

function UI.Slider(parent, spec)
    local lo, hi = spec.min or 0, spec.max or 1
    local step = (spec.step and spec.step > 0) and spec.step or nil
    local decimals = step and decimalsOf(step) or 2
    local fmt = spec.format or defaultFormat
    local w = spec.width or SLIDER_W
    local row = newRow(parent, spec, 0, CTRL_X - 8)

    local function snap(v)
        if step then
            v = lo + math.floor((v - lo) / step + 0.5) * step
        end
        v = math.max(lo, math.min(hi, v))
        local m = 10 ^ decimals
        return math.floor(v * m + 0.5) / m
    end

    local value = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    value:SetPoint("LEFT", row, "LEFT", CTRL_X + w + 10, 0)
    value:SetWidth(VALUE_W)
    value:SetJustifyH("LEFT")
    local function show(v)
        local ok, text = pcall(fmt, v)
        value:SetText(ok and text or tostring(v))
    end

    local current, quiet = nil, true -- quiet: our own writes (build, Refresh) never reach spec.set
    local function changed(raw)
        if quiet or type(raw) ~= "number" then
            return
        end
        local v = snap(raw)
        show(v)
        if v == current then
            return
        end
        current = v
        if attempt("slider set", spec.set, v) then
            settle(row)
        else
            row:Refresh()
        end
    end

    local ctl = templateSlider(row, w, lo, hi, step or (hi - lo) / 100, changed)
    row.tier = "template"
    if not ctl then
        ctl, row.tier = plainSlider(row, w, lo, hi, step or (hi - lo) / 100, changed), "plain"
    end
    ctl.frame:SetPoint("LEFT", row, "LEFT", CTRL_X, 0)
    row.control, row.slider, row.value = ctl.frame, ctl.slider, value
    quiet = false
    if spec.tooltip ~= nil then
        for _, part in pairs({ ctl.slider, ctl.frame.Back, ctl.frame.Forward }) do
            attachTip(part, spec.label, spec.tooltip, row.tier == "template")
        end
    end

    return finish(row, function()
        local v = spec.get and spec.get()
        if type(v) ~= "number" then
            return
        end
        v = snap(v)
        current = v
        quiet = true
        local ok, err = pcall(ctl.set, v)
        quiet = false
        if not ok then
            error(err, 0)
        end
        show(v)
    end, ctl.enable)
end

-- button ------------------------------------------------------------------------------------------------------------

local function plainButton(parent)
    local b = CreateFrame("Button", nil, parent)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(b)
    bg:SetColorTexture(0.2, 0.2, 0.2, 0.85)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetAllPoints(b)
    b:SetFontString(fs)
    pcall(b.SetHighlightTexture, b, HILITE, "ADD")
    return b
end

function UI.Button(parent, text, onClick, width)
    local b = create("Button", parent, "UIPanelButtonTemplate") or plainButton(parent)
    b:SetSize(width or 120, 22)
    b:SetText(text or "")
    b:SetScript("OnClick", function(self, ...)
        if type(onClick) == "function" then
            kit.Call("button click", onClick, self, ...)
        end
    end)
    return b
end

-- dropdown ----------------------------------------------------------------------------------------------------------

local function choicesOf(spec)
    local list = spec.choices
    if type(list) == "function" then
        local ok, result = pcall(list)
        if not ok then
            kit.Error("dropdown choices", result)
        end
        list = ok and result or nil
    end
    return type(list) == "table" and list or {}
end

local function indexOf(list, value)
    for i = 1, #list do
        if list[i].value == value then
            return i
        end
    end
end

-- The steppers host around a WowStyle2 dropdown (Kit/Templates.xml, named per addon), else the plain WowStyle1 menu
-- button.
-- Returns the dropdown, its outer frame and the tier; nil when neither works (the caller builds a cycle button).
local STEPPERS_TEMPLATE = kit.id .. "KitDropdownWithSteppersTemplate" -- Templates.xml, written by kit.py sync

local function newMenu(row, spec, setup)
    local w = spec.width or DROPDOWN_W
    local function steppers()
        local host = create("Frame", row, STEPPERS_TEMPLATE)
        if not host then
            return
        end
        local dd = host.Dropdown
        host:SetPoint("LEFT", row, "LEFT", CTRL_X - STEPPER_PAD, 0)
        host:SetSize(w + 2 * STEPPER_ARROW, 26)
        if dd then
            dd:SetWidth(w)
        end
        return dd, host
    end
    local function menu()
        local dd = create("DropdownButton", row, "WowStyle1DropdownTemplate")
        if dd then
            dd:SetPoint("LEFT", row, "LEFT", CTRL_X, 0)
            dd:SetSize(w, 26)
        end
        return dd, dd
    end
    local tiers = {}
    if spec.steppers then
        tiers[#tiers + 1] = { "steppers", STEPPERS_TEMPLATE, steppers }
    end
    tiers[#tiers + 1] = { "menu", "WowStyle1DropdownTemplate", menu }
    for _, tier in ipairs(tiers) do
        local made, dd, host = pcall(tier[3])
        if made and dd and dd.SetupMenu and pcall(dd.SetupMenu, dd, setup) then
            return dd, host, tier[1]
        end
        if made and (dd or host) then
            kit.Missing(tier[2]) -- built but unusable (create() already logged a template that wouldn't build)
        end
        if made and host then
            pcall(host.Hide, host) -- a half-built dropdown must not sit over the next tier
        end
    end
end

function UI.Dropdown(parent, spec)
    local w = spec.width or DROPDOWN_W
    local row = newRow(parent, spec, 0, CTRL_X - 8)
    local function value()
        local ok, v = pcall(spec.get)
        if not ok then
            kit.Error("dropdown get", v)
        end
        return ok and v or nil
    end
    local updateState = function() end -- set below: arrows and cycle text follow the current value

    local function choose(v)
        if attempt("dropdown set", spec.set, v) then
            updateState()
            settle(row)
        else
            row:Refresh()
        end
    end

    local dd, host, tier = newMenu(row, spec, function(_, root)
        local list = choicesOf(spec)
        for i = 1, #list do
            local choice = list[i]
            root:CreateRadio(tostring(choice.text), function()
                return value() == choice.value
            end, function()
                choose(choice.value)
            end, choice.value)
        end
    end)
    row.tier = tier or "cycle"
    local control
    if dd then
        row.dropdown, row.host, control = dd, host, dd
        if tier == "steppers" then
            local function step(delta)
                local list = choicesOf(spec)
                local i = indexOf(list, value())
                local n = i and i + delta or (delta > 0 and 1 or #list)
                if list[n] then -- no wrap: the arrow is disabled at either end
                    choose(list[n].value)
                end
            end
            if host.DecrementButton then
                host.DecrementButton:SetScript("OnClick", function()
                    step(-1)
                end)
            end
            if host.IncrementButton then
                host.IncrementButton:SetScript("OnClick", function()
                    step(1)
                end)
            end
            updateState = function()
                local list = choicesOf(spec)
                local i = indexOf(list, value())
                local on = row.enabled
                if host.DecrementButton then
                    host.DecrementButton:SetEnabled(on and i ~= nil and i > 1)
                end
                if host.IncrementButton then
                    host.IncrementButton:SetEnabled(on and i ~= nil and i < #list)
                end
            end
        end
    else
        -- neither template exists: one button that cycles to the next choice and shows the current text
        local button = UI.Button(row, "", function()
            local list = choicesOf(spec)
            local i = indexOf(list, value())
            local nxt = list[(i or 0) % #list + 1]
            if nxt then
                choose(nxt.value)
            end
        end, w)
        button:SetPoint("LEFT", row, "LEFT", CTRL_X, 0)
        row.dropdown, row.host, control = button, button, button
        updateState = function()
            local list = choicesOf(spec)
            local i = indexOf(list, value())
            button:SetText(i and tostring(list[i].text) or "")
        end
    end
    attachTip(control, spec.label, spec.tooltip, row.tier ~= "cycle")

    return finish(row, function()
        if row.tier ~= "cycle" and dd.GenerateMenu then
            dd:GenerateMenu() -- picks up a changed choices() and the current selection
        end
        updateState()
    end, function(on)
        control:SetEnabled(on)
        updateState()
    end)
end

-- reset icon --------------------------------------------------------------------------------------------------------

function UI.ResetIcon(row, spec)
    local btn = CreateFrame("Button", nil, row)
    btn:SetSize(20, 20)
    btn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    local atlas
    for _, name in ipairs(RESET_ATLAS) do
        if hasAtlas(name) then
            atlas = name
            break
        end
    end
    if atlas then
        local tex = btn:CreateTexture(nil, "ARTWORK")
        tex:SetAllPoints(btn)
        tex:SetAtlas(atlas)
        pcall(btn.SetHighlightTexture, btn, HILITE, "ADD")
    else
        kit.Missing(RESET_ATLAS[1])
        local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        fs:SetAllPoints(btn)
        btn:SetFontString(fs)
        btn:SetText("x")
    end
    btn.atlas = atlas
    btn:SetAlpha(0.75)
    btn:SetScript("OnEnter", function(self)
        self:SetAlpha(1)
        UI.Tooltip(self, "Reset to default", tipLines(spec.tooltip))
    end)
    btn:SetScript("OnLeave", function(self)
        self:SetAlpha(0.75)
        UI.HideTooltip()
    end)
    btn:SetScript("OnClick", function()
        UI.HideTooltip()
        attempt("reset", spec.reset)
        row:Refresh()
    end)
    local function update()
        local ok, isDefault = pcall(spec.isDefault)
        if not ok then
            kit.Error("reset isDefault", isDefault)
            isDefault = true
        end
        btn:SetShown(not isDefault)
    end
    btn:Hide()
    row.hooks[#row.hooks + 1] = update
    row.resetButton = btn
    kit.Call("ui row", update)
    return btn
end

-- text --------------------------------------------------------------------------------------------------------------

function UI.Heading(parent, text)
    local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetJustifyH("LEFT")
    fs:SetText(text or "")
    return fs
end

function UI.Note(parent, text, width)
    local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    fs:SetTextColor(GREY[1], GREY[2], GREY[3])
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    if width then
        fs:SetWidth(width)
    end
    fs:SetText(text or "")
    return fs
end

-- layout ------------------------------------------------------------------------------------------------------------

local Stack = {}
Stack.__index = Stack

function UI.Stack(parent, x, y, pitch)
    return setmetatable({ parent = parent, x = x or 0, y = y or 0, pitch = pitch or 30, used = 0, rows = {} }, Stack)
end

-- Anchors the row at TOPLEFT under the previous ones; `height` is the space it takes (default: the pitch).
function Stack:Add(row, height)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", self.parent, "TOPLEFT", self.x, -(self.y + self.used))
    self.used = self.used + (height or self.pitch)
    self.rows[#self.rows + 1] = row
    return row
end

function Stack:Refresh()
    for _, row in ipairs(self.rows) do
        if type(row.Refresh) == "function" then
            kit.Call("ui refresh", row.Refresh, row)
        end
    end
end

function Stack:Height()
    return self.used
end

-- progress bar ------------------------------------------------------------------------------------------------------

local function atlasOrMissing(name)
    if hasAtlas(name) then
        return name
    end
    kit.Missing(name)
end

-- The cast bar's atlases on a StatusBar. SetValue takes a secret: never read the bar's geometry afterwards.
function UI.ProgressBar(parent, width, height)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar:SetSize(width or 200, height or 11)
    local bg = bar:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(bar)
    local back, fill, edge = atlasOrMissing(CAST.bg), atlasOrMissing(CAST.fill), atlasOrMissing(CAST.edge)
    if back then
        bg:SetAtlas(back)
    else
        bg:SetColorTexture(0, 0, 0, 0.6)
    end
    if fill then
        bar:SetStatusBarTexture(fill)
        bar:SetStatusBarColor(1, 1, 1)
    else
        bar:SetStatusBarTexture(WHITE)
        bar:SetStatusBarColor(1, 0.82, 0)
    end
    bar.background = bg
    if edge then
        local t = bar:CreateTexture(nil, "OVERLAY")
        t:SetAtlas(edge)
        t:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 2)
        t:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -2)
        return bar
    end
    -- a one-unit bronze edge just outside the bar
    local sides = {
        { "BOTTOMLEFT", "TOPLEFT", "BOTTOMRIGHT", "TOPRIGHT", true },
        { "TOPLEFT", "BOTTOMLEFT", "TOPRIGHT", "BOTTOMRIGHT", true },
        { "TOPRIGHT", "TOPLEFT", "BOTTOMRIGHT", "BOTTOMLEFT", false },
        { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT", false },
    }
    for _, s in ipairs(sides) do
        local t = bar:CreateTexture(nil, "OVERLAY")
        t:SetColorTexture(0.6, 0.5, 0.32, 1)
        t:SetPoint(s[1], bar, s[2], 0, 0)
        t:SetPoint(s[3], bar, s[4], 0, 0)
        if s[5] then
            t:SetHeight(1)
        else
            t:SetWidth(1)
        end
    end
    return bar
end

-- floating panel ----------------------------------------------------------------------------------------------------

function UI.FloatingPanel(name, width, height)
    local f, tier
    local ok, made = pcall(CreateFrame, "Frame", name, UIParent, "TooltipBackdropTemplate")
    if ok and made then
        f, tier = made, "tooltip"
    else
        kit.Missing("TooltipBackdropTemplate")
        ok, made = pcall(CreateFrame, "Frame", name, UIParent, "BackdropTemplate")
        if ok and made then
            f, tier = made, "backdrop"
            f:SetBackdrop({
                bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                edgeSize = 16,
                insets = { left = 4, right = 4, top = 4, bottom = 4 },
            })
            f:SetBackdropColor(0, 0, 0, 0.9)
            f:SetBackdropBorderColor(0.6, 0.5, 0.32, 1)
        else
            kit.Missing("BackdropTemplate")
            f, tier = CreateFrame("Frame", name, UIParent), "plain"
            local bg = f:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints(f)
            bg:SetColorTexture(0, 0, 0, 0.85)
        end
    end
    f:Hide() -- new frames start shown
    f.tier = tier
    f:SetSize(width or 200, height or 100)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    return f
end

-- settings ----------------------------------------------------------------------------------------------------------

local pending = false

local function categoryId(cat)
    if cat.GetID then
        return cat:GetID()
    end
    return cat.ID
end

function UI.RegisterSettings(frame, name)
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
        kit.Missing("Settings")
        return nil
    end
    local ok, cat = pcall(Settings.RegisterCanvasLayoutCategory, frame, name)
    if ok and cat and pcall(Settings.RegisterAddOnCategory, cat) then
        UI.category, UI.canvas = cat, frame
        return cat
    end
    kit.Missing("Settings")
    return nil
end

local function openNow()
    local cat = UI.category
    if not cat then
        return false
    end
    local id = categoryId(cat)
    local ok = false
    -- Settings.OpenToCategory runs gamepad focus code on the addon's call path (blocked-action errors on Forever)
    if
        type(securecallfunction) == "function"
        and C_SettingsUtil
        and type(C_SettingsUtil.OpenSettingsPanel) == "function"
    then
        ok = pcall(securecallfunction, C_SettingsUtil.OpenSettingsPanel, id)
    end
    if not ok and Settings and Settings.OpenToCategory then
        ok = pcall(Settings.OpenToCategory, id)
    end
    if not ok then
        kit.Print("couldn't open the settings panel; try Esc > Options > AddOns")
    end
    return ok
end

-- In combat opening the panel taints: say so once, then open when combat ends.
function UI.OpenSettings()
    if not UI.category then
        return false
    end
    if InCombatLockdown and InCombatLockdown() then
        if not pending then
            pending = true
            kit.Print("the settings open when combat ends")
            kit.AfterCombat(function()
                pending = false
                openNow()
            end)
        end
        return false
    end
    return openNow()
end

-- Close(true) skips the transition back to the opening panel, which would go on to ToggleGameMenu and its protected
-- calls. Refused in combat (it taints).
function UI.CloseSettings()
    if not (SettingsPanel and SettingsPanel:IsShown()) then
        return false
    end
    if InCombatLockdown and InCombatLockdown() then
        kit.Print("can't close the settings in combat")
        return false
    end
    return pcall(SettingsPanel.Close, SettingsPanel, true)
end

-- True while the Settings window shows our own canvas.
local function isOpen()
    local canvas = UI.canvas
    return SettingsPanel ~= nil and SettingsPanel:IsShown() and canvas ~= nil and canvas:IsShown()
end

function UI.ToggleSettings()
    if isOpen() then
        return UI.CloseSettings()
    end
    return UI.OpenSettings()
end
