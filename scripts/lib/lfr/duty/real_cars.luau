--!strict
-- What the departments really drive, so a patrol car can be an exact copy. Some are in data/real_looks. More are learned:
-- an officer at the wheel says whose car it is, and so does a police car parked at a station.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local OfficerAgency = require("lfr/data/officer_agencies")
local Known = require("lfr/data/real_looks")
local Departments = require("lfr/data/department_looks")
local Agencies = require("lfr/data/agencies")
local Cars = require("lfr/data/cars")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Parts = require("lfr/world/car_parts")

local RealCars = { name = "real_cars", start = nil :: any, tick = nil :: any, stop = nil :: any }

local LOOK_S = 0.7
local STATION_M = 120 -- parked this close to a station, it is one of theirs
local MAX_LOOKS = 5 -- for each department
local MIN_PARTS = 10 -- fewer means the list could not be read
local COPY_M = 8
local FORGET = 200 -- so many cars looked at before the list starts over

type Parked = { look: Types.Look, n: number, m: number } -- how many of them, and how far the closest is from the door

local looks: { [string]: { Types.Look } } = {} -- agency id -> looks
local parked: { [string]: { Parked } } = {}
local ours: { [string]: boolean } = {} -- cars the mod made: nothing to learn from them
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
            table.insert(rows, { model = look.model, livery = look.livery, paint = look.paint, parts = table.concat(hex) })
        end
        out[agency] = rows
    end
    Store.set("real_cars", out)
end

local function parts_of(text: string): { number }
    local parts: { number } = {}
    for hex in string.gmatch(text, "%x%x%x%x%x%x%x%x") do
        table.insert(parts, tonumber(hex, 16) :: number)
    end
    return parts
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
                    local parts = parts_of(row.parts)
                    local whose = Known.liveries[row.livery]
                    if #parts >= MIN_PARTS and (whose == nil or whose == agency) then
                        table.insert(list, { model = row.model, livery = row.livery,
                            paint = if type(row.paint) == "number" then row.paint else nil, parts = parts })
                    end
                end
            end
            looks[agency] = list
        end
    end
end

local function same(a: Types.Look, b: Types.Look): boolean
    if a.model ~= b.model or a.livery ~= b.livery or a.paint == b.paint then
        return a.model == b.model and a.livery == b.livery
    elseif a.paint == nil then
        return table.find(a.parts, b.paint :: number) ~= nil
    end
    return b.paint == nil and table.find(b.parts, a.paint) ~= nil
end

local function add_known(agency: string, look: Types.Look)
    local list: { Types.Look } = looks[agency] or {}
    looks[agency] = list
    for _, other in list do
        if same(other, look) then
            return
        end
    end
    table.insert(list, look)
end

local function load_known()
    for _, row in Known.looks do
        add_known(row.agency, { model = row.model, livery = row.livery, parts = parts_of(row.parts) })
    end
end

local read_rows = 0

-- One row at a time: reading all of them at once is too much for one tick.
local function load_departments()
    read_rows += 1
    local row = Departments[read_rows]
    if row ~= nil then
        add_known(row.agency, { model = row.model, livery = row.livery, paint = row.paint, parts = parts_of(row.parts) })
        if read_rows == #Departments then
            Events.emit("car.chosen")
        end
    end
end

-- The ones parked at its stations first, the most common of them on top, then those seen elsewhere.
function RealCars.of(agency: string?): { Types.Look }
    local list: { Types.Look } = {}
    local own: { Types.Look }?, here: { Parked }? = looks[agency or ""], parked[agency or ""]
    for _, p in here or {} :: { Parked } do
        table.insert(list, p.look)
    end
    for _, look in own or {} :: { Types.Look } do
        local there = false
        for _, other in list do
            there = there or same(other, look)
        end
        if not there then
            table.insert(list, look)
        end
    end
    return list
end

local function read(car: string): Types.Look?
    local model, livery = Native.model(car), Parts.livery(car)
    if model == nil or livery == nil or not Parts.is_emergency(car) then
        return nil
    end
    local parts = Parts.all(car)
    return if #parts >= MIN_PARTS then { model = model, livery = livery, paint = Parts.paint(car), parts = parts } else nil
end

