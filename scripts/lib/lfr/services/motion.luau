--!strict
-- Build 1.0.2.1. Clip, prop and effect identifiers checked against ragetools/vi-data.
-- Only the crew play these clips. The casualty and the pilot keep their own tasks.
local Settings = require("lfr/core/settings")
local Log = require("lfr/core/log")
local Clips = require("lfr/world/clips")
local InHand = require("lfr/world/in_hand")
local Native = require("lfr/world/native")

local Motion = {}
type Point = { x: number, y: number, z: number }
type Clip = { dict: number, clip: number, name: string, seconds: number, prop: string? }
local function clip(dict: string, name: string, seconds: number, prop: string?): Clip
    return { dict = vise.joaat(dict), clip = vise.joaat(name), name = name, seconds = seconds, prop = prop }
end

local function model(name: string): string
    return "0x" .. string.upper(string.sub(vise.mm3_64(name), 3))
end

local NOZZLE = model("prop_am_ped_gardenhose_wand_anim_01a")
local CAMERA = model("prop_am_camera_digital_01a")
local KIT = model("prop_am_com_bag_firstaid_01a")
local KNEEL = "ambient@scenarios@kneel@inspect@ground@male_a@average@"
local STAND = "ambient@scenarios@stand@inspect@male_a@average@"
local TOW = "gameplay@interaction_prop@ambient@lever_tow_truck@default@stand@right_side@rh@mid"
local HOSE = "ambient@scenarios@stand@hose@driveway@male_a@average@idles@"
local kneel = clip(KNEEL .. "stand_enter", "enter_front_rf", 4.967)
local rise = clip(KNEEL .. "stand_exit", "exit_front", 3.633)
local pulse = clip(KNEEL .. "idles@idle_med", "idle_d", 3.8)
local revive = clip("gameplay@interaction_ped@revive@buddy", "revive", 3.5)
local inspect = clip(STAND .. "idles@idle_med", "idle_f", 4.367)
local prepare = clip("ambient@iteminteraction@medkit@male@combat", "combat_2h", 3.667, KIT)
local photo = clip("ambient@scenarios@stand@camera@takephoto@male_a@average@idles@idle_lo", "idle_a", 2.233, CAMERA)
local sweep = clip(HOSE .. "idle_lo", "idle_a", 7.233, NOZZLE)
local flank = clip(HOSE .. "idle_med", "idle_f", 4.967, NOZZLE)

-- Load a whole action before its first transition. A failed phase can be
-- skipped independently, e.g. the medics can revive without the kneel.
local actions: { [string]: { Clip } } = {
    check = { clip(STAND .. "base", "base", 4) },
    revive = { revive },
    stabilize = { kneel, pulse, rise, revive },
    dress = { inspect, prepare },
    assist = { prepare, inspect },
    reassess = { clip(STAND .. "idles@idle_med", "idle_d", 3.333) },
    examine = { photo, kneel, clip(KNEEL .. "idles@idle_lo", "idle_b", 6.7), rise },
    passenger = { photo, inspect },
    lift = { clip("gameplay@interaction_ped@carry@dead@pickup_body", "pickup_ped1", 4.333) },
    carry = { clip("gameplay@locomotion@male_generic@carry@heavy@standing@two_hands@walk", "move", 5.067) },
    unload = { clip("gameplay@interaction_ped@carry@dead@putdown_body", "putdown_ped1", 2.933) },
    connect = { kneel, clip(KNEEL .. "base", "base", 4), rise },
    hook = { clip(TOW, "rf_enter", 0.8), clip(TOW, "rf_base", 3.9) },
    spray = { sweep, flank },
    cover = { flank, sweep },
}
-- Pickup officers can come from either roster. The female inspection idle_d
-- lasts much longer than this handover. Its short base has its own duration.
local female_inspection: { Clip } = { clip("ambient@scenarios@stand@inspect@female_a@average@base", "base", 4) }
local refs: { [number]: number } = {}
type Session = {
    ped: string, model: string, role: string, aim: Point?, steps: { Clip }, held: { [number]: boolean },
    index: number, age: number, ready: number, turning: boolean, sent: number?, confirmed: boolean, again: boolean, poll: number,
    prop: InHand.Thing?, attached: boolean, regripped: boolean?, fx: number?, stream: number?, tried: boolean, missing: number?, loose: number?,
}
export type Group = { Session }

local function available(ped: string): boolean
    return Native.exists(ped) and not Native.is_dead(ped) and Native.vehicle(ped) == nil
end

