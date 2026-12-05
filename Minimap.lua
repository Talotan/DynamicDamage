-- SPDX-License-Identifier: GPL-3.0-or-later
-- The minimap button and the addon compartment entry (kit.InitMinimap: LibDataBroker + LibDBIcon from Libs/).
-- Left-click opens or closes the options, right-click tests every damage type, Shift + right-click hides the button
-- (`/dd minimap on` or the options bring it back); LibDBIcon drags it round the minimap. Without the libraries the
-- compartment entry still works.
local ADDON, ns = ...
local kit = ns.kit

-- the borderless swirl (tools/make_icon.py): LibDBIcon's round ring trims its corners and is its frame
local ICON = "Interface\\AddOns\\" .. ADDON .. "\\media\\icon"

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
