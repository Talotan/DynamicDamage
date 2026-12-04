-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Status.lua. `/name status`: a report in a read-only box that opens with everything selected, so a
-- player presses Ctrl+C and pastes it into a bug report (ButtonFrameTemplate + ScrollingEditBoxTemplate via
-- Window.lua). A client missing the templates gets the report in chat.
--
--   kit.AddStatus(function() return { "Orbs on screen: 3", "Pool: 12/64" } end)   -- providers, in order
--   kit.ShowStatus()
--
-- Built-in lines: addon + version + kit version, client build, errors (always on), debug state and, while debug is
-- on, the last log lines. Every provider runs under pcall; a broken one adds a line saying so.
-- The window is named <kit.id>StatusFrame (a global, for Esc): list it in the addon's .luacheckrc globals.
local ADDON, ns = ...
local kit = ns.kit

local providers = {}
local LOG_TAIL = 30
local HINT = "The report is selected: press Ctrl+C to copy it, then paste it into your bug report."

function kit.AddStatus(fn)
    providers[#providers + 1] = fn
end

function kit.StatusLines()
    local lines = {}
    local function add(v)
        if type(v) == "table" then
            for _, l in ipairs(v) do
                lines[#lines + 1] = (issecretvalue and issecretvalue(l)) and "<secret>" or tostring(l)
            end
        elseif v ~= nil then
            lines[#lines + 1] = (issecretvalue and issecretvalue(v)) and "<secret>" or tostring(v)
        end
    end
    local version, build = "?", "?"
    if GetBuildInfo then
        local b, n = GetBuildInfo()
        version, build = tostring(b), tostring(n)
    end
    add(string.format("%s %s (kit %s), client %s (%s)", kit.title, kit.Version(), kit.VERSION, version, build))
    for i, fn in ipairs(providers) do
        local ok, out = pcall(fn)
        if ok then
            add(out)
        else
            add("status provider " .. i .. " failed: " .. tostring(out))
        end
    end
    add(kit.ErrorSummary())
    if kit.missingCount then
        add("Missing client templates/atlases: " .. kit.missingCount .. " (see the debug log)")
    end
    add("Debug log: " .. (kit.DebugOn() and "on" or "off"))
    if kit.DebugOn() then
        local log = kit.LogLines()
        for i = math.max(1, #log - LOG_TAIL + 1), #log do
            add("  " .. log[i])
        end
    end
    return lines
end

local frame, scroll, failed
local current = ""

local function build()
    local f =
        kit.NewWindow({ name = kit.id .. "StatusFrame", title = kit.title .. " status", width = 560, height = 460 })
    local made, box = pcall(CreateFrame, "Frame", nil, f, "ScrollingEditBoxTemplate")
    local edit = made and box.GetEditBox and box:GetEditBox()
    if not (edit and box.SetText) then
        kit.Missing("ScrollingEditBoxTemplate")
        error("no usable text box")
    end
    local inset, pad, hintH = f.content, 8, 38
    local rightGap = pad
    if ScrollUtil and ScrollUtil.RegisterScrollBoxWithScrollBar and box.GetScrollBox then
        local madeBar, bar = pcall(CreateFrame, "EventFrame", nil, f, "MinimalScrollBar")
        if madeBar and bar then
            bar:SetPoint("TOPRIGHT", inset, "TOPRIGHT", -pad / 2, -pad)
            bar:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -pad / 2, pad + hintH)
            if pcall(ScrollUtil.RegisterScrollBoxWithScrollBar, box:GetScrollBox(), bar) then
                rightGap = pad + 14
            else
                bar:Hide()
            end
        else
            kit.Missing("MinimalScrollBar")
        end
    end
    box:SetPoint("TOPLEFT", inset, "TOPLEFT", pad, -pad)
    box:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -rightGap, pad + hintH)
    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hint:SetPoint("BOTTOMLEFT", inset, "BOTTOMLEFT", pad + 2, pad)
    hint:SetWidth(560 - 4 * pad - 8)
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(true)
    hint:SetTextColor(0.7, 0.7, 0.7)
    hint:SetText(HINT)
    -- read-only: typing or pasting puts the report straight back, selected
    edit:HookScript("OnTextChanged", function(_, userInput)
        if userInput then
            box:SetText(current)
            edit:HighlightText()
        end
    end)
    edit:HookScript("OnEditFocusGained", function()
        edit:HighlightText()
    end)
    frame, scroll = f, box
end

local function toChat(lines)
    for _, l in ipairs(lines) do
        kit.Print(l)
    end
end

function kit.ShowStatus()
    local lines = kit.StatusLines()
    if not frame and not failed then
        local ok, err = pcall(build)
        if not ok then
            failed = true
            kit.Log("STATUS_WINDOW_ERR msg=%s", tostring(err))
        end
    end
    if not frame then
        toChat(lines)
        return false
    end
    current = table.concat(lines, "\n")
    scroll:SetText(current)
    frame:Show()
    -- select a frame later: the box lays its text out first
    C_Timer.After(0, function()
        if frame:IsShown() then
            local edit = scroll:GetEditBox()
            edit:SetFocus()
            edit:HighlightText(0, #current)
        end
    end)
    return true
end

function kit.HideStatus()
    if frame then
        frame:Hide()
    end
end

function kit.StatusFrame()
    return frame
end
