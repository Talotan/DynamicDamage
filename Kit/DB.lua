-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: DB.lua. SavedVariables: defaults, one migration per schema bump, ranges, a reset that keeps
-- positions. Call it once the variables have loaded:
--
--   kit.OnLoad(function()
--       local db = kit.InitDB({
--           name = "XPOrbsDB",                  -- the SavedVariables global from the .toc
--           schema = 3,                         -- bump it with each migration below
--           defaults = { size = 10, look = "glow", colour = { 1, 1, 1 }, minimap = { hide = false } },
--           ranges = { size = { 1, 50 }, ["colour.1"] = { 0, 1 } },  -- numbers clamped on load and by kit.Set
--           choices = { look = { "glow", "flat" } },                 -- anything else becomes the default
--           migrations = { [2] = function(db) ... end, [3] = function(db) ... end },
--           keep = { "minimap", "windowPos" },  -- what "Reset all" keeps (what the player positioned)
--       })
--   end)
--
-- Rules (wow/addons/CLAUDE.md): never shrink a range that would move saved values; unknown keys are left alone;
-- a broken migration is recorded with kit.Error and the load carries on. The kit reserves `schema`, `debug`, `log`
-- and `errors` in the table.
local ADDON, ns = ...
local kit = ns.kit

local spec
local keepSet = {}

local function copy(v)
    if type(v) ~= "table" then
        return v
    end
    local c = {}
    for k, x in pairs(v) do
        c[k] = copy(x)
    end
    return c
end

-- Fill missing or wrongly typed values from the defaults (tables recursively). Top-level keys in spec.keep are the
-- player's (positions): filled only when missing, never retyped; whoever reads them validates them.
local function fill(db, defaults, top)
    for k, d in pairs(defaults) do
        local v = db[k]
        local kept = top and top[k] and v ~= nil
        if type(v) == "table" and type(d) == "table" then
            fill(v, d)
        elseif not kept and (type(v) ~= type(d) or (type(v) == "number" and v ~= v)) then
            db[k] = copy(d)
        end
    end
end

-- "a.b.1" -> parent table and final key (number keys for digits), or nil.
local function locate(db, path)
    local t, key = db, nil
    for part in string.gmatch(path, "[^%.]+") do
        if key ~= nil then
            t = t[key]
            if type(t) ~= "table" then
                return nil
            end
        end
        key = tonumber(part) or part
    end
    return t, key
end

local function lookup(tbl, path)
    local t, key = locate(tbl, path)
    if t then
        return t[key]
    end
end

local function clampValue(path, v)
    local r = spec.ranges and spec.ranges[path]
    if r and type(v) == "number" then
        if v ~= v then
            return lookup(spec.defaults, path)
        end
        if v < r[1] then
            return r[1]
        elseif v > r[2] then
            return r[2]
        end
        return v
    end
    local list = spec.choices and spec.choices[path]
    if list then
        for _, c in ipairs(list) do
            if c == v then
                return v
            end
        end
        return lookup(spec.defaults, path)
    end
    return v
end

local function sanitise(db)
    for _, kind in ipairs({ "ranges", "choices" }) do
        for path in pairs(spec[kind] or {}) do
            local t, key = locate(db, path)
            if t then
                t[key] = clampValue(path, t[key])
            end
        end
    end
end

local function reserved(db)
    db.debug = db.debug == true
    if type(db.log) ~= "table" then
        db.log = {}
    end
    if type(db.errors) ~= "table" then
        db.errors = {}
    end
    -- keep this session's errors (from before the load) and use the saved ring from now on
    local ring = db.errors
    for _, line in ipairs(kit.errorRing or {}) do
        if ring ~= kit.errorRing then
            ring[#ring + 1] = line
        end
    end
    while #ring > 20 do
        table.remove(ring, 1)
    end
    kit.errorRing = ring
end

function kit.InitDB(s)
    spec = s
    keepSet = {}
    for _, k in ipairs(s.keep or {}) do
        keepSet[k] = true
    end
    local db = _G[s.name]
    if type(db) ~= "table" then
        db = {}
    end
    local from = type(db.schema) == "number" and db.schema or (next(db) and 1 or s.schema)
    for v = from + 1, s.schema do
        local step = s.migrations and s.migrations[v]
        if step then
            kit.Call("migration " .. v, step, db)
        end
    end
    fill(db, s.defaults or {}, keepSet)
    sanitise(db)
    reserved(db)
    db.schema = s.schema
    _G[s.name] = db -- luacheck: ignore 122 (the SavedVariables global)
    kit.db = db
    kit.Log("DB_LOAD from=%d to=%d", from, s.schema)
    return db
end

-- Set a value through the ranges/choices ("size", "colour.1"); returns what was stored.
function kit.Set(path, value)
    local t, key = locate(kit.db, path)
    if not t then
        return nil
    end
    value = clampValue(path, value)
    t[key] = value
    return value
end

function kit.Get(path)
    return lookup(kit.db, path)
end

function kit.Default(path)
    return copy(lookup(spec.defaults, path))
end

function kit.Range(path)
    local r = spec.ranges and spec.ranges[path]
    if r then
        return r[1], r[2]
    end
end

-- "Reset all": defaults back, but what the player positioned (spec.keep) and the debug state stay. The table is
-- reset in place, so every module holding kit.db keeps a valid reference.
function kit.ResetDB()
    local db = kit.db
    local kept = { debug = db.debug, log = db.log, errors = db.errors }
    for _, k in ipairs(spec.keep or {}) do
        kept[k] = db[k]
    end
    for k in pairs(db) do
        db[k] = nil
    end
    for k, v in pairs(kept) do
        db[k] = v
    end
    fill(db, spec.defaults or {}, keepSet)
    sanitise(db)
    db.schema = spec.schema
    kit.Log("DB_RESET")
    return db
end
