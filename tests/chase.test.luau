--!nonstrict
-- Drivers who run or resist, from the first moment to the booking, with a stand-in for the game: a suspect who flees as ordered.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")
local Places = require("lfr/duty/places")
local GameUI = require("game_ui")
local Checks = require("lfr/stop/checks")
local Chase = require("lfr/stop/chase")
local Cuffing = require("lfr/stop/cuffing")
local Hands = require("lfr/stop/hands")
local Yield = require("lfr/stop/yield")
local Stop = require("lfr/stop/stop")
local Driving = require("lfr/stop/driving")

local ME, MINE, CAR, DRIVER, HELP = T.handle(1), T.handle(2), T.handle(3), T.handle(4), T.handle(5)
local things, calls, refuse, told, spoken, stages, bookings, blips = {}, {}, {}, {}, {}, {}, {}, {}
local list, prompt, sight = nil, nil, true

local function leave(h)
    local o = things[h]
    local car = things[o.seat]
    if car == nil then return end
    if car.driver == h then car.driver = nil end
    for i, who in car.riders do if who == h then car.riders[i] = nil end end
    o.seat, o.x, o.y = nil, car.x - 2, car.y
end
local function sit(h, car, seat)
    leave(h)
    things[h].seat, things[h].flees = car, nil
    if seat == -1 then things[car].driver = h else things[car].riders[seat] = h end
end
Native.in_seat = function(h, seat) return if seat == -1 then things[h].driver else things[h].riders[seat] end
Native.delete = function(h) things[h] = nil end
Native.exists = function(h) return things[h] ~= nil end
Native.is_dead = function(h) return things[h].dead == true end
Native.model = function(h) return things[h] and things[h].model end
Native.driver = function(h) return things[h] and things[h].driver end
Native.vehicle = function(h) return things[h] and things[h].seat end
Native.position = function(h)
    local o = things[h]
    if o == nil then return nil, nil, nil end
    if o.seat then o = things[o.seat] end
    return o.x, o.y, 0
end
Native.let_go = function(h) things[h].mission = false end
Nearby.vehicles = function() return { CAR } end
Native.call = function(name, _, ...)
    local a = { ... }
    table.insert(calls, name)
    if refuse[name] then return false end
    local o = things[a[1]]
    if name == "ENTITY::GET_ENTITY_FORWARD_VECTOR" then return true, 0, 1, 0
    elseif name == "MISC::GET_HEADING_FROM_VECTOR_2D" then return true, 0
    elseif name == "ENTITY::GET_ENTITY_SPEED" then return true, if o.seat then things[o.seat].v else o.v
    elseif name == "ENTITY::IS_ENTITY_A_MISSION_ENTITY" then return true, o.mission == true
    elseif name == "PED::_IS_PED_A_COP" or name == "VEHICLE::IS_THIS_MODEL_A_BICYCLE" or name == "VEHICLE::IS_THIS_MODEL_A_BIKE"
        or name == "WEAPON::IS_PED_ARMED" or name == "STREAMING::DOES_ANIM_DICT_EXIST" then return true, false
    elseif name == "VEHICLE::_GET_CURRENT_MOD_ITEM_IN_SLOT_ON_VEHICLE" then return true, 0
    elseif name == "PAD::GET_CONTROL_NORMAL" then return true, 0
    elseif name == "ENTITY::SET_ENTITY_AS_MISSION_ENTITY" then o.mission = true
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then return true, sight
    elseif name == "VEHICLE::IS_VEHICLE_DRIVEABLE" then return true, not o.wreck
    elseif name == "VEHICLE::GET_VEHICLE_ENGINE_HEALTH" then return true, 1
    elseif name == "VEHICLE::GET_VEHICLE_ESTIMATED_MAX_SPEED" then return true, 40
    elseif name == "VEHICLE::SET_VEHICLE_HANDBRAKE" then o.brake = a[2]
    elseif name == "VEHICLE::SET_VEHICLE_ENGINE_ON" then o.engine = a[2]
    elseif name == "VEHICLE::BRING_VEHICLE_TO_HALT" then if not o.rolls then o.halt = true end
    elseif name == "VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT" then o.halt = nil
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" or name == "PATH::IS_POINT_ON_ROAD" then return true, true
    elseif name == "MISC::IS_POSITION_OCCUPIED" then return true, false
    elseif name == "PATH::GET_POSITION_BY_SIDE_OF_ROAD" then
        buffer.writef32(a[5], 0, 3.5); buffer.writef32(a[5], 4, a[2])
        return true, true
    elseif name == "TASK::TASK_VEHICLE_DRIVE_TO_COORD" then things[a[2]].goal, things[a[2]].curb = a[4], a[3]
    elseif name == "TASK::TASK_VEHICLE_DRIVE_WANDER" then things[a[2]].goal, things[a[2]].top = nil, 12
    elseif name == "TASK::TASK_VEHICLE_MISSION" or name == "TASK::TASK_VEHICLE_MISSION_PED_TARGET" then
        T.equal(a[4], 8); T.equal(a[3], if name == "TASK::TASK_VEHICLE_MISSION" then MINE else ME)
        if not o.waits then things[a[2]].goal, things[a[2]].top = nil, a[5] end
    elseif name == "TASK::TASK_VEHICLE_TEMP_ACTION" then o.waits = true; things[a[2]].goal, things[a[2]].top = nil, 0
    elseif name == "TASK::TASK_FLEE_PED" then o.flees = true
    elseif name == "TASK::CLEAR_PED_TASKS" then o.flees, o.waits = nil, nil
    elseif name == "TASK::TASK_STAND_STILL" then o.flees = nil
    elseif name == "TASK::TASK_LEAVE_ANY_VEHICLE" or name == "PED::_WARP_PED_OUT_OF_VEHICLE" then
        if o.seat and not things[o.seat].locked then leave(a[1]) end
    elseif name == "TASK::TASK_ENTER_VEHICLE" then sit(a[1], a[2], a[4])
    elseif name == "PED::SET_PED_INTO_VEHICLE" then sit(a[1], a[2], a[3])
    elseif name == "VEHICLE::IS_VEHICLE_SEAT_FREE" then return true, a[2] < 3 and o.riders[a[2]] == nil
    elseif name == "TASK::TASK_GO_TO_ENTITY" then o.flees = nil; o.x, o.y = things[a[2]].x + 1, things[a[2]].y
    elseif name == "TASK::TASK_GO_STRAIGHT_TO_COORD" then -- the place is in the first two of its blocks of eight bytes
        local function half(high) return string.unpack("<f", string.pack("<I4", tonumber(string.sub(a[2], if high then 3 else 11, if high then 10 else 18), 16))) end
        o.x, o.y = half(false), half(true)
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS" then return true, a[2] - o.x, a[3] - o.y, 0
    elseif name == "ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS" then return true, o.x + a[2], o.y + a[3], 0
    elseif name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, -1
    elseif name == "VEHICLE::_DOES_VEHICLE_HAVE_DOOR" then return true, true
    elseif name == "PED::SET_ENABLE_HANDCUFFS" then o.cuffs = a[2]
    elseif name == "PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS" then o.blocked = a[2] end
    return true, nil
