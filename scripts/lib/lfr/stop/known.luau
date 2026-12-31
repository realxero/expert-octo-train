--!strict
-- Who somebody was the last time, so that a driver you check or stop twice is the same person. Only until the game closes:
-- what lasts is in the records, but those cannot tell a driver on the street by their looks.
local Native = require("lfr/world/native")
local Office = require("lfr/court/office")
local CaseFile = require("lfr/stop/case_file")
local Person = require("lfr/stop/person")

local Known = {}

local MAX_KNOWN = 40

local known: { CaseFile.Known } = {}

local function is_here(record: string): boolean
    if Office.in_jail(record) then
        return true
    end
    for _, k in known do
        if k.record == record and Native.exists(k.ped) and Native.model(k.ped) == k.model then
            return true
        end
    end
    return false
end

-- A willing pedestrian uses the same session identity as at the wheel. No new record is opened.
function Known.of(driver: string, driver_model: string, car_model: string?): CaseFile.Known
    for _, k in known do
        if k.ped == driver and k.model == driver_model then
            return k
        end
    end
    local who: CaseFile.Known = (if car_model ~= nil then CaseFile.returning(car_model, is_here, driver_model) else nil)
        or { ped = "", model = "", person = Person.make(math.random, driver_model) }
    who.ped, who.model = driver, driver_model
    table.insert(known, who)
    if #known > MAX_KNOWN then
        table.remove(known, 1)
    end
    return who
end

return Known
