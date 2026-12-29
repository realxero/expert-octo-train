--!strict
-- Starts the modules in order and runs their ticks. One broken module must not take the others down: an error is
-- logged, and a module that keeps failing is switched off.
local Types = require("lfr/core/types")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Pace = require("lfr/core/pace")

local Runner = {}

Runner.MAX_ERRORS = 5

type Entry = { module: Types.Module, errors: number, off: boolean }

local entries: { Entry } = {}
local started = false

local function guard(entry: Entry, what: string, fn: any, arg: any)
    local ok, err = pcall(fn, arg)
    if ok then
        return
    end
    entry.errors += 1
    Log.info(entry.module.name .. " " .. what .. " error: " .. tostring(err))
    -- a module that did not start has nothing to run on
    if what == "start" or entry.errors >= Runner.MAX_ERRORS then
        entry.off = true
        Log.info(entry.module.name .. " is switched off until the mod is reloaded")
        Events.emit("module.failed", entry.module.name)
    end
end

function Runner.add(module: Types.Module)
    table.insert(entries, { module = module, errors = 0, off = false })
end

function Runner.tick(dt: number)
    if not started then
        started = true
        for _, e in entries do
            local start = e.module.start
            if start ~= nil then
                guard(e, "start", start, nil)
            end
        end
    end
    for _, e in entries do
        local tick = e.module.tick
        if tick ~= nil and not e.off then
            local from = vise.time.clock()
            guard(e, "tick", tick, dt)
            Pace.add(e.module.name, (vise.time.clock() - from) * 1000)
        end
    end
    Pace.tick(dt)
end

-- Last module first, also the ones that were switched off: they may still have something to give back.
function Runner.stop(reason: string)
    for i = #entries, 1, -1 do
        local stop = entries[i].module.stop
        if stop ~= nil then
            guard(entries[i], "stop", stop, reason)
        end
    end
end

return Runner
