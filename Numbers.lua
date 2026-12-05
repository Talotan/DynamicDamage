-- SPDX-License-Identifier: GPL-3.0-or-later
-- Hit numbers on the portrait: what you took (or dodged, parried, healed) in a font, size and outline of your choice,
-- tinted by the damage's school in the combat log's colours (players know them; Colours off: damage is white).
-- A projectile hit (arcane's missiles, frost's frostbolt) holds its number back until it lands. Replaces Blizzard's
-- own portrait text (PlayerFrame's HitIndicator), which is hidden while this is on, so only one number shows.
--
-- Blizzard's frame is only touched through a hook, the way EasyFrames' "hit indicator" toggle does it: after
-- Blizzard shows its text we hide it again. Turned off, Blizzard's text simply shows on its next hit.
local ADDON, ns = ...
local kit = ns.kit
local fx = ns.fx
local secret = fx.secret
local band = bit.band

-- the client's own fonts; LibSharedMedia's are added when another addon has loaded it
local FONTS = {
    { "Friz Quadrata", "Fonts\\FRIZQT__.TTF" },
    { "Arial Narrow", "Fonts\\ARIALN.TTF" },
    { "Skurri", "Fonts\\skurri.ttf" },
    { "Morpheus", "Fonts\\MORPHEUS.TTF" },
}
local OUTLINES = {
    { "", "None" },
    { "OUTLINE", "Outline" },
    { "THICKOUTLINE", "Thick outline" },
    { "MONOCHROME,OUTLINE", "Pixel outline" },
}
local T = { IN = 0.06, HOLD = 0.6, OUT = 0.4, RISE = 0.12 } -- seconds; RISE in P over its life
-- size by kind, like Blizzard's: crits and crushing blows bigger, glancing blows and avoided hits smaller
-- (a 20 number already fills the portrait's window: crits only grow a quarter, so they stay off the bars)
local SIZE = { CRITICAL = 1.25, CRUSHING = 1.25, GLANCING = 0.8, small = 0.8, immune = 0.65 }
-- avoided hits: the client's own words for them (global strings), else the action title-cased
local WORDS =
    { "MISS", "DODGE", "PARRY", "BLOCK", "ABSORB", "RESIST", "IMMUNE", "EVADE", "DEFLECT", "REFLECT", "INTERRUPT" }
local SMALL = { BLOCK = true, ABSORB = true, RESIST = true }
local HEAL, ENERGIZE, WHITE = { 0.2, 1, 0.2 }, { 0.41, 0.8, 0.94 }, { 1, 1, 1 }
-- the combat log's school colours (Blizzard_CombatLogBase, COMBATLOG_DEFAULT_COLORS.schoolColoring), by school bit;
-- physical stays white, as on Blizzard's own portrait text
local COLOURS = {
    { 2, { 1, 0.9, 0.5 } },
    { 4, { 1, 0.5, 0 } },
    { 8, { 0.3, 1, 0.3 } },
    { 16, { 0.5, 1, 1 } },
    { 32, { 0.5, 0.5, 1 } },
    { 64, { 1, 0.5, 1 } },
}

ns.NUM = { FONTS = FONTS, OUTLINES = OUTLINES, SIZE_MIN = 10, SIZE_MAX = 40, SIZE_DEF = 20 }

local function lsm()
    return LibStub and LibStub("LibSharedMedia-3.0", true)
end

-- { {name, name}, ... } for the Font dropdown: the client's, then LibSharedMedia's (by name, no repeats)
function ns.FontChoices()
    local out, seen = {}, {}
    for _, f in ipairs(FONTS) do
        out[#out + 1] = { f[1], f[1] }
        seen[f[1]] = true
        seen[f[2]:lower()] = true
    end
    local L = lsm()
    local list = L and L.List and L:List("font")
    if type(list) == "table" then
        for _, name in ipairs(list) do
            local path = L:Fetch("font", name, true)
            if type(name) == "string" and not seen[name] and not (type(path) == "string" and seen[path:lower()]) then
                seen[name] = true
                out[#out + 1] = { name, name }
            end
        end
    end
    return out
end

local function fontPath(name)
    for _, f in ipairs(FONTS) do
        if f[1] == name then
            return f[2]
        end
    end
    local L = lsm()
    local path = L and L.Fetch and L:Fetch("font", name, true)
    return type(path) == "string" and path or FONTS[1][2]
end

-- Holder: our own frame over the portrait, parented to UIParent (Alt+Z hides it), layered just above the effects.
local holder = CreateFrame("Frame", nil, UIParent)
holder:Hide()
holder:EnableMouse(false)
holder:SetAllPoints(fx.numBox) -- the portrait, or the bar's left end without one
local text = holder:CreateFontString(nil, "OVERLAY")
text:SetPoint("CENTER", holder, "CENTER", 0, 0)
text:SetFont(FONTS[1][2], ns.NUM.SIZE_DEF, "OUTLINE")
ns.numText, ns.numHolder = text, holder
local startAt, lastSize = 0, nil

-- The rise is the client's own Translation animation, not a SetPoint per frame: placed text snaps to whole pixels,
-- so a few pixels over a second stepped at about 8 a second. (No animations: the number just doesn't rise.)
local LIFE = T.IN + T.HOLD + T.OUT
local anim, rise, rising
do
    local ok, group = pcall(text.CreateAnimationGroup, text)
    if ok and group then
        local made, move = pcall(group.CreateAnimation, group, "Translation")
        if made and move then
            anim, rise = group, move
            rise:SetDuration(LIFE + 0.1) -- a hair past the number's life, so it never snaps back while still showing
        end
    end
end
ns.numRise = rise

local function stopRise()
    if anim and rising then
        anim:Stop()
    end
    rising = false
end

local function startRise()
    rising = true
    if not anim or not ns.db.numScroll then
        return
    end -- Scrolling off: the number stays put
    rise:SetOffset(0, fx.geo.P * T.RISE)
    anim:Play()
end

-- the holder follows our effects' strata and level; set only when they change (this runs every frame)
local lastStrata, lastLevel
local function layer()
    fx.layer()
    local strata, level = fx.root:GetFrameStrata(), math.min(10000, fx.art:GetFrameLevel() + 3)
    if strata ~= lastStrata then
        holder:SetFrameStrata(strata)
        lastStrata = strata
    end
    if level ~= lastLevel then
        holder:SetFrameLevel(level)
        lastLevel = level
    end
end

local function stepNumber()
    local age = GetTime() - startAt
    if age < 0 then
        text:SetAlpha(0)
        return
    end -- waiting for the projectile to land
    if age >= LIFE then
        stopRise()
        holder:SetScript("OnUpdate", nil)
        holder:Hide()
        return
    end
    if not rising then
        startRise()
    end
    pcall(layer)
    local a = age < T.IN and age / T.IN or (age < T.IN + T.HOLD and 1 or 1 - (age - T.IN - T.HOLD) / T.OUT)
    text:SetAlpha(a)
end

-- never throw into the game: an error is recorded (/dd status) and the number goes
local function onUpdate(_, dt)
    local ok, err = pcall(stepNumber, dt)
    if not ok then
        kit.Error("hit number", err)
        stopRise()
        holder:SetScript("OnUpdate", nil)
        holder:Hide()
    end
end

local function setFont(mult)
    local db = ns.db
    local size = math.max(6, math.floor(db.numSize * mult + 0.5))
    local key = db.numFont .. "|" .. size .. "|" .. db.numOutline
    if key == lastSize then
        return
    end
    -- a font that doesn't load (a LibSharedMedia one gone) may return false or raise: either way, the client's own
    local ok, set = pcall(text.SetFont, text, fontPath(db.numFont), size, db.numOutline)
    if not (ok and set) then
        pcall(text.SetFont, text, FONTS[1][2], size, db.numOutline)
    end
    lastSize = key
end

-- the first magic school in the mask; physical (or an unreadable mask) is white
local function schoolColour(smask)
    if secret(smask) or type(smask) ~= "number" then
        return WHITE
    end
    for _, c in ipairs(COLOURS) do
        if band(smask, c[1]) ~= 0 then
            return c[2]
        end
    end
    return WHITE
end

local function word(action)
    local w = _G[action]
    if type(w) == "string" and w ~= "" then
        return w
    end
    return action:sub(1, 1) .. action:sub(2):lower()
end

-- What the player frame's own text would say, from UNIT_COMBAT. A secret amount still shows (SetText takes it);
-- a secret action can't be told apart, so it shows nothing.
local function describe(action, flag, amount, smask)
    if secret(action) or type(action) ~= "string" then
        return
    end
    if secret(flag) or type(flag) ~= "string" then
        flag = ""
    end
    local hidden = secret(amount) -- shown as it is: SetText takes a secret
    local readable = not hidden and type(amount) == "number"
    if not (readable or hidden) and (action == "WOUND" or action == "HEAL" or action == "ENERGIZE") then
        return
    end
    local str = amount
    if readable then
        str = BreakUpLargeNumbers and BreakUpLargeNumbers(amount) or tostring(amount)
    end
    if action == "WOUND" then
        if readable and amount == 0 then
            if SMALL[flag] then
                return word(flag), SIZE.small, WHITE
            end
            return word("MISS"), 1, WHITE
        end
        return str, SIZE[flag] or 1, ns.db.numColours and schoolColour(smask) or WHITE
    elseif action == "HEAL" or action == "ENERGIZE" then
        return str, SIZE[flag] or 1, action == "HEAL" and HEAL or ENERGIZE
    elseif action == "IMMUNE" then
        return word(action), SIZE.immune, WHITE
    end
    for _, w in ipairs(WORDS) do
        if w == action then
            return word(action), SMALL[action] and SIZE.small or 1, WHITE
        end
    end
end

-- delay: real seconds until it shows (a projectile's flight)
function ns.ShowNumber(action, flag, amount, smask, delay)
    local db = ns.db
    if not (db and db.numbers) then
        return
    end
    local str, mult, c = describe(action, flag, amount, smask)
    if mult == nil then -- not str: that may be the secret amount, and a secret can't be compared
        return
    end
    if ns.resolve then
        ns.resolve(false)
    end -- only measures if the frame changed
    if ns.frameSeen and not ns.frameSeen() then
        return
    end -- the frame is hidden or faded: no number either
    setFont(mult)
    text:SetText(str)
    text:SetTextColor(c[1], c[2], c[3])
    text:SetAlpha(0)
    stopRise() -- a new number starts from the bottom again
    startAt = GetTime() + (delay or 0)
    pcall(layer)
    holder:Show()
    holder:SetScript("OnUpdate", onUpdate)
end

-- a made-up amount for tests and previews; big ones for crits and big hits
function ns.RandomAmount(big)
    if big then
        return math.random(1500, 3999)
    end
    return math.random(120, 1499)
end

-- the options' Preview: a hit, a crit, a dodge, a parry in turn (no amount: a random one)
local PREVIEW = {
    { "WOUND", "", nil, 16 },
    { "WOUND", "CRITICAL", nil, 4 },
    { "DODGE", "", 0, 1 },
    { "PARRY", "", 0, 1 },
    { "WOUND", "", nil, 1 },
}
local previewAt = 0
function ns.PreviewNumber()
    previewAt = previewAt % #PREVIEW + 1
    local p = PREVIEW[previewAt]
    lastSize = nil
    ns.ShowNumber(p[1], p[2], p[3] or ns.RandomAmount(p[2] == "CRITICAL"), p[4])
end
function ns.RefreshNumberFont()
    lastSize = nil
end

-- Blizzard's own portrait text: hidden after it shows, while ours is on
local hooked = false
local function blizzardText()
    local c = PlayerFrame and PlayerFrame.PlayerFrameContent
    local main = type(c) == "table" and c.PlayerFrameContentMain
    local hi = type(main) == "table" and main.HitIndicator
    local t = type(hi) == "table" and hi.HitText
    return type(t) == "table" and t.Hide and t or nil
end

function ns.UpdateBlizzardNumbers()
    local t = blizzardText()
    if not t then
        return
    end
    if not hooked and hooksecurefunc then
        hooked = true
        hooksecurefunc(t, "Show", function(self)
            if ns.db and ns.db.numbers then
                self:Hide()
            end
        end)
    end
    if ns.db.numbers and t:IsShown() then
        t:Hide()
    end
    if not ns.db.numbers then
        stopRise()
        holder:SetScript("OnUpdate", nil)
        holder:Hide()
    end
end

table.insert(ns.onLogin, ns.UpdateBlizzardNumbers)
