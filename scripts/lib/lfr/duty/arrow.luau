--!strict
-- The yellow arrow on the light bar: lamps that light up one after the other towards the side of your blinker. The game's
-- bars have no such lamps, so these are drawn: a glow on the car from the game's own lights, and the lamps themselves on
-- the screen while you look at the back of the car.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")

local Arrow = { name = "arrow", start = nil :: any, tick = nil :: any, stop = nil :: any }

local SETTINGS = { "auto", "left", "right", "split", "off" }
local LEFT, RIGHT = 0xE91D4563, 0xF9C8D7FC -- the game's light groups of the two indicators
local LATCH_S = 1.2 -- a blinker is dark half of the time
local READ_S = 0.1

local LAMPS = 8
local HOLD = 3 -- steps with all lamps on, then as many dark
local STEP_S = 0.09
local WIDTH_M = 1.05 -- of the row of lamps
local BACK_M = 0.3 -- behind the middle of the car
local ABOVE_M = 0.03 -- over the highest point of the model
local SEEN_M = 45
local LAMP_M = 0.17 -- with its glow

local setting = "auto"
local clock, next_read = 0.0, 0.0
local left_until, right_until = -1.0, -1.0
local top: { [string]: number } = {} -- model -> height of its roof
local low, high = buffer.create(16), buffer.create(16)
local sx, sy = buffer.create(16), buffer.create(16)
local dots: { number } = {} -- x, y (0 to 1), size (part of the screen's height) for each lamp

function Arrow.setting(): string
    return setting
end

-- Which lamps are on: 1 is the left one, seen from behind.
function Arrow.lit(way: string, step: number): { number }
    local list: { number } = {}
    local half = LAMPS // 2
    local fill = if way == "split" then half else LAMPS
    local n = step % (fill + HOLD * 2)
    local count = if n >= fill + HOLD then 0 else math.min(n + 1, fill)
    for i = 1, count do
        if way == "right" then
            table.insert(list, i)
        elseif way == "left" then
            table.insert(list, LAMPS + 1 - i)
        else
            table.insert(list, half + 1 - i)
            table.insert(list, half + i)
        end
    end
    return list
end

local function group_on(car: string, group: number, name: string): boolean
    local _, state = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", car, group)
    local _, flag = Native.call("VEHICLE::_GET_LIGHTS_FLAG", "h,u32->b", car, group)
    if state == true or flag == true then
        Log.once("arrow." .. name, string.format("arrow: %s blinker read, state %s, flag %s", name, tostring(state), tostring(flag)))
        return true
    end
    return false
end

local function way_of(car: string, dt: number): string?
    if setting ~= "auto" then
        return if setting == "off" then nil else setting
    end
    next_read -= dt
    if next_read <= 0 then
        next_read = READ_S
        if group_on(car, LEFT, "left") then
            left_until = clock + LATCH_S
        end
        if group_on(car, RIGHT, "right") then
            right_until = clock + LATCH_S
        end
    end
    local l, r = clock < left_until, clock < right_until
    return if l and r then "split" elseif l then "left" elseif r then "right" else nil
end

local function roof(car: string): number
    local model = Native.model(car) or ""
    local h = top[model]
    if h == nil then
        h = 1.5
        if Native.call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", "0x" .. string.sub(model, 3), low, high) then
            local z = buffer.readf32(high, 8)
            if z == z and z > 0.4 and z < 3 then
                h = z
            end
        end
        top[model] = h
        Log.info(string.format("arrow: %s is %.2f m high", model, h))
    end
    return h
end

local function world(car: string, x: number, y: number, z: number): (number?, number?, number?)
    local ok, wx, wy, wz = Native.call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", car, x, y, z)
    if ok and type(wx) == "number" then
        return wx, wy, wz
    end
    return nil, nil, nil
end

-- How far the camera is behind the car; nil when it looks at the front or from far away.
local function camera_behind(car: string): number?
    local ok, cx, cy, cz = Native.call("CAMERA::GET_FINAL_RENDERED_CAM_COORD", "->v3")
    local x, y, z = Native.position(car)
    local ok_f, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", car)
    if not ok or not ok_f or type(cx) ~= "number" or type(fx) ~= "number" or x == nil or y == nil or z == nil then
        return nil
    end
    local dx, dy, dz = cx - x, cy - y, cz - z
    local m = math.sqrt(dx * dx + dy * dy + dz * dz)
    return if m < SEEN_M and dx * fx + dy * fy < -0.5 and dz > 0 then m else nil
end

local function draw(car: string, way: string)
    local lit = Arrow.lit(way, math.floor(clock / STEP_S))
    if #lit == 0 then
        return
    end
    local z = roof(car) + ABOVE_M
    local m = camera_behind(car)
    local middle = 0.0
    for _, lamp in lit do
        local x = ((lamp - 0.5) / LAMPS - 0.5) * WIDTH_M
        middle += x
        if m ~= nil then
            local wx, wy, wz = world(car, x, -BACK_M, z)
            if wx ~= nil then
                local ok, on = Native.call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", wx, wy, wz, sx, sy)
                if ok and on == true then
                    table.insert(dots, buffer.readf32(sx, 0))
                    table.insert(dots, buffer.readf32(sy, 0))
                    table.insert(dots, math.clamp(LAMP_M / math.max(m, 1), 0.004, 0.08))
                end
            end
        end
    end
    local wx, wy, wz = world(car, middle / #lit, -BACK_M - 0.25, z + 0.1)
    if wx ~= nil then
        Native.call("GRAPHICS::DRAW_LIGHT_WITH_RANGE", "v3,i32,i32,i32,f32,f32->", wx, wy, wz, 255, 140, 0, 4, 2 + #lit * 0.5)
    end
end

-- Drawing code must not call the game, so the tick works out the places and this only paints them. VISE takes such a
-- handler only while the script loads, not later in a tick.
vise.ui.on_hud(function()
    local w, h = vise.ui.viewport_size()
    for i = 1, #dots - 2, 3 do
        local size = dots[i + 2] * h
        vise.ui.draw_image("lfr/icons/lamp.png", dots[i] * w - size / 2, dots[i + 1] * h - size / 2, size, size, 1, 1, 1, 1)
    end
end)

function Arrow.start()
    local saved = Store.get("arrow_way")
    if type(saved) == "string" and table.find(SETTINGS, saved) ~= nil then
        setting = saved
    end
    Events.on("arrow.next", function()
        setting = SETTINGS[(table.find(SETTINGS, setting) or 0) % #SETTINGS + 1]
        Store.set("arrow_way", setting)
        Events.emit("arrow.changed")
    end)
end

function Arrow.tick(dt: number)
    table.clear(dots)
    clock += dt
    local me = State.now.player.ped
    if me == nil or not State.now.duty.on or not State.now.player.visible then
        return
    end
    -- the car you sit in; an arrow that was set by hand stays on when you get out
    local sitting = Native.vehicle(me)
    local car = sitting or (if setting ~= "auto" then State.now.kit.car else nil)
    if car == nil or not Native.exists(car) or (car ~= State.now.kit.car and not Parts.is_emergency(car)) then
        return
    end
    local way = way_of(car, dt)
    if way ~= nil then
        draw(car, way)
    end
end

return Arrow
