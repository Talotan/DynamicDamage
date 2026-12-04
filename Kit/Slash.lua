-- SPDX-License-Identifier: GPL-3.0-or-later
-- forever-kit: Slash.lua. One slash command per addon with the standard set:
--   /name            open the options (spec.open)
--   /name status     the copyable status window (chat fallback)
--   /name debug on|off   the debug log
--   /name test       spec.test, when the addon has one
--   /name help       the list
--
--   kit.InitSlash({ commands = { "/xporbs" }, open = function() ... end, test = function(args) ... end })
--   spec.openHelp: what the bare command does, for help (default "open the options")
--   kit.AddCommand("reset", "reset everything but positions", function(args) ... end)
--
-- Writes SLASH_<KEY>1.. and SlashCmdList.<KEY> (KEY = kit.id in capitals unless spec.key); list them in
-- the addon's .luacheckrc globals. Every command runs under kit.Call.
local ADDON, ns = ...
local kit = ns.kit

local commands, order = {}, {}
local first

function kit.AddCommand(name, help, fn)
    if not commands[name] then
        order[#order + 1] = name
    end
    commands[name] = { help = help, fn = fn }
end

local function help()
    kit.Print("commands:")
    kit.Print("  " .. first .. " - " .. (kit.slashSpec.openHelp or "open the options"))
    for _, name in ipairs(order) do
        kit.Print("  " .. first .. " " .. name .. " - " .. commands[name].help)
    end
end

function kit.RunCommand(input)
    input = strtrim and strtrim(input or "") or (input or "")
    local name, args = string.match(input, "^(%S*)%s*(.-)$")
    name = string.lower(name or "")
    if name == "" then
        if kit.slashSpec.open then
            kit.Call("slash open", kit.slashSpec.open)
        else
            help()
        end
        return
    end
    local cmd = commands[name]
    if not cmd then
        kit.Print("unknown command '" .. name .. "'. Try " .. first .. " help.")
        return
    end
    kit.Call("slash " .. name, cmd.fn, args)
end

function kit.InitSlash(spec)
    kit.slashSpec = spec
    local key = spec.key or string.upper(kit.id)
    first = spec.commands[1]
    for i, cmd in ipairs(spec.commands) do
        _G["SLASH_" .. key .. i] = cmd -- luacheck: ignore 122
    end
    SlashCmdList[key] = function(input) -- luacheck: ignore 122
        kit.RunCommand(input)
    end
    kit.AddCommand("help", "this list", help)
    kit.AddCommand("status", "a copyable status report", function()
        if kit.ShowStatus then
            kit.ShowStatus()
        else
            for _, line in ipairs(kit.ErrorSummary()) do
                kit.Print(line)
            end
        end
    end)
    kit.AddCommand("debug", "on|off: the debug log (status shows it)", function(args)
        args = string.lower(args or "")
        if args == "on" or args == "off" then
            kit.SetDebug(args == "on")
        end
        kit.Print("debug log " .. (kit.DebugOn() and "on" or "off") .. ".")
    end)
    if spec.test then
        kit.AddCommand("test", "show a test effect", spec.test)
    end
end