-- VISE 1.2.2 sandbox_toys.cpp and its streaming and graphics notes (MIT).
-- One lease per nozzle. A loaded, borrowed asset must never be unloaded by us.
local ASSET, WATER = vise.joaat("ent_core"), vise.joaat("ent_anm_tool_hose_driveway")
local users, requested = 0, false

local function stop_water(s: Session)
    if s.fx ~= nil then
        Native.call("GRAPHICS::STOP_PARTICLE_FX_LOOPED", "i32->", s.fx)
        Native.call("GRAPHICS::REMOVE_PARTICLE_FX", "i32->", s.fx)
        s.fx = nil
    end
    if s.stream ~= nil then
        s.stream = nil
        users -= 1
        if users == 0 and requested then
            Native.call("STREAMING::REMOVE_NAMED_PTFX_ASSET", "u32->", ASSET)
            requested = false
        end
    end
end

local function water(s: Session, nozzle: string)
    if s.tried then return end
    local handle = s.fx
    if handle ~= nil then
        local ok, live = Native.call("GRAPHICS::DOES_PARTICLE_FX_LOOPED_EXIST", "i32->b", handle)
        if ok and live == true then
            Log.info("services: " .. s.role .. " water effect confirmed")
            s.tried = true
        elseif s.age - (s.stream or 0) >= 1.5 then
            Log.info("services: " .. s.role .. " water effect not confirmed")
            s.tried = true
            stop_water(s)
        end
        return
    end
    local ok, loaded = Native.call("STREAMING::HAS_NAMED_PTFX_ASSET_LOADED", "u32->b", ASSET)
    if s.stream == nil then
        if not ok then s.tried = true return end
        if loaded ~= true and users == 0 then
            requested = Native.call("STREAMING::REQUEST_NAMED_PTFX_ASSET", "u32->", ASSET)
            if not requested then s.tried = true return end
        end
        users += 1
        s.stream = s.age
    end
    if not ok or loaded ~= true then
        if s.age - (s.stream or 0) >= 1.5 then
            Log.info("services: water effect asset timeout")
            s.tried = true
            stop_water(s)
        end
        return
    end
    if Native.call("GRAPHICS::USE_PARTICLE_FX_ASSET", "u32->", ASSET) then
        local started, h = Native.call("GRAPHICS::_START_PTFX_LOOPED_ON_ENTITY", "u32,h,v3,v3,f32,b,b,b,b,i32->i32",
            WATER, nozzle, 0, 0, 0, 0, 0, 0, 1, false, false, false, false, 0)
        if started and type(h) == "number" and h > 0 then
            s.fx, s.stream = h, s.age
            return
        end
    end
    Log.info("services: water effect refused")
    s.tried = true
    stop_water(s)
end

local function stow(s: Session)
    stop_water(s)
    if s.prop ~= nil then InHand.stop(s.prop) end
    s.prop, s.attached, s.tried, s.regripped, s.loose = nil, false, false, nil, nil
end

-- Keep equipment only while its own actor still holds it. Never emit from
-- the temporary spawn point or a prop the engine has dropped on the floor.
local function equipment(s: Session, dt: number, check: boolean)
    local prop = s.prop
    if prop == nil then return end
    if not prop.over then InHand.tick(prop, dt) end
    if not prop.over then return end
    local h = prop.made
    if h == nil then
        Log.info("services: " .. s.role .. " prop missing")
        stow(s)
        return
    end
    if check or not s.attached then
        if not Native.exists(h) or Native.model(h) ~= prop.model then
            stow(s)
            return
        end
        local ok, held = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", h, s.ped)
        if not ok or held ~= true then
            local since = s.loose or s.age
            s.loose = since
            if prop.model == NOZZLE and (s.fx ~= nil or s.stream ~= nil) then
                stop_water(s)
                s.tried = false
            end
            if ok and held == false and s.attached and not s.regripped and InHand.regrip(prop) then
                s.regripped, s.attached, s.loose = true, false, s.age
                Log.info("services: " .. s.role .. " prop regrip requested")
                return
            end
            if (s.attached and s.age - since >= 0.48) or (not s.attached and s.age - since > 1.25) then
                Log.info(string.format("services: %s prop attachment lost after %.2fs, read %s", s.role, s.age - since, tostring(ok)))
                stow(s)
            end
            return
        end
        if not s.attached then Log.info("services: " .. s.role .. " prop attached") end
        s.attached, s.loose = true, nil
    end
    if prop.model == NOZZLE and s.loose == nil then water(s, h) end
end

