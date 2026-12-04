-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Secret.lua. Helpers for Forever's secret values. Branch on issecretvalue(), never on context
-- (combat, instance): a value is either readable now or it isn't.
local ADDON, ns = ...
local kit = ns.kit

local function isSecret(v)
    if issecretvalue and issecretvalue(v) then
        return true
    end
    return issecrettable ~= nil and issecrettable(v) == true
end
kit.IsSecret = isSecret

-- True when arithmetic and comparison on v are allowed.
function kit.Readable(v)
    return not isSecret(v)
end

-- v if it is a readable number, else default.
function kit.Num(v, default)
    if isSecret(v) or type(v) ~= "number" then
        return default
    end
    return v
end

-- Does this data (a tooltip data table, an event payload) hold a secret anywhere? Scans every key and value,
-- depth-first, up to a node budget. Fails closed: an error or a blown budget counts as secret, so a caller that
-- skips secret data skips this too (wow/addons/CLAUDE.md: never write into tooltip data that holds a secret).
local seen = {}
local budget = 0

local function scan(v, depth)
    if isSecret(v) then
        return true
    end
    if type(v) ~= "table" or seen[v] then
        return false
    end
    seen[v] = true
    for key, value in pairs(v) do
        budget = budget - 1
        if budget < 0 or depth > 8 then
            return true
        end
        if isSecret(key) or scan(value, depth + 1) then
            return true
        end
    end
    return false
end

function kit.DataHasSecrets(data, maxNodes)
    budget = maxNodes or 2000
    local ok, found = pcall(scan, data, 0)
    for k in pairs(seen) do
        seen[k] = nil
    end
    if not ok then
        return true
    end
    return found
end

local function readable4(a, b, c, d)
    return not (isSecret(a) or isSecret(b) or isSecret(c) or isSecret(d))
end

-- A region's rect (left, bottom, width, height), or nil when it can't be read: not laid out yet, secret anchoring
-- (IsAnchoringSecret), or secret values. Never call it on a nameplate or anything anchored to one: measuring a
-- restricted region taints even under pcall.
function kit.Rect(region)
    if not region then
        return nil
    end
    if region.IsAnchoringSecret then
        local ok, anchoring = pcall(region.IsAnchoringSecret, region)
        if not ok or anchoring then
            return nil
        end
    end
    local ok, l, b, w, h = pcall(region.GetRect, region)
    if not ok or l == nil or not readable4(l, b, w, h) then
        return nil
    end
    return l, b, w, h
end

-- A region's centre (x, y), or nil (same rules as kit.Rect).
function kit.Center(region)
    local l, b, w, h = kit.Rect(region)
    if not l then
        return nil
    end
    return l + w / 2, b + h / 2
end
