-- SPDX-License-Identifier: GPL-3.0-or-later
-- A strict stand-in for the WoW Forever API, for loading addon files outside the game (pytest + lupa, Lua 5.1).
--
-- Strict on purpose, so tests fail where the game would:
--   * a method or API the stub doesn't know is nil, so calling it raises (add it here or in a test layer);
--   * an unknown template or event raises, and COMBAT_LOG_EVENT_UNFILTERED is forbidden, as on Forever; a
--     template that raises leaves no frame behind (the client creates nothing);
--   * secrets come from secret.lua: player UnitHealth/UnitPower are secret by default;
--   * a widget given a secret (StatusBar:SetValue, FontString:SetText) becomes secret anchoring: its geometry, and
--     the geometry of everything anchored to it, reads back secret; IsAnchoringSecret() says so;
--   * restricted regions (STUB.restrict, nameplates): measuring one, or a frame anchored to one, raises and is
--     logged as taint; a frame anchored to one can't take a second anchor;
--   * OnUpdate runs only on visible frames; a hidden parent hides its children;
--   * HideUIPanel is blocked in combat; ShowUIPanel, OpenSettings in combat etc. are logged in STUB.taint.
--
-- Everything for tests lives in the one global table STUB (see the end of the file). Called as a chunk with the
-- path of secret.lua as its first argument.

local secretPath = ...
local secret = assert(loadfile(secretPath))()

STUB = {
    now = 0,
    combat = false,
    chat = {},
    errors = {},
    frames = {},
    taint = {},
    blocked = {},
    sounds = {},
    hooks = {},
    popups = {},
    settingsOpened = {},
    missing = {}, -- template names this "client" lacks (tests set them to exercise fallbacks)
    secret = secret.make,
    reveal = secret.reveal,
    isSecret = secret.is,
    addons = {}, -- name -> { headers = { Title = ..., Version = ... }, loaded = bool }
    units = {},
    plates = {},
    mods = { shift = false, ctrl = false, alt = false },
    cursor = { 0, 0 },
    screen = { 1920, 1080 },
}

local S = setmetatable({}, { __mode = "k" }) -- object -> stub state (kept off the object so addon fields never clash)
STUB.state = function(obj)
    return S[obj]
end

