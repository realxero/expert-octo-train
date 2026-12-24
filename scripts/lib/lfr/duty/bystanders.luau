--!strict
-- How people treat an officer on duty: they stay out of your car, and when shots fall they run instead of drawing on you.
-- Officers have rules of their own, see duty/officers.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Models = require("lfr/data/officer_models")

local Bystanders: Types.Module = { name = "bystanders" }

local CHECK_S = 1
local PANIC_S = 6 -- after your last shot
local STAY_IN_CAR = 215 -- PCF_StayInCarOnJack
-- combat attributes, the names are the game's own: what somebody does once there is danger
local ALWAYS_FIGHT, ALWAYS_FLEE, FIGHT_ARMED = 7, 8, 23

local duty = State.now.duty
local wait, panic = 0.0, 0.0
local seated: string? = nil -- the body that cannot be pulled out
local timid: { [string]: boolean } = {}
local count = 0

local function seat(ped: string, held: boolean)
    Native.call("PED::_SET_PED_CAN_BE_PULLED_OUT_OF_VEHICLE", "h,b->", ped, not held)
    Native.call("PED::SET_PED_CONFIG_FLAG", "h,i32,b->", ped, STAY_IN_CAR, held)
end

local function attributes(ped: string, on: boolean)
    Native.call("PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", ped, ALWAYS_FLEE, on)
    if on then
        Native.call("PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", ped, ALWAYS_FIGHT, false)
        Native.call("PED::SET_PED_COMBAT_ATTRIBUTES", "h,i32,b->", ped, FIGHT_ARMED, false)
    end
end

-- Not officers, and nobody a mission or another mod needs.
local function is_bystander(ped: string): boolean
    local model = Native.model(ped)
    local ok_c, cop = Native.call("PED::_IS_PED_A_COP", "h->b", ped)
    local ok_m, mission = Native.call("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped)
    return model ~= nil and Models[model] ~= true and ok_c and cop ~= true and ok_m and mission ~= true
end

local function check(me: string)
    for ped in timid do
        if not Native.exists(ped) then
            timid[ped] = nil
        end
    end
    local fresh = 0
    for _, ped in Nearby.people(me) do
        if timid[ped] == nil and not Native.is_dead(ped) and is_bystander(ped) then
            timid[ped] = true
            attributes(ped, true)
            fresh += 1
        end
    end
    count += fresh
    if fresh > 0 and count - fresh < 20 then -- the first ones are enough to see that it works
        Log.info(string.format("bystanders: %d new", fresh))
    end
end

local function release()
    if seated ~= nil and Native.exists(seated) then
        seat(seated, false)
    end
    seated, panic, count = nil, 0, 0
    for ped in timid do
        if Native.exists(ped) then
            attributes(ped, false)
        end
    end
    table.clear(timid)
end

function Bystanders.start()
    Events.on("duty.changed", function(e: any)
        if not e.on then
            release()
        end
    end)
    Events.on("setting.changed", function(e: any)
        if e.id == "bystanders" and not e.value then
            release()
        end
    end)
end

function Bystanders.tick(dt: number)
    local me = State.now.player.ped
    if me == nil or not duty.on or not Settings.get("bystanders") then
        return
    end
    if me ~= seated then -- also after changing into the officer's body
        if seated ~= nil and Native.exists(seated) then
            seat(seated, false)
        end
        seated = me
        seat(me, true)
        Log.info("bystanders: nobody pulls you out of a car")
    end
    local ok, shooting = Native.call("PED::IS_PED_SHOOTING", "h->b", me)
    if ok and shooting == true then
        if panic <= 0 then
            Log.info("bystanders: shots, everybody runs")
        end
        panic = PANIC_S
    end
    if panic > 0 then
        panic -= dt
        Native.call("PLAYER::SET_ALL_NEUTRAL_RANDOM_PEDS_FLEE_THIS_FRAME", "h->", me)
    end
    wait -= dt
    if wait <= 0 then
        wait = CHECK_S
        check(me)
    end
end

function Bystanders.stop(reason: string)
    if reason ~= "shutdown" then
        release()
    end
end

return Bystanders