local function keep(agency: string, look: Types.Look, first: boolean)
    if not first then
        agency = Known.liveries[look.livery] or agency -- a deputy can sit in a city car
    end
    local list: { Types.Look } = looks[agency] or {}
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
    Log.info(string.format("real cars: %s drives %s with livery %08X, paint %08X, %d parts", agency, look.model, look.livery,
        look.paint or 0, #look.parts))
    Events.emit("car.chosen")
end

-- Whose paint this is, as far as learned.
local function owner(look: Types.Look): string?
    if Known.liveries[look.livery] ~= nil then
        return Known.liveries[look.livery]
    end
    for agency, list in looks do
        for _, known in list do
            if same(known, look) then
                return agency
            end
        end
    end
    return nil
end

local function note_parked(car: string, look: Types.Look)
    local x, y = Native.position(car)
    local place, m = nil :: Types.Place?, math.huge
    if x ~= nil and y ~= nil then
        place, m = Places.nearest(x, y)
    end
    if place == nil or m > STATION_M then
        return
    end
    local whose = owner(look)
    if whose ~= nil and whose ~= place.agency then
        return
    end
    local list: { Parked } = parked[place.agency] or {}
    parked[place.agency] = list
    local row: Parked? = nil
    for _, p in list do
        row = if same(p.look, look) then p else row
    end
    if row == nil then
        row = { look = look, n = 0, m = m }
        table.insert(list, row :: Parked)
        Log.info(string.format("real cars: parked at %s: %s with livery %08X, paint %08X, %d parts", place.id, look.model,
            look.livery, look.paint or 0, #look.parts))
        keep(place.agency, look, false) -- so it can be chosen from the start of the next shift
    end
    local r = row :: Parked
    r.n, r.m = r.n + 1, math.min(r.m, m)
    table.sort(list, function(a: Parked, b: Parked): boolean
        return if a.n ~= b.n then a.n > b.n else a.m < b.m
    end)
    Events.emit("car.chosen")
end

-- The closest empty car around you that looks exactly like this.
function RealCars.find(look: Types.Look, me: string): string?
    local x, y = Native.position(me)
    local best: string?, best_d = nil, math.huge
    for _, car in Nearby.vehicles(me) do
        if not ours[car] and x ~= nil and y ~= nil and Native.model(car) == look.model and Native.driver(car) == nil
            and Parts.livery(car) == look.livery and (look.paint == nil or Parts.paint(car) == look.paint) then
            local cx, cy = Native.position(car)
            local d = if cx ~= nil and cy ~= nil then math.sqrt((cx - x) ^ 2 + (cy - y) ^ 2) else math.huge
            if d < best_d then
                best, best_d = car, d
            end
        end
    end
    return best
end

function RealCars.mine(car: string)
    ours[car] = true
end

-- Looks at up to `limit` police cars that were not looked at yet: reading the parts takes the game a moment.
function RealCars.look(limit: number)
    local me = State.now.player.ped
    if me == nil then
        return
    end
    if seen_count > FORGET then
        table.clear(seen)
        seen_count = 0
    end
    for _, car in Nearby.vehicles(me) do
        if limit <= 0 then
            return
        end
        if not seen[car] and not ours[car] then
            local driver = Native.driver(car)
            local agency: string?, is_parked = nil, false
            if driver == nil then
                local model = Native.model(car)
                is_parked = model ~= nil and models[model] == true
            elseif driver ~= me then
                local model = Native.model(driver)
                agency = if model ~= nil then OfficerAgency[model] else nil
            end
            if agency ~= nil or is_parked then
                seen[car] = true
                seen_count += 1
                limit -= 1
                local look = read(car)
                if look ~= nil and agency ~= nil then
                    keep(agency, look, false)
                elseif look ~= nil then
                    note_parked(car, look)
                end
            end
        end
    end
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
        -- never your own patrol car: from inside it that would always be the closest
        if not ours[car] and x ~= nil and y ~= nil and cx ~= nil and cy ~= nil and Parts.livery(car) ~= nil then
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
    load_known()
    for _, car in Cars.list do
        models["0x" .. string.upper(string.sub(vise.mm3_64(car.model), 3))] = true
    end
    Events.on("car.copy", copy)
end

function RealCars.tick(dt: number)
    if read_rows < #Departments then
        load_departments()
    end
    next_look -= dt
    if next_look <= 0 and State.now.player.visible then
        next_look = LOOK_S
        RealCars.look(1)
    end
end

return RealCars
