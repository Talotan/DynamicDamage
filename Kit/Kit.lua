-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Kit.lua. Vendored by `kit.py sync`; edit it in the kit repo, never in the addon.
-- Loads first (the .toc lists Kit\Kit.lua before every other Kit file). Creates ns.kit; writes no globals.
local ADDON, ns = ...

local kit = ns.kit or {}
ns.kit = kit

kit.VERSION = "0.1.0" -- the kit's version; the addon's version lives only in its .toc
kit.addon = ADDON
kit.id = (string.gsub(ADDON, "[^%w_]", "")) -- identifier-safe name for globals: NoDots-Custom -> NoDotsCustom
kit.GOLD = "ffd100"

local function meta(field)
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        local ok, value = pcall(C_AddOns.GetAddOnMetadata, ADDON, field)
        if ok then
            return value
        end
    end
end

kit.title = meta("Title") or ADDON

-- The addon's version, read from the .toc.
function kit.Version()
    return meta("Version") or "?"
end

-- Chat with the shared gold prefix: "|cffffd100Title|r: text".
function kit.Print(text)
    local line = "|cff" .. kit.GOLD .. kit.title .. "|r: " .. tostring(text)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(line)
    else
        print(line)
    end
end
