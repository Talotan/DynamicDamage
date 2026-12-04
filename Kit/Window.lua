-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Window.lua. The tool-window scaffold every kit window uses (options, status):
--   ButtonFrameTemplate (fallbacks: BasicFrameTemplateWithInset, then a TooltipBackdropTemplate panel), created
--   hidden, DIALOG strata + toplevel, clamped, dragged by the title strip only, Esc closes it (UISpecialFrames),
--   and its X has its own OnClick that just hides it (the stock one calls HideUIPanel, refused in combat).
--
--   local w = kit.NewWindow({ name = "XPOrbsOptions", title = "XP Orbs", width = 480, height = 520,
--                             posKey = "optionsPos" })   -- optional: saved in kit.db[posKey], kept by Reset all
--   w.content   -- the inset (or the frame) to build into
local ADDON, ns = ...
local kit = ns.kit

local TITLE_H, CLOSE_W = 24, 26

local function make(name, template)
    local ok, f = pcall(CreateFrame, "Frame", name, UIParent, template)
    if ok then
        return f
    end
    kit.Missing(template)
end

local function addSpecial(name)
    if type(UISpecialFrames) ~= "table" then
        return
    end
    for _, n in ipairs(UISpecialFrames) do
        if n == name then
            return
        end
    end
    table.insert(UISpecialFrames, name)
end

local function savePos(f, key)
    if not (key and kit.db) then
        return
    end
    local point, _, relPoint, x, y = f:GetPoint(1)
    if point then
        kit.db[key] = { point, relPoint, math.floor(x + 0.5), math.floor(y + 0.5) }
    end
end

local function restorePos(f, key)
    local p = key and kit.db and kit.db[key]
    f:ClearAllPoints()
    if type(p) == "table" and type(p[1]) == "string" and type(p[3]) == "number" and type(p[4]) == "number" then
        local ok = pcall(f.SetPoint, f, p[1], UIParent, p[2] or p[1], p[3], p[4])
        if ok then
            return
        end
        f:ClearAllPoints()
    end
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
end

function kit.NewWindow(spec)
    local name = spec.name
    local f = make(name, "ButtonFrameTemplate")
    local kind = "button"
    if not f then
        f, kind = make(name, "BasicFrameTemplateWithInset"), "basic"
    end
    if not f then
        f, kind = make(name, "TooltipBackdropTemplate") or CreateFrame("Frame", name, UIParent), "plain"
    end
    f:Hide() -- new frames start shown; a half-built window must never be left showing
    f:SetSize(spec.width or 400, spec.height or 300)
    f:SetFrameStrata(spec.strata or "DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    pcall(f.SetClampedToScreen, f, true)
    if kind == "button" then
        for _, fn in ipairs({ ButtonFrameTemplate_HidePortrait, ButtonFrameTemplate_HideButtonBar }) do
            pcall(fn, f)
        end
        if spec.attic ~= false then
            pcall(ButtonFrameTemplate_HideAttic, f)
        end
    end
    if f.SetTitle then
        f:SetTitle(spec.title or kit.title)
    elseif f.TitleText then
        f.TitleText:SetText(spec.title or kit.title)
    else
        local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        t:SetPoint("TOP", f, "TOP", 0, -6)
        t:SetText(spec.title or kit.title)
        f.TitleText = t
    end

    if not f.CloseButton then
        local ok, b = pcall(CreateFrame, "Button", nil, f, "UIPanelCloseButton")
        f.CloseButton = ok and b or nil
        if f.CloseButton then
            f.CloseButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
        end
    end
    if f.CloseButton then
        f.CloseButton:SetScript("OnClick", function()
            f:Hide()
        end)
    end

    local bar = CreateFrame("Frame", nil, f)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -CLOSE_W, 0)
    bar:SetHeight(TITLE_H)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function()
        f:StartMoving()
    end)
    bar:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        savePos(f, spec.posKey)
    end)
    f.dragBar = bar

    restorePos(f, spec.posKey)
    f.content = f.Inset or f
    if name then
        addSpecial(name)
    end
    return f
end
