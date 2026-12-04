-- SPDX-License-Identifier: GPL-3.0-or-later
-- Hide combat glow (option): the player frame's own red glows, so Dynamic Damage's effects are the only thing that
-- lights the frame in a fight. Two of Blizzard's textures:
--   StatusTexture  the pulsing glow round the portrait and name: red in combat, gold while resting. Only the red one
--                  is hidden; resting keeps its gold glow.
--   FrameFlash     the threat glow round the whole frame (yellow to red when a mob is on you)
-- Blizzard shows them with :Show() (PlayerFrame_UpdateStatus, UnitFrame_UpdateThreatIndicator), so a hook hides
-- them right after, the way EasyFrames' "status texture" and "attack background" toggles do. Nothing is replaced or
-- re-scripted: turned off, Blizzard's next update shows them again (the combat glow at once).
local _, ns = ...

local hooked = {}

local function glows()
    local f = PlayerFrame
    if not f then
        return
    end
    local content = f.PlayerFrameContent
    local main = type(content) == "table" and content.PlayerFrameContentMain
    local status = type(main) == "table" and main.StatusTexture
    local container = f.PlayerFrameContainer
    local flash = type(container) == "table" and container.FrameFlash
    return type(status) == "table" and status.Hide and status or nil,
        type(flash) == "table" and flash.Hide and flash or nil
end

-- the status glow is red (combat) rather than gold (resting); Blizzard sets PlayerFrame.inCombat before showing it
local function inCombat()
    return PlayerFrame and PlayerFrame.inCombat and true or false
end

local function hideStatus(t)
    if ns.db and ns.db.hideCombatGlow and inCombat() then
        t:Hide()
    end
end
local function hideFlash(t)
    if ns.db and ns.db.hideCombatGlow then
        t:Hide()
    end
end

function ns.UpdateCombatGlow()
    local status, flash = glows()
    if hooksecurefunc then
        if status and not hooked[status] then
            hooked[status] = true
            hooksecurefunc(status, "Show", hideStatus)
        end
        if flash and not hooked[flash] then
            hooked[flash] = true
            hooksecurefunc(flash, "Show", hideFlash)
        end
    end
    if ns.db.hideCombatGlow then
        if status and status:IsShown() then
            hideStatus(status)
        end
        if flash and flash:IsShown() then
            flash:Hide()
        end
    elseif status and inCombat() and not status:IsShown() then
        status:Show() -- back at once (Blizzard already tinted it red); the threat glow returns on its next update
    end
end

table.insert(ns.onLogin, ns.UpdateCombatGlow)
