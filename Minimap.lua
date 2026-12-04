-- SPDX-License-Identifier: GPL-3.0-or-later
-- Minimap button (left-click: options, right-click: test all; drag to move) and
-- the addon compartment entry.
local _, ns = ...

local b

local function position()
    local a = math.rad(ns.db.minimapAngle or 200)
    local r = Minimap:GetWidth() / 2 + 8
    b:ClearAllPoints()
    b:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function dragUpdate(self)
    if not IsMouseButtonDown("LeftButton") then -- the button-up got lost: never stick to the cursor
        self:UnlockHighlight()
        self:SetScript("OnUpdate", nil)
        return
    end
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    ns.db.minimapAngle = math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360
    position()
end

local function build()
    b = CreateFrame("Button", "DynamicDamageMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(Minimap:GetFrameLevel() + 8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    -- Same geometry as LibDBIcon on compartment-era clients (what XPOrbs uses):
    -- dark disc, centred 18px icon, gold ring on top. No SetMask; it mangled the icon.
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetSize(24, 24)
    bg:SetPoint("CENTER")
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture("Interface\\Icons\\Spell_Nature_ElementalPrecision_1")
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER")
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(50, 50)
    border:SetPoint("TOPLEFT")

    b:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            ns.Test("all")
        else
            ns.ToggleOptions()
        end
    end)
    b:SetScript("OnDragStart", function(self)
        self:LockHighlight()
        self:SetScript("OnUpdate", dragUpdate)
    end)
    b:SetScript("OnDragStop", function(self)
        self:UnlockHighlight()
        self:SetScript("OnUpdate", nil)
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Dynamic Damage")
        GameTooltip:AddLine("|cffffffffLeft-click|r options", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("|cffffffffRight-click|r test every damage type", 0.8, 0.8, 0.8)
        GameTooltip:AddLine("|cffffffffDrag|r to move", 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    position()
end

function ns.UpdateMinimapButton()
    if not Minimap then
        return
    end
    if ns.db.minimap then
        if not b then
            build()
        end
        b:Show()
    elseif b then
        b:Hide()
    end
end

table.insert(ns.onLogin, ns.UpdateMinimapButton)

-- Addon compartment (the addons dropdown by the minimap), named in the .toc.
function DynamicDamage_OnAddonCompartmentClick()
    ns.ToggleOptions()
end
