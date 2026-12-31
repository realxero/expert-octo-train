--!strict
-- Which car you mean when you pull somebody over: the one straight ahead of yours, with a living driver who is no officer
-- and whom no mission needs. The reach and the cone are those of Leonida Dispatch by Fritix.
-- What the game does not answer counts as a no: better no stop than the wrong car.
local Log = require("lfr/core/log")
local Models = require("lfr/data/officer_models")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Nearby = require("lfr/world/nearby")

local Target = {}

local NEAR_M, FAR_M = 3, 45
local CONE = 0.8 -- cosine of the angle to straight ahead
local HEIGHT_M = 6 -- a bridge over the road is another road
local SIDE_COST = 2 -- a metre to the side counts as much as this many ahead
local ONCOMING_COST = 30

-- Never stopped, whatever parts they wear: ambulances, the fire truck and the police riot van.
local SERVICE: { [string]: boolean } = {
    ["0x3B0670BEA7102573"] = true, -- vise-validate: model-hash
    ["0x4987C27AFC041E6D"] = true, -- vise-validate: model-hash
    ["0x9F174535F0776A5B"] = true, -- vise-validate: model-hash
    ["0x0BB9FDEFC4BDE3DB"] = true, -- vise-validate: model-hash
}
-- A roof bar or a siren makes a car an emergency vehicle, but not these: the tow truck and the money transporter.
local CIVILIAN: { [string]: boolean } = {
    ["0x3F0D910B190DB6FC"] = true, -- vise-validate: model-hash
    ["0xBD6121AD56729DC4"] = true, -- vise-validate: model-hash
}

export type Found = { car: string, driver: string }

-- How well a car fits, lower is better. nil = not that one. dx, dy: from you to it, fx, fy: where you look, along: how far
-- the car faces the way you do, 1 to -1.
function Target.score(dx: number, dy: number, dz: number, fx: number, fy: number, along: number): number?
    local d = math.sqrt(dx * dx + dy * dy)
    local f = math.sqrt(fx * fx + fy * fy)
    if d < NEAR_M or d > FAR_M or f < 0.001 or math.abs(dz) > HEIGHT_M or (dx * fx + dy * fy) / (d * f) < CONE then
        return nil
    end
    local side = math.abs(dx * fy - dy * fx) / f
    return d + side * SIDE_COST + (if along < 0 then ONCOMING_COST else 0)
end

local function says_no(name: string, signature: string, thing: any): boolean
    local ok, answer = Native.call(name, signature, thing)
    return ok and answer == false
end

local function emergency(car: string, model: string): boolean
    return SERVICE[model] == true or (CIVILIAN[model] ~= true and Parts.is_emergency(car))
end

-- A police car, an ambulance or the like.
function Target.emergency(car: string): boolean
    local model = Native.model(car)
    return model == nil or emergency(car, model)
end

-- ours: we hold it already, so that it counts as a mission's car means nothing
function Target.allowed(car: string, driver: string, ours: boolean?): boolean
    local model, body = Native.model(car), Native.model(driver)
    return model ~= nil and body ~= nil and Models[body] ~= true
        and not emergency(car, model)
        and not Native.is_dead(driver)
        and says_no("PED::_IS_PED_A_COP", "h->b", driver)
        and (ours == true or (says_no("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", car)
            and says_no("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", driver)))
        and says_no("VEHICLE::IS_THIS_MODEL_A_BICYCLE", "u64->b", model)
end

-- is_ours: cars that make way for the siren, which may be stopped all the same
function Target.ahead(me: string, mine: string, is_ours: ((string) -> boolean)?): Found?
    local x, y, z = Native.position(mine)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", mine)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return nil
    end
    local best: Found?, best_score = nil, math.huge
    local seen, driven, ahead = 0, 0, 0
    for _, listed in Nearby.vehicles(me) do
        seen += 1
        local driver = if listed ~= mine then Native.driver(listed) else nil
        if driver == nil or driver == me then
            continue
        end
        driven += 1
        -- the list may hold handles that do not last, so ask for the car again (Leonida Dispatch)
        local car = Native.vehicle(driver) or listed
        local cx, cy, cz = Native.position(car)
        local ok_f, gx, gy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
        if cx == nil or cy == nil or cz == nil or not ok_f or type(gx) ~= "number" or type(gy) ~= "number" then
            continue
        end
        local score = Target.score(cx - x, cy - y, cz - z, fx, fy, fx * gx + fy * gy)
        if score ~= nil then
            ahead += 1
            if score < best_score and Target.allowed(car, driver, is_ours ~= nil and is_ours(car)) then
                best, best_score = { car = car, driver = driver }, score
            end
        end
    end
    Log.info(string.format("stop: %d cars around, %d driven, %d ahead, %s", seen, driven, ahead,
        if best ~= nil then string.format("best scores %.0f", best_score) else "none to stop"))
    return best
end

return Target
