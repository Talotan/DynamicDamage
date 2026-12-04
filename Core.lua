-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage: elemental cues on the player frame when you take damage.
-- Source: UNIT_COMBAT on "player" (Forever forbids the combat log). Secret values are skipped.
--
-- Files: Fx.lua (layout over the frame art, helpers, halo, shade, particles), Schools.lua (the seven looks),
-- this file (the driver, events, slash commands), Numbers.lua (hit numbers on the portrait), CombatGlow.lua (hides
-- the frame's own red glow), Options.lua (the window and its Settings copy), Popups.lua (the /dd pick and Test all
-- panels), Minimap.lua.
-- Every hit: the school lingers: one halo around the whole frame (Glow), its own animated art and particles (Effects),
-- and a soft shade underneath so both stay readable on bright or busy ground. With Bar flash on, a short light tick
-- also marks the fill end, where HP just dropped.

local _, ns = ...
local fx, SCHOOLS = ns.fx, ns.SCHOOLS

local SCHEMA = 1 -- bump with one migration step in sanitise() once a released save needs changing
local DEFAULTS = {
    frame = "PlayerFrame",
    strength = 1,
    duration = 1,
    meleePulse = 0.9,
    minimap = true,
    minimapAngle = 200,
    style = "both",
    frostStyle = "ice",
    shadowStyle = "corruption",
    meleeSlash = true,
    barFlash = false,
    frameLook = "auto",
    hideCombatGlow = true,
    -- the dark backdrop behind the frame: on, whether it stays between hits, and how strong (1 = 100%)
    shade = true,
    shadeAlways = true,
    shadeStrength = 1,
    -- hit numbers on the portrait (Numbers.lua); numFont is a name (the client's fonts, or LibSharedMedia's)
    numbers = true,
    numFont = "Friz Quadrata",
    numSize = 20,
    numOutline = "THICKOUTLINE",
    numScroll = true,
    numColours = true,
}
local OUTLINES = { [""] = true, OUTLINE = true, THICKOUTLINE = true, ["MONOCHROME,OUTLINE"] = true }
local STYLES = { both = true, glow = true, effects = true }
-- hidden looks, kept for later (unlisted slash commands, not in the options): frost "shatter" (0.7), shadow "grip"
-- (0.7) and "tentacles" (0.6).
local FROST_STYLES = { ice = true, shatter = true }
-- which frame's art the effects fit: auto-detected, or picked (Options, Player frame type; or /dd framelook)
-- (every look Frames.lua knows, but "custom": that one is an alias for a frame picked by hand)
local FRAME_LOOKS, FRAME_LOOK_LIST = { auto = true }, {}
for key in pairs(ns.frames.LOOKS) do
    if key ~= "custom" then
        FRAME_LOOKS[key] = true
        FRAME_LOOK_LIST[#FRAME_LOOK_LIST + 1] = key
    end
end
table.sort(FRAME_LOOK_LIST)
local SHADOW_STYLES = { corruption = true, grip = true, tentacles = true }
local db

-- Two clocks. The hit's own animation (strike, shatter, flash, particles) plays at its school's pace: a school's
-- timings are written in school seconds and run at `tempo` x real time (1 unless the school says otherwise). What
-- follows the animation, the linger (glow, held art, ambient particles), is HOLD then FADE real seconds, scaled by
-- the Duration setting (50-200%; 200% is the 0.6 linger). Ambient motion (flicker, writhe) uses real time.
local T = {
    HOLD = 0.6,
    FADE = 1.0, -- linger: hold, then fade (~1.6 s at Duration 100%)
    FLASH_TAU = 0.15,
    FLASH_END = 0.45, -- hit flash: exponential decay (school seconds)
    COALESCE = 0.25, -- hits closer than this share one flash
    IN_FLIGHT = 0.25, -- the flash while a projectile is still flying in (of the full flash)
    POP_END = 1.0, -- one-shot pops all finish within this
    LINGER_GAIN = 0.6,
    MAX_LINGER = 2, -- only the two most recent schools linger
}

local min, max, exp = math.min, math.max, math.exp
local band = bit.band
local secret = fx.secret
local show, centre, lin, easeOut = fx.show, fx.centre, fx.lin, fx.easeOut

local function say(msg)
    print("|cffff8030Dynamic Damage|r: " .. msg)
end

-- a client template or atlas we expected isn't there: say so once, then carry on with the fallback
local missed = {}
function ns.missing(what)
    if missed[what] then
        return
    end
    missed[what] = true
    say(what .. " is missing on this client, using a plain stand-in")
end

-- Find the frame (Frames.lua) and lay the holders over it. force = false: only when something about the frame
-- changed (or it wasn't laid out yet); otherwise measure afresh.
local function attach(force)
    local desc, changed = ns.frames.get(db and db.frame, db and db.frameLook, fx.root, force ~= false)
    if not desc then
        return false
    end
    if not (changed or not fx.target) then
        return true
    end
    local was = fx.desc and fx.desc.key
    local ok = fx.resolve(desc)
    -- another frame addon took over (a suite's frame shows after login): the options say what was found
    if was ~= desc.key and ns.RefreshOptions then
        pcall(ns.RefreshOptions)
    end
    return ok
end

local function safeResolve(force)
    local ok, res = pcall(attach, force)
    if ok then
        return res
    end
    if not ns.resolveWarned then
        ns.resolveWarned = true
        say("couldn't attach to " .. tostring(db and db.frame) .. ": " .. tostring(res))
    end
    return false
end

local function hideAll(s)
    for _, t in ipairs(s.own) do
        t:Hide()
    end
    s.tick:Hide()
    s.big:Hide()
    fx.hideHalo(s)
    fx.hideParticles(s)
end

-- Driver ------------------------------------------------------------------------------------------------------

local clock = 0
local order = {}
local root = fx.root
-- a school's animation pace; a style may keep its own (the old tentacles were written at pace 1)
local function tempoOf(s)
    -- physical's pulse: its 0.45 s look (T.FLASH_END) stretched to the Melee pulse setting
    if s.pulseKey then
        return T.FLASH_END / db[s.pulseKey]
    end
    local byStyle = s.styleTempo and s.styleTempo[db[s.styleKey]]
    return byStyle or s.tempo or 1
end

local function busyOf(s, now)
    return s.heat > 0 or (now - s.flashAt - s.beat) * tempoOf(s) < T.POP_END or now - s.bigAt < 0.5 or s.alive > 0
end

local function step(dt)
    clock = clock + dt
    local hold, fade = T.HOLD * db.duration, T.FADE * db.duration
    local now = GetTime()
    local geo = fx.geo
    local P, B, W = geo.P, geo.B, geo.W
    local Bd = geo.Bd or B -- decorative bar-height sizes: capped on tall bars
    local target = fx.target
    local visible = target and target:IsVisible() and P > 4 and B > 1 and W > 4
    if visible then
        fx.layer()
    end -- the frame may have been raised over us (it's toplevel): stay in front
    fx.gain, fx.shadeGain = db.strength, db.shadeStrength
    local glow, effects = db.style ~= "effects", db.style ~= "glow"

    -- decay, and rank lingering schools by recency
    wipe(order)
    -- recent: the last school hit; lead: the last one hit that still shows (it owns the darkness underneath)
    local any, recent, lead = false, nil, nil
    for _, s in ipairs(SCHOOLS) do
        if now - s.last > hold then
            s.heat = max(0, s.heat - dt / fade)
        end
        if busyOf(s, now) then
            any = true
        end
        if s.heat > 0 then
            order[#order + 1] = s
        end
        if not recent or s.last > recent.last then
            recent = s
        end
        if
            (s.heat > 0 or (now - s.flashAt - s.beat) * tempoOf(s) < T.FLASH_END)
            and (not lead or s.last > lead.last)
        then
            lead = s
        end
    end
    table.sort(order, function(a, b)
        return a.last > b.last
    end)
    for i, s in ipairs(order) do
        s.rank = i
    end
    lead = order[1] or lead -- a lingering spell keeps its underlay through a melee swing (physical never lingers)

    local present = 0 -- 1 while any glow or effect is showing: the shade has one strength
    local landed, landedBy = 0, nil -- the strongest hit flash that has landed, for a pale bar's underlay
    for _, s in ipairs(SCHOOLS) do
        local tempo = tempoOf(s)
        local age, sdt = (now - s.flashAt) * tempo, dt * tempo -- school time
        if visible and busyOf(s, now) then
            local I = (s.heat > 0 and s.rank <= T.MAX_LINGER) and (s.heat ^ 0.7) or 0
            -- the hit flash waits for a projectile to land; in flight only a low glow
            local hitAge = age - s.beat * tempo
            if hitAge < 0 then
                I = min(I, s.preHeat ^ 0.7)
            end
            local F = hitAge < 0 and T.IN_FLIGHT * s.amp
                or (hitAge < T.FLASH_END and s.amp * exp(-hitAge / T.FLASH_TAU) or 0)
            local c = s.color
            s.tick:ClearAllPoints()
            s.tick:SetPoint("CENTER", fx.fill, fx.fillEdge or "RIGHT", 0, 0)
            s.tick:SetSize(3 * Bd, B)
            -- the bar flash: one pulse as the damage arrives (health drops then, even while a projectile still flies)
            local tick = (db.barFlash and age < T.FLASH_END) and s.amp * exp(-age / T.FLASH_TAU) or 0
            show(s.tick, 0.7 * tick, c[1], c[2], c[3])
            local bigAge = now - s.bigAt
            if bigAge < 0.5 then
                centre(s.big, fx.pf, "CENTER", 0, 0, P * (1 + 0.15 * easeOut(bigAge / 0.3)))
                show(s.big, 0.7 * lin(bigAge, 0.5), c[1], c[2], c[3])
            else
                s.big:Hide()
            end
            if glow then
                fx.drawHalo(s, I, F, s.pulse and s:pulse(clock, age) or 1, s == lead)
            else
                fx.hideHalo(s)
            end
            if effects then
                if s.Draw then
                    s:Draw(I, F, age, clock, P, Bd, W, sdt)
                end
                fx.drawParticles(s, I, sdt, s.styleKey and db[s.styleKey])
            else
                for _, t in ipairs(s.own) do
                    t:Hide()
                end
                fx.hideParticles(s)
                s.burst = nil
            end
            present = max(present, F > 0 and 1 or min(1, I / 0.45))
            if hitAge >= 0 and F > landed then
                landed, landedBy = F, s
            end
        else
            hideAll(s)
        end
    end
    local tinted = lead or recent
    local resting = (visible and db.shade and db.shadeAlways) and true or false -- Always on: the shade stays
    local shadeTo = resting and 1 or (visible and db.shade and present) or 0
    fx.drawShade(shadeTo, dt, present > 0 and tinted and tinted.dark or nil)
    fx.drawBarShade(visible and landed or 0, landedBy and landedBy.glow)
    if not any and fx.shadeSettled(resting) then
        root:SetScript("OnUpdate", nil)
        if not resting then
            fx.hideShade()
            root:Hide()
        end
    end
end

-- Never throw into the game: the first error is reported once, the effect stops and everything is hidden.
local function onUpdate(_, dt)
    local ok, err = pcall(step, dt)
    if ok then
        return
    end
    if not ns.stepWarned then
        ns.stepWarned = true
        say("effect error, stopped: " .. tostring(err))
    end
    root:SetScript("OnUpdate", nil)
    root:Hide()
    for _, s in ipairs(SCHOOLS) do
        pcall(hideAll, s)
        s.heat, s.alive = 0, 0
    end
    pcall(fx.hideShade)
end

-- Always on: between hits nothing animates (no OnUpdate); a slow ticker keeps the shade with the frame instead.
local ticker, ticks = nil, 0

-- the frame is on screen: shown, and not faded out by a UI-hiding addon
local function frameSeen()
    local f = fx.target
    if not (f and f:IsVisible()) then
        return false
    end
    local a = f.GetEffectiveAlpha and f:GetEffectiveAlpha()
    return a == nil or secret(a) or a >= 0.5
end

ns.frameSeen = frameSeen

local function restNow()
    if root:GetScript("OnUpdate") then
        return
    end -- a hit is playing: the driver has the shade
    if db.shade and db.shadeAlways and frameSeen() then
        fx.shadeGain = db.shadeStrength
        root:Show()
        fx.restShade()
    else
        fx.hideShade()
        root:Hide()
    end
end

local function restTick()
    if root:GetScript("OnUpdate") then
        return
    end
    ticks = ticks + 1
    -- every 2 s, re-anchor: a frame replacement may have laid out (or resized) after login; every tick while what we
    -- measured was only a stand-in
    if not fx.target or fx.geo.provisional or ticks % 8 == 0 then
        safeResolve(false)
    end
    restNow()
end

-- Measure the frame again and redraw a resting shade. A hit that is playing keeps its anchors: the next one from idle
-- measures for itself.
-- No frame showing (DaylightUI builds its frames only once combat ends after a /reload in combat): watch for the end
-- of combat while that lasts, and only then.
local regenWatch = CreateFrame("Frame")
local function frameShowing()
    return fx.target ~= nil and fx.target:IsVisible() and true or false
end
local function watchRegen()
    if frameShowing() then
        regenWatch:UnregisterEvent("PLAYER_REGEN_ENABLED")
    else
        pcall(regenWatch.RegisterEvent, regenWatch, "PLAYER_REGEN_ENABLED")
    end
end

local function refit()
    if not db or root:GetScript("OnUpdate") then
        return
    end
    safeResolve()
    restNow()
    watchRegen()
end

-- refit on the next frame: whatever is laying the frame out (login, Edit Mode, a UI scale change) has finished by then
local refitQueued = false
local function refitSoon()
    if refitQueued then
        return
    end
    refitQueued = true
    C_Timer.After(0, function()
        refitQueued = false
        local ok, err = pcall(refit)
        if not ok and not ns.restWarned then
            ns.restWarned = true
            say("shade error: " .. tostring(err))
        end
    end)
end
regenWatch:SetScript("OnEvent", function()
    refitSoon()
end)

-- Entering the world: EllesmereUI's and FlareUI's frames first show about now. Look again 1 and 3 s later, but only
-- while what we found is a stand-in or isn't showing.
local function refitIfUnsure()
    if fx.geo.provisional or not frameShowing() then
        refitSoon()
    end
end
local function settleAfterLoading()
    C_Timer.After(1, refitIfUnsure)
    C_Timer.After(3, refitIfUnsure)
end

-- the Intensity slider: show the shade at its new strength for a moment, whether or not it stays on
local previewToken = 0
function ns.PreviewShade()
    if not (db and db.shade) or root:GetScript("OnUpdate") then
        return
    end
    safeResolve()
    if not frameSeen() then
        return
    end
    fx.shadeGain = db.shadeStrength
    root:Show()
    fx.restShade()
    previewToken = previewToken + 1
    local mine = previewToken
    C_Timer.After(1.5, function()
        if mine == previewToken then
            pcall(restNow)
        end -- an earlier timer must not hide it mid-drag
    end)
end

-- start or stop the ticker to match the options, and apply them now
function ns.UpdateShade()
    if not db then
        return
    end
    local want = db.shade and db.shadeAlways
    if want and not root:GetScript("OnUpdate") then
        -- measure afresh every time it's switched on: what was resolved earlier may predate the frame's layout
        safeResolve()
        if fx.geo.provisional then
            refitSoon()
        end
    end
    if want and not ticker then
        ticker = C_Timer.NewTicker(0.25, function()
            local ok, err = pcall(restTick)
            if not ok and not ns.restWarned then
                ns.restWarned = true
                say("shade error: " .. tostring(err))
            end
        end)
    elseif not want and ticker then
        ticker:Cancel()
        ticker = nil
    end
    restNow()
end

-- amp: flash strength 0..1; big: this hit was >= 20% of max health
local function hit(s, amp, big)
    -- re-anchor only when starting from idle (EasyFrames may have re-laid out)
    if not root:GetScript("OnUpdate") and not safeResolve() then
        return
    end
    local now = GetTime()
    if now - s.flashAt > T.COALESCE then
        s.flashAt, s.amp = now, amp
        -- a projectile school (arcane's missiles, frost's frostbolt) picks this hit's look and says how long until
        -- it lands (real seconds): the hit flash and the number wait for it (the bar flash doesn't)
        s.beat = s.OnHit and s:OnHit() or 0
        s.preHeat = s.heat -- what lingered before it: all that shows until a projectile lands
    else
        s.amp = max(s.amp, amp)
    end
    s.last = now
    s.heat = min(1, s.heat + T.LINGER_GAIN * amp * (s.linger or 1))
    if big then
        s.bigAt = now
    end
    s.burst = true
    if not root:GetScript("OnUpdate") then
        root:Show()
        root:SetScript("OnUpdate", onUpdate)
    end
    return true
end

-- API for Options.lua / Minimap.lua ---------------------------------------------------------------------------

local function byKey(k)
    for _, s in ipairs(SCHOOLS) do
        if s.key == k then
            return s
        end
    end
end

ns.byKey, ns.say, ns.resolve = byKey, say, safeResolve

-- a test hit, with a made-up number on the portrait
local function testHit(s, amp, big)
    local landed = hit(s, amp, big)
    if ns.ShowNumber then
        pcall(ns.ShowNumber, "WOUND", big and "CRITICAL" or "", ns.RandomAmount(big), s.bit, landed and s.beat or 0)
    end
end
ns.TestHit = testHit
-- key: a school, "all", "mix"; big: also play the big-hit ring; look: frost's next hit is its "bolt" or "slash"
function ns.Test(key, big, look)
    if look and key == "frost" then
        byKey("frost").force = look
    end
    if key == "all" then
        if ns.RunTestAll then
            ns.RunTestAll()
        end -- Popups.lua: every type in turn, with its progress panel
    elseif key == "mix" then
        hit(byKey("fire"), 0.8, big)
        testHit(byKey("frost"), 0.8, big)
    elseif byKey(key) then
        testHit(byKey(key), 1, big)
    end
end
-- A few hits in a row, to see how a school lingers in sustained combat (frost's third is always its frostbolt).
function ns.TestBurst(key)
    for i = 0, 4 do
        C_Timer.After(i * 0.7, function()
            ns.Test(key, false, i == 2 and "bolt" or nil)
        end)
    end
end
function ns.SetFrame(name)
    if not (name and _G[name]) then
        return false
    end
    db.frame = name
    fx.target = nil
    safeResolve()
    ns.UpdateShade()
    if ns.RefreshOptions then
        ns.RefreshOptions()
    end -- the frame type's Auto may have changed
    return true
end
function ns.IsEnabled(key)
    return not db.off[key]
end
function ns.SetEnabled(key, on)
    db.off[key] = (not on) or nil
end
ns.onLogin = {}

-- SavedVariables ----------------------------------------------------------------------------------------------

-- fill in defaults, then force every value back to its type and range (a hand-edited or half-written save)
local function sanitise(d)
    d.off = type(d.off) == "table" and d.off or {}
    for k, v in pairs(DEFAULTS) do
        if d[k] == nil then
            d[k] = v
        end
    end
    if type(d.strength) ~= "number" then
        d.strength = 1
    end
    d.strength = max(0.5, min(3, d.strength))
    if type(d.duration) ~= "number" then
        d.duration = 1
    end
    d.duration = max(0.5, min(2, d.duration))
    if type(d.meleePulse) ~= "number" then
        d.meleePulse = DEFAULTS.meleePulse
    end
    d.meleePulse = max(0.4, min(2, d.meleePulse)) -- seconds; 0.45 was the pulse before 0.9
    if not STYLES[d.style] then
        d.style = "both"
    end
    if not FROST_STYLES[d.frostStyle] then
        d.frostStyle = "ice"
    end
    if not SHADOW_STYLES[d.shadowStyle] then
        d.shadowStyle = "corruption"
    end
    if not FRAME_LOOKS[d.frameLook] then
        d.frameLook = "auto"
    end
    d.shade = d.shade and true or false
    d.meleeSlash = d.meleeSlash and true or false
    d.barFlash = d.barFlash and true or false
    d.shadeAlways = d.shadeAlways and true or false
    if type(d.shadeStrength) ~= "number" then
        d.shadeStrength = 1
    end
    d.shadeStrength = max(0.2, min(2, d.shadeStrength))
    d.numScroll = d.numScroll and true or false
    d.numColours = d.numColours and true or false
    d.hideCombatGlow = d.hideCombatGlow and true or false
    d.numbers = d.numbers and true or false
    if type(d.numFont) ~= "string" or d.numFont == "" then
        d.numFont = DEFAULTS.numFont
    end
    if type(d.numSize) ~= "number" then
        d.numSize = DEFAULTS.numSize
    end
    d.numSize = max(10, min(40, math.floor(d.numSize + 0.5)))
    if not OUTLINES[d.numOutline] then
        d.numOutline = DEFAULTS.numOutline
    end
    d.schema = SCHEMA
end
ns.sanitise = sanitise

-- Events ------------------------------------------------------------------------------------------------------

local COUNTS = { WOUND = 1, ABSORB = 0.6, RESIST = 0.6, BLOCK = 0.5 }
local logging = false

local function schoolNames(m)
    local t = {}
    for _, s in ipairs(SCHOOLS) do
        if band(m, s.bit) ~= 0 then
            t[#t + 1] = s.key
        end
    end
    return #t > 0 and table.concat(t, "+") or "none"
end

local function fmt(v)
    return secret(v) and "secret" or tostring(v)
end

-- the number on the portrait; delay: until the hit's projectile lands
local function number(action, flag, amount, smask, delay)
    if not ns.ShowNumber then
        return
    end
    local ok, err = pcall(ns.ShowNumber, action, flag, amount, smask, delay)
    if not ok and not ns.numberWarned then
        ns.numberWarned = true
        say("hit number error: " .. tostring(err))
    end
end

-- the effects for a hit; returns how long until its projectile lands (real seconds, 0 = at once)
local function onHit(action, amount, smask)
    if secret(action) or secret(smask) or type(smask) ~= "number" then
        return 0
    end
    local scale = COUNTS[action]
    if not scale then
        return 0
    end
    local amp, big = 0.5, false
    if not secret(amount) and type(amount) == "number" and amount > 0 then
        local hp = UnitHealthMax("player")
        if not secret(hp) and type(hp) == "number" and hp > 0 then
            local pct = amount / hp
            amp = 0.35 + 0.65 * min(1, pct / 0.10) -- full at 10% of max health
            big = pct >= 0.2
        end
    end
    local delay = 0
    for _, s in ipairs(SCHOOLS) do
        if band(smask, s.bit) ~= 0 and not db.off[s.key] and hit(s, amp * scale, big) then
            delay = max(delay, s.beat)
        end
    end
    return delay
end

local function onCombat(unit, action, flag, amount, smask)
    if unit ~= "player" then
        return
    end
    if logging then
        say(
            string.format(
                "%s %s amount=%s school=%s (%s)",
                fmt(action),
                fmt(flag),
                fmt(amount),
                fmt(smask),
                (not secret(smask) and type(smask) == "number") and schoolNames(smask) or "?"
            )
        )
    end
    local ok, delay = pcall(onHit, action, amount, smask)
    if not ok then
        if not ns.combatWarned then
            ns.combatWarned = true
            say("hit handler error: " .. tostring(delay))
        end
        delay = 0
    end
    number(action, flag, amount, smask, delay)
end

-- the frame may move or resize: measure again
local LAYOUT_EVENTS = {
    "PLAYER_ENTERING_WORLD",
    "EDIT_MODE_LAYOUTS_UPDATED",
    "UI_SCALE_CHANGED",
    "DISPLAY_SIZE_CHANGED",
}

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        DynamicDamageDB = DynamicDamageDB or {}
        db = DynamicDamageDB
        sanitise(db)
        ns.db = db
        pcall(ev.RegisterUnitEvent, ev, "UNIT_COMBAT", "player")
        for _, fn in ipairs(ns.onLogin) do
            local ok, err = pcall(fn)
            if not ok then
                say(tostring(err))
            end
        end
        for _, name in ipairs(LAYOUT_EVENTS) do
            pcall(ev.RegisterEvent, ev, name)
        end
        safeResolve()
        pcall(ns.UpdateShade)
        refitSoon() -- a frame replacement may build its bars at this same login, after us
        return
    end
    if event ~= "UNIT_COMBAT" then
        refitSoon()
        if event == "PLAYER_ENTERING_WORLD" then
            settleAfterLoading()
        end
        return
    end
    local ok, err = pcall(onCombat, ...)
    if not ok and not ns.combatWarned then
        ns.combatWarned = true
        say("hit handler error: " .. tostring(err))
    end
end)

-- Slash -------------------------------------------------------------------------------------------------------

SLASH_DYNAMICDAMAGE1 = "/dd"
SLASH_DYNAMICDAMAGE2 = "/dynamicdamage"
SlashCmdList.DYNAMICDAMAGE = function(msg)
    local cmd, arg = (msg or ""):lower():match("^(%S*)%s*(.-)$")
    if cmd == "" then
        if ns.ToggleOptions then
            ns.ToggleOptions()
        end
    elseif cmd == "test" then
        local key, extra = arg:match("^(%S*)%s*(%S*)$")
        if key == "" then
            key = "all"
        end
        if key == "all" or key == "mix" or byKey(key) then
            if extra == "burst" and byKey(key) then
                ns.TestBurst(key)
            else
                ns.Test(key, extra == "big", (extra == "bolt" or extra == "slash") and extra or nil)
            end
        else
            say(
                "/dd test <physical|holy|fire|nature|frost|shadow|arcane|all|mix> [big|burst], "
                    .. "/dd test frost bolt|slash"
            )
        end
    elseif cmd == "shadowstyle" and SHADOW_STYLES[arg] then -- unlisted: the hidden looks, kept for later
        db.shadowStyle = arg
        say("shadow look: " .. arg)
    elseif cmd == "froststyle" and FROST_STYLES[arg] then
        db.frostStyle = arg
        say("frost look: " .. arg)
        if ns.RefreshOptions then
            ns.RefreshOptions()
        end
    elseif cmd == "geo" then -- which frame look and what was measured, to check the fit
        safeResolve()
        say(fx.describeGeo())
    elseif cmd == "framelook" and FRAME_LOOKS[arg] then -- unlisted: override the detection
        db.frameLook = arg
        safeResolve()
        say("frame look: " .. arg .. " (" .. fx.describeGeo() .. ")")
    elseif cmd == "framelook" then
        say("/dd framelook auto|" .. table.concat(FRAME_LOOK_LIST, "|"))
    elseif cmd == "layers" then -- where the frame and our effects sit (strata/level), for "drawn behind" reports
        safeResolve()
        say(fx.describeLayers())
    elseif cmd == "log" then
        logging = not logging
        say("hit log " .. (logging and "on: each hit you take prints what the game reports" or "off"))
    elseif cmd == "frame" and arg ~= "" then
        local name = msg:match("^%S+%s+(%S+)") -- keep the original case
        if ns.SetFrame(name) then
            say("attached to " .. name)
        else
            say("no frame named " .. name)
        end
    elseif cmd == "probe" and ns.Probe then -- development builds only (dev/Probe.lua)
        ns.Probe(arg)
    elseif cmd == "pick" then -- the frame picker panel (Popups.lua); not in the options
        if ns.Pick then
            ns.Pick()
        end
    else
        say("/dd = options, /dd test <school> [big|burst], /dd log, /dd geo, /dd layers, /dd frame <Name>, /dd pick")
    end
end