-- The same two-arm filter as stop/cuffing, after Florinida FR by ItsMK1
-- (GPL-3.0). Preserve walking for the carriers. The tow operator uses
-- the full-body loop flag from world/clips, without an arm filter.
local LOOP_S = 45
local function loop(ped: string, c: Clip, arms: boolean): boolean
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, c.dict)
    buffer.writeu32(b, 0x0C, c.clip)
    buffer.writef32(b, 0x14, 1)
    buffer.writef32(b, 0x18, 1)
    if arms then
        buffer.writeu32(b, 0x1C, 0x16F1D420) -- botharms_filter
        buffer.writeu32(b, 0x40, 1)
    end
    buffer.writef32(b, 0x20, 0.25)
    buffer.writef32(b, 0x24, 0.25)
    buffer.writei32(b, 0x28, LOOP_S * 1000)
    buffer.writeu32(b, 0x38, if arms then 49 else 1) -- loop, plus upper body and secondary for carriers
    buffer.writef32(b, 0x50, -1)
    return (Native.call("TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,sbuf->", ped, b))
end

-- Turn by the short arc, slowing down while supporting a casualty.
-- A request is not alignment. Wait for a later reading before reaching.
function Motion.turn(ped: string, dx: number, dy: number, dt: number, carrying: boolean): boolean
    if dx * dx + dy * dy < 0.0001 then return true end
    local ok, x, y = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if not ok or type(x) ~= "number" or type(y) ~= "number" or x * x + y * y < 0.5 then return false end
    local angle = math.atan2(x * dy - y * dx, x * dx + y * dy)
    if math.abs(angle) <= 0.055 then return true end
    if dt <= 0 then return false end
    local limit = if carrying then math.min(0.12, dt * 1.5) else math.min(0.34, dt * 4)
    local turn = math.clamp(angle, -limit, limit)
    local co, si = math.cos(turn), math.sin(turn)
    Clips.face(ped, co * x - si * y, si * x + co * y)
    return false
end

local function alignment(s: Session): string
    local a = s.aim
    if a == nil then return "" end
    local x, y = Native.position(s.ped)
    if x == nil or y == nil then return "" end
    local dx, dy = a.x - x, a.y - y
    local d = math.sqrt(dx * dx + dy * dy)
    local ok, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", s.ped)
    if d < 0.01 or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return string.format(" at %.2fm", d)
    end
    local deg = math.deg(math.atan2(math.abs(fx * dy - fy * dx), fx * dx + fy * dy))
    return string.format(" at %.2fm, %.0f degrees off", d, deg)
end

function Motion.active(group: Group, ped: string, playing: string?): boolean
    for _, s in group do
        if s.ped == ped then return playing == nil or (s.confirmed and s.steps[s.index].name == playing) end
    end
    return false
end

-- Cargo moves only on confirmed poses. Elapsed time is measured from
-- issuing this play request, including the time spent blending into it.
function Motion.elapsed(group: Group, ped: string, name: string): number?
    for _, s in group do
        local sent = s.sent
        if s.ped == ped and s.confirmed and s.missing == nil and sent ~= nil and s.steps[s.index].name == name then
            return s.age - sent
        end
    end
    return nil
end

function Motion.start(group: Group, ped: string, role: string, delay: number, aim: Point?): boolean
    local action = actions[role]
    if action == nil or not Settings.get("service_animation") or not available(ped) or Motion.active(group, ped) then
        return false
    end
    local id = Native.model(ped)
    if id == nil then return false end
    if role == "reassess" or role == "check" then
        local read, male = Native.call("PED::IS_PED_MALE", "h->b", ped)
        if read and male == false then action = female_inspection end
    end
    local held: { [number]: boolean } = {}
    local steps: { Clip } = {}
    for _, c in action do
        local dict = c.dict
        if held[dict] == nil then
            held[dict] = refs[dict] ~= nil or Clips.ask(dict)
            if held[dict] then refs[dict] = (refs[dict] or 0) + 1 end
        end
        if held[dict] then
            table.insert(steps, c)
        else
            Log.info("services: animation unavailable " .. role .. " " .. c.name)
        end
    end
    if #steps == 0 then return false end
    -- Carry aligns both workers before issuing their paired clips.
    local turning = aim ~= nil and role ~= "lift" and role ~= "unload"
    if aim ~= nil then
        local ms = if role == "spray" or role == "cover" then 9000 else 650
        Native.call("TASK::TASK_STAND_STILL", "h,i32->", ped, ms)
    end
    table.insert(group, { ped = ped, model = id, role = role, aim = aim, steps = steps, held = held, index = 1,
        age = 0, ready = delay, turning = turning, sent = nil, confirmed = false, again = false, poll = 0,
        prop = nil, attached = false, fx = nil, stream = nil, tried = false })
    return true
