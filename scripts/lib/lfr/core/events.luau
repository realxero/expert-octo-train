--!strict
-- How modules tell each other what happened, inside this script.
-- (vise.events is for other scripts and plugins; this one is only ours, keeps order and isolates errors.)
--
-- Events so far:
--   key.<id>            a binding from data/keys was pressed
--   duty.toggle         someone asks to go on or off duty
--   duty.changed        { on: boolean, agency: Agency? }
--   duty.refused        a text id saying why
--   setting.changed     { id: string, value: boolean }
--   module.failed       the name of a module that was switched off after repeated errors
local Log = require("lfr/core/log")

local Events = {}

local listeners: { [string]: { (any) -> () } } = {}

function Events.on(name: string, fn: (any) -> ())
    local list = listeners[name]
    if list == nil then
        list = {}
        listeners[name] = list
    end
    table.insert(list, fn)
end

function Events.emit(name: string, payload: any?)
    local list = listeners[name]
    if list == nil then
        return
    end
    for _, fn in table.clone(list) do
        local ok, err = pcall(fn :: any, payload)
        if not ok then
            Log.info("event " .. name .. " failed: " .. tostring(err))
        end
    end
end

return Events
