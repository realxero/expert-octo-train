--!strict
-- Which way round a car's light bar is. The lamps have the same names on every car, but where they sit differs even with the
-- same bar on the roof, even between two cars of one model: of two Montagnes one had roof_siren6 at the left end and one at the
-- right, and both ran the right way when measured (log and video, 2026-12-25). "Turned" has it at the right. In this order:
--   1. where the lamps are: they are bones of the car
--   2. what was chosen in the menu for this model
--   3. the list below
-- A swap in the menu always turns the car you sit in. Where the lamps can be measured it is for that car only.
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")

local Bar = {}

local SAVED = "bar_turned" -- { [last 8 letters of the model]: boolean }
-- Not turned. All others are: VIbrant's tables have the yellow lamps of the Buffalo, Coquette, Stanier and Lowline that way.
local STRAIGHT: { [string]: boolean } = { D879B1C4 = true } -- Montagne
-- Lamps that are on opposite sides: at the ends, then the ones further in. The first is left on a car that is not turned.
local PAIRS = {
    { "roof_siren6", "roof_siren12" },
    { "roof_siren7", "roof_siren10" },
    { "roof_siren4", "roof_siren1" },
    { "roof_siren8", "roof_siren9" },
}
local APART_M = 0.15 -- closer than this says nothing: a missing bone can give the middle of the car

local last: string?, last_model: string?, last_turned, last_measured = nil, nil, false, false

local function side_of(car: string, lamp: string): (number?, number?)
    local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", car, vise.joaat(lamp))
    if not ok or type(bone) ~= "number" or bone < 0 then
        return nil, nil
    end
    local at, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", car, bone)
    if not at or type(x) ~= "number" then
        return nil, nil
    end
    -- to the right of the car, and in front of its middle
    local seen, right, ahead = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    if not seen or type(right) ~= "number" then
        return nil, nil
    end
    return right, ahead
end

local function measured(car: string): boolean?
    for _, pair in PAIRS do
        local a, ahead_a = side_of(car, pair[1])
        local b, ahead_b = side_of(car, pair[2])
        if a ~= nil and b ~= nil then
            Log.info(string.format("bar: %s %.2f right %.2f ahead, %s %.2f right %.2f ahead", pair[1], a, ahead_a or 0, pair[2], b, ahead_b or 0))
            if math.abs(a - b) >= APART_M then
                return a > b
            end
        end
    end
    return nil
end

local function chosen(): { [string]: boolean }
    local saved = Store.get(SAVED)
    return if type(saved) == "table" then saved else {}
end

function Bar.turned(car: string): boolean
    if car == last then
        return last_turned
    end
    local model = string.sub(Native.model(car) or "", -8)
    local by_hand = chosen()[model]
    local seen = measured(car)
    local turned, how
    if seen ~= nil then
        turned, how = seen, "measured"
    elseif type(by_hand) == "boolean" then
        turned, how = by_hand, "chosen"
    else
        turned, how = STRAIGHT[model] ~= true, "from the list"
    end
    last, last_model, last_turned, last_measured = car, model, turned, seen ~= nil
    Log.info(string.format("bar: model %s is %s, %s", model, if turned then "turned" else "not turned", how))
    return turned
end

-- The other way round: this car, and when its lamps could not be measured every car of this model from now on.
function Bar.swap(car: string)
    local turned = not Bar.turned(car)
    local model = last_model
    if model == nil or model == "" then
        return
    end
    if not last_measured then
        local all = chosen()
        all[model] = turned
        Store.set(SAVED, all)
    end
    last_turned = turned
    Log.info(string.format("bar: model %s is now %s, chosen", model, if turned then "turned" else "not turned"))
    Events.emit("bar.changed")
end

-- Handles are used again: a new car starts from nothing.
function Bar.forget()
    last = nil
end

return Bar
