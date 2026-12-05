-- SPDX-License-Identifier: GPL-3.0-or-later
-- preview_stub.lua: a geometry-aware WoW API stub for dev/preview.py (Lua 5.1, run by lupa).
-- Frames and textures record layout (anchors, sizes), draw state (strata, level, layer, blend, colour,
-- texcoords, rotation, masks, clipping) and PV.dump() lists every visible texture for the compositor.
-- Coordinates are WoW's (y up); the scene is W x H "pixels" with the origin at the bottom-left.
-- Unknown methods are permissive (see GHOST), unknown globals stay nil so a call to a missing
-- global function surfaces as a clear error in PV.errors.

PV = {}
local PV = PV
local G = _G
local floor = math.floor

PV.clock = 0
PV.errors, PV.errseen, PV.printed = {}, {}, {}
PV.frames, PV.textures, PV.timers, PV.actions = {}, {}, {}, {}
PV.fontstrings = {}
PV.W, PV.H = 560, 280
local nextId = 0
local function newId()
    nextId = nextId + 1
    return nextId
end

-- Errors ---------------------------------------------------------------------------

local function report(ctx, msg)
    msg = tostring(msg)
    local g = msg:match("attempt to call global '([^']+)'")
    if g then
        msg = "addon called a global function the stub does not define: " .. g .. "  [" .. msg .. "]"
    end
    local key = ctx .. "|" .. msg
    if not PV.errseen[key] then
        PV.errseen[key] = true
        PV.errors[#PV.errors + 1] = ctx .. ": " .. msg
    end
end

local function guard(ctx, fn, ...)
    local n, a = select("#", ...), { ... }
    local ok, err = xpcall(function()
        return fn(unpack(a, 1, n))
    end, function(e)
        return tostring(e)
    end)
    if not ok then
        report(ctx, err)
    end
    return ok
end
PV.guard = guard

-- WoW's global aliases -------------------------------------------------------------

for _, n in ipairs({
    "abs",
    "acos",
    "asin",
    "atan",
    "atan2",
    "ceil",
    "cos",
    "deg",
    "exp",
    "floor",
    "log",
    "log10",
    "max",
    "min",
    "rad",
    "random",
    "randomseed",
    "sin",
    "sqrt",
    "tan",
    "fmod",
}) do
    G[n] = G[n] or math[n]
end
G.mod = function(a, b)
    return a % b
end
for k, v in pairs({
    strbyte = string.byte,
    strchar = string.char,
    strfind = string.find,
    strlen = string.len,
    strlower = string.lower,
    strmatch = string.match,
    strrep = string.rep,
    strrev = string.reverse,
    strsub = string.sub,
    strupper = string.upper,
    gmatch = string.gmatch,
    gsub = string.gsub,
    format = string.format,
    tinsert = table.insert,
    tremove = table.remove,
    sort = table.sort,
}) do
    G[k] = v
end
G.wipe = function(t)
    for k in pairs(t) do
        t[k] = nil
    end
    return t
end
table.wipe = G.wipe
G.strtrim = function(s, chars)
    chars = chars or " \t\r\n"
    local c = "[" .. chars:gsub("[%]%^%-%%]", "%%%0") .. "]"
    return (s:gsub("^" .. c .. "+", ""):gsub(c .. "+$", ""))
end
G.strsplit = function(delim, s, pieces)
    local out, pos = {}, 1
    while true do
        if pieces and #out >= pieces - 1 then
            break
        end
        local a, b = s:find(delim, pos, true)
        if not a then
            break
        end
        out[#out + 1] = s:sub(pos, a - 1)
        pos = b + 1
    end
    out[#out + 1] = s:sub(pos)
    return unpack(out)
end
G.strjoin = function(delim, ...)
    local t = { ... }
    for i = 1, select("#", ...) do
        t[i] = tostring(t[i])
    end
    return table.concat(t, delim)
end
G.strconcat = function(...)
    return strjoin("", ...)
end
G.tostringall = function(...)
    local t = { ... }
    for i = 1, select("#", ...) do
        t[i] = tostring(t[i])
    end
    return unpack(t)
end
string.trim, string.split = G.strtrim, function(s, d, p)
    return strsplit(d, s, p)
end
if os then
    G.time, G.date = os.time, os.date
end
G.debugprofilestop = function()
    return PV.clock * 1000
end

local function bitop(a, b, f)
    local r, p = 0, 1
    a, b = floor(a), floor(b)
    for _ = 1, 32 do
        local x, y = a % 2, b % 2
        if f(x, y) then
            r = r + p
        end
        a, b, p = (a - x) / 2, (b - y) / 2, p * 2
    end
    return r
end
bit = {
    band = function(a, b, ...)
        local r = bitop(a, b, function(x, y)
            return x == 1 and y == 1
        end)
        if ... then
            return bit.band(r, ...)
        end
        return r
    end,
    bor = function(a, b, ...)
        local r = bitop(a, b, function(x, y)
            return x == 1 or y == 1
        end)
        if ... then
            return bit.bor(r, ...)
        end
        return r
    end,
    bxor = function(a, b)
        return bitop(a, b, function(x, y)
            return x ~= y
        end)
    end,
    bnot = function(a)
        return -1 - a
    end,
    lshift = function(a, n)
        return (a * 2 ^ n) % 2 ^ 32
    end,
    rshift = function(a, n)
        return floor(a / 2 ^ n)
    end,
}

-- Permissive objects -----------------------------------------------------------------
-- GHOST: callable (returns nothing), any capitalised key yields GHOST again, lowercase keys are nil.
-- That mimics WoW widgets well enough: Methods and template parentKeys are PascalCase, own fields are not.

local GHOST = {}
setmetatable(GHOST, {
    __index = function(_, k)
        if type(k) == "string" and k:match("^%u") then
            return GHOST
        end
    end,
    __call = function() end,
    __newindex = function() end,
})
PV.GHOST = GHOST

-- Widget methods a strict (scene) object may be asked for, doing nothing.
local NOOP = {}
for w in
    ([[EnableMouse EnableMouseWheel EnableKeyboard SetToplevel SetMovable SetResizable SetClampedToScreen
    SetClampRectInsets SetHitRectInsets RegisterForClicks RegisterForDrag SetPropagateKeyboardInput
    SetFixedFrameStrata SetFixedFrameLevel SetIgnoreParentAlpha SetIgnoreParentScale SetID Raise Lower StartMoving
    StopMovingOrSizing SetUserPlaced SetDontSavePosition SetResizeBounds SetBackdrop SetBackdropColor
    SetBackdropBorderColor SetFlattensRenderLayers SetIsFrameBuffer SetHighlightTexture SetNormalTexture
    SetPushedTexture SetDisabledTexture SetNormalFontObject SetHighlightFontObject LockHighlight UnlockHighlight
    SetEnabled Enable Disable SetAttribute SetOrientation SetReverseFill SetFillStyle SetStatusBarColor SetFont
    SetFontObject SetTextColor SetJustifyH SetJustifyV SetWordWrap CreateAnimationGroup SetSnapToPixelGrid
    SetTexelSnappingBias SetHorizTile SetVertTile SetGradient SetDesaturated SetMouseClickEnabled SetMouseMotionEnabled
    SetHyperlinksEnabled SetClipsChildren GetChildren GetRegions GetNumChildren GetNumRegions IsMouseOver
    SetFrameRef ClearFocus SetFocus]]):gmatch("%S+")
do
    NOOP[w] = true
end

local Methods = {}
local OBJ = {}
OBJ.__index = function(t, k)
    local m = Methods[k]
    if m ~= nil then
        return m
    end
    if type(k) == "string" and k:match("^%u") then
        local r = rawget(t, "_r")
        if r and (not r.strict or NOOP[k]) then
            return GHOST
        end
    end
end

local function newObj(kind, name, parent, strict)
    local o = setmetatable({}, OBJ)
    o._r = {
        kind = kind,
        name = name,
        parent = parent,
        points = {},
        shown = true,
        alpha = 1,
        scripts = {},
        ev = {},
        id = newId(),
        strict = strict,
        scale = 1,
    }
    return o
end

-- Geometry -------------------------------------------------------------------------------
-- A rect is l, r, t, b in WoW coordinates (t > b). Anchors give the edges; a missing edge pair
-- is completed from the explicit size. Internally rects are in scene pixels ("screen"); as in WoW, a
-- region's anchor offsets and size are in its own units (x its effective scale on screen), and its
-- GetLeft/GetWidth/... answer in its own units (screen / its effective scale). Scene `fixed` rects are
-- screen pixels whatever the scale.

local function effScale(o)
    local k = 1
    while o do
        k = k * (o._r.scale or 1)
        o = o._r.parent
    end
    return k
end

local function hrole(p)
    if p:find("LEFT") then
        return "L"
    elseif p:find("RIGHT") then
        return "R"
    end
    return "C"
end
local function vrole(p)
    if p:find("TOP") then
        return "T"
    elseif p:find("BOTTOM") then
        return "B"
    end
    return "M"
end

local function solve(a, size, lo, mid, hi)
    if a[lo] and a[hi] then
        return a[lo], a[hi]
    end
    if a[lo] and a[mid] then
        return a[lo], a[lo] + 2 * (a[mid] - a[lo])
    end
    if a[mid] and a[hi] then
        return a[hi] - 2 * (a[hi] - a[mid]), a[hi]
    end
    size = size or 0
    if a[lo] then
        return a[lo], a[lo] + size
    end
    if a[hi] then
        return a[hi] - size, a[hi]
    end
    if a[mid] then
        return a[mid] - size / 2, a[mid] + size / 2
    end
end

local rectOf
rectOf = function(o, stack)
    local r = o._r
    if r.fixed then
        return r.fixed[1], r.fixed[2], r.fixed[3], r.fixed[4]
    end
    if #r.points == 0 or stack[o] then
        return nil
    end
    stack[o] = true
    local k = effScale(o)
    local hx, vy = {}, {}
    for _, p in ipairs(r.points) do
        local rel = p.rel or r.parent
        local rl, rr, rt, rb
        if rel then
            rl, rr, rt, rb = rectOf(rel, stack)
        end
        if not rl then
            stack[o] = nil
            return nil
        end
        local hr, vr = hrole(p.relPoint), vrole(p.relPoint)
        local ax = (hr == "L" and rl) or (hr == "R" and rr) or (rl + rr) / 2
        local ay = (vr == "T" and rt) or (vr == "B" and rb) or (rt + rb) / 2
        hx[hrole(p.point)] = ax + p.x * k
        vy[vrole(p.point)] = ay + p.y * k
    end
    stack[o] = nil
    local l, rr = solve(hx, r.w and r.w * k, "L", "C", "R")
    local b, t = solve(vy, r.h and r.h * k, "B", "M", "T")
    if not (l and b) then
        return nil
    end
    return l, rr, t, b
end
local function rect(o)
    return rectOf(o, {})
end
-- the rect in the region's own units, as WoW's getters answer
local function ownRect(o)
    local l, r, t, b = rect(o)
    if not l then
        return
    end
    local k = effScale(o)
    return l / k, r / k, t / k, b / k
end

local function effShown(o)
    while o do
        if not o._r.shown then
            return false
        end
        o = o._r.parent
    end
    return true
end
local function strataOf(o)
    while o do
        if o._r.strata then
            return o._r.strata
        end
        o = o._r.parent
    end
    return "MEDIUM"
end
local function levelOf(o)
    local r = o._r
    if r.level then
        return r.level
    end
    if r.parent then
        return levelOf(r.parent) + 1
    end
    return 0
end
local function alphaOf(o)
    local a = 1
    while o do
        a = a * o._r.alpha
        o = o._r.parent
    end
    return a
end

-- Methods: common --------------------------------------------------------------------------

function Methods.GetObjectType(s)
    return s._r.kind
end
function Methods.IsObjectType(s, t)
    return s._r.kind == t or t == "Region" or (t == "Frame" and s._r.isFrame)
end
function Methods.GetName(s)
    return s._r.name
end
function Methods.GetDebugName(s)
    return s._r.name or ("<" .. s._r.kind .. s._r.id .. ">")
end
function Methods.GetParent(s)
    return s._r.parent
end
function Methods.SetParent(s, p)
    s._r.parent = p
end

local function resolveRel(rel)
    if type(rel) == "string" then
        return G[rel]
    end
    return rel
end

function Methods.SetPoint(s, point, a2, a3, a4, a5)
    local rel, relPoint, x, y
    if type(a2) == "number" then
        x, y = a2, a3
    else
        rel = resolveRel(a2)
        if type(a3) == "string" then
            relPoint, x, y = a3, a4, a5
        else
            x, y = a3, a4
        end
    end
    local pts = s._r.points
    local p = { point = point, rel = rel, relPoint = relPoint or point, x = x or 0, y = y or 0 }
    for i, q in ipairs(pts) do
        if q.point == point then
            pts[i] = p
            return
        end
    end
    pts[#pts + 1] = p
end
function Methods.ClearAllPoints(s)
    s._r.points = {}
end
function Methods.SetAllPoints(s, rel)
    rel = resolveRel(rel)
    if rel == true then
        rel = nil
    end
    s._r.points = {
        { point = "TOPLEFT", rel = rel, relPoint = "TOPLEFT", x = 0, y = 0 },
        { point = "BOTTOMRIGHT", rel = rel, relPoint = "BOTTOMRIGHT", x = 0, y = 0 },
    }
end
function Methods.GetNumPoints(s)
    return #s._r.points
end
function Methods.GetPoint(s, i)
    local p = s._r.points[i or 1]
    if p then
        return p.point, p.rel or s._r.parent, p.relPoint, p.x, p.y
    end
end
function Methods.SetSize(s, w, h)
    s._r.w, s._r.h = w, h
end
function Methods.SetWidth(s, w)
    s._r.w = w
end
function Methods.SetHeight(s, h)
    s._r.h = h
end
function Methods.GetWidth(s)
    local l, r = ownRect(s)
    if l then
        return r - l
    end
    return s._r.w or 0
end
function Methods.GetHeight(s)
    local l, r, t, b = ownRect(s)
    if l then
        return t - b
    end
    return s._r.h or 0
end
function Methods.GetSize(s)
    return s:GetWidth(), s:GetHeight()
end
function Methods.GetLeft(s)
    local l = ownRect(s)
    return l
end
function Methods.GetRight(s)
    local l, r = ownRect(s)
    return r
end
function Methods.GetTop(s)
    local l, r, t = ownRect(s)
    return t
end
function Methods.GetBottom(s)
    local l, r, t, b = ownRect(s)
    return b
end
function Methods.GetCenter(s)
    local l, r, t, b = ownRect(s)
    if l then
        return (l + r) / 2, (t + b) / 2
    end
end
function Methods.GetRect(s)
    local l, r, t, b = ownRect(s)
    if l then
        return l, b, r - l, t - b
    end
end

function Methods.IsShown(s)
    return s._r.shown
end
function Methods.IsVisible(s)
    return effShown(s)
end
function Methods.Show(s)
    local r = s._r
    if r.shown then
        return
    end
    r.shown = true
    local h = r.scripts.OnShow
    if h then
        guard("OnShow", h, s)
    end
end
function Methods.Hide(s)
    local r = s._r
    if not r.shown then
        return
    end
    r.shown = false
    local h = r.scripts.OnHide
    if h then
        guard("OnHide", h, s)
    end
end
function Methods.SetShown(s, v)
    if v then
        s:Show()
    else
        s:Hide()
    end
end
function Methods.SetAlpha(s, a)
    s._r.alpha = a
end
function Methods.GetAlpha(s)
    return s._r.alpha
end
function Methods.GetEffectiveAlpha(s)
    return alphaOf(s)
end
function Methods.SetScale(s, v)
    s._r.scale = v
end
function Methods.GetScale(s)
    return s._r.scale
end
function Methods.GetEffectiveScale(s)
    local k, o = 1, s
    while o do
        k = k * o._r.scale
        o = o._r.parent
    end
    return k
end
function Methods.IsMouseOver()
    return false
end
function Methods.IsMouseEnabled()
    return false
end

-- Methods: frames ----------------------------------------------------------------------------

function Methods.GetFrameStrata(s)
    return strataOf(s)
end
function Methods.SetFrameStrata(s, v)
    s._r.strata = v
end
function Methods.GetFrameLevel(s)
    return levelOf(s)
end
function Methods.SetFrameLevel(s, v)
    s._r.level = v
end
function Methods.SetClipsChildren(s, v)
    s._r.clips = v and true or false
end
function Methods.DoesClipChildren(s)
    return s._r.clips == true
end
function Methods.SetScript(s, k, fn)
    s._r.scripts[k] = fn
end
function Methods.GetScript(s, k)
    return s._r.scripts[k]
end
function Methods.HasScript()
    return true
end
function Methods.HookScript(s, k, fn)
    local old = s._r.scripts[k]
    if old then
        s._r.scripts[k] = function(...)
            old(...)
            return fn(...)
        end
    else
        s._r.scripts[k] = fn
    end
end
function Methods.RegisterEvent(s, e)
    s._r.ev[e] = true
end
function Methods.RegisterUnitEvent(s, e)
    s._r.ev[e] = true
end
function Methods.UnregisterEvent(s, e)
    s._r.ev[e] = nil
end
function Methods.UnregisterAllEvents(s)
    s._r.ev = {}
end
function Methods.IsEventRegistered(s, e)
    return s._r.ev[e] == true
end
function Methods.SetChecked(s, v)
    s._r.checked = v
end
function Methods.GetChecked(s)
    return s._r.checked
end
function Methods.SetValue(s, v)
    local r = s._r
    r.value = v
    local h = r.scripts.OnValueChanged
    if h then
        guard("OnValueChanged", h, s, v)
    end
end
function Methods.GetValue(s)
    return s._r.value or 0
end
function Methods.SetMinMaxValues(s, a, b)
    s._r.min, s._r.max = a, b
end
function Methods.GetMinMaxValues(s)
    return s._r.min or 0, s._r.max or 1
end
function Methods.SetText(s, t)
    s._r.text = t
end
function Methods.GetText(s)
    return s._r.text
end
function Methods.GetStringWidth(s)
    return #(s._r.text or "") * 6
end
function Methods.GetStringHeight()
    return 12
end
function Methods.GetStatusBarTexture(s)
    local r = s._r
    if not r.statusTex then
        r.statusTex = s:CreateTexture(nil, "ARTWORK")
        r.statusTex:SetAllPoints(s)
    end
    return r.statusTex
end
function Methods.SetStatusBarTexture(s, f)
    local t = s:GetStatusBarTexture()
    if f then
        t:SetTexture(f)
    end
end

local newTexture
function Methods.CreateTexture(s, name, layer, template, sublevel)
    return newTexture("Texture", name, s, layer, sublevel)
end
function Methods.CreateMaskTexture(s, name, layer, template, sublevel)
    return newTexture("MaskTexture", name, s, layer, sublevel)
end
function Methods.CreateFontString(s, name, layer)
    local o = newObj("FontString", name, s)
    o._r.layer = layer or "ARTWORK"
    PV.fontstrings[#PV.fontstrings + 1] = o
    return o
end
-- fonts are recorded (path, size, flags) so the preview can draw the text with a stand-in face
function Methods.SetFont(s, path, size, flags)
    local r = s._r
    r.font, r.fontSize, r.fontFlags = path, size, flags
    return true
end
function Methods.GetFont(s)
    local r = s._r
    return r.font, r.fontSize, r.fontFlags
end
function Methods.SetTextColor(s, cr, cg, cb, ca)
    s._r.tcol = { cr or 1, cg or 1, cb or 1, ca or 1 }
end

-- Methods: textures ----------------------------------------------------------------------------

function Methods.SetTexture(s, file, wrapH, wrapV)
    local r = s._r
    r.file, r.color, r.atlas = file, nil, nil
    r.wrapH, r.wrapV = wrapH, wrapV
end
function Methods.GetTexture(s)
    return s._r.file
end
function Methods.SetColorTexture(s, cr, cg, cb, ca)
    local r = s._r
    r.file, r.atlas = nil, nil
    r.color = { cr, cg, cb, ca or 1 }
end
function Methods.SetAtlas(s, atlas)
    local r = s._r
    r.atlas, r.file, r.color = atlas, nil, nil
end
function Methods.GetAtlas(s)
    return s._r.atlas
end
function Methods.SetBlendMode(s, m)
    s._r.blend = m
end
function Methods.GetBlendMode(s)
    return s._r.blend
end
function Methods.SetVertexColor(s, cr, cg, cb, ca)
    if type(cr) == "table" then
        cr, cg, cb, ca = cr.r or cr[1], cr.g or cr[2], cr.b or cr[3], cr.a or cr[4]
    end
    s._r.vc = { cr or 1, cg or 1, cb or 1, ca or 1 }
end
function Methods.GetVertexColor(s)
    local v = s._r.vc
    return v[1], v[2], v[3], v[4]
end
function Methods.SetRotation(s, rad)
    s._r.rot = rad or 0
end
function Methods.GetRotation(s)
    return s._r.rot
end
function Methods.SetTexCoord(s, a, b, c, d, e, f, g, h)
    if h ~= nil then -- ULx ULy LLx LLy URx URy LRx LRy: the axis-aligned bounds are used
        s._r.tc = { a, e, b, d }
    elseif a ~= nil then
        s._r.tc = { a, b, c, d }
    end
end
function Methods.GetTexCoord(s)
    local t = s._r.tc
    return t[1], t[3], t[1], t[4], t[2], t[3], t[2], t[4]
end
function Methods.SetDrawLayer(s, layer, sub)
    s._r.layer = layer or s._r.layer
    s._r.sub = sub or 0
end
function Methods.GetDrawLayer(s)
    return s._r.layer, s._r.sub
end
function Methods.AddMaskTexture(s, m)
    local ms = s._r.masks
    ms[#ms + 1] = m
end
function Methods.RemoveMaskTexture(s, m)
    local ms = s._r.masks
    for i, x in ipairs(ms) do
        if x == m then
            table.remove(ms, i)
            return
        end
    end
end
function Methods.GetNumMaskTextures(s)
    return #s._r.masks
end

newTexture = function(kind, name, parent, layer, sublevel)
    local o = newObj(kind, name, parent)
    local r = o._r
    r.layer, r.sub = layer or "ARTWORK", sublevel or 0
    r.blend, r.vc, r.tc, r.rot, r.masks = "BLEND", { 1, 1, 1, 1 }, { 0, 1, 0, 1 }, 0, {}
    if kind == "Texture" then
        PV.textures[#PV.textures + 1] = o
    end
    if name then
        G[name] = o
    end
    return o
end

-- CreateFrame ---------------------------------------------------------------------------------

local function newFrame(kind, name, parent, strict)
    local o = newObj(kind, name, parent, strict)
    o._r.isFrame = true
    PV.frames[#PV.frames + 1] = o
    if name then
        G[name] = o
    end
    return o
end

PV.newFrame = newFrame
PV.newTexture = function(...)
    return newTexture(...)
end

function CreateFrame(kind, name, parent, template)
    if type(parent) == "string" then
        parent = G[parent]
    end
    local f = newFrame(kind, name, parent)
    f._r.template = template
    return f
end

-- Timers --------------------------------------------------------------------------------------

C_Timer = {}
function C_Timer.After(d, fn)
    PV.timers[#PV.timers + 1] = { at = PV.clock + (d or 0), fn = fn }
end
function C_Timer.NewTimer(d, fn)
    local t = { at = PV.clock + (d or 0), fn = fn }
    PV.timers[#PV.timers + 1] = t
    return {
        Cancel = function()
            t.dead = true
        end,
        IsCancelled = function()
            return t.dead == true
        end,
    }
end
function C_Timer.NewTicker(d, fn, n)
    local handle = { left = n }
    local t
    t = {
        at = PV.clock + d,
        fn = function()
            if handle.dead then
                return
            end
            fn(handle)
            if handle.left then
                handle.left = handle.left - 1
                if handle.left <= 0 then
                    return
                end
            end
            if not handle.dead then
                t.at = PV.clock + d
                PV.timers[#PV.timers + 1] = t
            end
        end,
    }
    PV.timers[#PV.timers + 1] = t
    handle.Cancel = function()
        handle.dead = true
    end
    handle.IsCancelled = function()
        return handle.dead == true
    end
    return handle
end

-- Misc globals ---------------------------------------------------------------------------------

function GetTime()
    return PV.clock
end
function issecretvalue()
    return false
end
function issecrettable()
    return false
end
function hasanysecretvalues()
    return false
end
function canaccessvalue()
    return true
end
function UnitHealthMax()
    return 1000
end
function UnitHealth()
    return floor(1000 * (PV.health or 1))
end
function UnitExists()
    return true
end
function UnitName()
    return "Preview"
end
function UnitAffectingCombat()
    return false
end
function InCombatLockdown()
    return false
end
function GetCursorPosition()
    return 0, 0
end
function IsMouseButtonDown()
    return false
end
function GetMouseFoci()
    return {}
end
function GetScreenWidth()
    return PV.W
end
function GetScreenHeight()
    return PV.H
end
function GetLocale()
    return "enUS"
end
function GetBuildInfo()
    return "12.0.0", "0", "Jan 1 2026", 120000
end
function PlaySound() end
function PlaySoundFile() end
function securecallfunction(fn, ...)
    return fn(...)
end
function hooksecurefunc(a, b, c)
    local tbl, name, fn = G, a, b
    if type(a) == "table" then
        tbl, name, fn = a, b, c
    end
    local old = tbl[name]
    tbl[name] = function(...)
        local r = { old and old(...) }
        fn(...)
        return unpack(r)
    end
end
function Mixin(o, ...)
    for i = 1, select("#", ...) do
        for k, v in pairs((select(i, ...))) do
            o[k] = v
        end
    end
    return o
end
function CreateFromMixins(...)
    return Mixin({}, ...)
end
function CreateVector2D(x, y)
    return {
        x = x,
        y = y,
        GetXY = function(s)
            return s.x, s.y
        end,
        SetXY = function(s, a, b)
            s.x, s.y = a, b
        end,
    }
end
local colorMT = {
    __index = {
        GetRGB = function(s)
            return s.r, s.g, s.b
        end,
        GetRGBA = function(s)
            return s.r, s.g, s.b, s.a
        end,
        GenerateHexColor = function(s)
            return string.format("ff%02x%02x%02x", s.r * 255, s.g * 255, s.b * 255)
        end,
        WrapTextInColorCode = function(_, t)
            return t
        end,
    },
}
function CreateColor(r, g, b, a)
    return setmetatable({ r = r, g = g, b = b, a = a or 1 }, colorMT)
end
SOUNDKIT = setmetatable({}, {
    __index = function()
        return 0
    end,
})
SlashCmdList, UISpecialFrames = {}, {}
STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
WOW_PROJECT_ID, WOW_PROJECT_CAMELOT, WOW_PROJECT_MAINLINE = 18, 18, 1
PV.meta = {} -- the .toc's ## fields (preview.py fills it)
C_AddOns = {
    GetAddOnMetadata = function(_, field)
        return PV.meta[field]
    end,
    IsAddOnLoaded = function()
        return false
    end,
    GetNumAddOns = function()
        return 0
    end,
}
C_Texture = {
    GetAtlasInfo = function()
        return nil
    end,
}
C_SettingsUtil = { OpenSettingsPanel = function() end }
Settings = {
    RegisterCanvasLayoutCategory = function()
        return { ID = 1 }
    end,
    RegisterAddOnCategory = function() end,
    OpenToCategory = function() end,
}
function print(...)
    local t = { ... }
    for i = 1, select("#", ...) do
        t[i] = tostring(t[i])
    end
    PV.printed[#PV.printed + 1] = table.concat(t, " ")
end
-- chat (kit.Print): the same record, colour escapes stripped
DEFAULT_CHAT_FRAME = {
    AddMessage = function(_, msg)
        print((tostring(msg):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
    end,
}

-- Scene ------------------------------------------------------------------------------------------
-- Rects below are given in image coordinates (y down) and converted to WoW's y-up space.

function PV.scene(opts)
    local W, H = opts.W or 560, opts.H or 280
    PV.W, PV.H, PV.health = W, H, opts.health or 1
    local function fix(o, x0, y0, x1, y1)
        o._r.fixed = { x0, x1, H - y0, H - y1 }
    end

    UIParent = newFrame("Frame", "UIParent", nil, true)
    fix(UIParent, 0, 0, W, H)
    UIParent._r.strata, UIParent._r.level = "MEDIUM", 0
    WorldFrame = newFrame("Frame", "WorldFrame", nil, true)
    fix(WorldFrame, 0, 0, W, H)
    WorldFrame._r.strata, WorldFrame._r.level = "BACKGROUND", 0

    -- the minimap exists but is off to the side and hidden: its button is not part of the scene
    Minimap = newFrame("Frame", "Minimap", UIParent, true)
    fix(Minimap, W - 150, 10, W - 10, 150)
    Minimap._r.shown = false
    GameTooltip = newFrame("GameTooltip", "GameTooltip", UIParent)
    GameTooltip._r.shown = false

    -- a high-resolution scene (dev/scenes, dev/preview_scenes.lua): UIParent's scale is the capture's pixels per
    -- UIParent unit, the frames are built from the in-game probe's numbers
    if opts.hires then
        UIParent._r.scale = opts.hires.px
        return PV.BUILD[opts.build](PV.kit(opts), opts)
    end

    -- opts.frame: "easyframes" (wood.png: EasyFrames' bars, from a clip) or "blizzard" (blizzard.png: the default
    -- Forever frame, a 1.60.1 screenshot). Same portrait box in both.
    local blizz = opts.frame == "blizzard"
    PlayerFrame = newFrame("Frame", "PlayerFrame", UIParent, true)
    if blizz then
        fix(PlayerFrame, 140, 110, 410, 215)
    else
        fix(PlayerFrame, 150, 115, 410, 200)
    end
    PlayerFrame._r.strata, PlayerFrame._r.level = "LOW", 2
    -- opts.scale: PlayerFrame's own scale (Edit Mode's frame size). Its art stays the same on screen, so a correct
    -- addon renders the same at any scale; only the numbers its regions report change
    PlayerFrame._r.scale = opts.scale or 1

    -- EasyFrames: the texture reaches the ring's outer edge. Blizzard: 74 px (1.234 px per unit), its ring is wider
    local portrait = newTexture("Texture", nil, PlayerFrame, "ARTWORK")
    if blizz then
        fix(portrait, 170, 124, 244, 198)
    else
        fix(portrait, 171, 125, 243, 197)
    end
    portrait._r.strict = true
    PlayerFrame.portrait = portrait

    -- Blizzard's health StatusBar is 20 units tall in a 15-unit container that masks it
    local hb = newFrame("StatusBar", "PlayerFrameHealthBar", PlayerFrame, true)
    if blizz then
        fix(hb, 248, 154, 401, 179)
    else
        fix(hb, 245, 141, 400, 169)
    end
    hb._r.level = 3
    local fill = newTexture("Texture", nil, hb, "ARTWORK")
    fill._r.strict = true
    fill:SetPoint("TOPLEFT", hb, "TOPLEFT", 0, 0)
    fill:SetPoint("BOTTOMLEFT", hb, "BOTTOMLEFT", 0, 0)
    fill:SetWidth((blizz and 153 or 155) * PV.health / PlayerFrame._r.scale) -- own units: the same on screen
    hb.GetStatusBarTexture = function()
        return fill
    end
    PV.healthBar, PV.fill = hb, fill
    PlayerFrame_GetHealthBar = function()
        return hb
    end

    local mana = newFrame("StatusBar", "PlayerFrameManaBar", PlayerFrame, true)
    if blizz then
        fix(mana, 248, 176, 401, 188)
    else
        fix(mana, 245, 172, 400, 186)
    end
    mana._r.level = 3
    PlayerFrame_GetManaBar = function()
        return mana
    end

    if blizz then
        local box = newFrame("Frame", nil, PlayerFrame, true)
        fix(box, 248, 157, 401, 176)
        PlayerFrame_GetHealthBarContainer = function()
            return box
        end
        local badge = newTexture("Texture", nil, PlayerFrame, "ARTWORK")
        fix(badge, 157, 168, 204, 215) -- the atlas, margin included (the circle is r 18.5 at 181,191)
        PlayerFrame.PlayerFrameContent = { PlayerFrameContentMain = { LevelBackgroundCircle = badge } }
    else
        PlayerFrame_GetHealthBarContainer = nil
        PlayerFrame.EasyFrames = { healthbar = hb, manabar = mana }
    end
end

-- Loading and driving -----------------------------------------------------------------------------

function PV.loadFile(name, src, addonName, ns)
    local fn, err = loadstring(src, "@" .. name)
    if not fn then
        report("load " .. name, err)
        return
    end
    guard("load " .. name, fn, addonName, ns)
end

function PV.setSaved(var, tbl)
    G[var] = tbl
end

-- PV.onFire[event] = function: run before the event is dispatched (a scene's frames showing up at PEW, --late)
PV.onFire = {}
function PV.fire(event, ...)
    if PV.onFire[event] then
        guard("onFire " .. event, PV.onFire[event], ...)
    end
    for _, f in ipairs(PV.frames) do
        if f._r.ev[event] then
            local h = f._r.scripts.OnEvent
            if h then
                guard("event " .. event, h, f, event, ...)
            end
        end
    end
end

function PV.runCommand(text, addonName)
    local cmd, rest = text:match("^(/%S+)%s*(.*)$")
    if cmd then
        for k, v in pairs(G) do
            local key = type(k) == "string" and k:match("^SLASH_(.-)%d+$")
            if key and v == cmd and SlashCmdList[key] then
                return SlashCmdList[key](rest)
            end
        end
        report("do", "no slash command " .. cmd)
        return
    end
    local h = SlashCmdList[addonName:upper()]
    if not h then
        report("do", "SlashCmdList." .. addonName:upper() .. " is not registered")
        return
    end
    return h(text)
end

function PV.step(n, addonName)
    local clock = n / 60
    PV.clock = clock
    local dt = (n == 0) and 0 or 1 / 60
    for _, a in ipairs(PV.actions) do
        if not a.done and a.t <= clock + 1e-9 then
            a.done = true
            guard("do '" .. a.text .. "'", PV.runCommand, a.text, addonName)
        end
    end
    while true do
        local best, bi
        for i, t in ipairs(PV.timers) do
            if t.at <= clock + 1e-9 and (not best or t.at < best.at) then
                best, bi = t, i
            end
        end
        if not best then
            break
        end
        table.remove(PV.timers, bi)
        if not best.dead then
            guard("timer", best.fn)
        end
    end
    for _, f in ipairs(PV.frames) do
        local fn = f._r.scripts.OnUpdate
        if fn and effShown(f) then
            guard("OnUpdate", fn, f, dt)
        end
    end
end

function PV.addAction(t, text)
    PV.actions[#PV.actions + 1] = { t = t, text = text }
end

-- Dump ------------------------------------------------------------------------------------------------

local function rectTable(o)
    local l, r, t, b = rect(o)
    if l then
        return { l, r, t, b }
    end
end

-- Every shown texture that has something to draw. Python gets WoW-space rects and does the rest.
function PV.dump()
    local out, unresolved, atlas = {}, 0, 0
    for _, o in ipairs(PV.textures) do
        local r = o._r
        if effShown(o) and r.shown then
            if r.atlas then
                atlas = atlas + 1
            elseif r.file ~= nil or r.color then
                local rc = rectTable(o)
                if not rc then
                    unresolved = unresolved + 1
                else
                    local masks, clips = {}, {}
                    for _, m in ipairs(r.masks) do
                        local mr = rectTable(m)
                        if mr then
                            mr.file, mr.wrapH, mr.wrapV = m._r.file, m._r.wrapH, m._r.wrapV
                            masks[#masks + 1] = mr
                        end
                    end
                    local p = r.parent
                    while p do
                        if p._r.clips then
                            local cr = rectTable(p)
                            if cr then
                                clips[#clips + 1] = cr
                            end
                        end
                        p = p._r.parent
                    end
                    out[#out + 1] = {
                        file = r.file,
                        color = r.color,
                        wrapH = r.wrapH,
                        wrapV = r.wrapV,
                        blend = r.blend,
                        vc = r.vc,
                        alpha = r.alpha,
                        ancAlpha = alphaOf(r.parent),
                        rot = r.rot,
                        tc = r.tc,
                        rect = rc,
                        masks = masks,
                        clips = clips,
                        strata = strataOf(r.parent),
                        level = levelOf(r.parent),
                        layer = r.layer,
                        sub = r.sub,
                        order = r.id,
                    }
                end
            end
        end
    end
    -- shown font strings with a font and text: their centre (WoW coords), for the preview to draw on top
    local texts = {}
    for _, o in ipairs(PV.fontstrings) do
        local r = o._r
        if effShown(o) and r.shown and r.fontSize and type(r.text) == "string" and r.text ~= "" then
            local w, h = r.w, r.h
            r.w, r.h = w or #r.text * r.fontSize * 0.55, h or r.fontSize
            local rc = rectTable(o)
            r.w, r.h = w, h
            if rc then
                texts[#texts + 1] = {
                    text = r.text,
                    font = r.font,
                    size = r.fontSize * effScale(o),
                    flags = r.fontFlags or "",
                    color = r.tcol or { 1, 1, 1, 1 },
                    alpha = r.alpha * alphaOf(r.parent),
                    x = (rc[1] + rc[2]) / 2,
                    y = (rc[3] + rc[4]) / 2,
                }
            end
        end
    end
    return { recs = out, unresolved = unresolved, atlas = atlas, texts = texts }
end

math.randomseed(1)
