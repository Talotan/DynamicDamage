-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Driver.lua. An OnUpdate that exists only while there is work.
--   local d = kit.NewDriver("orbs", step, 30)   -- step(elapsed) at most 30 times a second
--   d:Start()  ... step returns false when the work is done, and the driver removes its OnUpdate
--   d:Stop(), d:IsRunning()
-- An error in step is recorded with kit.Error and stops the driver (abort the effect; the caller releases what
-- it held in its own Stop callback: kit.NewDriver(name, step, hz, onStop)).
local ADDON, ns = ...
local kit = ns.kit

local Driver = {}
Driver.__index = Driver

function kit.NewDriver(name, step, hz, onStop)
    local d = setmetatable({
        name = name,
        step = step,
        interval = hz and 1 / hz or 0,
        onStop = onStop,
        acc = 0,
        frame = CreateFrame("Frame"), -- no parent: keeps running when UIParent is hidden; parent it if it shouldn't
    }, Driver)
    d.update = function(_, elapsed)
        d.acc = d.acc + elapsed
        if d.acc < d.interval then
            return
        end
        local dt = d.acc
        d.acc = 0
        local ok, more = pcall(d.step, dt)
        if not ok then
            kit.Error("driver " .. d.name, more)
            d:Stop()
        elseif more == false then
            d:Stop()
        end
    end
    return d
end

function Driver:Start()
    if not self.running then
        self.running = true
        self.acc = 0
        self.frame:SetScript("OnUpdate", self.update)
    end
end

function Driver:Stop()
    if self.running then
        self.running = false
        self.frame:SetScript("OnUpdate", nil)
        if self.onStop then
            kit.Call("driver stop " .. self.name, self.onStop)
        end
    end
end

function Driver:IsRunning()
    return self.running == true
end
