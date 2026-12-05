-- SPDX-License-Identifier: GPL-3.0-or-later
-- Development only, left out of the packaged addon (TOC do-not-package, .pkgmeta ignore). /dd probe [label] records
-- what the player and target frames of whatever unit-frame addon is running look like, into DynamicDamageDB.probe;
-- /reload writes that to disk. It only reads: no hooks, scripts or fields on other frames, and no names or text.
-- Also /dd geo and /dd layers: what the fit measured and where everything sits (players get both in /dd status).
local _, ns = ...
local kit = ns.kit
local fx = ns.fx

kit.AddCommand("geo", "which frame look and what was measured (dev)", function()
    ns.resolve()
    kit.Print(fx.describeGeo())
end)
kit.AddCommand("layers", "the frame's and our effects' strata and levels (dev)", function()
    ns.resolve()
    kit.Print(fx.describeLayers())
end)
local secret = fx.secret

local PLAYER = {
    "PlayerFrame",
    "EllesmereUIUnitFrames_Player",
    "FlareUI_UF_Player",
    "DaylightUIFrame_player",
    "DaylightUIPortrait_player",
    "EQOLUFPlayerFrame",
    "EQOLUFPlayerHealth",
    "EQOLUFPlayerPower",
}
local TARGET = {
    "TargetFrame",
    "EllesmereUIUnitFrames_Target",
    "FlareUI_UF_Target",
    "DaylightUIFrame_target",
    "DaylightUIPortrait_target",
    "EQOLUFTargetFrame",
    "EQOLUFTargetHealth",
    "EQOLUFTargetPower",
}
-- the keys the frames we know keep their pieces under; only those that exist are listed
local PARTS = {
    "portrait",
    "portrait.icon",
    "portrait.ring",
    "portrait.model",
    "Portrait",
    "Portrait.backdrop",
    "Portrait.Tex",
    "healthbar",
    "Health",
    "health",
    "manabar",
    "Power",
    "power",
    "RingFrame",
    "PlateFrame",
    "ShiftMana",
    "_visWrap",
    "EasyFrames.healthbar",
    "EasyFrames.manabar",
    "PlayerFrameContainer.PlayerPortrait",
    "PlayerFrameContainer.FrameTexture",
    "TargetFrameContainer.Portrait",
    "TargetFrameContainer.FrameTexture",
    "TargetFrameContainer.BossPortraitFrameTexture",
    "TargetFrameContent.TargetFrameContentMain.HealthBarsContainer",
    "TargetFrameContent.TargetFrameContentMain.HealthBarsContainer.HealthBar",
    "TargetFrameContent.TargetFrameContentMain.ManaBar",
}
-- pieces whose own textures show the shape (ring art, masks)
local ART = {
    portrait = true,
    Portrait = true,
    ["Portrait.backdrop"] = true,
    RingFrame = true,
    PlateFrame = true,
    ["portrait.ring"] = true,
}
local MAX_LINES = 600

local function show(v)
    if secret(v) then
        return "secret"
    end
    if type(v) == "number" then
        return (string.format("%.3f", v):gsub("%.?0+$", ""))
    end
    return tostring(v)
end

-- o:method(...) when it has one: its first return, "-" without the method, "error" if it raises
local function get(o, method, ...)
    local ok, v = pcall(function(...)
        local fn = o[method]
        if type(fn) ~= "function" then
            return "-"
        end
        return (fn(o, ...))
    end, ...)
    if not ok then
        return "error"
    end
    return v
end

local function number(v)
    if not secret(v) and type(v) == "number" then
        return v
    end
end

local function at(o, path)
    for key in path:gmatch("[^.]+") do
        if type(o) ~= "table" then
            return nil
        end
        o = o[key]
    end
    return o
end

local function isRegion(o)
    return type(o) == "table" and type(o.GetObjectType) == "function"
end

local function forbidden(o)
    return get(o, "IsForbidden") == true
end

local function scaleOf(o)
    local s = number(get(o, "GetEffectiveScale"))
    if s then
        return s
    end
    local p = get(o, "GetParent") -- a texture has its frame's scale
    return isRegion(p) and number(get(p, "GetEffectiveScale")) or nil
end

-- left, top, width, height in UIParent units; from `origin`'s top-left (y down) when given
local function rect(o, origin)
    local l, r, t, b = get(o, "GetLeft"), get(o, "GetRight"), get(o, "GetTop"), get(o, "GetBottom")
    if secret(l) or secret(r) or secret(t) or secret(b) then
        return "secret"
    end
    if not (number(l) and number(r) and number(t) and number(b)) then
        return "unlaid"
    end
    local ui, s = number(get(UIParent, "GetEffectiveScale")), scaleOf(o)
    if not (ui and ui > 0 and s) then
        return "no-scale"
    end
    local k = s / ui
    local x, y = l * k, t * k
    if origin then
        x, y = x - origin.x, origin.y - y
    end
    return string.format("%.1f,%.1f,%.1fx%.1f", x, y, (r - l) * k, (t - b) * k), { x = l * k, y = t * k }
end

