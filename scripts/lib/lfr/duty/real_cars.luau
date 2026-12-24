--!strict
-- What the departments really drive. A police car with an officer at the wheel shows both: the officer's model says the
-- department, the car has its paint. Every look seen is kept, so a patrol car can be an exact copy.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local OfficerAgency = require("lfr/data/officer_agencies")
local Agencies = require("lfr/data/agencies")
local Cars = require("lfr/data/cars")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Parts = require("lfr/world/car_parts")

local RealCars = { name = "real_cars", start = nil :: any, tick = nil :: any, stop = nil :: any }

local LOOK_S = 1.5
local MAX_LOOKS = 3 -- for each department
local MIN_PARTS = 10 -- fewer means the list could not be read
local COPY_M = 6
local FORGET = 200 -- so many cars looked at before the list starts over

local looks: { [string]: { Types.Look } } = {} -- agency id -> looks
local models: { [string]: boolean } = {} -- the models of data/cars
local seen: { [string]: boolean } = {}
local seen_count = 0
local next_look = 0.0

local function save()
    local out: { [string]: any } = {}
    for agency, list in looks do
        local rows = {}
        for _, look in list do
            local hex = {}
            for _, part in look.parts do
                table.insert(hex, string.format("%08X", part))
            end
            table.insert(rows, { model = look.model, livery = look.livery, parts = table.concat(hex) })
        end
        out[agency] = rows
    end
    Store.set("real_cars", out)
end

local function load_saved()
    local saved = Store.get("real_cars")
    if type(saved) ~= "table" then
        return
    end
    for agency, rows in saved do
        if type(agency) == "string" and Agencies.get(agency) ~= nil and type(rows) == "table" then
            local list: { Types.Look } = {}
            for _, row in rows do
                if type(row) == "table" and type(row.model) == "string" and type(row.livery) == "number"
                    and type(row.parts) == "string" then
                    local parts: { number } = {}
                    for hex in string.gmatch(row.parts, "%x%x%x%x%x%x%x%x") do
                        table.insert(parts, tonumber(hex, 16) :: number)
                    end
                    if #parts >= MIN_PARTS then
                        table.insert(list, { model = row.model, livery = row.livery, parts = parts })
                    end
                end
            end
            looks[agency] = list
        end
    end
end

function RealCars.of(agency: string?): { Types.Look }
    local list: { Types.Look }? = looks[agency or ""]
    return list or {}
end

local function read(car: string): Types.Look?
    local model, livery = Native.model(car), Parts.livery(car)
    if model == nil or livery == nil or not Parts.is_emergency(car) then
        return nil
    end
    local parts = Parts.all(car)
    return if #parts >= MIN_PARTS then { model = model, livery = livery, parts = parts } else nil
end

local function same(a: Types.Look, b: Types.Look): boolean
    return a.model == b.model and a.livery == b.livery
end

local function keep(agency: string, look: Types.Look, first: boolean)
    local list: { Types.Look } = RealCars.of(agency)
    looks[agency] = list
    for i, old in list do
        if same(old, look) then
            if not first then
                return
            end
            table.remove(list, i)
            break
        end
    end
    if first then
        table.insert(list, 1, look)
        list[MAX_LOOKS + 1] = nil
    elseif #list < MAX_LOOKS then
        table.insert(list, look)
    else
        return
    end
    save()
    Log.info(string.format("real cars: %s drives %s with livery %08X, %d parts", agency, look.model, look.livery, #look.parts))
    Events.emit("car.chosen")
end

-- Whose paint this is, as far as learned.
local function owner(look: Types.Look): string?
    for agency, list in looks do
        for _, known in list do
            if same(known, look) then
                return agency
            end
        end
    end
    return nil
end

-- A look from the police cars parked around the player: the most common one that is not known to be someone else's.
-- A guess, so it is not kept.
function RealCars.parked(agency: string): Types.Look?
    local me = State.now.player.ped
    if me == nil then
        return nil
    end
    local best: Types.Look?, best_n = nil, 0
    local counted: { { look: Types.Look, n: number } } = {}
    for _, car in Nearby.vehicles(me) do
        local model = Native.model(car)
        local look = if car ~= State.now.kit.car and model ~= nil and models[model] and Native.driver(car) == nil
            then read(car) else nil
        if look ~= nil then
            local whose = owner(look)
            if whose == nil or whose == agency then
                local row = nil
                for _, r in counted do
                    row = if same(r.look, look) then r else row
                end
                if row == nil then
                    row = { look = look, n = 0 }
                    table.insert(counted, row)
                end
                row.n += 1
                if row.n > best_n then
                    best, best_n = row.look, row.n
                end
            end
        end
    end
    return best
end

local function copy()
    local me, agency = State.now.player.ped, Agencies.get(State.now.duty.agency)
    if me == nil or agency == nil then
        Events.emit("notice", { topic = "car", id = "car.off_duty" })
        return
    end
    local x, y = Native.position(me)
    local best: string?, best_d = nil, COPY_M
    for _, car in Nearby.vehicles(me) do
        local cx, cy = Native.position(car)
        if x ~= nil and y ~= nil and cx ~= nil and cy ~= nil and Parts.livery(car) ~= nil then
            local d = math.sqrt((cx - x) ^ 2 + (cy - y) ^ 2)
            if d < best_d then
                best, best_d = car, d
            end
        end
    end
    local look = if best ~= nil then read(best) else nil
    if look == nil then
        Events.emit("notice", { topic = "car", id = "car.nothing_to_copy" })
        return
    end
    keep(agency.id, look, true)
    Events.emit("car.copied", { agency = agency.id })
    Events.emit("notice", { topic = "car", id = "car.copied", values = { agency = agency.short } })
end

function RealCars.start()
    load_saved()
    for _, car in Cars.list do
        models["0x" .. string.upper(string.sub(vise.mm3_64(car.model), 3))] = true
    end
    Events.on("car.copy", copy)
end

function RealCars.tick(dt: number)
    next_look -= dt
    local player = State.now.player
    local me = player.ped
    if next_look > 0 or me == nil or not player.visible then
        return
    end
    next_look = LOOK_S
    if seen_count > FORGET then
        table.clear(seen)
        seen_count = 0
    end
    for _, car in Nearby.vehicles(me) do
        if not seen[car] and car ~= State.now.kit.car then
            local driver = Native.driver(car)
            local model = if driver ~= nil and driver ~= me then Native.model(driver) else nil
            local agency = if model ~= nil then OfficerAgency[model] else nil
            if agency ~= nil then
                seen[car] = true
                seen_count += 1
                local look = read(car)
                if look ~= nil then
                    keep(agency, look, false)
                end
                return -- one car a turn: reading the parts takes a moment
            end
        end
    end
end

return RealCars
