-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Events.lua. One event frame per addon; every registration is pcall'd (registering an event this
-- client lacks throws and would abort the rest of the file) and every handler runs under kit.Safe rules.
--   kit.On(event, fn)        fn(event, ...) for every firing; returns false if the client refused the event.
--                            Registering the same fn again is ignored (like RegisterEvent), so one kit.Off undoes it
--   kit.Off(event, fn)       remove it; the event is unregistered when its last handler goes
--   kit.Once(event, fn)      one firing, then off
--   kit.OnUnit(event, unit, fn)   a unit event filtered by the client (own frame per event)
--   kit.OnLoad(fn)           after this addon's SavedVariables load (ADDON_LOADED for this addon)
--   kit.AfterCombat(fn)      now, or once combat ends (PLAYER_REGEN_ENABLED is held only while something waits)
local ADDON, ns = ...
local kit = ns.kit

local frame = CreateFrame("Frame")
local handlers = {} -- event -> array of fn (false marks one removed mid-dispatch)
local dispatching = {}

local function compact(list)
    local j = 0
    for i = 1, #list do
        if list[i] then
            j = j + 1
            list[j] = list[i]
        end
    end
    for i = #list, j + 1, -1 do
        list[i] = nil
    end
end

frame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then
        return
    end
    dispatching[event] = (dispatching[event] or 0) + 1
    for i = 1, #list do
        local fn = list[i]
        if fn then
            local ok, err = pcall(fn, event, ...)
            if not ok then
                kit.Error("event " .. event, err)
            end
        end
    end
    dispatching[event] = dispatching[event] - 1
    if dispatching[event] == 0 then
        compact(list)
        if #list == 0 then
            handlers[event] = nil
            frame:UnregisterEvent(event)
        end
    end
end)

function kit.On(event, fn)
    local list = handlers[event]
    if not list then
        local ok, err = pcall(frame.RegisterEvent, frame, event)
        if not ok then
            kit.Error("register " .. event, err)
            return false
        end
        list = {}
        handlers[event] = list
    end
    for i = 1, #list do
        if list[i] == fn then
            return true -- already registered: one fn, one call per firing (kit.Off removes it in one go)
        end
    end
    list[#list + 1] = fn
    return true
end

function kit.Off(event, fn)
    local list = handlers[event]
    if not list then
        return
    end
    for i = 1, #list do
        if list[i] == fn then
            list[i] = false
        end
    end
    if not dispatching[event] or dispatching[event] == 0 then
        compact(list)
        if #list == 0 then
            handlers[event] = nil
            frame:UnregisterEvent(event)
        end
    end
end

function kit.Once(event, fn)
    local function once(...)
        kit.Off(event, once)
        fn(...)
    end
    return kit.On(event, once)
end

local unitFrames = {}
function kit.OnUnit(event, unit, fn)
    local key = event .. ":" .. unit
    local f = unitFrames[key]
    if not f then
        f = CreateFrame("Frame")
        local ok, err = pcall(f.RegisterUnitEvent, f, event, unit)
        if not ok then
            kit.Error("register " .. event, err)
            return false
        end
        unitFrames[key] = f
    end
    f:SetScript(
        "OnEvent",
        kit.Safe("event " .. event, function(_, ...)
            fn(...)
        end)
    )
    return true
end

function kit.OffUnit(event, unit)
    local f = unitFrames[event .. ":" .. unit]
    if f then
        f:UnregisterAllEvents()
        f:SetScript("OnEvent", nil)
        unitFrames[event .. ":" .. unit] = nil
    end
end

function kit.OnLoad(fn)
    local function loaded(_, name)
        if name == ADDON then
            kit.Off("ADDON_LOADED", loaded)
            fn()
        end
    end
    kit.On("ADDON_LOADED", loaded)
end

local waiting = {}
local function regen()
    kit.Off("PLAYER_REGEN_ENABLED", regen)
    local list = waiting
    waiting = {}
    for i = 1, #list do
        kit.Call("after combat", list[i])
    end
end

function kit.AfterCombat(fn)
    if not (InCombatLockdown and InCombatLockdown()) then
        return kit.Call("after combat", fn)
    end
    if #waiting == 0 then
        kit.On("PLAYER_REGEN_ENABLED", regen)
    end
    waiting[#waiting + 1] = fn
end
