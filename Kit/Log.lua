-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Log.lua. The debug log: off by default, a ring buffer in SavedVariables (db.log), one
-- "KEY field=value" line per event: kit.Log("HIT amount=%d school=%s", amount, school).
-- Never log names or GUIDs (privacy, and they may be secret). A secret argument is written as <secret>.
local ADDON, ns = ...
local kit = ns.kit

kit.LOG_MAX = 500

function kit.DebugOn()
    local db = kit.db
    return db ~= nil and db.debug == true
end

local args = {}
function kit.Log(fmt, ...)
    local db = kit.db
    if not (db and db.debug) then
        return
    end
    local n = select("#", ...)
    for i = 1, n do
        local v = select(i, ...)
        if issecretvalue and issecretvalue(v) then
            v = "<secret>"
        end
        args[i] = v
    end
    local ok, line = pcall(string.format, fmt, unpack(args, 1, n))
    for i = 1, n do
        args[i] = nil
    end
    if not ok then
        line = "LOGFMT " .. tostring(fmt)
    end
    local log = db.log
    if type(log) ~= "table" then
        log = {}
        db.log = log
    end
    log[#log + 1] = string.format("%.1f %s", GetTime and GetTime() or 0, line)
    while #log > kit.LOG_MAX do
        table.remove(log, 1)
    end
end

function kit.SetDebug(on)
    if kit.db then
        kit.db.debug = on and true or false
        if not on then
            kit.db.log = {}
        end
    end
end

function kit.LogLines()
    return kit.db and kit.db.log or {}
end

-- A client template or atlas this addon wanted is missing: one debug line per name per session (the caller falls
-- back). Never chat: players can't act on it.
local missing = {}
function kit.Missing(what)
    if not missing[what] then
        missing[what] = true
        kit.missingCount = (kit.missingCount or 0) + 1
        kit.Log("MISSING what=%s", what)
    end
end
