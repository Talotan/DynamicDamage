-- SPDX-License-Identifier: GPL-3.0-or-later
-- Dynamic Damage: elemental cues on the player frame when you take damage.
-- Source: UNIT_COMBAT on "player" (Forever forbids the combat log). Secret values are skipped.
--
-- Files: Fx.lua (layout over the frame art, helpers, halo, shade, particles), Schools.lua (the seven looks),
-- this file (the driver, SavedVariables, events, slash commands), Numbers.lua (hit numbers on the portrait),
-- CombatGlow.lua (hides the frame's own red glow), Options.lua (the options window, and a Settings page that opens
-- it), Popups.lua (the /dd pick and Test all panels), Minimap.lua. Kit/ is the vendored forever-kit (ns.kit).
-- Every hit: the school lingers: one halo around the whole frame (Glow), its own animated art and particles (Effects),
-- and a soft shade underneath so both stay readable on bright or busy ground. With Bar flash on, a short light tick
-- also marks the fill end, where HP just dropped.

local ADDON, ns = ...
local kit = ns.kit
local fx, SCHOOLS = ns.fx, ns.SCHOOLS

-- which frame's art the effects fit: auto-detected, or picked (Options, Player frame type)
-- (every look Frames.lua knows, but "custom": that one is an alias for a frame picked by hand)
local FRAME_LOOK_LIST = { "auto" }
for key in pairs(ns.frames.LOOKS) do
    if key ~= "custom" then
        FRAME_LOOK_LIST[#FRAME_LOOK_LIST + 1] = key
    end
end
table.sort(FRAME_LOOK_LIST)
local db

-- Two clocks. The hit's own animation (strike, flash, particles) plays at its school's pace: a school's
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

local say = kit.Print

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
    if was ~= desc.key then
        kit.Log("ATTACH look=%s fit=%s", tostring(desc.key), tostring(desc.label))
        if ns.RefreshOptions then
            kit.Call("options refresh", ns.RefreshOptions)
        end
    end
    return ok
end

local function safeResolve(force)
    local ok, res = pcall(attach, force)
    if ok then
        return res
    end
    kit.Error("attach", res)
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
-- a school's animation pace
local function tempoOf(s)
    -- physical's pulse: its 0.45 s look (T.FLASH_END) stretched to the Melee pulse setting
    if s.pulseKey then
        return T.FLASH_END / db[s.pulseKey]
    end
    return s.tempo or 1
end

-- the sort in step(): most recently hit first (one function, not a new closure every frame)
local function byRecency(a, b)
    return a.last > b.last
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
    table.sort(order, byRecency)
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
                fx.drawParticles(s, I, sdt)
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

-- Never throw into the game: the error is recorded (/dd status), the effect stops and everything is hidden.
local function onUpdate(_, dt)
    local ok, err = pcall(step, dt)
    if ok then
        return
    end
    kit.Error("effect", err)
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
local safeRestTick = kit.Safe("shade", restTick)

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
local safeRefit = kit.Safe("refit", refit)
local function runRefit()
    refitQueued = false
    safeRefit()
end
local function refitSoon()
    if refitQueued then
        return
    end
    refitQueued = true
    C_Timer.After(0, runRefit)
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
            kit.Call("shade", restNow)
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
        ticker = C_Timer.NewTicker(0.25, safeRestTick)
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
-- kit.InitDB fills defaults, refills NaN and wrongly typed values, clamps the ranges and resets unknown choices.

local OUTLINE_LIST = { "", "OUTLINE", "THICKOUTLINE", "MONOCHROME,OUTLINE" }
local DB_SPEC = {
    name = "DynamicDamageDB",
    schema = 2,
    defaults = {
        frame = "PlayerFrame",
        off = {}, -- schools switched off: off[key] = true
        strength = 1,
        duration = 1,
        meleePulse = 0.9, -- seconds; 0.45 was the pulse before 0.9
        style = "both",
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
        minimap = { hide = false, minimapPos = 200 }, -- LibDBIcon's own table
        optPos = { "RIGHT", "RIGHT", -160, 40 }, -- the options window: right side, the player frame stays in view
    },
    ranges = {
        strength = { 0.5, 3 },
        duration = { 0.5, 2 },
        meleePulse = { 0.4, 2 },
        shadeStrength = { 0.2, 2 },
        numSize = { 10, 40 },
    },
    choices = {
        style = { "both", "glow", "effects" },
        frameLook = FRAME_LOOK_LIST,
        numOutline = OUTLINE_LIST,
    },
    keep = { "frame", "minimap", "optPos" },
    migrations = {
        -- 0.15 -> 0.16: the hand-built minimap button becomes LibDBIcon's (same angle convention, degrees); the hidden
        -- looks are gone
        [2] = function(d)
            local shown, angle = d.minimap, d.minimapAngle
            if type(shown) ~= "table" then
                d.minimap = { hide = shown == false }
                if type(angle) == "number" and angle == angle then
                    d.minimap.minimapPos = angle % 360
                end
            end
            d.minimapAngle, d.frostStyle, d.shadowStyle = nil, nil, nil
        end,
    },
}

local function finite(v)
    return type(v) == "number" and v == v and v > -math.huge and v < math.huge
end

-- what InitDB can't know: the font is a non-empty name, the size whole, the window spot a usable anchor
local function tidy(d)
    if d.numFont == "" then
        d.numFont = kit.Default("numFont")
    end
    d.numSize = math.floor(d.numSize + 0.5)
    local pos = d.optPos
    if type(pos[1]) ~= "string" or type(pos[2]) ~= "string" or not finite(pos[3]) or not finite(pos[4]) then
        d.optPos = kit.Default("optPos")
    end
    for k, v in pairs(d.off) do
        if type(k) ~= "string" or v ~= true then
            d.off[k] = nil
        end
    end
end
ns.tidy = tidy

-- Events ------------------------------------------------------------------------------------------------------

local COUNTS = { WOUND = 1, ABSORB = 0.6, RESIST = 0.6, BLOCK = 0.5 }

local function schoolNames(m)
    if issecretvalue(m) or type(m) ~= "number" then
        return "?"
    end
    local t = {}
    for _, s in ipairs(SCHOOLS) do
        if band(m, s.bit) ~= 0 then
            t[#t + 1] = s.key
        end
    end
    return #t > 0 and table.concat(t, "+") or "none"
end

-- the number on the portrait; delay: until the hit's projectile lands
local function number(action, flag, amount, smask, delay)
    if ns.ShowNumber then
        kit.Call("hit number", ns.ShowNumber, action, flag, amount, smask, delay)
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
        -- max health can be secret: the guard sits on the same line as the maths, where forever-lint looks for it
        local hp = UnitHealthMax("player")
        local pct = (not issecretvalue(hp) and type(hp) == "number" and hp > 0) and amount / hp or nil
        if pct then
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

local function onCombat(_, unit, action, flag, amount, smask)
    if unit ~= "player" then
        return
    end
    kit.Log("HIT action=%s flag=%s amount=%s school=%s", action, flag, amount, schoolNames(smask))
    local delay = kit.Call("hit", onHit, action, amount, smask) or 0
    number(action, flag, amount, smask, delay)
end

-- the frame may move or resize: measure again
local LAYOUT_EVENTS = { "EDIT_MODE_LAYOUTS_UPDATED", "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }

local function onLogin()
    kit.OnUnit("UNIT_COMBAT", "player", onCombat)
    for _, fn in ipairs(ns.onLogin) do
        kit.Call("login", fn)
    end
    for _, name in ipairs(LAYOUT_EVENTS) do
        kit.On(name, refitSoon)
    end
    kit.On("PLAYER_ENTERING_WORLD", function()
        refitSoon()
        settleAfterLoading()
    end)
    safeResolve()
    kit.Call("shade", ns.UpdateShade)
    refitSoon() -- a frame replacement may build its bars at this same login, after us
end

-- Status (/dd status) -----------------------------------------------------------------------------------------

local function statusLines()
    local off = {}
    for _, s in ipairs(SCHOOLS) do
        if db.off[s.key] then
            off[#off + 1] = s.key
        end
    end
    return {
        string.format(
            "Look: %s, strength %d%%, duration %d%%, shade %s%s, numbers %s, bar flash %s",
            db.style,
            math.floor(db.strength * 100 + 0.5),
            math.floor(db.duration * 100 + 0.5),
            db.shade and "on" or "off",
            (db.shade and db.shadeAlways) and " (always)" or "",
            db.numbers and "on" or "off",
            db.barFlash and "on" or "off"
        ),
        "Schools off: " .. (#off > 0 and table.concat(off, ", ") or "none"),
        "Frame: " .. fx.describeGeo(),
        "Layers: " .. fx.describeLayers(),
    }
end

-- Slash -------------------------------------------------------------------------------------------------------

local TEST_HELP =
    "/dd test <physical|holy|fire|nature|frost|shadow|arcane|all|mix> [big|burst], /dd test frost bolt|slash"

local function test(args)
    local key, extra = string.lower(args or ""):match("^(%S*)%s*(%S*)$")
    if key == "" then
        key = "all"
    end
    if not (key == "all" or key == "mix" or byKey(key)) then
        say(TEST_HELP)
    elseif extra == "burst" and byKey(key) then
        ns.TestBurst(key)
    else
        ns.Test(key, extra == "big", (extra == "bolt" or extra == "slash") and extra or nil)
    end
end

local function setFrame(args)
    local name = (args or ""):match("^(%S+)") -- the frame's global name, as typed
    if not name then
        say("/dd frame <FrameName>: attach to that frame (/dd pick picks one under the mouse)")
    elseif ns.SetFrame(name) then
        say("attached to " .. name)
    else
        say("no frame named " .. name)
    end
end

kit.OnLoad(function()
    db = kit.InitDB(DB_SPEC)
    tidy(db)
    ns.db = db
    kit.InitSlash({
        commands = { "/dd", "/dynamicdamage" },
        open = function()
            ns.ToggleOptions()
        end,
        openHelp = "open or close the options",
        test = test,
    })
    kit.AddCommand("pick", "pick the frame the effects sit on (hover it, then /dd pick again)", function()
        if ns.Pick then
            ns.Pick()
        end
    end)
    kit.AddCommand("frame", "<FrameName>: attach to a frame by its name", setFrame)
    if ns.Probe then -- development builds only (dev/Probe.lua)
        kit.AddCommand("probe", "<label>: save what the player frame is made of (dev)", ns.Probe)
    end
    kit.AddStatus(statusLines)
end)

kit.Once("PLAYER_LOGIN", onLogin)