end
GameUI.menu = function(rows, opts) list = { rows = rows, opts = opts } return true end
GameUI.close_menu = function() list = nil end
GameUI.prompt_on = function(_, text, _, press)
    local p = { gone = false, press = press, text = text }
    p.exists = function() return not p.gone end
    p.remove = function() p.gone = true end
    prompt = p
    return p
end
GameUI.prompt_at = function(_, _, _, text, press) return GameUI.prompt_on(nil, text, nil, press) end
GameUI.blip = function() table.insert(blips, true) return #blips end
GameUI.remove_blip = function(id) blips[id] = false return true end
Events.on("notice", function(e) table.insert(told, e.id) end)
local speakers = {}
Events.on("speech", function(e)
    table.insert(spoken, e.body)
    if string.find(e.body, "Driver: ", 1, true) then table.insert(speakers, e.binding or false) end
end)
Events.on("stop.stage", function(e) table.insert(stages, e or "none") end)
local over = nil -- how the last chase ended
Events.on("chase.over", function(how) over = how end)
Events.on("stop.booked", function(e) table.insert(bookings, e.charges) end)
local new_checks, drawn = Checks.new, 0
Checks.random = function() drawn += 1; return if drawn == 1 then 0 else 0.999 end -- sober, with nothing to hide
Checks.new = function(personality, profile) drawn = 0; return new_checks(personality, profile) end

local follow = true -- you stay behind them
local function run(s)
    for i = 1, math.ceil(s / 0.1) do
        if i % 10 == 0 then T.wait(0) end
        State.now.clock += 0.1
        for h, o in things do
            if o.riders and h ~= MINE then
                local want = if o.brake or o.halt or o.engine == false or o.wreck or o.driver == nil then 0
                    elseif o.goal then math.clamp(o.goal - o.y, 0, 8) else o.top
                o.v = if want > o.v then math.min(want, o.v + 0.5) else math.max(want, o.v - 0.9)
                if o.stuck then o.v = 0 end
                if o.goal and o.curb and o.v > 0 then
                    local travel = math.min(1, 0.1 * o.v / math.max(0.1, o.goal - o.y))
                    o.x += (o.curb - o.x) * travel
                end
                o.y += o.v * 0.1
            elseif o.riders == nil and o.seat == nil and h ~= ME then
                o.v = if o.flees then 4 else 0
                o.y += o.v * 0.1
            end
        end
        if follow and things[ME].seat == MINE and things[CAR] then things[MINE].y = things[CAR].y - 15 end
        Stop.tick(0.1)
    end
