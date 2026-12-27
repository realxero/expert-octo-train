--!strict
-- Turns a new car into a police car: the game's own police version, or the copy of a real one part by part. For your patrol
-- car (duty/car) and for the cars of the backup (backup/maker).
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Cars = require("lfr/data/cars")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")

local Fitting = {}

local FACTORY_S = 0.2 -- the game puts its standard parts on at the start and would undo ours
local PRESET_S = 0.5
local PARTS_A_TICK = 8
local FIT_S = 1.2 -- the game fits parts some time after it was asked to: look only then what is missing
local ROUNDS = 3

export type Fit = {
    car: string,
    choice: Types.Choice,
    step: string, -- "factory", "preset", "parts", "lights"
    waited: number,
    remove: { number },
    add: { number },
    round: number, -- how often the parts were looked through
    asked: boolean, -- parts were put on or off in this step
    cleared: boolean, -- what does not belong on it is off
}

function Fitting.new(car: string, choice: Types.Choice): Fit
    return { car = car, choice = choice, step = "factory", waited = 0, remove = {}, add = {}, round = 0, asked = false, cleared = false }
end

-- The version the car starts from. A copy starts from the civilian one, see data/cars.
local function step_factory(f: Fit)
    if f.waited < FACTORY_S then
        return
    end
    local choice = f.choice
    local preset = if choice.look ~= nil then Cars.civilian[string.upper(string.sub(choice.model, -8))] else choice.preset
    if preset ~= nil then
        Native.call("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", f.car, preset)
    end
    f.step, f.waited = "preset", 0
end

local function step_preset(f: Fit)
    if f.waited < PRESET_S then
        return
    end
    local livery = f.choice.livery
    if f.choice.look == nil and livery ~= nil then
        local now = Parts.livery(f.car)
        if now ~= nil and now ~= livery then
            table.insert(f.remove, now)
        end
        table.insert(f.add, livery)
    end
    f.step, f.waited = "parts", 0
end

-- What the copy still lacks, in the order of the real car: a part can need one that comes before it.
local function missing(look: Types.Look, car: string): { number }
    local has: { [number]: boolean } = {}
    for _, part in Parts.all(car) do
        has[part] = true
    end
    local list: { number } = {}
    for _, part in look.parts do
        if not has[part] then
            table.insert(list, part)
        end
    end
    return list
end

local function foreign(look: Types.Look, car: string): { number }
    local wanted: { [number]: boolean } = {}
    for _, part in look.parts do
        wanted[part] = true
    end
    local list: { number } = {}
    for _, part in Parts.all(car) do
        if not wanted[part] then
            table.insert(list, part)
        end
    end
    return list
end

-- Puts the waiting parts on and off, a few each tick. True once that is done and the game had its time.
local function fitted(f: Fit): boolean
    for _ = 1, PARTS_A_TICK do
        local off = table.remove(f.remove, 1)
        local on = if off == nil then table.remove(f.add, 1) else nil
        if off ~= nil then
            Parts.remove(f.car, off)
        elseif on ~= nil then
            Parts.add(f.car, on)
        end
        if off ~= nil or on ~= nil then
            f.waited, f.asked = 0, true
        end
    end
    return not f.asked or f.waited >= FIT_S
end

local function names(list: { number }): string
    local out: { string } = {}
    for i, part in list do
        if i > 6 then
            table.insert(out, "...")
            break
        end
        table.insert(out, string.format("%08X", part))
    end
    return table.concat(out, " ")
end

-- As VISE's own garage and Sorry Officer! do it: put the parts on, look which ones are really there, and put the others
-- on again. What does not belong on the car goes off after that, so a part never loses the one it hangs on.
local function step_parts(f: Fit)
    if not fitted(f) then
        return
    end
    local look, car = f.choice.look, f.car
    if look ~= nil then
        local lacks = missing(look, car)
        if #lacks > 0 and f.round < ROUNDS then
            f.round += 1
            f.add = lacks
            return
        elseif not f.cleared then
            f.cleared, f.round = true, ROUNDS - 1 -- one more look after this
            f.remove = foreign(look, car)
            if #f.remove > 0 then
                Log.info(string.format("car: %d parts of the civilian version off", #f.remove))
                return
            end
        end
        Log.info(string.format("car: %d parts of the real car, %d missing: %s", #look.parts, #lacks, names(lacks)))
        Log.info(string.format("car: paint %08X, wanted %08X", Parts.paint(car) or 0, look.paint or 0))
    end
    -- some real cars have no light bar, yours gets one
    f.add = Parts.missing_lights(car)
    if #f.add > 0 then
        Log.info(string.format("car: %d light and siren parts added", #f.add))
    end
    f.step, f.waited, f.asked = "lights", 0, false
end

-- Every tick while the car exists. True once it is ready.
function Fitting.tick(f: Fit, dt: number): boolean
    f.waited += dt
    if f.step == "factory" then
        step_factory(f)
    elseif f.step == "preset" then
        step_preset(f)
    elseif f.step == "parts" then
        step_parts(f)
    else
        return fitted(f)
    end
    return false
end

return Fitting
