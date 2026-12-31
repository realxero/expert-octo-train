--!strict
-- Which patrol car you drive. Departments only drive certain models, and only those have their paint, so you choose among
-- the cars known to be your department's. While none is known, the whole list of data/cars is open. Each department
-- remembers its own choice. The setting any_car opens the whole list at any time.
local Types = require("lfr/core/types")
local Store = require("lfr/core/store")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Events = require("lfr/core/events")
local Agencies = require("lfr/data/agencies")
local Cars = require("lfr/data/cars")
local RealCars = require("lfr/duty/real_cars")
local Packs = require("lfr/community/packs")

local Garage = {}

local SAVED = "patrol_cars"
local chosen: { [string]: string } = {} -- agency id -> car id
local names: { [string]: string } = {} -- model hash -> "Stanier"
local catalog: { [string]: Types.Car } = {}
for _, car in Cars.list do
    catalog[car.id] = car
    names["0x" .. string.upper(string.sub(vise.mm3_64(car.model), 3))] = string.match(car.name, "^%a+") or car.name
end

local function choices(agency: string?): { Types.Choice }
    local list: { Types.Choice } = {}
    local a = Agencies.get(agency)
    for i, look in RealCars.of(agency) do
        table.insert(list, { id = "real:" .. look.model .. ":" .. string.format("%08X", look.livery)
            .. (if look.paint ~= nil then string.format(":%08X", look.paint) else ""),
            name = Text.t("car.real", { agency = if a ~= nil then a.short else "", car = names[look.model] or "", n = i }),
            model = look.model, look = look })
    end
    local own = Cars.of_agency[agency or ""]
    local has_look = #list > 0
    -- Pack entries can only reference existing presets. Always keep captured looks first.
    local seen: { [string]: boolean } = {}
    local function add(car: Types.Car)
        if seen[car.id] then return end
        seen[car.id] = true
        table.insert(list, { id = car.id, name = car.name, model = vise.mm3_64(car.model), preset = car.preset,
            livery = car.livery })
    end
    local fleet = Packs.fleet(agency)
    if fleet ~= nil then
        for _, id in fleet.cars do
            local car = catalog[id]
            if car ~= nil then add(car) end
        end
    end
    for _, car in Cars.list do
        if car.id == own or Settings.get("any_car") or (own == nil and not has_look) then
            add(car)
        end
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
    local fleet = Packs.fleet(agency)
    if fleet ~= nil and table.find(fleet.cars, list[1].id) ~= nil then return list[1], true end
    local fitting = index_of(list, Cars.of_agency[key])
    return list[fitting or index_of(list, Cars.default) or 1], fitting ~= nil
end

-- For the menu: "WSPD Buffalo 1 (1 of 3)".
function Garage.label(agency: string?): string
    local list = choices(agency)
    local now = Garage.chosen(agency)
    return string.format("%s (%d / %d)", now.name, index_of(list, now.id) or 1, #list)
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