end
local TEST_ODDS = Chase.odds
Chase.odds = 1
-- What they are up to. The draws come in the order lfr/pursuit/intent makes them.
local MOMENTS = { flee = { 0, 0.39, 0.73, 0.89, 0.97 }, resist = { 0, 0, 0, 0.45, 0.85 } }
local function plan(kind, moment, o)
    o = o or {}
    local d = { if kind == "flee" then 0 else 0.06, MOMENTS[kind][moment] + 0.01 }
    for _ = 1, 5 do table.insert(d, if o.signs then 0 else 0.99) end
    for _ = 1, 5 do table.insert(d, if o.calm then 0 else 0.99) end
    table.insert(d, 0) -- after 4 s
    table.insert(d, 0) -- shortest configured vehicle and foot bands
    table.insert(d, 0); table.insert(d, 0); table.insert(d, 0.99)
    table.insert(d, if o.bail then 0 else 0.99); table.insert(d, 0.99)
    local i = 0
    Chase.random = function() i += 1; return d[i] or 0.5 end
end
-- 5.5 % of the hostile ones flee and as many resist: a roll of 0 flees, one of 0.06 resists.
local new_chase = Chase.new
Chase.new = function(taken, person, checks)
    person.personality, person.license = "lfr.personality.hostile", "license.valid"
    return new_chase(taken, person, checks)
end
local function world()
    Stop.stop("reload")
    State.now.duty.on, State.now.backup.officers = true, {}
    for _, x in { things, calls, refuse, told, spoken, stages, bookings, blips } do table.clear(x) end
    list, prompt, sight, follow = nil, nil, true, true
    things[ME] = { model = "0xA", v = 0 }
    things[MINE] = { x = 0, y = 0, v = 10, model = "0xC", riders = {} }
    things[DRIVER] = { model = "0xD", v = 0 }
    things[CAR] = { x = 0, y = 15, v = 10, top = 10, model = "0xE", riders = {} }
    sit(ME, MINE, -1); sit(DRIVER, CAR, -1)
    State.now.player.ped, State.now.player.visible = ME, true
    State.now.kit.car, State.now.lights.flashing = MINE, true
end
local function key() Events.emit("key.stop") end
local function near(h) -- on foot, next to somebody
    leave(ME)
    local x, y = Native.position(h)
    things[ME].x, things[ME].y, things[MINE].v = x + 1, y, 0
