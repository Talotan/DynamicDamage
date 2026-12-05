-- SPDX-License-Identifier: GPL-3.0-or-later
-- The minimap button and the addon compartment entry (kit.InitMinimap: LibDataBroker + LibDBIcon from Libs/).
-- Left-click opens or closes the options, right-click tests every damage type, Shift + right-click hides the button
-- (`/dd minimap on` or the options bring it back); LibDBIcon drags it round the minimap. Without the libraries the
-- compartment entry still works.
local ADDON, ns = ...
local kit = ns.kit

-- the icon is a placeholder from the client until our own is picked
local ICON = "InterfaceIconsSpell_Nature_ElementalPrecision_1"

kit.OnLoad(function()
    kit.InitMinimap({
        icon = ICON,
        left = function()
            ns.ToggleOptions()
        end,
        leftHint = "<Left-click: options>",
        right = function()
            ns.Test("all")
        end,
        hints = { "<Right-click: test every damage type>" },
    })
end)
