--!strict
-- Which patrol car you drive. Each department remembers its own. Copies of its real cars come first, then the list of
-- data/cars.
local Types = require("lfr/core/types")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Events = require("lfr/core/events")
local Agencies = require("lfr/data/agencies")
local Cars = require("lfr/data/cars")
local RealCars = require("lfr/duty/real_cars")

local Garage = {}

local SAVED = "patrol_cars"
local chosen: { [string]: string } = {} -- agency id -> car id

local function choices(agency: string?): { Types.Choice }
    local list: { Types.Choice } = {}
    local a = Agencies.get(agency)
    for i, look in RealCars.of(agency) do
        table.insert(list, { id = "real:" .. look.model .. ":" .. string.format("%08X", look.livery),
            name = Text.t("car.real", { agency = if a ~= nil then a.short else "", n = i }), model = look.model, look = look })
    end
    for _, car in Cars.list do
        table.insert(list, { id = car.id, name = car.name, model = vise.mm3_64(car.model), preset = car.preset })
    end
    return list
end

local function index_of(list: { Types.Choice }, id: string?): number?
    for i, car in list do
        if car.id == id then
            return i
        end
    end
    return nil
end

-- The second answer: true when this car really belongs to the department, or the player picked it.
function Garage.chosen(agency: string?): (Types.Choice, boolean)
    local key = agency or ""
    local list = choices(agency)
    local picked = index_of(list, chosen[key])
    if picked ~= nil then
        return list[picked], true
    elseif list[1].look ~= nil then
        return list[1], true
    end
    local fitting = index_of(list, Cars.of_agency[key])
    return list[fitting or index_of(list, Cars.default) or 1], fitting ~= nil
end

function Garage.next(agency: string?): Types.Choice
    local list = choices(agency)
    local now = Garage.chosen(agency)
    local car = list[(index_of(list, now.id) or 0) % #list + 1]
    chosen[agency or ""] = car.id
    Store.set(SAVED, chosen)
    return car
end

do
    local saved = Store.get(SAVED)
    if type(saved) == "table" then
        for agency, id in saved do
            if type(agency) == "string" and type(id) == "string" then
                chosen[agency] = id
            end
        end
    end
    Events.on("car.copied", function(e: any)
        local first = choices(e.agency)[1]
        chosen[e.agency] = first.id
        Store.set(SAVED, chosen)
        Events.emit("car.chosen")
    end)
end

return Garage