end
local function parked() world(); key(); run(9); T.equal(stages[#stages], "parked") end
local function pick(text)
    for i, row in list.rows do
        if string.find(row.text, text, 1, true) then
            local opts = list.opts
            list = nil
            opts.on_select(i, row.text)
            run(0.6)
            return
        end
    end
    T.fail("no row " .. text)
end
local function has(id) return table.find(told, id) ~= nil end
local function clean()
    T.equal(State.now.stop.driver, nil); T.equal(State.now.stop.chase, nil)
    for _, h in { CAR, DRIVER } do if things[h] then T.equal(things[h].mission, false) end end
    T.truthy(prompt == nil or prompt.gone); T.equal(list, nil)
    for _, there in blips do T.equal(there, false) end
end
-- The arrest that was there before, up to the booking.
local function to_booking()
    for _ = 1, 40 do
        if things[DRIVER].seat == nil then break end
        run(0.5)
    end
    T.equal(things[DRIVER].seat, nil)
    near(DRIVER); run(3)
    if not things[DRIVER].cuffs then
        T.equal(prompt.gone, false); T.equal(prompt.text, "CUFF")
        prompt.press(); run(12)
    end
    T.equal(things[DRIVER].cuffs, true)
    local x, y = things[MINE].x, things[MINE].y
    local place = Places.list[1]
    things[MINE].x, things[MINE].y = 5000, 5000
    things[ME].x, things[ME].y, things[DRIVER].x, things[DRIVER].y = place.x, place.y, place.x + 1, place.y
    run(3)
    if prompt.text == "SEARCH" then prompt.press(); run(6) end
    T.equal(prompt.text, "BOOK"); prompt.press(); run(3)
    things[MINE].x, things[MINE].y = x, y
    T.equal(#bookings, 1); T.truthy(#bookings[1] >= 1)
    clean()
    return bookings[1]
end
Stop.start()

T.test("odds: raised, somebody runs who would not have, and only that draw changes", function()
    T.equal(TEST_ODDS, 6) -- 1 before this leaves the test build
    for _, odds in { 1, 6 } do
        Chase.odds = odds
        world(); local i = 0
        Chase.random = function() i += 1; return if i == 1 then 0.3 elseif i == 2 then 0.1 else 0.5 end -- 0.3 / 6 = 0.05: flees
        key(); run(12); T.equal(State.now.stop.chase, if odds == 1 then nil else "vehicle"); key(); key(); run(1)
    end
    Chase.odds = 1
end)

T.test("test page: the next driver runs from the lights, the one after that does as you say", function()
    Chase.sure = true
    world(); Chase.random = function() return 0.5 end
    key(); run(20); T.equal(State.now.stop.chase, "vehicle"); T.equal(Chase.sure, false); key(); key(); run(1)
    world(); key(); run(20); T.equal(State.now.stop.chase, nil); key(); key(); run(1)
end)

T.test("lights: they drive off, slow down in the end, and it ends in the arrest with fleeing as a charge", function()
    plan("flee", 1); world(); key(); run(6)
    T.truthy(has("chase.car")); T.equal(stages[#stages], "chase"); T.equal(State.now.stop.chase, "vehicle")
    run(5); T.truthy(things[CAR].v > 15); T.equal(things[CAR].brake, false)
    T.truthy(#spoken >= 2) -- the shout and the radio
    run(45)
    T.equal(State.now.stop.chase, "vehicle")
    T.truthy(things[CAR].v > 15)
    run(150)
    T.equal(over, "surrendered"); T.truthy(has("chase.caught")); T.equal(State.now.stop.chase, nil); T.equal(stages[#stages], "arrest")
    T.truthy(things[CAR].v < 1)
    T.truthy(table.find(to_booking(), "lfr.offense.fleeing"))
end)

T.test("a surrender without observed flight resumes the stop without inventing resistance", function()
    plan("flee", 1); world(); State.now.lights.flashing = false
    key(); run(206)
    T.truthy(has("chase.no_arrest")); T.equal(State.now.stop.chase, nil)
    T.equal(stages[#stages], "parked"); T.truthy(not has("arrest.begin"))
    near(DRIVER); run(1); T.equal(prompt.text, "TALK")
    key(); run(8); T.equal(#bookings, 0); clean()
    T.equal(things[CAR].halt, nil); T.truthy(things[CAR].v > 2)
end)

T.test("release retries a refused halt cancellation only on the car it stopped", function()
    T.wait(0)
    local cancel = "VEHICLE::STOP_BRINGING_VEHICLE_TO_HALT"
    world()
    local t = Driving.claim(CAR, DRIVER, "stop")
    Driving.halt(t); things[CAR].v = 0
    refuse[cancel] = true
    Driving.release(t)
    T.truthy(things[CAR].halt)
    refuse[cancel] = nil
    run(7)
    T.equal(things[CAR].halt, nil); T.truthy(things[CAR].v > 2)
    T.equal(things[CAR].mission, false)

    world()
    t = Driving.claim(CAR, DRIVER, "stop")
    Driving.halt(t)
    things[CAR].model = "0xF"
    Driving.release(t, true)
    T.equal(table.find(calls, cancel), nil)

    world()
    t = Driving.claim(CAR, DRIVER, "stop")
    refuse["VEHICLE::BRING_VEHICLE_TO_HALT"] = true
    Driving.halt(t)
    Driving.release(t, true)
    T.equal(table.find(calls, cancel), nil)
end)

T.test("a failed sight check keeps a nearby foot pursuit playable without adding an offense", function()
    plan("flee", 3); parked(); near(DRIVER); run(9)
    refuse["ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY"] = true
    prompt.press(); pick("Sobriety"); pick("step out"); run(6)
    T.equal(State.now.stop.chase, "foot")
    run(2); near(DRIVER); run(1)
    T.truthy(has("chase.no_arrest")); T.equal(stages[#stages], "parked")
    T.truthy(not has("arrest.begin")); T.truthy(not Hands.are_up(DRIVER))
    near(DRIVER); run(1); T.equal(prompt.text, "TALK")
    key(); run(20); clean()
end)

T.test("lights: being far away for long does not end the stop while they run", function()
    plan("flee", 1); world(); key(); run(6)
    follow = false; things[MINE].v = 0
    run(9); T.equal(State.now.stop.chase, "vehicle"); T.truthy(not has("stop.too_far"))
    sight = false; run(12) -- out of sight and far: gone
    T.equal(over, "lost"); T.truthy(has("chase.lost")); run(8); clean()
end)

T.test("approach: they drive off as you stand at the window, and the threat is you on foot", function()
    plan("flee", 2); parked(); run(8); T.equal(State.now.stop.chase, nil)
    table.clear(speakers)
    near(DRIVER); run(1); T.equal(prompt.text, "TALK"); prompt.press(); T.truthy(list)
    run(5)
    T.equal(State.now.stop.chase, "vehicle"); T.equal(list, nil); T.truthy(prompt.gone)
    T.truthy(table.find(calls, "TASK::TASK_VEHICLE_MISSION_PED_TARGET"))
    sit(ME, MINE, -1); run(190)
    T.truthy(has("chase.caught")); T.truthy(table.find(to_booking(), "lfr.offense.fleeing"))
    -- The greeting, flight and surrender must still refer to the same live contact.
    T.truthy(#speakers >= 3 and speakers[1])
    for _, binding in speakers do T.truthy(binding == speakers[1]) end
end)

T.test("bailing out: they leave the car, run, and are caught on foot by you or by the backup", function()
    for _, who in { ME, HELP } do
        plan("flee", 1, { bail = true }); world(); key(); run(6); T.equal(State.now.stop.chase, "vehicle")
        things[CAR].wreck = true; run(5)
        T.truthy(has("chase.bails")); T.equal(State.now.stop.chase, "foot"); T.equal(things[DRIVER].seat, nil)
        run(2); T.truthy(things[DRIVER].flees)
        if who == ME then near(DRIVER) else
            local x, y = Native.position(DRIVER)
            things[HELP] = { model = "0xF", v = 0, x = x, y = y + 1 }
            State.now.backup.officers = { HELP }
        end
        run(1); T.equal(over, "caught"); T.truthy(has("chase.held")); T.equal(stages[#stages], "arrest")
        T.truthy(things[DRIVER].flees == nil)
        State.now.backup.officers = {}
        to_booking()
    end
end)

T.test("bailing out: returning to the wheel resumes the vehicle pursuit", function()
    plan("flee", 1, { bail = true }); world(); key(); run(6)
    things[CAR].wreck = true; run(5)
    T.equal(State.now.stop.chase, "foot")
    things[CAR].wreck = false
    sit(DRIVER, CAR, -1)
    things[CAR].v = 28
    run(1)
    T.equal(State.now.stop.chase, "vehicle")
    T.truthy(has("chase.drives_again"))
    T.equal(things[CAR].brake, false)
    key(); key(); run(8)
    T.equal(over, "called_off")
    clean()
end)

T.test("parked: they drive off although they were told to wait, and are still running long after five seconds", function()
    plan("flee", 2); parked(); T.truthy(things[DRIVER].waits)
    near(DRIVER); run(5); T.equal(State.now.stop.chase, "vehicle")
    sit(ME, MINE, -1); run(5); T.truthy(things[CAR].v > 15)
    run(15); T.equal(State.now.stop.chase, "vehicle"); T.truthy(not has("chase.caught"))
end)

T.test("an order the game drops is given again before anybody leaves the car", function()
    plan("flee", 2); parked(); near(DRIVER); run(4.5)
    things[CAR].top = 0; run(1); T.equal(State.now.stop.chase, "vehicle")
    sit(ME, MINE, -1); run(6); T.truthy(things[CAR].v > 10); T.equal(things[DRIVER].seat, CAR)
end)

T.test("boxed in: nobody gives up right away, they leave the car, run, and give up tired", function()
    plan("flee", 1); world(); key(); run(3.5); things[CAR].stuck = true; run(42)
    T.equal(State.now.stop.chase, "vehicle")
    run(25)
    T.equal(State.now.stop.chase, "foot"); T.truthy(has("chase.bails")); T.truthy(not has("chase.caught"))
    run(30)
    T.truthy(has("chase.caught")); to_booking()
end)

T.test("a refused halt can still coast to a verified stop before custody", function()
    plan("flee", 1); world(); things[CAR].rolls = true; key(); run(245)
    T.truthy(has("chase.caught")); T.truthy(things[DRIVER].seat == nil)
    T.truthy(things[CAR].v < 1)
    to_booking()
end)

local function still_driving()
    plan("flee", 1); world()
    things[CAR].rolls = true
    refuse["TASK::TASK_VEHICLE_TEMP_ACTION"] = true
    key(); run(245)
    T.truthy(things[CAR].v > 15)
    T.equal(things[DRIVER].seat, CAR)
    T.equal(State.now.stop.chase, "vehicle")
    T.truthy(not has("chase.caught") and not has("arrest.begin"))
    T.equal(#bookings, 0)
end

T.test("pursuit: a car that ignores every order is never booked at speed even after the deadline", function()
    still_driving()
    things[CAR].stuck = true
    run(3)
    T.equal(over, "surrendered")
    T.truthy(has("chase.caught"))
    T.equal(things[CAR].v, 0)
    to_booking()
end)

T.test("pursuit: a driver still rolling out of sight is lost, not surrendered", function()
    still_driving()
    follow, sight = false, false
    run(15)
    T.equal(over, "lost")
    T.truthy(not has("chase.caught") and not has("arrest.begin"))
    clean()
end)

T.test("pursuit: a refused speed reading cannot prove a stop", function()
    still_driving()
    refuse["ENTITY::GET_ENTITY_SPEED"] = true
    run(8)
    T.equal(over, "lost")
    T.truthy(not has("chase.caught") and not has("arrest.begin"))
    clean()
end)

T.test("step out: they get out and run, tire, and stand with their hands up", function()
    plan("flee", 3); parked(); near(DRIVER); run(1); run(8)
    prompt.press(); pick("Sobriety"); pick("step out"); run(6)
    T.equal(State.now.stop.chase, "foot"); T.truthy(has("chase.foot"))
    run(26); T.truthy(has("chase.caught")); T.truthy(Hands.are_up(DRIVER))
    T.truthy(table.find(to_booking(), "lfr.offense.resist_nonviolent"))
end)

local function arrested()
    parked(); near(DRIVER); run(9); prompt.press()
    pick("reason"); if list then
        for i, row in list.rows do
            if string.find(row.text, "Reckless", 1, true) then pick("Reckless"); break end
        end
    end
    pick("Arrest"); pick("Reckless"); run(1)
    T.equal(things[DRIVER].seat, nil); T.equal(stages[#stages], "arrest")
end

T.test("cuffing: breaks free and runs, and the charges of the arrest stay", function()
    plan("flee", 4); arrested(); run(8)
    near(DRIVER); run(3); T.equal(prompt.text, "CUFF"); prompt.press(); run(5)
    T.equal(State.now.stop.chase, "foot"); T.truthy(not has("chase.held")) -- not at once, though you stood next to them
    run(2); near(DRIVER); run(1); T.truthy(has("chase.held"))
    local charges = to_booking()
    T.truthy(table.find(charges, "lfr.offense.reckless_driving")); T.truthy(table.find(charges, "lfr.offense.resist_nonviolent"))
end)

T.test("returning to custody with no new finding keeps only the original charge", function()
    plan("flee", 4); arrested(); run(8)
    near(DRIVER); run(3); prompt.press()
    refuse["ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY"] = true
    run(7); near(DRIVER); run(1)
    T.truthy(has("chase.held")); T.equal(stages[#stages], "arrest")
    local charges = to_booking()
    T.equal(#charges, 1); T.equal(charges[1], "lfr.offense.reckless_driving")
end)

T.test("cuffing: whoever breaks off in the middle of it is not cuffed, and can be cuffed again", function()
    local new, start, tick, stop = Cuffing.new, Cuffing.start, Cuffing.tick, Cuffing.stop
    local stopped, time = 0, 0
    Cuffing.new = function() return {} end
    Cuffing.start = function() time = 0; return true end
    Cuffing.tick = function(_, _, dt) time += dt; return time > 7 end
    Cuffing.stop = function() stopped += 1 end
    for _, kind in { "flee", "resist" } do
        stopped = 0
        plan(kind, 4); arrested(); run(8); near(DRIVER); run(3); prompt.press(); run(5)
        T.equal(stopped, 1); T.truthy(not things[DRIVER].cuffs)
        if kind == "flee" then T.equal(State.now.stop.chase, "foot"); run(2); near(DRIVER) else T.truthy(has("chase.resists")) end
        run(8); T.truthy(not things[DRIVER].cuffs); T.equal(prompt.text, "CUFF")
        T.truthy(table.find(to_booking(), "lfr.offense.resist_nonviolent"))
    end
    Cuffing.new, Cuffing.start, Cuffing.tick, Cuffing.stop = new, start, tick, stop
end)

T.test("transport: a prisoner who runs with the cuffs on follows again once caught", function()
    plan("flee", 5); arrested(); run(8)
    near(DRIVER); run(3); prompt.press(); run(5)
    for _ = 1, 20 do if State.now.stop.chase then break end run(0.5) end
    T.equal(State.now.stop.chase, "foot"); T.equal(things[DRIVER].cuffs, true)
    run(2); near(DRIVER); run(1)
    T.truthy(has("chase.held")); T.equal(State.now.stop.chase, nil); T.equal(things[DRIVER].cuffs, true)
    T.truthy(prompt.gone or prompt.text ~= "CUFF")
    key(); key(); run(1); T.truthy(has("arrest.freed")); T.equal(things[DRIVER].cuffs, false)
end)

T.test("in the back of your car nobody runs", function()
    plan("flee", 5); arrested(); run(8)
    near(DRIVER); run(3); prompt.press(); run(1)
    for _ = 1, 40 do if things[DRIVER].cuffs then break end run(0.1) end
    things[MINE].x, things[MINE].y, things[MINE].v = things[ME].x + 3, things[ME].y, 0
    follow = false; sit(ME, MINE, -1); run(3)
    T.equal(things[DRIVER].seat, MINE); T.equal(stages[#stages], "transport")
    run(20); T.equal(State.now.stop.chase, nil); T.equal(things[DRIVER].seat, MINE)
    key(); key(); run(1); clean()
end)

T.test("resisting: struggles at the cuffs, gives in after a while, and can be cuffed again", function()
    plan("resist", 4); arrested(); run(8)
    near(DRIVER); run(3); prompt.press(); run(4.5)
    T.truthy(has("chase.resists")); T.equal(State.now.stop.chase, nil)
    run(1); T.equal(prompt.text, "CALM DOWN"); T.equal(prompt.gone, false)
    run(7); T.truthy(has("chase.complies"))
    T.truthy(table.find(to_booking(), "lfr.offense.resist_nonviolent"))
end)

T.test("resisting: the right words end it at once, and backup can be asked for from the list", function()
    plan("resist", 4, { calm = true }); arrested(); run(8)
    near(DRIVER); run(3); prompt.press(); run(5); prompt.press(); T.equal(#list.rows, 5)
    pick("calmly"); T.truthy(has("chase.complies")); T.equal(list, nil); to_booking()
    local asked = 0
    Events.on("backup.request", function() asked += 1 end)
    plan("resist", 4); arrested(); run(8)
    near(DRIVER); run(3); prompt.press(); run(5); prompt.press(); pick("backup"); T.equal(asked, 1)
    run(10); to_booking()
end)

T.test("refusing to get out: alone it is no charge, and they get out in the end", function()
    plan("resist", 3); parked()
    near(DRIVER); run(9); things[CAR].locked = true
    prompt.press(); pick("Sobriety"); pick("step out"); run(4.5)
    T.truthy(has("chase.refuses")); T.equal(things[DRIVER].seat, CAR); things[CAR].locked = false; run(8)
    T.truthy(has("chase.complies")); T.equal(things[DRIVER].seat, nil); T.truthy(has("stop.stepped_out"))
    run(1); T.equal(prompt.text, "TALK")
    key(); run(8); clean()
end)

T.test("signs: a nervous driver shows it, and talking calmly from the list can keep them there", function()
    plan("flee", 2, { signs = true, calm = true }); parked(); near(DRIVER); run(8.5)
    T.truthy(has("chase.sign"))
    plan("flee", 2, { signs = true, calm = true }); parked(); run(8); near(DRIVER); run(1); prompt.press()
    T.equal(State.now.stop.chase, nil); pick("Calm the driver"); run(10)
    T.equal(State.now.stop.chase, nil); T.truthy(not has("chase.car"))
    key(); run(8)
end)

T.test("calling it off: the key asks once more, and everything goes back to the game", function()
    plan("flee", 1); world(); key(); run(6); key()
    T.truthy(has("chase.sure")); T.equal(State.now.stop.chase, "vehicle"); run(7)
    key(); T.equal(State.now.stop.chase, "vehicle"); key(); run(8)
    T.equal(over, "called_off"); T.truthy(has("chase.called_off")); T.equal(things[DRIVER].blocked, false); clean()
end)

T.test("whatever ends the shift, the game or the driver in a chase leaves nothing behind", function()
    for _, how in { "duty", "reload", "me", "dead", "gone", "car", "failed" } do
        plan("flee", 1); world(); key(); run(6); T.equal(State.now.stop.chase, "vehicle", how)
        if how == "duty" then State.now.duty.on = false; Events.emit("duty.changed", { on = false })
        elseif how == "reload" then Stop.stop("reload")
        elseif how == "me" then things[ME].dead = true
        elseif how == "dead" then things[DRIVER].dead = true
        elseif how == "gone" then things[DRIVER], things[CAR] = nil, nil
        elseif how == "car" then leave(DRIVER); things[CAR] = nil; run(1); T.truthy(State.now.stop.driver); key(); key()
        else Events.emit("module.failed", "stop") end
        run(8); clean()
    end
end)

T.test("a game that takes none of the orders still ends the chase", function()
    for _, name in { "TASK::TASK_VEHICLE_MISSION", "TASK::TASK_FLEE_PED", "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY",
        "VEHICLE::GET_VEHICLE_ENGINE_HEALTH", "VEHICLE::IS_VEHICLE_DRIVEABLE", "VEHICLE::BRING_VEHICLE_TO_HALT" } do
        plan("flee", 1, { bail = true }); world(); refuse[name] = true; key(); run(310)
        T.equal(State.now.stop.chase, nil, name); if name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY" then
            T.truthy(has("chase.no_arrest") or has("chase.lost"), name)
            T.truthy(not has("arrest.begin"))
        else
            T.truthy(has("chase.caught") or has("chase.lost"), name)
        end
    end
end)

T.test("setting: with it off every driver does as you say", function()
    plan("flee", 1); world(); Settings.set("runners", false); key(); run(20)
    T.equal(stages[#stages], "parked"); T.truthy(not has("chase.car"))
    Settings.set("runners", true); key(); run(8)
end)

-- Follow a dispatched lane report into the existing stop. The actual key,
-- target selection, roadside, evidence rules, records and booking are used.
local Lane = require("lfr/calls/lane")
local Cues = require("lfr/armed/cues")
local Roads = require("lfr/backup/roads")
local Person = require("lfr/stop/person")
local Talk = require("lfr/stop/talk")
local File = require("lfr/stop/case_file")
local function reported(roll)
    world()
    State.now.call.priority = true
    leave(DRIVER)
    local who = Person.make(function() return 0.6 end)
    who.personality = "lfr.personality.reserved"
    Lane.random = function() return roll end
    local r = Lane.new(Cues.new("Lane"), DRIVER, "0xD", CAR, "0xE", who, HELP)
    T.truthy(r)
    T.equal(Lane.tick(r, ME, 0.1), "driving")
    return r
end
local function watch(r, duration)
    for i = 1, math.ceil(duration * 10) do
        run(0.1)
        if i % 4 == 0 then T.wait(0) end
        T.equal(Lane.tick(r, ME, 0.1), nil)
    end
end
local function pull(r)
    key()
    T.truthy(r.adopted)
    T.equal(State.now.stop.driver, DRIVER)
    run(10)
    T.equal(stages[#stages], "parked")
    near(DRIVER)
    run(0.7)
    local case = File.case()
    T.equal(case.person, r.who)
    Talk.meet(case)
    return case
end
local function resolved(r, n)
    T.equal(Lane.tick(r, ME, 0.1), "traffic")
    T.equal(r.outcome, n)
    T.truthy(r.contact ~= nil)
    T.equal(File.book().recent(1)[1].id, r.contact.person)
    Lane.stop(r)
    State.now.call.priority = false
    run(8)
    clean()
end

T.test("lane: cannot use a report to stop a different car or an unseen one", function()
    local r = reported(0.9)
    key()
    T.equal(State.now.stop.driver, nil)
    sight = false
    watch(r, 3)
    T.equal(r.ready, false)
    sight = true
    watch(r, 2.5)
    T.truthy(r.ready)
    T.equal(Lane.adopt(r, ME, MINE, DRIVER), nil)
    T.equal(Lane.adopt(r, ME, CAR, ME), nil)
    T.equal(r.adopted, false)
    local case = pull(r)
    T.equal(table.find(case.found, "lfr.offense.careless_driving"), nil)
    key()
    resolved(r, 4)
end)

T.test("lane: a medical report is only treated by the matching crew result", function()
    local r = reported(0.1)
    watch(r, 3)
    local case = pull(r)
    T.equal(State.now.stop.patient, DRIVER)
    T.truthy(has("lane.medic"))
    T.equal(Checks.risk(case.checks).impaired, false)
    Events.emit("services.treated", { ped = HELP, model = "0xD" })
    Events.emit("services.treated", { ped = DRIVER, model = "0xB" })
    T.equal(r.treated, false)
    Events.emit("services.treated", { ped = DRIVER, model = "0xD" })
    T.truthy(r.treated and has("lane.helped"))
    T.equal(State.now.stop.patient, nil)
    key()
    resolved(r, 1)
end)

T.test("lane: real measured deviations support careless driving and a single linked citation", function()
    local original = Roads.closest
    Roads.closest = function(x, y, z) return { x = x, y = y, z = z, heading = 0 } end
    local r = reported(0.9)
    watch(r, 5)
    Roads.closest = original
    T.equal(r.drifts, 2)
    local case = pull(r)
    T.truthy(table.find(case.found, "lfr.offense.careless_driving"))
    T.equal(case.proof["lfr.offense.careless_driving"], { "observation" })
    table.insert(case.cited, { id = "lfr.offense.careless_driving", fine = 100 })
    key()
    resolved(r, 3)
end)

T.test("lane: dispatch does not charge DUI, the completed test and booking do", function()
    local r = reported(0.5)
    watch(r, 3)
    local case = pull(r)
    local id = "lfr.offense.dui"
    T.equal(table.find(Checks.found(case.checks), id), nil)
    T.truthy(Checks.risk(case.checks).impaired)
    local breath = case.checks.case.test("breath")
    T.truthy(breath and breath.over_limit)
    T.truthy(table.find(Checks.found(case.checks), id))
    case.on_arrest({ id })
    T.equal(r.outcome, nil)
    local booked = to_booking()
    T.equal(booked, { id }, "the prisoner search must not add the same breath-test finding twice")
    T.equal(has("records.no_stop"), false)
    T.equal(has("records.no_close"), false)
    T.truthy(r.ended and r.contact ~= nil)
    resolved(r, 2)
    local person = File.book().getPerson(r.contact.person)
    local stop = person.history[#person.history]
    T.equal(stop.id, r.contact.stop)
    T.equal(stop.status, "completed")
    T.equal(stop.outcome.charges, { id })
end)
