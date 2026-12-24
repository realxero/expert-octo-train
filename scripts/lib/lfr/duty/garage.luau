--!strict
-- Which patrol car you drive. Each department remembers its own.
local Types = require("lfr/core/types")
local Store = require("lfr/core/store")
local Cars = require("lfr/data/cars")

local Garage = {}

local chosen: { [string]: string } = {} -- agency id -> car id

local function index_of(id: string?): number?
    for i, car in Cars.list do
        if car.id == id then
            return i
        end
    end
    return nil
end

local function chosen_index(agency: string?): number
    local key = agency or ""
    return index_of(chosen[key]) or index_of(Cars.of_agency[key]) or index_of(Cars.default) or 1
end

function Garage.chosen(agency: string?): Types.Car
    return Cars.list[chosen_index(agency)]
end

function Garage.next(agency: string?): Types.Car
    local car = Cars.list[chosen_index(agency) % #Cars.list + 1]
    chosen[agency or ""] = car.id
    Store.set("cars", chosen)
    return car
end

do
    local saved = Store.get("cars")
    if type(saved) == "table" then
        for agency, id in saved do
            if type(agency) == "string" and index_of(id) ~= nil then
                chosen[agency] = id
            end
        end
    end
end

return Garage
