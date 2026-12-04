-- SPDX-License-Identifier: GPL-3.0-or-later
-- The one fake secret value for every addon's tests. It copies what the Forever client does with secrets
-- (wow/addons/CLAUDE.md, "Secret values"), so a test fails where the game would:
--
--   allowed:  store, pass, return, concatenate (`..`), string.format, tostring, type() (reports the real type),
--             issecretvalue / issecrettable, handing it to a widget that accepts secrets (the stub's job)
--   raises:   arithmetic, unary minus, `<` `<=` `>` `>=`, `==` between two secrets, `#`, indexing, calling,
--             tonumber, string.* functions and methods, math.* functions, pairs/ipairs
--
-- Known gaps (plain Lua can't intercept them; forever-lint FL003 and code review cover them):
--   `secret == 5` and `secret ~= nil` quietly compare false/true instead of raising;
--   using a secret as a table key works instead of raising;
--   `if secret then` is always true.
--
-- A concatenation or string.format that touches a secret returns a secret string, as in the game.
-- Loaded by wowstub.lua before anything else; installs the globals below and returns the API table.

local realType, realTonumber, realFormat = type, tonumber, string.format

local info = setmetatable({}, { __mode = "k" }) -- proxy -> { value = v, type = "number" | "string" | ... }

local function raise(what)
    error("attempt to " .. what .. " a secret value", 3)
end

local template = newproxy(true)
local mt = getmetatable(template)

local function isSecret(v)
    return realType(v) == "userdata" and info[v] ~= nil
end

local function make(value)
    if value == nil then
        return nil
    end
    if isSecret(value) then
        return value
    end
    local p = newproxy(template)
    info[p] = { value = value, type = realType(value) }
    return p
end

local function plain(v)
    if isSecret(v) then
        return info[v].value
    end
    return v
end

for _, op in ipairs({ "add", "sub", "mul", "div", "mod", "pow", "unm" }) do
    mt["__" .. op] = function()
        raise("perform arithmetic on")
    end
end
mt.__lt = function()
    raise("compare")
end
mt.__le = mt.__lt
mt.__eq = mt.__lt -- Lua 5.1 only calls __eq when both sides are secrets
mt.__len = function()
    raise("get the length of")
end
mt.__index = function()
    raise("index")
end
mt.__newindex = mt.__index
mt.__call = function()
    raise("call")
end
mt.__concat = function(a, b)
    local pa, pb = plain(a), plain(b)
    local ta, tb = realType(pa), realType(pb)
    if (ta ~= "string" and ta ~= "number") or (tb ~= "string" and tb ~= "number") then
        error("attempt to concatenate a secret value with a " .. ((ta == "string" or ta == "number") and tb or ta), 2)
    end
    return make(pa .. pb)
end
mt.__tostring = function(p)
    return make(tostring(info[p].value))
end
mt.__metatable = "secret"

-- Global overrides: type() reports the wrapped value's type; tonumber raises; string.format unwraps and
-- returns a secret.
function type(v)
    if isSecret(v) then
        return info[v].type
    end
    return realType(v)
end

function tonumber(v, base)
    if isSecret(v) then
        raise("convert")
    end
    return realTonumber(v, base)
end

local function format(fmt, ...)
    if isSecret(fmt) then
        raise("format with")
    end
    local n = select("#", ...)
    local args, hasSecret = { ... }, false
    for i = 1, n do
        if isSecret(args[i]) then
            args[i], hasSecret = info[args[i]].value, true
        end
    end
    local s = realFormat(fmt, unpack(args, 1, n))
    if hasSecret then
        return make(s)
    end
    return s
end
string.format = format -- luacheck: ignore (also reached through ("..."):format)

function issecretvalue(v)
    return isSecret(v)
end

function issecrettable(v)
    return isSecret(v) and info[v].type == "table"
end

-- canaccessvalue/canaccesstable exist on 12.x clients: true when the caller may read the value.
function canaccessvalue(v)
    return not isSecret(v)
end

return {
    make = make, -- secret(value) -> proxy (nil stays nil; a secret stays itself)
    reveal = plain, -- test-only: the wrapped value
    is = isSecret,
}
