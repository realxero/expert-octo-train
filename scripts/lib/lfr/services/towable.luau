--!strict
-- One eligibility check from the street through departure. A failed read
-- of a seat must not pass for an empty seat. Only cache confirmed layouts.
local Native = require("lfr/world/native")

local Towable = {}
local EMPTY = string.rep("\0", 16)
local counts: { [string]: number } = {}

function Towable.kind(model: string): string?
    local ok, car = Native.call("VEHICLE::IS_THIS_MODEL_A_CAR", "u64->b", model)
    if ok and car == true then return "car" end
    local read, bike = Native.call("VEHICLE::IS_THIS_MODEL_A_BIKE", "u64->b", model)
    if not read or bike ~= true then return nil end
    local known, bicycle = Native.call("VEHICLE::IS_THIS_MODEL_A_BICYCLE", "u64->b", model)
    return if known and bicycle == false then "motorcycle" else nil
end

-- The driver is seat -1, so a two-seat motorcycle ends at 0. Querying
-- nonexistent seats on a short vehicle can fail even when nobody is aboard.
function Towable.occupants(car: string): number?
    local model = Native.model(car)
    if model == nil then return nil end
    local seats = counts[model]
    if seats == nil then
        local ok, n = Native.call("VEHICLE::GET_VEHICLE_MODEL_NUMBER_OF_SEATS", "u64->i32", model)
        if ok and type(n) == "number" and n >= 1 and n <= 16 and n % 1 == 0 then
            counts[model], seats = n, n
        else
            return nil
        end
    end
    local found = 0
    for seat = -1, seats - 2 do
        local read, who = Native.call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", car, seat)
        if not read or type(who) ~= "string" or #who ~= 16 then return nil end
        if who ~= EMPTY then found += 1 end
    end
    return found
end

return Towable
