-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Safe.lua. Never throw into the game.
--   kit.Safe(where, fn) -> fn wrapped in pcall; kit.Call(where, fn, ...) calls it now.
--   kit.Error(where, err) records an error: always on (debug off too), counted per `where`, kept in a ring of the
--   last 20 (in SavedVariables once DB.lua attaches it), and announced in chat once per session.
local ADDON, ns = ...
local kit = ns.kit

local RING_MAX = 20

kit.errorCount = 0
kit.errorsByWhere = {}
kit.errorRing = {} -- DB.lua swaps in the saved ring (db.errors) and keeps these entries

local announced = false

local function text(v)
    if issecretvalue and issecretvalue(v) then
        return "<secret>"
    end
    local s = tostring(v)
    if #s > 300 then
        s = s:sub(1, 300) .. "..."
    end
    return s
end

function kit.Error(where, err)
    where = text(where)
    kit.errorCount = kit.errorCount + 1
    local seen = kit.errorsByWhere[where]
    kit.errorsByWhere[where] = (seen or 0) + 1
    if seen then
        return
    end
    local msg = text(err)
    local ring = kit.errorRing
    ring[#ring + 1] = string.format("%s %.1f %s: %s", kit.Version(), GetTime and GetTime() or 0, where, msg)
    while #ring > RING_MAX do
        table.remove(ring, 1)
    end
    if kit.Log then
        kit.Log("ERR where=%s msg=%s", where, msg)
    end
    if not announced then
        announced = true
        local slash = kit.slashSpec and kit.slashSpec.commands and kit.slashSpec.commands[1]
        if slash then
            kit.Print("an error occurred (" .. where .. "). Type " .. slash .. " status for details.")
        else
            kit.Print("an error occurred (" .. where .. ").")
        end
    end
end

local function finish(where, ok, ...)
    if ok then
        return ...
    end
    kit.Error(where, (...))
end

function kit.Call(where, fn, ...)
    return finish(where, pcall(fn, ...))
end

function kit.Safe(where, fn)
    return function(...)
        return finish(where, pcall(fn, ...))
    end
end

-- Status lines (Status.lua shows them): the count and the last errors.
function kit.ErrorSummary()
    local lines = { string.format("Errors this session: %d", kit.errorCount) }
    for i = math.max(1, #kit.errorRing - 4), #kit.errorRing do
        lines[#lines + 1] = "  " .. kit.errorRing[i]
    end
    return lines
end
