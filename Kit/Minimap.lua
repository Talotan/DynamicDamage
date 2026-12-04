-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Minimap.lua. The minimap button (LibDataBroker + LibDBIcon, vendored unmodified in Libs/) and the
-- addon compartment entry (wired from the .toc). Both share one click handler and one tooltip.
--
--   .toc:  ## AddonCompartmentFunc: <Id>_OnAddonCompartmentClick
--          ## AddonCompartmentFuncOnEnter: <Id>_OnAddonCompartmentEnter
--          ## AddonCompartmentFuncOnLeave: <Id>_OnAddonCompartmentLeave
--   (these three globals are written by this file at load: list them in the addon's .luacheckrc globals)
--
--   kit.InitMinimap({                       -- after kit.InitDB
--       icon = "Interface\\AddOns\\XPOrbs\\media\\icon",
--       dbKey = "minimap",                  -- kit.db[dbKey] holds LibDBIcon's state ({ hide = false, ... });
--                                           -- list it in the DB spec's keep so Reset all leaves it alone
--       left = function() ... end,          -- left-click (default: kit.UI.ToggleSettings, else /name)
--       leftHint = "<Left-click: open>",    -- optional: the left-click hint (default "<Left-click: options>")
--       right = function() ... end,         -- optional right-click
--       state = function() return "orbs on" end,   -- optional first tooltip line
--       hints = { "<Right-click: turn orbs on/off>" },  -- extra hints (left-click and hide hints are added)
--       button = false,                     -- compartment only, no minimap button (tier 1: no Libs/)
--   })
--
-- Shift + right-click hides the button (the hide toggle every published addon needs); `/name minimap on|off`
-- and kit.SetMinimapShown bring it back. Without the libraries the compartment still works.
local ADDON, ns = ...
local kit = ns.kit

local spec
local ldbi, dataObject
local registered = false
kit.minimapError = nil

local function fail(err)
    if not kit.minimapError then
        kit.minimapError = tostring(err)
        kit.Log("MINIMAP_ERR msg=%s", kit.minimapError)
    end
end

local function store()
    local db = kit.db
    local key = spec and spec.dbKey or "minimap"
    if db and type(db[key]) ~= "table" then
        db[key] = { hide = false }
    end
    return db and db[key] or { hide = false }
end

local function slashName()
    local s = kit.slashSpec
    return s and s.commands and s.commands[1] or ("/" .. ADDON:lower())
end

local function applyVisibility()
    if not (registered and ldbi) then
        return
    end
    local ok, err = pcall(store().hide and ldbi.Hide or ldbi.Show, ldbi, ADDON)
    if not ok then
        fail(err)
    end
end

function kit.SetMinimapShown(shown)
    store().hide = not shown
    applyVisibility()
end

function kit.MinimapShown()
    return not store().hide
end

local function leftClick()
    if spec and spec.left then
        spec.left()
    elseif kit.UI and kit.UI.ToggleSettings then
        kit.UI.ToggleSettings()
    elseif kit.RunCommand then
        kit.RunCommand("")
    end
end

local function click(button)
    if button == "RightButton" and IsShiftKeyDown and IsShiftKeyDown() then
        kit.SetMinimapShown(false)
        kit.Print("minimap button hidden. Bring it back with " .. slashName() .. " minimap on.")
    elseif button == "RightButton" then
        if spec and spec.right then
            spec.right()
        end
    else
        leftClick()
    end
end

local GREY = 0.7
local GREEN = { 0.1, 1, 0.1 }

local function fillTooltip(tt)
    tt:SetText(kit.title, 1, 1, 1)
    if spec and spec.state then
        local ok, line = pcall(spec.state)
        if ok and line then
            tt:AddLine(line, GREY, GREY, GREY)
        end
    end
    tt:AddLine(spec and spec.leftHint or "<Left-click: options>", GREEN[1], GREEN[2], GREEN[3])
    for _, hint in ipairs(spec and spec.hints or {}) do
        tt:AddLine(hint, GREEN[1], GREEN[2], GREEN[3])
    end
    if registered then
        tt:AddLine("<Shift + right-click: hide this button>", GREEN[1], GREEN[2], GREEN[3])
    end
end

local function register()
    if type(LibStub) ~= "function" and type(LibStub) ~= "table" then
        error("LibStub is missing", 0)
    end
    local ldb = LibStub("LibDataBroker-1.1", true)
    ldbi = LibStub("LibDBIcon-1.0", true)
    if not (ldb and ldbi) then
        error("LibDataBroker-1.1 or LibDBIcon-1.0 is missing", 0)
    end
    dataObject = ldb:NewDataObject(ADDON, {
        type = "launcher",
        icon = spec.icon,
        label = kit.title,
        text = kit.title,
        OnClick = function(_, button)
            kit.Call("minimap click", click, button)
        end,
        OnTooltipShow = function(tt)
            kit.Call("minimap tooltip", fillTooltip, tt)
        end,
    })
    if not dataObject then
        error("LibDataBroker refused the data object", 0)
    end
    ldbi:Register(ADDON, dataObject, store())
    registered = true
end

function kit.InitMinimap(s)
    spec = s
    if s.button == false then
        if kit.AddStatus then
            kit.AddStatus(function()
                return "Minimap button: none (addon compartment only)"
            end)
        end
        return
    end
    local ok, err = pcall(register)
    if not ok then
        ldbi = nil
        fail(err)
    end
    if kit.AddCommand then
        kit.AddCommand("minimap", "on|off: show or hide the minimap button", function(arg)
            arg = string.lower(arg or "")
            if arg == "on" or arg == "off" then
                kit.SetMinimapShown(arg == "on")
            end
            local note = kit.minimapError and " (button unavailable: " .. kit.minimapError .. ")" or ""
            kit.Print("minimap button " .. (kit.MinimapShown() and "shown" or "hidden") .. note .. ".")
        end)
    end
    if kit.AddStatus then
        kit.AddStatus(function()
            if kit.minimapError then
                return "Minimap button: unavailable (" .. kit.minimapError .. ")"
            end
            return "Minimap button: " .. (kit.MinimapShown() and "shown" or "hidden")
        end)
    end
end

-- Change the button's icon (e.g. a grey one while the addon is off).
function kit.SetMinimapIcon(path)
    if dataObject and dataObject.icon ~= path then
        dataObject.icon = path
    end
end

-- After a reset or a profile switch that replaced kit.db's minimap table.
function kit.RefreshMinimap()
    if registered and ldbi and ldbi.Refresh then
        local ok, err = pcall(ldbi.Refresh, ldbi, ADDON, store())
        if not ok then
            fail(err)
        end
    end
    applyVisibility()
end

-- Addon compartment (no library needed). Globals named <kit.id>_..., as the .toc declares them.
-- luacheck: push ignore 122
_G[kit.id .. "_OnAddonCompartmentClick"] = function(_, button)
    kit.Call("compartment click", click, button)
end
_G[kit.id .. "_OnAddonCompartmentEnter"] = function(_, menuButton)
    GameTooltip:SetOwner(menuButton, "ANCHOR_LEFT")
    kit.Call("compartment tooltip", fillTooltip, GameTooltip)
    GameTooltip:Show()
end
_G[kit.id .. "_OnAddonCompartmentLeave"] = function()
    GameTooltip:Hide()
end
-- luacheck: pop
