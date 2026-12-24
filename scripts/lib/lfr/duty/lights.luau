--!strict
-- Light bar and siren, each on its own: the bar can flash without the siren.
--
-- How the game does it (found in game with the old mod): _SET_EMERGENCY_VEHICLE_SIREN_STATE lights the bar, 1 to 5 are
-- its flash patterns and 0 is dark. The siren starts with _SET_VEHICLE_SPECIAL_LIGHTS (VISE's name; it is really the
-- siren switch) and is silenced with SET_VEHICLE_HAS_MUTED_SIRENS, which the game forgets now and then.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")

local Lights: Types.Module = { name = "lights" }

local PATTERNS = 5
local MUTE_S = 1
local CHECK_S = 0.9
local LONG_S = 0.3 -- between the steps of switching over

local duty = State.now.duty

local car: string? = nil -- the one these are about
local pattern = 0 -- 0 = off
local sound = false
local favourite = 1
local next_mute, check = 0.0, 0.0
local steps: { { wait: number, go: (string) -> () } } = {}

local function say(id: string, values: any?)
    Events.emit("notice", { topic = "lights", id = id, values = values })
end

local function bar(c: string, n: number)
    Native.call("VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE", "h,i32,i32,i32->", c, n, 0, 0)
end

local function mute(c: string, on: boolean)
    Native.call("VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS", "h,b->", c, on)
end

local function switch(c: string, on: boolean)
    Native.call("VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS", "h,b->", c, on)
end

local function is_on(c: string): (boolean, boolean)
    local _, lit = Native.call("VEHICLE::IS_VEHICLE_SIREN_ON", "h->b", c)
    local _, loud = Native.call("VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON", "h->b", c)
    return lit == true, loud == true
end

local function engine(c: string)
    local ok, runs = Native.call("VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING", "h->b", c)
    if ok and runs ~= true then
        Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", c, true, true, false)
    end
end

-- The car you sit in, when it is one with lights. Says why not otherwise.
local function current(): string?
    local me = State.now.player.ped
    if not duty.on or me == nil then
        return nil
    end
    local c = Native.vehicle(me)
    if c == nil then
        say("lights.no_car")
        return nil
    elseif c ~= car then
        if not Parts.is_emergency(c) then
            say("lights.none")
            return nil
        end
        table.clear(steps)
        car = c
        -- switched on with the game's own button before?
        local lit, loud = is_on(c)
        pattern, sound = if lit then favourite else 0, lit and loud
    end
    return c
end

local function settled(id: string, values: any?)
    check = CHECK_S
    Log.info(string.format("lights: pattern %d, siren %s", pattern, tostring(sound)))
    say(id, values)
end

local function off(c: string)
    table.clear(steps)
    bar(c, 0)
    switch(c, false)
    Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", c, false)
    pattern, sound = 0, false
end

local function flash(c: string, n: number)
    engine(c)
    Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", c, true)
    pattern, favourite = n, n
    bar(c, n)
    mute(c, not sound)
    next_mute = MUTE_S
end

local function toggle_lights()
    local c = current()
    if c == nil then
        return
    elseif pattern > 0 then
        off(c)
        settled("lights.off")
    else
        sound = false
        flash(c, favourite)
        settled("lights.on")
    end
end

local function next_pattern()
    local c = current()
    if c == nil then
        return
    end
    local n = if pattern == 0 then favourite else pattern % PATTERNS + 1
    if pattern > 0 then
        bar(c, 0) -- a running bar goes dark when it gets another pattern at once
    end
    pattern, favourite = n, n
    table.insert(steps, { wait = LONG_S, go = function(now: string)
        flash(now, n)
    end })
    settled("lights.pattern", { n = n })
end

local function toggle_siren()
    local c = current()
    if c == nil then
        return
    elseif sound then
        table.clear(steps)
        sound = false
        mute(c, true)
        next_mute = MUTE_S
        settled("lights.siren_off")
        return
    end
    engine(c)
    -- the siren only starts from a clean state
    table.clear(steps)
    sound = true
    local n = if pattern > 0 then pattern else favourite
    pattern = n
    bar(c, 0)
    table.insert(steps, { wait = LONG_S, go = function(now: string) switch(now, false) end })
    table.insert(steps, { wait = LONG_S, go = function(now: string)
        mute(now, false)
        switch(now, true)
    end })
    table.insert(steps, { wait = LONG_S, go = function(now: string) flash(now, n) end })
    settled("lights.siren")
    check = CHECK_S * 2
end

function Lights.start()
    Events.on("key.lights", toggle_lights)
    Events.on("key.light_pattern", next_pattern)
    Events.on("key.siren", toggle_siren)
    Events.on("duty.changed", function(e: any)
        if not e.on and car ~= nil and Native.exists(car) and pattern > 0 then
            off(car)
        end
    end)
end

function Lights.tick(dt: number)
    local c = car
    if c == nil then
        return
    elseif not Native.exists(c) then
        car, pattern, sound = nil, 0, false
        table.clear(steps)
        return
    end
    local step = steps[1]
    if step ~= nil then
        step.wait -= dt
        if step.wait <= 0 then
            table.remove(steps, 1)
            step.go(c)
        end
        return
    end
    if pattern > 0 and not sound then
        next_mute -= dt
        if next_mute <= 0 then
            next_mute = MUTE_S
            mute(c, true)
        end
    end
    if check > 0 then
        check -= dt
        if check <= 0 then
            local lit, loud = is_on(c)
            Log.info(string.format("lights: the car says lit %s, loud %s", tostring(lit), tostring(loud)))
        end
    end
end

function Lights.stop(reason: string)
    if reason ~= "shutdown" and car ~= nil and pattern > 0 and Native.exists(car) then
        off(car)
    end
end

return Lights