end

local function finish_clip(s: Session)
    if s.sent ~= nil and Native.exists(s.ped) and Native.model(s.ped) == s.model then
        local c = s.steps[s.index]
        Clips.stop(s.ped, c.dict, c.clip)
    end
    s.sent, s.confirmed, s.missing, s.loose = nil, false, nil, nil
end

local function release(s: Session)
    finish_clip(s)
    stow(s)
    for dict, held in s.held do
        if not held then continue end
        if refs[dict] == 1 then
            refs[dict] = nil
            Clips.drop(dict)
        else
            refs[dict] -= 1
        end
    end
end

-- A displaced firefighter can leave the line without taking the other
-- firefighter's equipment or stopping the other stream.
function Motion.cancel(group: Group, ped: string)
    for i, s in group do
        if s.ped == ped then
            release(s)
            table.remove(group, i)
            return
        end
    end
end

-- Alternate the passes with the hose. The lever stroke loops in the
-- original task so the operator need not take hold again every cycle.
local function following(s: Session, completed: boolean): boolean
    local index = s.index + 1
    if index > #s.steps and completed and (s.role == "spray" or s.role == "cover") then
        index = 1
    end
    if index > #s.steps then return false end
    finish_clip(s)
    if not completed or s.steps[index].prop ~= s.steps[s.index].prop then stow(s) end
    s.index, s.ready, s.again = index, s.age, false
    return true
end

local function advance(s: Session, dt: number): boolean
    s.age += dt
    local ped = s.ped
    if not Settings.get("service_animation") or not available(ped) or Native.model(ped) ~= s.model then return false end
    local c, sent = s.steps[s.index], s.sent
    local repeats = s.role == "carry" or (s.role == "hook" and c.name == "rf_base")
    if sent == nil then
        local aim = s.aim
        if s.turning and aim ~= nil then
            local x, y = Native.position(ped)
            if x ~= nil and y ~= nil and Motion.turn(ped, aim.x - x, aim.y - y, dt, false) then
                s.turning = false
            elseif s.age < (if s.role == "reassess" then 2.8 else 1.5) then
                -- The transport officer is checked at Custody's slower cadence.
                return true
            else
                Log.info("services: animation " .. s.role .. " turn not confirmed" .. alignment(s))
                return false
            end
        end
        if s.age < s.ready then return true end
        if not Clips.here(c.dict) then
            if s.age - s.ready < 1.4 then return true end
            Log.info("services: animation load timeout " .. s.role .. " " .. c.name)
            return following(s, false)
        end
        local ok = if repeats then loop(ped, c, s.role == "carry") else Clips.play(ped, c.dict, c.clip, c.seconds, nil)
        if not ok then
            Log.info("services: animation refused " .. s.role .. " " .. c.name)
            return following(s, false)
        end
        s.sent, s.poll = s.age, s.age + 0.14
        return true
    end
    local elapsed = s.age - sent
    if elapsed >= (if repeats then LOOP_S else c.seconds - 0.12) then
        return following(s, s.confirmed)
    end
    local check = s.age >= s.poll
    if check then
        s.poll = s.age + 0.16
        if Clips.plays(ped, c.dict, c.clip) then
            s.missing = nil
            if not s.confirmed then
                s.confirmed = true
                Log.info(string.format("services: animation %s %s playing after %.2fs%s", s.role, c.name, s.age, alignment(s)))
                if c.prop ~= nil and s.prop == nil then s.prop = InHand.new(c.prop, ped, nil, false) end
            end
        elseif s.confirmed or elapsed >= 0.52 then
            if s.confirmed and (s.role == "lift" or s.role == "carry" or s.role == "unload") then
                local since = s.missing or s.age
                s.missing = since
                if s.age - since < 0.42 then return true end
            end
            -- A fresh walking order can also displace the carry overlay
            -- after it started. Allow one recovery, within Carry's deadline.
            if (not s.confirmed or s.role == "carry") and not s.again then
                finish_clip(s)
                stow(s)
                s.ready, s.again = s.age + 0.08, true
                return true
            end
            Log.info(string.format("services: animation %s %s absent after %.2fs", s.role, c.name, elapsed))
            return following(s, false)
        end
    end
    if s.confirmed then equipment(s, dt, check) end
    return true
end

function Motion.tick(group: Group, dt: number)
    for i = #group, 1, -1 do
        local s = group[i]
        if not advance(s, dt) then
            release(s)
            table.remove(group, i)
        end
    end
end

function Motion.stop(group: Group)
    for _, s in group do release(s) end
    table.clear(group)
end

return Motion