local function chat(msg)
    STUB.chat[#STUB.chat + 1] = msg
end

function print(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        parts[i] = STUB.isSecret(v) and "<secret>" or tostring(v)
    end
    chat(table.concat(parts, " "))
end

-- Lua utilities the client adds (FrameXML / the client's Lua) --------------------------------------------------------

format = string.format
tinsert, tremove = table.insert, table.remove
function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
    return t
end
strsplit = function(sep, s, limit)
    local out, start, n = {}, 1, 0
    while true do
        n = n + 1
        local i, j = string.find(s, sep, start, true)
        if not i or (limit and n >= limit) then
            out[#out + 1] = string.sub(s, start)
            break
        end
        out[#out + 1] = string.sub(s, start, i - 1)
        start = j + 1
    end
    return unpack(out)
end
strjoin = function(sep, ...)
    return table.concat({ ... }, sep)
end
strtrim = function(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end
strlenutf8 = function(s)
    local _, n = string.gsub(s, "[^\128-\191]", "")
    return n
end
tContains = function(t, v)
    for _, x in ipairs(t) do
        if x == v then
            return true
        end
    end
    return false
end
Clamp = function(v, lo, hi)
    return math.min(math.max(v, lo), hi)
end
CopyTable = function(t)
    local c = {}
    for k, v in pairs(t) do
        c[k] = type(v) == "table" and CopyTable(v) or v
    end
    return c
end
function Mixin(obj, ...)
    for i = 1, select("#", ...) do
        for k, v in pairs((select(i, ...))) do
            obj[k] = v
        end
    end
    return obj
end
function CreateFromMixins(...)
    return Mixin({}, ...)
end

local errorHandler = function(err)
    STUB.errors[#STUB.errors + 1] = tostring(err)
end
function geterrorhandler()
    return errorHandler
end
function seterrorhandler(fn)
    errorHandler = fn
end

-- Clock and timers -------------------------------------------------------------------------------------------------

local timers = {}
function GetTime()
    return STUB.now
end
STUB.prof = 0
function debugprofilestop()
    STUB.prof = STUB.prof + 0.25 -- deterministic: each call advances 0.25 ms
    return STUB.prof
end

local Timer = {}
Timer.__index = Timer
function Timer:Cancel()
    self.cancelled = true
end
function Timer:IsCancelled()
    return self.cancelled == true
end
local function schedule(delay, fn, iterations)
    local t = setmetatable({ at = STUB.now + delay, delay = delay, fn = fn, left = iterations }, Timer)
    timers[#timers + 1] = t
    return t
end
C_Timer = {
    After = function(delay, fn)
        schedule(delay, fn, 1)
    end,
    NewTimer = function(delay, fn)
        return schedule(delay, fn, 1)
    end,
    NewTicker = function(delay, fn, iterations)
        return schedule(delay, fn, iterations or math.huge)
    end,
}
function RunNextFrame(fn)
    schedule(0, fn, 1)
end

-- Move the clock forward, running due timers in order (a ticker re-arms itself).
function STUB.advance(dt)
    local target = STUB.now + (dt or 0)
    while true do
        for i = #timers, 1, -1 do
            if timers[i].cancelled then
                table.remove(timers, i)
            end
        end
        local pick
        for i, t in ipairs(timers) do
            if t.at <= target and (not pick or t.at < timers[pick].at) then
                pick = i
            end
        end
        if not pick then
            break
        end
        local t = timers[pick]
        STUB.now = math.max(STUB.now, t.at)
        t.left = t.left - 1
        if t.left <= 0 then
            table.remove(timers, pick)
        else
            t.at = t.at + math.max(t.delay, 0.001)
        end
        t.fn(t)
    end
    STUB.now = target
end
function STUB.pendingTimers()
    local n = 0
    for _, t in ipairs(timers) do
        if not t.cancelled then
            n = n + 1
        end
    end
    return n
end

-- Objects ----------------------------------------------------------------------------------------------------------

local classes = {}
local function class(name, parent)
    local methods = setmetatable({}, { __index = parent and classes[parent].methods })
    classes[name] = { methods = methods, mt = { __index = methods }, parent = parent }
    return methods
end
local function isA(obj, name)
    local s = S[obj]
    local c = s and s.class
    while c do
        if c == name then
            return true
        end
        c = classes[c].parent
    end
    return false
end
STUB.isA = isA

local function new(className, parent, name)
    local obj = setmetatable({}, classes[className].mt)
    S[obj] = {
        class = className,
        parent = parent,
        name = name,
        shown = true,
        alpha = 1,
        scale = 1,
        points = {},
        children = {},
        scripts = {},
        hooks = {},
        events = {},
    }
    if parent and S[parent] then
        table.insert(S[parent].children, obj)
    end
    if name then
        _G[name] = obj
    end
    return obj
end

local function taint(what)
    STUB.taint[#STUB.taint + 1] = what
end

-- Region: everything on screen ---------------------------------------------------------------------------------------

local Region = class("Region")

local FX = { TOPLEFT = 0, LEFT = 0, BOTTOMLEFT = 0, TOP = 0.5, CENTER = 0.5, BOTTOM = 0.5 }
FX.TOPRIGHT, FX.RIGHT, FX.BOTTOMRIGHT = 1, 1, 1
local FY = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5 }
FY.BOTTOMLEFT, FY.BOTTOM, FY.BOTTOMRIGHT = 0, 0, 0

local function anchorsTo(obj, pred, seen)
    seen = seen or {}
    if seen[obj] then
        return false
    end
    seen[obj] = true
    local s = S[obj]
    if not s then
        return false
    end
    if pred(s) then
        return true
    end
    for _, p in ipairs(s.points) do
        if p.rel and anchorsTo(p.rel, pred, seen) then
            return true
        end
    end
    return false
end
local function restrictedChain(obj)
    return anchorsTo(obj, function(s)
        return s.restricted
    end)
end
local function secretChain(obj)
    return anchorsTo(obj, function(s)
        return s.secretAnchor
    end)
end

-- Resolve a rect (left, bottom, width, height) from anchors and size; nil when it can't be resolved.
local function rect(obj, depth)
    depth = (depth or 0) + 1
    if depth > 50 then
        error("anchor loop")
    end
    local s = S[obj]
    if s.fixedRect then
        return unpack(s.fixedRect)
    end
    if #s.points == 0 then
        return nil
    end
    local xs, ys = {}, {}
    for _, p in ipairs(s.points) do
        local rel = p.rel or s.parent
        if not rel then
            return nil
        end
        local rl, rb, rw, rh = rect(rel, depth)
        if not rl then
            return nil
        end
        xs[#xs + 1] = { FX[p.point], rl + rw * FX[p.relPoint] + p.x }
        ys[#ys + 1] = { FY[p.point], rb + rh * FY[p.relPoint] + p.y }
    end
    local function solve(cs, size)
        for i = 1, #cs do
            for j = i + 1, #cs do
                if cs[i][1] ~= cs[j][1] then
                    local w = (cs[j][2] - cs[i][2]) / (cs[j][1] - cs[i][1])
                    return cs[i][2] - w * cs[i][1], w
                end
            end
        end
        size = size or 0
        return cs[1][2] - size * cs[1][1], size
    end
    local l, w = solve(xs, s.width)
    local b, h = solve(ys, s.height)
    return l, b, w, h
end

local function measure(obj, what)
    if restrictedChain(obj) then
        taint("measure restricted " .. what)
        error("Lua Taint: attempt to measure a restricted region (" .. what .. ")", 3)
    end
end
local function maybeSecret(obj, ...)
    if secretChain(obj) then
        local n = select("#", ...)
        local out = { ... }
        for i = 1, n do
            out[i] = STUB.secret(out[i])
        end
        return unpack(out, 1, n)
    end
    return ...
end

function Region:GetName()
    return S[self].name
end
function Region:GetDebugName()
    return S[self].name or "<anon>"
end
function Region:GetObjectType()
    return S[self].class
end
function Region:IsObjectType(t)
    return isA(self, t)
end
function Region:GetParent()
    return S[self].parent
end
function Region:SetParent(parent)
    local s = S[self]
    if s.parent and S[s.parent] then
        for i, c in ipairs(S[s.parent].children) do
            if c == self then
                table.remove(S[s.parent].children, i)
                break
            end
        end
    end
    s.parent = parent
    if parent then
        table.insert(S[parent].children, self)
    end
end
function Region:SetPoint(point, a, b, c, d)
    local s = S[self]
    local rel, relPoint, x, y
    if type(a) == "number" then
        x, y = a, b
    else
        rel, relPoint, x, y = a, b, c, d
        if type(relPoint) == "number" then
            relPoint, x, y = nil, relPoint, c
        end
    end
    if type(rel) == "string" then
        rel = _G[rel]
    end
    if not FX[point] or (relPoint and not FX[relPoint]) then
        error("SetPoint: bad anchor point " .. tostring(point) .. "/" .. tostring(relPoint), 2)
    end
    local replacing = false
    for _, p in ipairs(s.points) do
        if p.point == point then
            replacing = true
        end
    end
    local hasRestricted = false
    for _, p in ipairs(s.points) do
        if p.rel and restrictedChain(p.rel) then
            hasRestricted = true
        end
    end
    local newRestricted = rel and restrictedChain(rel)
    if not replacing and #s.points > 0 and (hasRestricted or newRestricted) then
        taint("second anchor on a restricted family")
        error("Action[SetPoint] failed because[anchor family connection]", 2)
    end
    for i = #s.points, 1, -1 do
        if s.points[i].point == point then
            table.remove(s.points, i)
        end
    end
    s.points[#s.points + 1] = { point = point, rel = rel, relPoint = relPoint or point, x = x or 0, y = y or 0 }
end
function Region:SetAllPoints(rel)
    self:ClearAllPoints()
    rel = rel or S[self].parent
    self:SetPoint("TOPLEFT", rel, "TOPLEFT", 0, 0)
    self:SetPoint("BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0)
end
function Region:ClearAllPoints()
    S[self].points = {}
end
function Region:GetNumPoints()
    return #S[self].points
end
function Region:GetPoint(i)
    local p = S[self].points[i or 1]
    if p then
        return p.point, p.rel, p.relPoint, p.x, p.y
    end
end
function Region:SetSize(w, h)
    S[self].width, S[self].height = w, h
end
function Region:SetWidth(w)
    S[self].width = w
end
function Region:SetHeight(h)
    S[self].height = h
end
function Region:GetWidth()
    measure(self, "width")
    local _, _, w = rect(self)
    return maybeSecret(self, w or S[self].width or 0)
end
function Region:GetHeight()
    measure(self, "height")
    local _, _, _, h = rect(self)
    return maybeSecret(self, h or S[self].height or 0)
end
function Region:GetSize()
    return self:GetWidth(), self:GetHeight()
end
function Region:GetRect()
    measure(self, "rect")
    local l, b, w, h = rect(self)
    if not l then
        return nil
    end
    return maybeSecret(self, l, b, w, h)
end
function Region:GetCenter()
    measure(self, "center")
    local l, b, w, h = rect(self)
    if not l then
        return nil
    end
    return maybeSecret(self, l + w / 2, b + h / 2)
end
function Region:GetLeft()
    measure(self, "left")
    local l = rect(self)
    return maybeSecret(self, l)
end
function Region:GetRight()
    measure(self, "right")
    local l, _, w = rect(self)
    return l and maybeSecret(self, l + w)
end
function Region:GetTop()
    measure(self, "top")
    local _, b, _, h = rect(self)
    return b and maybeSecret(self, b + h)
end
function Region:GetBottom()
    measure(self, "bottom")
    local _, b = rect(self)
    return maybeSecret(self, b)
end
function Region:IsAnchoringSecret()
    return secretChain(self)
end
function Region:Show()
    local s = S[self]
    if not s.shown then
        s.shown = true
        if self:IsVisible() then
            STUB.run(self, "OnShow")
        end
    end
end
function Region:Hide()
    local s = S[self]
    if s.shown then
        local was = self:IsVisible()
        s.shown = false
        if was then
            STUB.run(self, "OnHide")
        end
    end
end
function Region:SetShown(on)
    if on then
        self:Show()
    else
        self:Hide()
    end
end
function Region:IsShown()
    return S[self].shown
end
function Region:IsVisible()
    local s = S[self]
    if not s.shown then
        return false
    end
    if s.parent then
        return s.parent:IsVisible()
    end
    return true
end
function Region:SetAlpha(a)
    S[self].alpha = a
end
function Region:GetAlpha()
    return S[self].alpha
end
function Region:GetEffectiveAlpha()
    local s = S[self]
    return s.alpha * (s.parent and s.parent:GetEffectiveAlpha() or 1)
end
function Region:SetScale(v)
    S[self].scale = v
end
function Region:GetScale()
    return S[self].scale
end
function Region:GetEffectiveScale()
    local s = S[self]
    return s.scale * (s.parent and s.parent:GetEffectiveScale() or 1)
end
function Region:SetDrawLayer(layer, sub)
    S[self].layer, S[self].sublayer = layer, sub
end
function Region:GetDrawLayer()
    return S[self].layer, S[self].sublayer
end
function Region:SetIgnoreParentAlpha(on)
    S[self].ignoreParentAlpha = on
end
function Region:SetIgnoreParentScale(on)
    S[self].ignoreParentScale = on
end
function Region:CreateAnimationGroup()
    local g = new("AnimationGroup", self)
    S[g].anims = {}
    return g
end

-- Texture ------------------------------------------------------------------------------------------------------------

local Texture = class("Texture", "Region")
-- The wrap modes are kept as wrapH/wrapV in the texture's state (a tiled texture needs "REPEAT").
function Texture:SetTexture(file, wrapH, wrapV)
    S[self].file, S[self].atlas, S[self].color = file, nil, nil
    S[self].wrapH, S[self].wrapV = wrapH, wrapV
end
-- Masks: the textures added are kept in order as `masks` in the texture's state.
function Texture:AddMaskTexture(mask)
    local s = S[self]
    s.masks = s.masks or {}
    s.masks[#s.masks + 1] = mask
end
function Texture:RemoveMaskTexture(mask)
    local list = S[self].masks or {}
    for i = 1, #list do
        if list[i] == mask then
            table.remove(list, i)
            return
        end
    end
end
function Texture:GetTexture()
    return S[self].file
end
function Texture:SetAtlas(atlas, useSize)
    if not C_Texture.GetAtlasInfo(atlas) then
        return false
    end
    S[self].atlas, S[self].file, S[self].color = atlas, nil, nil
    return true
end
function Texture:GetAtlas()
    return S[self].atlas
end
function Texture:SetColorTexture(r, g, b, a)
    S[self].color, S[self].file, S[self].atlas = { r, g, b, a or 1 }, nil, nil
end
function Texture:SetVertexColor(r, g, b, a)
    S[self].vertex = { r, g, b, a or 1 }
end
function Texture:GetVertexColor()
    local v = S[self].vertex or { 1, 1, 1, 1 }
    return v[1], v[2], v[3], v[4]
end
function Texture:SetTexCoord(...)
    S[self].coords = { ... }
end
function Texture:SetBlendMode(mode)
    S[self].blend = mode
end
function Texture:GetBlendMode()
    return S[self].blend or "BLEND"
end
function Texture:SetRotation(r)
    S[self].rotation = r
end
function Texture:GetRotation()
    return S[self].rotation or 0
end
function Texture:SetDesaturated(on)
    S[self].desaturated = on
end
function Texture:SetHorizTile(on)
    S[self].horizTile = on
end
function Texture:SetVertTile(on)
    S[self].vertTile = on
end
function Texture:SetSnapToPixelGrid(on)
    S[self].snap = on
end
function Texture:SetTexelSnappingBias(v)
    S[self].texelBias = v
end
function Texture:SetMask(file)
    S[self].mask = file
end

-- FontString -----------------------------------------------------------------------------------------------------------

local FontString = class("FontString", "Region")
function FontString:SetText(text)
    S[self].text = text
    if STUB.isSecret(text) then
        S[self].secretAnchor = true -- its width follows the secret text
    end
end
function FontString:GetText()
    return S[self].text
end
function FontString:SetFormattedText(fmt, ...)
    self:SetText(string.format(fmt, ...))
end
function FontString:SetFontObject(font)
    S[self].font = font
end
function FontString:GetFontObject()
    return S[self].font
end
function FontString:SetFont(file, size, flags)
    S[self].fontFile, S[self].fontSize, S[self].fontFlags = file, size, flags
    return true
end
function FontString:GetFont()
    return S[self].fontFile, S[self].fontSize, S[self].fontFlags
end
function FontString:SetTextColor(r, g, b, a)
    S[self].textColor = { r, g, b, a or 1 }
end
function FontString:GetTextColor()
    local c = S[self].textColor or { 1, 1, 1, 1 }
    return c[1], c[2], c[3], c[4]
end
function FontString:SetJustifyH(j)
    S[self].justifyH = j
end
function FontString:SetJustifyV(j)
    S[self].justifyV = j
end
function FontString:SetWordWrap(on)
    S[self].wordWrap = on
end
function FontString:SetNonSpaceWrap(on)
    S[self].nonSpaceWrap = on
end
function FontString:SetMaxLines(n)
    S[self].maxLines = n
end
function FontString:SetShadowOffset(x, y)
    S[self].shadow = { x, y }
end
function FontString:SetShadowColor(...)
    S[self].shadowColor = { ... }
end
function FontString:SetSpacing(v)
    S[self].spacing = v
end
function FontString:GetStringWidth()
    measure(self, "string width")
    local t = S[self].text
    if STUB.isSecret(t) then
        return STUB.secret(#STUB.reveal(t) * 7)
    end
    return #(t or "") * 7
end
function FontString:GetStringHeight()
    return 12
end
function FontString:GetUnboundedStringWidth()
    return self:GetStringWidth()
end

-- Frame ----------------------------------------------------------------------------------------------------------------

local KNOWN_EVENTS = {}
for name in
    string.gmatch(
        [[
ADDON_LOADED PLAYER_LOGIN PLAYER_LOGOUT PLAYER_ENTERING_WORLD PLAYER_LEAVING_WORLD
PLAYER_REGEN_DISABLED PLAYER_REGEN_ENABLED PLAYER_TARGET_CHANGED PLAYER_FOCUS_CHANGED PLAYER_XP_UPDATE
PLAYER_LEVEL_UP PLAYER_UPDATE_RESTING PLAYER_MONEY PLAYER_EQUIPMENT_CHANGED PLAYER_DEAD PLAYER_ALIVE PLAYER_UNGHOST
PLAYER_STARTED_MOVING PLAYER_STOPPED_MOVING PLAYER_CONTROL_LOST PLAYER_CONTROL_GAINED UPDATE_EXHAUSTION
UNIT_HEALTH UNIT_MAXHEALTH UNIT_POWER_UPDATE UNIT_POWER_FREQUENT UNIT_MAXPOWER UNIT_AURA UNIT_COMBAT UNIT_DIED
UNIT_TARGET UNIT_NAME_UPDATE UNIT_LEVEL UNIT_FACTION UNIT_ENTERED_VEHICLE UNIT_EXITED_VEHICLE UNIT_PET
UNIT_SPELLCAST_START UNIT_SPELLCAST_STOP UNIT_SPELLCAST_SUCCEEDED UNIT_SPELLCAST_FAILED UNIT_SPELLCAST_INTERRUPTED
UNIT_SPELLCAST_CHANNEL_START UNIT_SPELLCAST_CHANNEL_STOP UNIT_THREAT_SITUATION_UPDATE
NAME_PLATE_CREATED NAME_PLATE_UNIT_ADDED NAME_PLATE_UNIT_REMOVED UPDATE_MOUSEOVER_UNIT
CHAT_MSG_COMBAT_XP_GAIN CHAT_MSG_SYSTEM CHAT_MSG_LOOT CHAT_MSG_MONEY CHAT_MSG_SKILL CHAT_MSG_COMBAT_FACTION_CHANGE
CHAT_MSG_CURRENCY CHAT_MSG_COMBAT_HONOR_GAIN
ZONE_CHANGED ZONE_CHANGED_NEW_AREA ZONE_CHANGED_INDOORS UI_SCALE_CHANGED DISPLAY_SIZE_CHANGED CVAR_UPDATE
MODIFIER_STATE_CHANGED CURSOR_CHANGED GLOBAL_MOUSE_DOWN GLOBAL_MOUSE_UP
BAG_UPDATE BAG_UPDATE_DELAYED QUEST_LOG_UPDATE QUEST_ACCEPTED QUEST_TURNED_IN QUEST_REMOVED LOOT_OPENED LOOT_CLOSED
SCREENSHOT_SUCCEEDED SCREENSHOT_FAILED CINEMATIC_START CINEMATIC_STOP PLAY_MOVIE STOP_MOVIE
SPELL_UPDATE_COOLDOWN ACTIONBAR_UPDATE_COOLDOWN GROUP_ROSTER_UPDATE PET_BATTLE_OPENING_START PET_BATTLE_CLOSE
EDIT_MODE_LAYOUTS_UPDATED TOOLTIP_DATA_UPDATE TAXIMAP_OPENED MERCHANT_SHOW MERCHANT_CLOSED
]],
        "%S+"
    )
do
    KNOWN_EVENTS[name] = true
end
STUB.events = KNOWN_EVENTS -- tests and layers add events here
local FORBIDDEN_EVENTS = { COMBAT_LOG_EVENT_UNFILTERED = true, COMBAT_LOG_EVENT = true }

local Frame = class("Frame", "Region")

local function checkEvent(event)
    if FORBIDDEN_EVENTS[event] then
        error("Attempt to register forbidden event " .. event, 3)
    end
    if not KNOWN_EVENTS[event] then
        error("Attempt to register unknown event " .. tostring(event), 3)
    end
end
function Frame:RegisterEvent(event)
    checkEvent(event)
    S[self].events[event] = true
    return true
end
function Frame:RegisterUnitEvent(event, ...)
    checkEvent(event)
    local units = { ... }
    S[self].events[event] = #units > 0 and units or true
    return true
end
function Frame:UnregisterEvent(event)
    S[self].events[event] = nil
end
function Frame:UnregisterAllEvents()
    S[self].events = {}
end
function Frame:IsEventRegistered(event)
    return S[self].events[event] ~= nil
end
function Frame:SetScript(name, fn)
    S[self].scripts[name] = fn
end
function Frame:GetScript(name)
    return S[self].scripts[name]
end
function Frame:HookScript(name, fn)
    local h = S[self].hooks
    h[name] = h[name] or {}
    table.insert(h[name], fn)
end
function Frame:HasScript(name)
    return true
end
function Frame:CreateTexture(name, layer, template, sub)
    local t = new("Texture", self, name)
    S[t].layer, S[t].sublayer = layer, sub
    return t
end
function Frame:CreateMaskTexture(name, layer)
    return new("Texture", self, name)
end
function Frame:CreateFontString(name, layer, font)
    local fs = new("FontString", self, name)
    S[fs].layer, S[fs].font = layer, font
    return fs
end
function Frame:GetChildren()
    local out = {}
    for _, c in ipairs(S[self].children) do
        if isA(c, "Frame") then
            out[#out + 1] = c
        end
    end
    return unpack(out)
end
function Frame:GetNumChildren()
    return select("#", self:GetChildren())
end
function Frame:SetFrameStrata(strata)
    S[self].strata = strata
end
function Frame:GetFrameStrata()
    local s = S[self]
    return s.strata or (s.parent and s.parent.GetFrameStrata and s.parent:GetFrameStrata()) or "MEDIUM"
end
function Frame:SetFrameLevel(level)
    S[self].level = level
end
function Frame:GetFrameLevel()
    local s = S[self]
    return s.level or (s.parent and s.parent.GetFrameLevel and s.parent:GetFrameLevel() + 1) or 0
end
function Frame:SetFixedFrameStrata(on)
    S[self].fixedStrata = on
end
function Frame:SetFixedFrameLevel(on)
    S[self].fixedLevel = on
end
function Frame:SetToplevel(on)
    S[self].toplevel = on
end
function Frame:Raise()
    S[self].raised = (S[self].raised or 0) + 1
end
function Frame:Lower() end
function Frame:SetMovable(on)
    S[self].movable = on
end
function Frame:IsMovable()
    return S[self].movable == true
end
function Frame:SetResizable(on)
    S[self].resizable = on
end
function Frame:SetResizeBounds(...)
    S[self].resizeBounds = { ... }
end
function Frame:SetUserPlaced(on)
    S[self].userPlaced = on
end
function Frame:SetDontSavePosition(on)
    S[self].dontSave = on
end
function Frame:SetClampedToScreen(on)
    S[self].clamped = on
end
function Frame:SetClampRectInsets(...)
    S[self].clampInsets = { ... }
end
function Frame:EnableMouse(on)
    S[self].mouse = on
end
function Frame:IsMouseEnabled()
    return S[self].mouse == true
end
function Frame:EnableMouseWheel(on)
    S[self].wheel = on
end
function Frame:EnableKeyboard(on)
    S[self].keyboard = on
end
function Frame:SetPropagateKeyboardInput(on)
    S[self].propagate = on
end
function Frame:SetHitRectInsets(...)
    S[self].hitInsets = { ... }
end
function Frame:RegisterForDrag(...)
    S[self].drag = { ... }
end
function Frame:StartMoving()
    S[self].moving = true
end
function Frame:StartSizing(point)
    S[self].sizing = point or "BOTTOMRIGHT"
end
function Frame:StopMovingOrSizing()
    S[self].moving, S[self].sizing = false, nil
end
function Frame:SetID(id)
    S[self].id = id
end
function Frame:GetID()
    return S[self].id or 0
end
function Frame:IsMouseOver()
    return STUB.mouseOver == self
end
function Frame:IsForbidden()
    return false
end
function Frame:IsProtected()
    return S[self].protected == true, S[self].protected == true
end
function Frame:SetClipsChildren(on)
    S[self].clips = on
end
function Frame:SetFlattensRenderLayers(on)
    S[self].flattens = on
end

-- Backdrop methods (BackdropTemplate / TooltipBackdropTemplate mix them in).
local Backdrop = {}
function Backdrop:SetBackdrop(info)
    S[self].backdrop = info
end
function Backdrop:SetBackdropColor(r, g, b, a)
    S[self].backdropColor = { r, g, b, a }
end
function Backdrop:SetBackdropBorderColor(r, g, b, a)
    S[self].backdropBorder = { r, g, b, a }
end
function Backdrop:ApplyBackdrop() end

-- Button ---------------------------------------------------------------------------------------------------------------

local Button = class("Button", "Frame")
local function textureSetter(field)
    return function(self, file)
        local t = S[self][field] or self:CreateTexture()
        S[self][field] = t
        t:SetTexture(file)
    end
end
Button.SetNormalTexture = textureSetter("normal")
Button.SetPushedTexture = textureSetter("pushed")
Button.SetHighlightTexture = textureSetter("highlight")
Button.SetDisabledTexture = textureSetter("disabled")
local function atlasSetter(field)
    return function(self, atlas)
        local t = S[self][field] or self:CreateTexture()
        S[self][field] = t
        t:SetAtlas(atlas)
    end
end
Button.SetNormalAtlas = atlasSetter("normal")
Button.SetPushedAtlas = atlasSetter("pushed")
Button.SetHighlightAtlas = atlasSetter("highlight")
Button.SetDisabledAtlas = atlasSetter("disabled")
function Button:GetNormalTexture()
    return S[self].normal
end
function Button:GetPushedTexture()
    return S[self].pushed
end
function Button:GetHighlightTexture()
    return S[self].highlight
end
function Button:GetDisabledTexture()
    return S[self].disabled
end
function Button:RegisterForClicks(...)
    S[self].clicks = { ... }
end
function Button:SetEnabled(on)
    S[self].disabledState = not on
end
function Button:Enable()
    self:SetEnabled(true)
end
function Button:Disable()
    self:SetEnabled(false)
end
function Button:IsEnabled()
    return not S[self].disabledState
end
function Button:GetFontString()
    local s = S[self]
    if not s.fontString then
        s.fontString = self:CreateFontString()
    end
    return s.fontString
end
function Button:SetFontString(fs)
    S[self].fontString = fs
end
function Button:SetText(text)
    self:GetFontString():SetText(text)
end
function Button:GetText()
    return S[self].fontString and S[self].fontString:GetText()
end
function Button:SetFormattedText(fmt, ...)
    self:SetText(string.format(fmt, ...))
end
function Button:SetNormalFontObject(font)
    S[self].normalFont = font
end
function Button:SetHighlightFontObject(font)
    S[self].highlightFont = font
end
function Button:SetDisabledFontObject(font)
    S[self].disabledFont = font
end
function Button:GetTextWidth()
    return self:GetFontString():GetStringWidth()
end
function Button:LockHighlight()
    S[self].locked = true
end
function Button:UnlockHighlight()
    S[self].locked = false
end
function Button:SetButtonState(state, lock)
    S[self].buttonState = state
end
function Button:SetMotionScriptsWhileDisabled(on)
    S[self].motionWhileDisabled = on
end
function Button:Click(button, down)
    if self:IsEnabled() then
        STUB.run(self, "PreClick", button or "LeftButton", down)
        STUB.run(self, "OnClick", button or "LeftButton", down)
        STUB.run(self, "PostClick", button or "LeftButton", down)
    end
end

local CheckButton = class("CheckButton", "Button")
function CheckButton:SetChecked(on)
    S[self].checked = on and true or false
end
function CheckButton:GetChecked()
    return S[self].checked == true
end
function CheckButton:Click(button, down)
    if self:IsEnabled() then
        S[self].checked = not S[self].checked
        STUB.run(self, "OnClick", button or "LeftButton", down)
    end
end
function CheckButton:SetCheckedTexture(file)
    S[self].checkedTex = file
end
function CheckButton:SetDisabledCheckedTexture(file)
    S[self].disabledCheckedTex = file
end
CheckButton.SetCheckedAtlas = atlasSetter("checkedTexture")
function CheckButton:GetCheckedTexture()
    return S[self].checkedTexture
end

-- StatusBar: SetValue accepts secrets (and makes the bar secret anchoring) --------------------------------------

local StatusBar = class("StatusBar", "Frame")
function StatusBar:SetMinMaxValues(lo, hi)
    if STUB.isSecret(lo) or STUB.isSecret(hi) then
        S[self].secretAnchor = true
    end
    S[self].min, S[self].max = lo, hi
end
function StatusBar:GetMinMaxValues()
    return S[self].min or 0, S[self].max or 1
end
function StatusBar:SetValue(v)
    if STUB.isSecret(v) then
        S[self].secretAnchor = true
    end
    S[self].value = v
end
function StatusBar:GetValue()
    return S[self].value or 0
end
function StatusBar:SetStatusBarTexture(file)
    local s = S[self]
    s.barTexture = s.barTexture or self:CreateTexture()
    if type(file) == "string" and C_Texture.GetAtlasInfo(file) then
        s.barTexture:SetAtlas(file)
    else
        s.barTexture:SetTexture(file)
    end
end
function StatusBar:GetStatusBarTexture()
    local s = S[self]
    s.barTexture = s.barTexture or self:CreateTexture()
    return s.barTexture
end
function StatusBar:SetStatusBarColor(r, g, b, a)
    S[self].barColor = { r, g, b, a or 1 }
end
function StatusBar:SetOrientation(o)
    S[self].orientation = o
end
function StatusBar:SetReverseFill(on)
    S[self].reverse = on
end
function StatusBar:SetFillStyle(style)
    S[self].fillStyle = style
end

-- Slider ---------------------------------------------------------------------------------------------------------------

local Slider = class("Slider", "Frame")
function Slider:SetMinMaxValues(lo, hi)
    S[self].min, S[self].max = lo, hi
end
function Slider:GetMinMaxValues()
    return S[self].min or 0, S[self].max or 1
end
function Slider:SetValueStep(step)
    S[self].step = step
end
function Slider:GetValueStep()
    return S[self].step or 0
end
function Slider:SetObeyStepOnDrag(on)
    S[self].obey = on
end
function Slider:SetStepsPerPage(n)
    S[self].stepsPerPage = n
end
function Slider:SetOrientation(o)
    S[self].orientation = o
end
function Slider:SetThumbTexture(file)
    S[self].thumb = file
end
function Slider:SetValue(v)
    local s = S[self]
    v = math.min(math.max(v, s.min or 0), s.max or 1)
    if v ~= s.value then
        s.value = v
        STUB.run(self, "OnValueChanged", v, false)
    end
end
function Slider:GetValue()
    return S[self].value or 0
end
function Slider:SetEnabled(on)
    S[self].disabledState = not on
end
function Slider:IsEnabled()
    return not S[self].disabledState
end
function Slider:Enable()
    self:SetEnabled(true)
end
function Slider:Disable()
    self:SetEnabled(false)
end

-- EditBox --------------------------------------------------------------------------------------------------------------

local EditBox = class("EditBox", "Frame")
function EditBox:SetText(text)
    S[self].text = tostring(text)
    STUB.run(self, "OnTextChanged", false)
end
function EditBox:GetText()
    return S[self].text or ""
end
function EditBox:Insert(text)
    self:SetText(self:GetText() .. text)
end
function EditBox:SetNumber(n)
    self:SetText(tostring(n))
end
function EditBox:GetNumber()
    return tonumber(S[self].text) or 0
end
function EditBox:SetFocus()
    STUB.focus = self
    STUB.run(self, "OnEditFocusGained")
end
function EditBox:ClearFocus()
    if STUB.focus == self then
        STUB.focus = nil
        STUB.run(self, "OnEditFocusLost")
    end
end
function EditBox:HasFocus()
    return STUB.focus == self
end
function EditBox:HighlightText(a, b)
    S[self].highlight = { a or 0, b or -1 }
end
function EditBox:SetCursorPosition(p)
    S[self].cursor = p
end
function EditBox:SetMultiLine(on)
    S[self].multiLine = on
end
function EditBox:IsMultiLine()
    return S[self].multiLine == true
end
function EditBox:SetAutoFocus(on)
    S[self].autoFocus = on
end
function EditBox:SetMaxLetters(n)
    S[self].maxLetters = n
end
function EditBox:SetNumeric(on)
    S[self].numeric = on
end
function EditBox:SetFontObject(font)
    S[self].font = font
end
function EditBox:SetTextInsets(...)
    S[self].insets = { ... }
end
function EditBox:SetJustifyH(j)
    S[self].justifyH = j
end
function EditBox:SetEnabled(on)
    S[self].disabledState = not on
end
function EditBox:IsEnabled()
    return not S[self].disabledState
end

-- ScrollFrame, Cooldown, Model -----------------------------------------------------------------------------------------

local ScrollFrame = class("ScrollFrame", "Frame")
function ScrollFrame:SetScrollChild(child)
    S[self].scrollChild = child
end
function ScrollFrame:GetScrollChild()
    return S[self].scrollChild
end
function ScrollFrame:SetVerticalScroll(v)
    S[self].vscroll = v
end
function ScrollFrame:GetVerticalScroll()
    return S[self].vscroll or 0
end
function ScrollFrame:GetVerticalScrollRange()
    return 0
end

local Cooldown = class("Cooldown", "Frame")
function Cooldown:SetCooldown(start, duration)
    if STUB.isSecret(start) or STUB.isSecret(duration) then
        error("SetCooldown: secret values are not allowed (use a duration object)", 2)
    end
    S[self].cooldown = { start, duration }
end
function Cooldown:Clear()
    S[self].cooldown = nil
end
function Cooldown:SetDrawEdge(on)
    S[self].drawEdge = on
end
function Cooldown:SetSwipeColor(...)
    S[self].swipe = { ... }
end
function Cooldown:SetHideCountdownNumbers(on)
    S[self].hideNumbers = on
end

class("Model", "Frame")
class("PlayerModel", "Model")

-- Tooltip --------------------------------------------------------------------------------------------------------------

local Tooltip = class("GameTooltip", "Frame")
function Tooltip:SetOwner(owner, anchor, x, y)
    local s = S[self]
    s.owner, s.anchor, s.lines = owner, anchor, {}
    self:Show()
end
function Tooltip:GetOwner()
    return S[self].owner
end
function Tooltip:IsOwned(owner)
    return S[self].owner == owner
end
function Tooltip:ClearLines()
    S[self].lines = {}
end
function Tooltip:SetText(text, r, g, b, a, wrap)
    S[self].lines = { { left = text, color = { r, g, b } } }
end
function Tooltip:AddLine(text, r, g, b, wrap)
    table.insert(S[self].lines, { left = text, color = { r, g, b }, wrap = wrap })
end
function Tooltip:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
    table.insert(S[self].lines, { left = left, right = right, color = { lr, lg, lb }, rcolor = { rr, rg, rb } })
end
function Tooltip:NumLines()
    return #(S[self].lines or {})
end
function Tooltip:SetMinimumWidth(w)
    S[self].minWidth = w
end
function Tooltip:SetPadding(...)
    S[self].padding = { ... }
end
function Tooltip:Hide()
    S[self].owner = nil
    Region.Hide(self)
end
-- Test helper: the tooltip's lines as plain strings ("left" or "left  right").
function STUB.tooltipLines(tip)
    local out = {}
    for i, l in ipairs(S[tip].lines or {}) do
        local left = STUB.isSecret(l.left) and "<secret>" or tostring(l.left)
        out[i] = l.right and (left .. "  " .. tostring(l.right)) or left
    end
    return out
end

-- Animation ------------------------------------------------------------------------------------------------------------

local AnimationGroup = class("AnimationGroup")
function AnimationGroup:CreateAnimation(kind)
    local a = new("Animation", self)
    S[a].kind = kind
    table.insert(S[self].anims, a)
    return a
end
function AnimationGroup:Play()
    S[self].playing = true
    STUB.run(self, "OnPlay")
end
function AnimationGroup:Stop()
    if S[self].playing then
        S[self].playing = false
        STUB.run(self, "OnStop")
    end
end
function AnimationGroup:Finish()
    if S[self].playing then
        S[self].playing = false
        STUB.run(self, "OnFinished")
    end
end
function AnimationGroup:IsPlaying()
    return S[self].playing == true
end
function AnimationGroup:SetLooping(mode)
    S[self].looping = mode
end
function AnimationGroup:SetToFinalAlpha(on)
    S[self].finalAlpha = on
end
AnimationGroup.SetScript = Frame.SetScript
AnimationGroup.GetScript = Frame.GetScript
AnimationGroup.HookScript = Frame.HookScript
function AnimationGroup:GetParent()
    return S[self].parent
end

local Animation = class("Animation")
for _, m in ipairs({
    "SetDuration",
    "SetStartDelay",
    "SetEndDelay",
    "SetOrder",
    "SetSmoothing",
    "SetOffset",
    "SetFromAlpha",
    "SetToAlpha",
    "SetScaleFrom",
    "SetScaleTo",
    "SetOrigin",
    "SetDegrees",
    "SetTarget",
    "SetChildKey",
}) do
    Animation[m] = function(self, ...)
        S[self][m] = { ... }
    end
end
Animation.SetScript = Frame.SetScript
Animation.GetScript = Frame.GetScript

-- Templates ------------------------------------------------------------------------------------------------------------

local templates = {}
STUB.templates = templates -- name -> function(frame); layers register addon XML templates here

local function menuRoot()
    local root = { entries = {} }
    local function add(kind)
        return function(self, text, a, b, c)
            local e = { kind = kind, text = text, a = a, b = b, c = c, entries = {} }
            e.CreateButton = root.CreateButton
            e.CreateRadio = root.CreateRadio
            e.CreateCheckbox = root.CreateCheckbox
            e.SetTooltip = function(entry, fn)
                entry.tooltip = fn
            end
            e.SetEnabled = function(entry, on)
                entry.enabled = on
            end
            table.insert(self.entries, e)
            return e
        end
    end
    root.CreateButton = add("button")
    root.CreateRadio = add("radio") -- (text, isSelected, setSelected, data)
    root.CreateCheckbox = add("checkbox")
    root.CreateTitle = add("title")
    root.CreateDivider = add("divider")
    root.CreateSpacer = add("spacer")
    root.SetScrollMode = function() end
    root.SetTag = function() end
    return root
end
STUB.menuRoot = menuRoot

local function dropdown(f)
    function f:SetupMenu(generator)
        S[self].generator = generator
        self:GenerateMenu()
    end
    function f:GenerateMenu()
        local root = menuRoot()
        S[self].generator(self, root)
        S[self].menu = root.entries
    end
    function f:SetDefaultText(text)
        S[self].defaultText = text
    end
    function f:OverrideText(text)
        S[self].overrideText = text
    end
    function f:SetSelectionText(fn)
        S[self].selectionText = fn
    end
    function f:SetEnabled(on)
        S[self].disabledState = not on
    end
    function f:IsEnabled()
        return not S[self].disabledState
    end
    function f:Update() end
end
-- Test helper: pick the menu entry with this text (radio: calls setSelected(data)).
function STUB.pick(dd, text)
    for _, e in ipairs(S[dd].menu or {}) do
        if e.text == text then
            if e.kind == "radio" then
                e.b(e.c)
            elseif e.kind == "checkbox" then
                e.b(e.c)
            else
                e.a(e.b)
            end
            dd:GenerateMenu()
            return true
        end
    end
    error("no menu entry " .. tostring(text))
end
function STUB.menuTexts(dd)
    local out = {}
    for _, e in ipairs(S[dd].menu or {}) do
        out[#out + 1] = e.text
    end
    return out
end

templates.BackdropTemplate = function(f)
    Mixin(f, Backdrop)
end
templates.TooltipBackdropTemplate = function(f)
    Mixin(f, Backdrop)
    f.NineSlice = new("Frame", f)
    function f.NineSlice:SetCenterColor(...)
        S[self].center = { ... }
    end
    function f.NineSlice:SetBorderColor(...)
        S[self].border = { ... }
    end
end
templates.UIPanelCloseButton = function(f)
    f:SetSize(24, 24)
    f:SetScript("OnClick", function(self)
        HideUIPanel(self:GetParent())
    end)
end
templates.UIPanelButtonTemplate = function(f)
    f:GetFontString()
end
templates.UIPanelButtonNoTooltipTemplate = templates.UIPanelButtonTemplate
templates.ButtonFrameTemplate = function(f)
    f.CloseButton = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    f.CloseButton:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    f.TitleContainer = new("Frame", f)
    f.TitleContainer.TitleText = f.TitleContainer:CreateFontString()
    f.Inset = new("Frame", f)
    f.Inset:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -60)
    f.Inset:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 26)
    f.PortraitContainer = new("Frame", f)
    f.Bg = f:CreateTexture()
    function f:SetTitle(text)
        self.TitleContainer.TitleText:SetText(text)
    end
    function f:SetTitleFormatted(fmt, ...)
        self:SetTitle(string.format(fmt, ...))
    end
    function f:SetPortraitToAsset(file)
        S[self].portrait = file
    end
end
templates.PortraitFrameTemplate = templates.ButtonFrameTemplate
templates.BasicFrameTemplateWithInset = function(f)
    f.CloseButton = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    f.TitleText = f:CreateFontString()
    f.Inset = new("Frame", f)
end
templates.SettingsCheckboxTemplate = function(f)
    -- 30x29, no label and no sound of its own; its mixin's OnEnter/OnLeave open an empty SettingsTooltip.
    f:SetSize(30, 29)
    Mixin(f, SettingsCheckboxMixin)
    f:SetScript("OnEnter", function(self)
        SettingsTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        S[self].mixinTooltip = true
    end)
    f:SetScript("OnLeave", function()
        SettingsTooltip:Hide()
    end)
end
templates.UICheckButtonTemplate = function(f)
    f:SetSize(32, 32)
    f.Text = f:CreateFontString()
    f.text = f.Text
end
templates.UIRadioButtonTemplate = templates.UICheckButtonTemplate
templates.MinimalSliderWithSteppersTemplate = function(f)
    f.Slider = CreateFrame("Slider", nil, f)
    f.Back = CreateFrame("Button", nil, f)
    f.Forward = CreateFrame("Button", nil, f)
    f.callbacks = {}
    function f:Init(value, lo, hi, steps, formatters)
        S[self].limits = { lo, hi, steps }
        S[self].formatters = formatters
        self.Slider:SetMinMaxValues(lo, hi)
        self.Slider:SetValueStep((hi - lo) / math.max(steps or 1, 1))
        self.Slider:SetValue(value)
    end
    function f:RegisterCallback(event, fn, owner)
        self.callbacks[event] = { fn, owner }
    end
    function f:SetValue(v)
        self.Slider:SetValue(v)
    end
    function f:GetValue()
        return self.Slider:GetValue()
    end
    function f:SetEnabled(on)
        self.Slider:SetEnabled(on)
        S[self].disabledState = not on
    end
    function f:IsEnabled()
        return not S[self].disabledState
    end
    f.Slider:SetScript("OnValueChanged", function(_, v)
        local cb = f.callbacks[MinimalSliderWithSteppersMixin.Event.OnValueChanged]
        if cb then
            cb[1](cb[2], v)
        end
    end)
end
templates.WowStyle1DropdownTemplate = dropdown
templates.WowStyle2DropdownTemplate = dropdown
templates.WowStyle1FilterDropdownTemplate = dropdown
templates.DropdownWithSteppersTemplate = function(f)
    if not f.Dropdown then
        error("DropdownWithSteppersTemplate needs a Dropdown child (an addon XML virtual template)")
    end
    f.DecrementButton = CreateFrame("Button", nil, f)
    f.IncrementButton = CreateFrame("Button", nil, f)
    -- DropdownWithSteppersMixin:SetEnabled: the dropdown, then the arrows follow it (the stub has no selection data,
    -- so an enabled dropdown enables both). The client's host has no IsEnabled; ask its Dropdown.
    function f:SetEnabled(on)
        self.Dropdown:SetEnabled(on)
        self.DecrementButton:SetEnabled(self.Dropdown:IsEnabled())
        self.IncrementButton:SetEnabled(self.Dropdown:IsEnabled())
    end
end
-- The kit's own XML templates (Kit/Templates.xml, each named <kit.id>Kit...); the harness never parses XML.
local function kitSteppers(f)
    f.Dropdown = CreateFrame("Button", nil, f, "WowStyle2DropdownTemplate")
    templates.DropdownWithSteppersTemplate(f)
end
local KIT_TEMPLATES = { KitDropdownWithSteppersTemplate = kitSteppers }

STUB.xmlTemplates = {} -- name -> true, from the addon's own .xml files (the harness reads their names)

local function templateFor(name)
    if templates[name] then
        return templates[name]
    end
    if not STUB.xmlTemplates[name] then
        return nil
    end
    for suffix, fn in pairs(KIT_TEMPLATES) do
        if #name > #suffix and string.sub(name, -#suffix) == suffix then
            return fn
        end
    end
end
templates.ScrollingEditBoxTemplate = function(f)
    local box = CreateFrame("EditBox", nil, f)
    box:SetMultiLine(true)
    f.ScrollBox = new("Frame", f)
    function f:GetEditBox()
        return box
    end
    function f:GetScrollBox()
        return f.ScrollBox
    end
    function f:SetText(text)
        box:SetText(text)
    end
    function f:GetInputText()
        return box:GetText()
    end
    function f:SetDefaultTextEnabled() end
    function f:SetDefaultText() end
end
templates.MinimalScrollBar = function(f) end
templates.ScrollFrameTemplate = function(f)
    f.ScrollBar = new("Frame", f)
end
templates.UIPanelScrollFrameTemplate = templates.ScrollFrameTemplate
templates.InputBoxTemplate = function(f) end
templates.PanelTopTabButtonTemplate = function(f)
    f.Text = f:GetFontString()
end
templates.PanelTabButtonTemplate = templates.PanelTopTabButtonTemplate
-- Like the client's: Init(target, minW, minH, maxW, maxH); mouse down starts sizing the target from its bottom
-- right, mouse up stops it (hook OnMouseUp to save where it ended).
templates.PanelResizeButtonTemplate = function(f)
    function f:Init(target, ...)
        S[self].target, S[self].limits = target, { ... }
    end
    f:SetScript("OnMouseDown", function(self)
        if S[self].target then
            S[self].target:StartSizing("BOTTOMRIGHT", true)
        end
    end)
    f:SetScript("OnMouseUp", function(self)
        if S[self].target then
            S[self].target:StopMovingOrSizing()
        end
    end)
end
templates.GameTooltipTemplate = function(f) end
templates.SecureHandlerStateTemplate = function(f)
    S[f].protected = true
end

local function applyTemplates(f, template)
    if not template then
        return
    end
    for name in string.gmatch(template, "[^,%s]+") do
        local fn = templateFor(name)
        if STUB.missing[name] or not fn then
            error('CreateFrame: unknown template "' .. name .. '"', 4) -- 4: past pcall and CreateFrame, at its caller
        end
        fn(f)
    end
end

local CREATABLE = {
    Frame = "Frame",
    EventFrame = "Frame",
    DropdownButton = "Button",
    Button = "Button",
    CheckButton = "CheckButton",
    StatusBar = "StatusBar",
    Slider = "Slider",
    EditBox = "EditBox",
    ScrollFrame = "ScrollFrame",
    Cooldown = "Cooldown",
    GameTooltip = "GameTooltip",
    Model = "Model",
    PlayerModel = "PlayerModel",
}
function CreateFrame(kind, name, parent, template, id)
    local className = CREATABLE[kind]
    if not className then
        error('CreateFrame: unknown frame type "' .. tostring(kind) .. '"', 2)
    end
    local before, mark = name and rawget(_G, name), #STUB.frames
    local f = new(className, parent, name)
    STUB.frames[#STUB.frames + 1] = f
    local ok, err = pcall(applyTemplates, f, template)
    if not ok then
        -- The client creates nothing when a template fails: drop the frame, whatever the template built under it,
        -- its parent's reference and its global name, then raise as before.
        for i = #STUB.frames, mark + 1, -1 do
            STUB.frames[i] = nil
        end
        local siblings = parent and S[parent] and S[parent].children
        for i = #(siblings or {}), 1, -1 do
            if siblings[i] == f then
                table.remove(siblings, i)
                break
            end
        end
        if name then
            _G[name] = before
        end
        error(err, 0)
    end
    if id then
        f:SetID(id)
    end
    return f
end

-- Run a script and its hooks (what the client does when the script fires).
function STUB.run(obj, script, ...)
    local s = S[obj]
    local fn = s.scripts[script]
    if fn then
        fn(obj, ...)
    end
    for _, hook in ipairs(s.hooks[script] or {}) do
        hook(obj, ...)
    end
end

-- Dispatch an event to every frame registered for it (in creation order), honouring unit filters.
function STUB.fire(event, ...)
    local unit = ...
    for _, f in ipairs(STUB.frames) do
        local reg = S[f].events[event]
        if reg and (reg == true or tContains(reg, unit)) then
            STUB.run(f, "OnEvent", event, ...)
        end
    end
end

-- Run n frames of dt seconds: timers, then OnUpdate on every visible frame that has one.
function STUB.tick(dt, n)
    for _ = 1, n or 1 do
        STUB.advance(dt)
        for _, f in ipairs(STUB.frames) do
            if f:IsVisible() and (S[f].scripts.OnUpdate or S[f].hooks.OnUpdate) then
                STUB.run(f, "OnUpdate", dt)
            end
        end
    end
end

-- Frames (made after the stub) that have an OnUpdate script, and events registered by them.
function STUB.onUpdateCount()
    local n = 0
    for i = STUB.base + 1, #STUB.frames do
        local f = STUB.frames[i]
        if S[f].scripts.OnUpdate or (S[f].hooks.OnUpdate and #S[f].hooks.OnUpdate > 0) then
            n = n + 1
        end
    end
    return n
end
function STUB.registeredEvents()
    local out = {}
    for i = STUB.base + 1, #STUB.frames do
        for event in pairs(S[STUB.frames[i]].events) do
            out[event] = (out[event] or 0) + 1
        end
    end
    return out
end
function STUB.visibleCount()
    local n = 0
    for i = STUB.base + 1, #STUB.frames do
        if STUB.frames[i]:IsVisible() then
            n = n + 1
        end
    end
    return n
end

-- Mark a frame restricted (nameplates are): measuring it raises.
function STUB.restrict(frame)
    S[frame].restricted = true
    return frame
end

-- Combat: sets InCombatLockdown and fires the regen events.
function STUB.setCombat(on)
    if STUB.combat ~= on then
        STUB.combat = on
        STUB.fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
    end
end

-- Esc: the client hides every shown frame named in UISpecialFrames.
function STUB.escape()
    for _, name in ipairs(UISpecialFrames) do
        local f = _G[name]
        if f and f:IsShown() then
            f:Hide()
        end
    end
end

-- Globals the client provides ----------------------------------------------------------------------------------------

UIParent = new("Frame", nil, "UIParent")
S[UIParent].fixedRect = { 0, 0, STUB.screen[1], STUB.screen[2] }
WorldFrame = new("Frame", nil, "WorldFrame")
S[WorldFrame].fixedRect = { 0, 0, STUB.screen[1], STUB.screen[2] }
Minimap = new("Frame", UIParent, "Minimap")
Minimap:SetSize(200, 200)
Minimap:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, -20)
GameTooltip = new("GameTooltip", UIParent, "GameTooltip")
GameTooltip:Hide()
SettingsTooltip = new("GameTooltip", UIParent, "SettingsTooltip")
SettingsTooltip:Hide()
for _, f in ipairs({ UIParent, WorldFrame, Minimap, GameTooltip, SettingsTooltip }) do
    STUB.frames[#STUB.frames + 1] = f
end

local function fontObject(name)
    local f = { name = name }
    function f:GetFont()
        return "Fonts\\FRIZQT__.TTF", 12, ""
    end
    function f:GetName()
        return name
    end
    _G[name] = f
end
for _, n in ipairs({
    "GameFontNormal",
    "GameFontHighlight",
    "GameFontDisable",
    "GameFontNormalSmall",
    "GameFontHighlightSmall",
    "GameFontDisableSmall",
    "GameFontNormalLarge",
    "GameFontHighlightLarge",
    "GameFontNormalHuge",
    "GameFontRed",
    "GameFontGreen",
    "ChatFontNormal",
    "NumberFontNormal",
    "SystemFont_Shadow_Med1",
}) do
    fontObject(n)
end

DEFAULT_CHAT_FRAME = {
    AddMessage = function(_, msg)
        chat(STUB.isSecret(msg) and "<secret>" or msg)
    end,
}
SlashCmdList = {}
UISpecialFrames = {}
StaticPopupDialogs = {}
function StaticPopup_Show(which, ...)
    STUB.popups[#STUB.popups + 1] = which
    taint("StaticPopup_Show (unconfirmed controller taint)")
end
function StaticPopup_Hide() end

-- Panels: calling these from addon code taints on Forever (HideUIPanel is blocked in combat).
function ShowUIPanel(f)
    taint("ShowUIPanel")
    if f then
        f:Show()
    end
end
function HideUIPanel(f)
    if STUB.combat then
        STUB.blocked[#STUB.blocked + 1] = "HideUIPanel"
        return
    end
    if f then
        f:Hide()
    end
end
for _, name in ipairs({ "ToggleCharacter", "OpenWorldMap", "OpenAllBags", "ToggleGameMenu" }) do
    _G[name] = function()
        taint(name)
    end
end

function InCombatLockdown()
    return STUB.combat
end

-- Settings (canvas categories) and the panel.
SettingsPanel = new("Frame", UIParent, "SettingsPanel")
SettingsPanel:Hide()
function SettingsPanel:Close(skipConfirm)
    self:Hide()
end
STUB.frames[#STUB.frames + 1] = SettingsPanel
local categoryN = 0
Settings = {
    RegisterCanvasLayoutCategory = function(frame, name)
        categoryN = categoryN + 1
        local id = categoryN
        local cat = { name = name, frame = frame, ID = id }
        function cat:GetID()
            return id
        end
        function cat:GetName()
            return name
        end
        return cat
    end,
    RegisterAddOnCategory = function(cat)
        STUB.settingsCategory = cat
    end,
    OpenToCategory = function(id)
        if STUB.combat then
            taint("Settings.OpenToCategory in combat")
        end
        STUB.settingsOpened[#STUB.settingsOpened + 1] = id
        SettingsPanel:Show()
        return true
    end,
}
C_SettingsUtil = {
    OpenSettingsPanel = function(id)
        Settings.OpenToCategory(id)
    end,
}
SettingsCheckboxMixin = {}
MinimalSliderWithSteppersMixin = { Event = { OnValueChanged = "OnValueChanged" } }
function securecallfunction(fn, ...)
    return fn(...)
end
function securecall(fn, ...)
    if type(fn) == "string" then
        fn = _G[fn]
    end
    return fn(...)
end

-- hooksecurefunc: real post-hook behaviour, recorded in STUB.hooks.
function hooksecurefunc(a, b, c)
    local tbl, name, fn = a, b, c
    if type(a) == "string" then
        tbl, name, fn = _G, a, b
    end
    local orig = tbl[name]
    if type(orig) ~= "function" then
        error("hooksecurefunc: " .. tostring(name) .. " is not a function", 2)
    end
    STUB.hooks[#STUB.hooks + 1] = name
    tbl[name] = function(...)
        local r = { orig(...) }
        fn(...)
        return unpack(r)
    end
end

-- Menus
MenuUtil = {
    CreateContextMenu = function(owner, generator)
        local root = menuRoot()
        generator(owner, root)
        STUB.contextMenu = root.entries
        return root
    end,
}
ScrollUtil = {
    RegisterScrollBoxWithScrollBar = function() end,
    AddManagedScrollBarVisibilityBehavior = function() end,
}
function PanelTemplates_SelectTab(tab)
    S[tab].selected = true
end
function PanelTemplates_DeselectTab(tab)
    S[tab].selected = false
end
function PanelTemplates_TabResize() end
function ButtonFrameTemplate_HidePortrait() end
function ButtonFrameTemplate_HideButtonBar() end
function ButtonFrameTemplate_HideAttic() end
function GameTooltip_SetTitle(tip, text)
    tip:SetText(text)
end
function GameTooltip_AddNormalLine(tip, text)
    tip:AddLine(text)
end
function GameTooltip_AddHighlightLine(tip, text)
    tip:AddLine(text)
end
function GameTooltip_AddInstructionLine(tip, text)
    tip:AddLine(text)
end
function GameTooltip_AddColoredLine(tip, text, color)
    tip:AddLine(text)
end

-- Colours
local Color = {}
Color.__index = Color
function Color:GetRGB()
    return self.r, self.g, self.b
end
function Color:GetRGBA()
    return self.r, self.g, self.b, self.a
end
function Color:GenerateHexColor()
    return string.format(
        "ff%02x%02x%02x",
        math.floor(self.r * 255 + 0.5),
        math.floor(self.g * 255 + 0.5),
        math.floor(self.b * 255 + 0.5)
    )
end
function Color:WrapTextInColorCode(text)
    return "|c" .. self:GenerateHexColor() .. text .. "|r"
end
function CreateColor(r, g, b, a)
    return setmetatable({ r = r, g = g, b = b, a = a or 1 }, Color)
end
NORMAL_FONT_COLOR = CreateColor(1, 0.82, 0)
HIGHLIGHT_FONT_COLOR = CreateColor(1, 1, 1)
GRAY_FONT_COLOR = CreateColor(0.5, 0.5, 0.5)
GREEN_FONT_COLOR = CreateColor(0.1, 1, 0.1)
RED_FONT_COLOR = CreateColor(1, 0.1, 0.1)

-- Sounds
SOUNDKIT = {
    IG_MAINMENU_OPTION_CHECKBOX_ON = 856,
    IG_MAINMENU_OPTION_CHECKBOX_OFF = 857,
    IG_MAINMENU_OPEN = 850,
    IG_MAINMENU_CLOSE = 851,
    U_CHAT_SCROLL_BUTTON = 1115,
    IG_CHARACTER_INFO_TAB = 841,
}
function PlaySound(id, channel)
    STUB.sounds[#STUB.sounds + 1] = id
    return true, 1
end
function PlaySoundFile(file, channel)
    STUB.sounds[#STUB.sounds + 1] = file
    return true, 1
end

-- CVars: STUB.cvars holds what tests read and set (strings, as the client stores them; unknown names read nil).
STUB.cvars = {}
C_CVar = {
    GetCVar = function(name)
        return STUB.cvars[name]
    end,
    SetCVar = function(name, value)
        STUB.cvars[name] = tostring(value)
        return true
    end,
}
GetCVar, SetCVar = C_CVar.GetCVar, C_CVar.SetCVar

-- Screenshot() counts shots in STUB.screenshots; STUB.screenshotFails makes it throw (a client that refuses).
STUB.screenshots, STUB.screenshotFails = 0, false
function Screenshot()
    if STUB.screenshotFails then
        error("Screenshot refused", 2)
    end
    STUB.screenshots = STUB.screenshots + 1
end

-- The colour picker the client shows through SetupColorPickerAndShow(info). A test moves the colour by setting
-- ColorPickerFrame.rgb and calling ColorPickerFrame.info.swatchFunc(), or cancels with info.cancelFunc().
ColorPickerFrame = CreateFrame("Frame", "ColorPickerFrame", UIParent)
ColorPickerFrame:Hide()
ColorPickerFrame.rgb = { 1, 1, 1 }
function ColorPickerFrame:SetupColorPickerAndShow(info)
    self.info = info
    self.rgb = { info.r, info.g, info.b }
    self:Show()
end
function ColorPickerFrame:GetColorRGB()
    return self.rgb[1], self.rgb[2], self.rgb[3]
end

-- The client's bit library (Lua 5.1 has none): 32-bit unsigned results.
local TWO32 = 4294967296
local function bitwise(a, b, keep)
    a, b = math.floor(a) % TWO32, math.floor(b) % TWO32
    local r, p = 0, 1
    for _ = 1, 32 do
        local x, y = a % 2, b % 2
        if keep(x, y) then
            r = r + p
        end
        a, b, p = (a - x) / 2, (b - y) / 2, p * 2
    end
    return r
end
bit = {
    band = function(a, b)
        return bitwise(a, b, function(x, y)
            return x == 1 and y == 1
        end)
    end,
    bor = function(a, b)
        return bitwise(a, b, function(x, y)
            return x == 1 or y == 1
        end)
    end,
    bxor = function(a, b)
        return bitwise(a, b, function(x, y)
            return x ~= y
        end)
    end,
    lshift = function(a, n)
        return (math.floor(a) % TWO32) * 2 ^ n % TWO32
    end,
    rshift = function(a, n)
        return math.floor((math.floor(a) % TWO32) / 2 ^ n)
    end,
}

-- Atlases: the ones the kit and the rules rely on. Tests delete entries to exercise fallbacks.
STUB.atlases = {}
for _, a in ipairs({
    "checkbox-minimal",
    "checkmark-minimal",
    "checkmark-minimal-disabled",
    "ui-castingbar-background",
    "ui-castingbar-filling-standard",
    "ui-castingbar-frame",
    "common-icon-undo",
    "common-icon-undo-disable",
    "talents-button-undo",
    "minimal-scrollbar-arrow-top",
    "minimal-scrollbar-arrow-bottom",
    "transmog-icon-revert",
}) do
    STUB.atlases[a] = { width = 16, height = 16, file = 0 }
end
C_Texture = {
    GetAtlasInfo = function(name)
        return STUB.atlases[name]
    end,
}

-- Add-ons: harness fills STUB.addons from the .toc.
C_AddOns = {
    GetAddOnMetadata = function(name, field)
        local a = STUB.addons[name]
        return a and a.headers[field]
    end,
    IsAddOnLoaded = function(name)
        local a = STUB.addons[name]
        return a ~= nil and a.loaded == true, a ~= nil and a.loaded == true
    end,
    GetAddOnEnableState = function(name)
        return STUB.addons[name] and 2 or 0
    end,
}

function GetBuildInfo()
    return "1.60.1", "70532", "Dec 1 2026", 16001
end
WOW_PROJECT_ID, WOW_PROJECT_MAINLINE, WOW_PROJECT_CAMELOT = 18, 1, 18
function GetScreenWidth()
    return STUB.screen[1]
end
function GetScreenHeight()
    return STUB.screen[2]
end
function GetPhysicalScreenSize()
    return STUB.screen[1], STUB.screen[2]
end
function GetCursorPosition()
    return STUB.cursor[1], STUB.cursor[2]
end
function GetMouseFoci()
    return { STUB.mouseOver }
end
function IsShiftKeyDown()
    return STUB.mods.shift
end
function IsControlKeyDown()
    return STUB.mods.ctrl
end
function IsAltKeyDown()
    return STUB.mods.alt
end
function IsModifierKeyDown()
    return STUB.mods.shift or STUB.mods.ctrl or STUB.mods.alt
end

-- Units: STUB.units[token] = { name, health, healthMax, power, level, guid, class, combat, exists }.
-- Defaults follow Forever: player health and power are secret, solo, in the open world, always.
STUB.units.player = {
    name = "Aria",
    health = STUB.secret(1000),
    healthMax = 1000,
    power = STUB.secret(100),
    powerMax = 100,
    level = 10,
    guid = "Player-0-00000001",
    class = "PALADIN",
    exists = true,
}
local function unit(token)
    return STUB.units[token]
end
function UnitExists(token)
    local u = unit(token)
    return u ~= nil and u.exists ~= false
end
function UnitName(token)
    local u = unit(token)
    return u and u.name, u and u.surname
end
function UnitNameUnmodified(token)
    return UnitName(token)
end
function UnitGUID(token)
    local u = unit(token)
    return u and u.guid
end
function UnitHealth(token)
    local u = unit(token)
    return u and u.health or 0
end
function UnitHealthMax(token)
    local u = unit(token)
    return u and u.healthMax or 0
end
function UnitHealthPercent(token)
    local u = unit(token)
    if not u then
        return 0
    end
    if STUB.isSecret(u.health) or STUB.isSecret(u.healthMax) then
        return STUB.secret(100)
    end
    return u.health / u.healthMax * 100
end
function UnitPower(token)
    local u = unit(token)
    return u and u.power or 0
end
function UnitPowerMax(token)
    local u = unit(token)
    return u and u.powerMax or 0
end
function UnitLevel(token)
    local u = unit(token)
    return u and u.level or 0
end
function UnitClass(token)
    local u = unit(token)
    return u and u.class, u and u.class, 2
end
function UnitAffectingCombat(token)
    local u = unit(token)
    return (token == "player" and STUB.combat) or (u and u.combat) or false
end
function UnitIsDead(token)
    local u = unit(token)
    return u and u.dead or false
end
function UnitCanAttack(a, b)
    local u = unit(b)
    return u and u.hostile or false
end
function UnitIsUnit(a, b)
    return a == b or (UnitGUID(a) ~= nil and UnitGUID(a) == UnitGUID(b))
end
function GetRealmName()
    return "Testrealm"
end

C_NamePlate = {
    GetNamePlateForUnit = function(token)
        return STUB.plates[token]
    end,
    GetNamePlates = function()
        local out = {}
        for _, p in pairs(STUB.plates) do
            out[#out + 1] = p
        end
        return out
    end,
}
-- Test helper: a restricted nameplate for a unit token.
function STUB.addPlate(token)
    local p = new("Frame", WorldFrame)
    p:SetSize(120, 30)
    p:SetPoint("CENTER", WorldFrame, "CENTER", 0, 100)
    STUB.frames[#STUB.frames + 1] = p
    STUB.restrict(p)
    STUB.plates[token] = p
    return p
end

-- LibStub: a recording fake (the harness never loads Libs/). LibDBIcon keeps db.hide in step like the real one.
STUB.libs, STUB.icons = {}, {}
STUB.libs["LibDataBroker-1.1"] = {
    NewDataObject = function(_, name, object)
        object.name = name
        STUB.libs["LibDataBroker-1.1"].objects = STUB.libs["LibDataBroker-1.1"].objects or {}
        STUB.libs["LibDataBroker-1.1"].objects[name] = object
        return object
    end,
    GetDataObjectByName = function(self, name)
        return self.objects and self.objects[name]
    end,
}
local dbicon = {}
STUB.libs["LibDBIcon-1.0"] = dbicon
function dbicon:Register(name, object, db)
    local button = new("Button", Minimap, "LibDBIcon10_" .. name)
    STUB.frames[#STUB.frames + 1] = button
    STUB.icons[name] = { object = object, db = db, button = button }
    button:SetShown(not (db and db.hide))
end
function dbicon:IsRegistered(name)
    return STUB.icons[name] ~= nil
end
function dbicon:Show(name)
    local i = STUB.icons[name]
    if i then
        i.button:Show()
    end
end
function dbicon:Hide(name)
    local i = STUB.icons[name]
    if i then
        i.button:Hide()
    end
end
function dbicon:Refresh(name, db)
    local i = STUB.icons[name]
    if i then
        i.db = db or i.db
        i.button:SetShown(not (i.db and i.db.hide))
    end
end
function dbicon:GetMinimapButton(name)
    return STUB.icons[name] and STUB.icons[name].button
end
LibStub = setmetatable({}, {
    __call = function(_, name, silent)
        local lib = STUB.libs[name]
        if not lib and not silent then
            error("Cannot find a library instance of " .. tostring(name), 2)
        end
        return lib
    end,
})
function LibStub:GetLibrary(name, silent)
    return LibStub(name, silent)
end

Enum = {}

-- Frames that existed before the addon loaded; counts above only look at later ones.
STUB.base = #STUB.frames
