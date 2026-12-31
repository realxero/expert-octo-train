--!strict
-- The driver gets out during a traffic stop, stands next to the car for the tests and searches, and gets in again after it.
-- An arrest (stop/custody) can take over from there.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Driving = require("lfr/stop/driving")

local Outside = {}

local WARP_S, STUCK_S = 8, 12 -- who does not get out is put out, and if that fails too they stay in the car. As in stop/custody
local BACK_M = 40 -- they walk back to the car from this far

export type Outside = { taken: Driving.Taken, stands: boolean, time: number, warped: boolean }

function Outside.begin(taken: Driving.Taken): Outside
    local ok = Native.call("TASK::TASK_LEAVE_ANY_VEHICLE", "h,i32,i32->", taken.driver, 0, 0)
    Log.info("stop: driver told to step out: " .. tostring(ok))
    return { taken = taken, stands = false, time = 0, warped = false }
end

-- Knocked out of the seat, by another car for one: they are out already.
function Outside.fallen(taken: Driving.Taken): Outside
    return { taken = taken, stands = false, time = 0, warped = false }
end

-- Every tick while the driver is there. "stands" once they are out, "stuck" when they cannot be got out.
function Outside.tick(o: Outside, dt: number): string?
    if o.stands then
        return nil
    end
    o.time += dt
    local ped = o.taken.driver
    if Native.vehicle(ped) == nil then
        o.stands = true
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, -1)
        return "stands"
    elseif o.time >= STUCK_S then
        return "stuck"
    elseif o.time >= WARP_S and not o.warped then
        o.warped = true
        Log.info("stop: driver did not step out, putting them out")
        Native.call("PED::_WARP_PED_OUT_OF_VEHICLE", "h->", ped)
    end
    return nil
end

-- The stop is over. at_once: no more ticks will come.
function Outside.release(taken: Driving.Taken, at_once: boolean?)
    local why = Driving.lost(taken)
    -- Losing the car does not release a driver we ordered to stand indefinitely.
    -- Check the person separately before clearing that order or sending them back.
    if (why ~= "out" and why ~= "gone") or not Driving.driver_here(taken)
        or Native.is_dead(taken.driver) or Native.vehicle(taken.driver) ~= nil then
        Driving.release(taken, at_once)
    elseif why == "out" and not at_once and Driving.near_car(taken, BACK_M) then
        Driving.walk_back(taken)
    else
        Driving.window(taken, false)
        Native.call("TASK::CLEAR_PED_TASKS", "h,b->", taken.driver, true)
        Native.call("PED::SET_PED_KEEP_TASK", "h,b->", taken.driver, false)
        Driving.give_back(taken)
    end
end

return Outside