local function art(o)
    local out = {}
    local atlas, file = get(o, "GetAtlas"), get(o, "GetTexture")
    if secret(atlas) or (atlas and atlas ~= "-") then
        out[#out + 1] = "atlas=" .. show(atlas)
    end
    if secret(file) or (file and file ~= "-") then
        out[#out + 1] = "file=" .. show(file)
    end
    local n = number(get(o, "GetNumMaskTextures")) or 0
    for i = 1, n do
        local m = get(o, "GetMaskTexture", i)
        if isRegion(m) then
            out[#out + 1] = "mask=" .. show(get(m, "GetAtlas")) .. "|" .. show(get(m, "GetTexture"))
        end
    end
    return table.concat(out, " ")
end

local function describe(add, label, o, origin)
    if not isRegion(o) then
        return add(label .. " missing")
    end
    if forbidden(o) then
        return add(label .. " forbidden")
    end
    local kind = get(o, "GetObjectType")
    local line = {
        label,
        "type=" .. show(kind),
        "shown=" .. show(get(o, "IsShown")),
        "vis=" .. show(get(o, "IsVisible")),
    }
    line[#line + 1] = "rect=" .. rect(o, origin)
    line[#line + 1] = "scale=" .. show(scaleOf(o))
    if kind == "Texture" or kind == "MaskTexture" then
        line[#line + 1] = "alpha=" .. show(get(o, "GetAlpha"))
        line[#line + 1] = "layer=" .. show(get(o, "GetDrawLayer"))
        line[#line + 1] = art(o)
    else
        line[#line + 1] = "alpha=" .. show(get(o, "GetEffectiveAlpha"))
        line[#line + 1] = "level=" .. show(get(o, "GetFrameStrata")) .. "/" .. show(get(o, "GetFrameLevel"))
        line[#line + 1] = "toplevel=" .. show(get(o, "IsToplevel"))
        local parent = get(o, "GetParent")
        if isRegion(parent) then
            line[#line + 1] = "parent=" .. show(get(parent, "GetName"))
        end
    end
    if kind == "StatusBar" then
        line[#line + 1] = "reverse=" .. show(get(o, "GetReverseFill"))
        line[#line + 1] = "orient=" .. show(get(o, "GetOrientation"))
    end
    line[#line + 1] = "anchorSecret=" .. show(get(o, "IsAnchoringSecret"))
    add(table.concat(line, " "))
end

-- every texture of a piece that draws its shape
local function textures(add, label, o, origin)
    if type(o.GetRegions) ~= "function" then
        return
    end
    local ok, list = pcall(function()
        return { o:GetRegions() }
    end)
    if not ok then
        return
    end
    for i, r in ipairs(list) do
        local kind = isRegion(r) and get(r, "GetObjectType")
        if kind == "Texture" or kind == "MaskTexture" then
            describe(add, label .. ".region" .. i, r, origin)
        end
    end
end

-- the highest frame level under a frame, per strata: what our effects would have to sit above. Children in another
-- strata than the frame's are listed too (up to 8): they may cover our effects
local function levels(o, depth, out, odd, home)
    local ok, list = pcall(function()
        return { o:GetChildren() }
    end)
    if not ok then
        return out
    end
    for _, c in ipairs(list) do
        if isRegion(c) and not forbidden(c) then
            local strata, lvl = get(c, "GetFrameStrata"), number(get(c, "GetFrameLevel"))
            if not secret(strata) and lvl then
                out[strata] = math.max(out[strata] or 0, lvl)
                if strata ~= home and #odd < 8 then
                    local w, h = number(get(c, "GetWidth")), number(get(c, "GetHeight"))
                    odd[#odd + 1] = string.format(
                        "%s %s/%d shown=%s vis=%s %sx%s",
                        show(get(c, "GetName")),
                        strata,
                        lvl,
                        show(get(c, "IsShown")),
                        show(get(c, "IsVisible")),
                        show(w),
                        show(h)
                    )
                end
            end
            if depth < 4 then
                levels(c, depth + 1, out, odd, home)
            end
        end
    end
    return out
end

local function frame(add, name)
    local f = _G[name]
    if not f then
        return
    end
    add("== " .. name)
    if forbidden(f) then
        return add("forbidden")
    end
    local _, origin = rect(f)
    describe(add, "frame", f)
    for _, path in ipairs(PARTS) do
        local o = at(f, path)
        if isRegion(o) then
            describe(add, "  " .. path, o, origin)
            if ART[path] then
                textures(add, "    " .. path, o, origin)
            end
        end
    end
    local high, odd = {}, {}
    local byStrata = levels(f, 1, {}, odd, get(f, "GetFrameStrata"))
    for strata, lvl in pairs(byStrata) do
        high[#high + 1] = strata .. "=" .. lvl
    end
    add("  highest child levels: " .. table.concat(high, " "))
    for _, line in ipairs(odd) do
        add("  other strata: " .. line)
    end
end

-- what each suite says about its own look; read only
local function eui()
    local core = _G.EllesmereUI
    return core, core and core._ModuleNS and core._ModuleNS.EllesmereUIUnitFrames
end

local function suites(add)
    local core, m = eui()
    if m then
        add("eui style=" .. show(m._ufStyle) .. " forever=" .. show(m._ufForever))
        for _, name in ipairs({ "EllesmereUIUnitFrames_Player", "EllesmereUIUnitFrames_Target" }) do
            local f, sides = _G[name], core._ufPortraitSide
            if f and sides then
                add("eui side " .. name .. "=" .. show(sides[f]))
            end
        end
    end
    local ring = _G.FlareUI and _G.FlareUI.UFRing
    if ring then
        local ok, style = pcall(ring.Style)
        add("flare ring style=" .. (ok and show(style) or "error"))
        for _, name in ipairs({ "FlareUI_UF_Player", "FlareUI_UF_Target" }) do
            local f = _G[name]
            if f then
                local a, applies = pcall(ring.Applies, f)
                local s, side = pcall(ring.Side, f)
                add(
                    "flare "
                        .. name
                        .. " ring="
                        .. (a and show(applies) or "error")
                        .. " side="
                        .. (s and show(side) or "error")
                )
            end
        end
    end
    for _, name in ipairs({ "DaylightUIFrame_player", "DaylightUIFrame_target" }) do
        local f = _G[name]
        if f then
            local p = type(f.portrait) == "table" and f.portrait or {}
            add(
                "daylight "
                    .. name
                    .. " style="
                    .. show(f.style)
                    .. " edge="
                    .. show(f.portraitEdge)
                    .. " mode="
                    .. show(f.portraitMode)
                    .. " free="
                    .. show(f.portraitFree)
                    .. " overlap="
                    .. show(f.portraitOverlap)
                    .. " faceSize="
                    .. show(p.faceSize)
                    .. " shapeArt="
                    .. show(p.shapeArt)
            )
        end
    end
end

-- Which frames existed when: a suite may build after us, or (after a /reload in combat) only once combat ends.
local seen = {}
local function presence(when)
    local t = {}
    for _, name in ipairs(PLAYER) do
        local f = _G[name]
        if f then
            t[#t + 1] = name .. "(vis=" .. show(get(f, "IsVisible")) .. ")"
        end
    end
    local combat = InCombatLockdown and InCombatLockdown() and " [in combat]" or ""
    seen[#seen + 1] = when .. combat .. ": " .. table.concat(t, " ")
end

local watch = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do
    pcall(watch.RegisterEvent, watch, e)
end
watch:SetScript("OnEvent", function(self, event)
    pcall(self.UnregisterEvent, self, event) -- the first of each is the one that matters
    if event == "PLAYER_LOGIN" then
        pcall(presence, "at our login")
        C_Timer.After(0, function()
            pcall(presence, "next frame")
        end)
        C_Timer.After(3, function()
            pcall(presence, "3 s later")
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        pcall(presence, "first combat ended")
    else
        pcall(presence, "entering world")
    end
end)

local function autoLabel()
    local _, m = eui()
    if _G.EllesmereUIUnitFrames_Player then
        return "eui-" .. (m and (m._ufForever and "forever" or show(m._ufStyle)) or "unknown")
    end
    if _G.FlareUI_UF_Player then
        local ring = _G.FlareUI and _G.FlareUI.UFRing
        local ok, style = pcall(function()
            return ring.Style()
        end)
        return "flare-" .. (ok and show(style) or "unknown")
    end
    if _G.DaylightUIFrame_player then
        return "daylight"
    end
    if PlayerFrame and PlayerFrame.EasyFrames then
        return "easyframes"
    end
    return "blizzard"
end

local function collect(add)
    local version, build = "?", "?"
    if GetBuildInfo then
        version, build = GetBuildInfo()
    end
    add(
        "client "
            .. show(version)
            .. " "
            .. show(build)
            .. ", UIParent "
            .. rect(UIParent)
            .. " scale "
            .. show(get(UIParent, "GetEffectiveScale"))
    )
    add("combat=" .. show(InCombatLockdown and InCombatLockdown() or false))
    for _, line in ipairs(seen) do
        add("seen " .. line)
    end
    if ns.resolve then
        ns.resolve()
    end
    add("ours: " .. fx.describeGeo())
    add("ours: " .. fx.describeLayers())
    pcall(suites, add)
    for _, name in ipairs(PLAYER) do
        local ok, err = pcall(frame, add, name)
        if not ok then
            add(name .. " failed: " .. tostring(err))
        end
    end
    add("target exists=" .. show(UnitExists and UnitExists("target")))
    for _, name in ipairs(TARGET) do
        local ok, err = pcall(frame, add, name)
        if not ok then
            add(name .. " failed: " .. tostring(err))
        end
    end
end

function ns.Probe(label)
    if not ns.db then
        return
    end
    if not label or label == "" then
        label = autoLabel()
    end
    local lines = {}
    local ok, err = pcall(collect, function(line)
        if #lines < MAX_LINES then
            lines[#lines + 1] = line
        end
    end)
    if not ok then
        lines[#lines + 1] = "stopped: " .. tostring(err)
    end
    ns.db.probe = ns.db.probe or {}
    ns.db.probe[label] = lines
    kit.Print("probe '" .. label .. "' saved, " .. #lines .. " lines. /reload writes it to disk.")
end
