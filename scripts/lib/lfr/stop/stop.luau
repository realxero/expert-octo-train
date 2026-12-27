--!strict
-- The traffic stop: from the key behind a car, through the talk at its window, until it drives on.
--
--   none -> pulling over -> parked -> none
--                              \-> arrest -> transport -> none   (stop/custody)
--
-- There is one stop at a time, and one way out of it, `finish`. Whatever ends it (you, the end of the shift, a dead or
-- vanished driver, a reload), the car and the driver go back to the game there.
-- Every driver stops: drivers who flee come with the pursuits.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Places = require("lfr/duty/places")
local Acting = require("lfr/stop/acting")
local CaseFile = require("lfr/stop/case_file")
local Checks = require("lfr/stop/checks")
local Custody = require("lfr/stop/custody")
local Driving = require("lfr/stop/driving")
local Hands = require("lfr/stop/hands")
local Outside = require("lfr/stop/outside")
local Person = require("lfr/stop/person")
local Plates = require("lfr/stop/plates")
local Prompt = require("lfr/stop/prompt")
local Radar = require("lfr/stop/radar")
local Talk = require("lfr/stop/talk")
local Target = require("lfr/stop/target")
local Window = require("lfr/stop/window")
local Yield = require("lfr/stop/yield")
local GameUI = require("game_ui")

local t = Text.t

local Stop: Types.Module = { name = "stop" }

local MPH = 2.23694
local SPEEDING_MPH = 85 -- too fast on any road there is; for a car the radar has no limit for
local SPEEDING = "lfr.offense.speeding"
local TALK_M = 5
local ORDER_M = 15 -- they hear you shout, with your gun drawn
local GUN = 4 -- the game's kinds of weapons: anything that shoots
local CALM_S = 1.5 -- the gun is away this long before they lower their hands
local RAISE_S = 3 -- they put them up first, whatever you hold meanwhile: the buttons for the order can change your weapon
local AIM_S = 1 -- your gun is out again this long: hands up again
local LEFT_M, LEFT_S = 150, 8 -- you drove off without letting them go
local CHECK_S = 0.25
local MARK_S = 0.5
local SURE_S = 6 -- to press the key a second time, which sets a prisoner free
local COLOR, WAYPOINT = 0x333FC632, 0x85C4987B -- the colour and the kind of marker, as Leonida Dispatch has them: it is blue (seen)
local MAX_KNOWN = 40

type Current = {
    taken: Driving.Taken,
    case: Talk.Case,
    parked: boolean,
    marker: number?,
    prompt: Prompt.Prompt,
    outside: Outside.Outside?, -- the driver was told to step out
    custody: Custody.Custody?, -- the driver is under arrest
    sure: number, -- the time left to press the key again
    check: number,
    mark: number,
    away: number,
    armed: boolean, -- your gun is in your hand
    calm: number, -- how long it has been away
    aimed: number, -- how long it has been out
    hinted: boolean, -- you were told what the key does
    at_gun: boolean, -- they were ordered out at gunpoint
}

local duty, player = State.now.duty, State.now.player
local now: Current? = nil

-- Who somebody was the last time, so that a driver you stop twice is the same person. Only until the game closes: what lasts
-- is in the records, but those cannot tell a driver on the street by their looks.
local known: { CaseFile.Known } = {}

local function is_here(record: string): boolean
    for _, k in known do
        if k.record == record and Native.exists(k.ped) and Native.model(k.ped) == k.model then
            return true
        end
    end
    return false
end

local function known_of(taken: Driving.Taken): CaseFile.Known
    for _, k in known do
        if k.ped == taken.driver and k.model == taken.driver_model then
            return k
        end
    end
    local who: CaseFile.Known = CaseFile.returning(taken.car_model, is_here)
        or { ped = "", model = "", person = Person.make(math.random) }
    who.ped, who.model = taken.driver, taken.driver_model
    table.insert(known, who)
    if #known > MAX_KNOWN then
        table.remove(known, 1)
    end
    return who
end

local function tell(id: string, values: { [string]: any }?)
    Events.emit("notice", { topic = "stop", id = id, values = values })
end

local function distance(a: string, b: string): number?
    local x, y, z = Native.position(a)
    local u, v, w = Native.position(b)
    if x == nil or y == nil or z == nil or u == nil or v == nil or w == nil then
        return nil
    end
    return math.sqrt((x - u) ^ 2 + (y - v) ^ 2 + (z - w) ^ 2)
end

-- What is said instead when somebody was under arrest.
local ARRESTED: { [string]: string } = {
    ["stop.let_go"] = "arrest.freed", ["stop.gone"] = "arrest.gone", ["stop.too_far"] = "arrest.too_far",
}

-- at_once: no more ticks will come to see the car off. by_you: you let the driver go, nothing else ended it
local function finish(why: string, values: { [string]: any }?, at_once: boolean?, by_you: boolean?)
    local s = now
    if s == nil then
        return
    end
    now = nil -- first, so that nothing below can end it twice
    State.now.stop.driver = nil
    Events.emit("stop.stage", nil)
    Log.info("stop: over, " .. why)
    Acting.stop()
    Hands.drop()
    local c = s.custody
    if c ~= nil then
        Custody.release(c, at_once)
        why = ARRESTED[why] or why
        values = values or { name = c.name }
    elseif s.outside ~= nil then
        Outside.release(s.taken, at_once)
    else
        Driving.release(s.taken, at_once)
    end
    Yield.resume()
    Talk.close()
    Prompt.drop(s.prompt)
    CaseFile.close(s.case, by_you == true)
    if s.case.met and s.case.checks ~= nil then
        Log.info("stop: checks " .. Checks.summary(s.case.checks))
    end
    if s.marker ~= nil then
        pcall(GameUI.remove_blip, s.marker)
    end
    tell(why, values)
end

local function let_go()
    local s = now
    if s == nil then
        return
    end
    local case = s.case
    if not case.warned and #case.cited == 0 then
        finish("stop.let_go", nil, nil, true)
    else
        local sum = 0
        for _, c in case.cited do
            sum += c.fine
        end
        finish("stop.done", { warning = t(if case.warned then "stop.yes" else "stop.no"), count = #case.cited, sum = sum }, nil, true)
    end
    Events.emit("stop.ended", { warned = case.warned, citations = case.cited })
end

local function who_is(s: Current): string
    return if s.case.papers then s.case.person.name else t("talk.title")
end

-- For the tests and searches.
local function step_out()
    local s = now
    if s == nil or not s.parked or s.custody ~= nil or s.outside ~= nil then
        return
    end
    Prompt.drop(s.prompt)
    s.at_gun = s.armed
    Talk.order(s.case, if s.armed then "step_out_gun" else "step_out")
    s.outside = Outside.begin(s.taken)
    tell("stop.step_out", { name = who_is(s) })
end

-- With your gun drawn: out of the car with their hands up, or only the hands when they stand there already.
local function order()
    local s = now
    local me = player.ped
    if s == nil or me == nil or not s.parked or s.custody ~= nil or not s.armed or Native.vehicle(me) ~= nil
        or Acting.is_on() or Hands.are_up(s.taken.driver) or (distance(me, s.taken.driver) or math.huge) > ORDER_M then
        return
    end
    local o = s.outside
    if o == nil then
        Talk.close()
        step_out()
    elseif o.stands then
        Talk.close()
        Prompt.drop(s.prompt)
        Talk.order(s.case, "hands_up")
        s.calm = -RAISE_S
        Hands.up(s.taken.driver)
        tell("stop.hands_up", { name = who_is(s) })
    end
end

-- Your gun in your hand, and what the driver makes of it.
local function look_at_gun(s: Current, me: string, far: number?, dt: number)
    local ok, armed = Native.call("WEAPON::IS_PED_ARMED", "h,i32->b", me, GUN)
    s.armed = ok and armed == true and Native.vehicle(me) == nil
    s.calm = if s.armed then math.min(s.calm, 0) + dt * (if s.calm < 0 then 1 else 0) else s.calm + dt
    s.aimed = if s.armed then s.aimed + dt else 0
    if s.armed and not s.hinted and s.outside == nil and far ~= nil and far <= ORDER_M then
        s.hinted = true
        tell("stop.gun", { key = Keybinds.label("order", State.now.pad) })
    elseif s.calm >= CALM_S and not Acting.is_on() and Hands.are_up(s.taken.driver) then
        Hands.down()
    elseif s.aimed >= AIM_S and s.at_gun and s.outside ~= nil and s.outside.stands and not Hands.are_up(s.taken.driver)
        and not Acting.is_on() and not Talk.is_on() then
        s.calm = -RAISE_S
        Hands.up(s.taken.driver)
    end
end

local function act_out(s: Current, scene: string, done: () -> ())
    local me = player.ped
    if me == nil then
        done()
    else
        Acting.start(scene, me, s.taken.driver, s.taken.car, s.taken.car_model, s.custody ~= nil or s.case.out, done)
    end
end

-- The driver is under arrest from here on, see stop/custody.
local function arrest(charges: { string })
    local s = now
    if s == nil or not s.parked or s.custody ~= nil then
        return
    end
    Prompt.drop(s.prompt)
    Hands.drop()
    local k = s.case.checks
    local c = Custody.begin(s.taken, who_is(s), charges, if k ~= nil and Checks.can_search_prisoner(k)
        then function() Talk.search_prisoner(s.case, charges) end else nil)
    s.custody, s.outside, s.case.out = c, nil, false
    Events.emit("stop.stage", "arrest")
    Log.info("arrest: for " .. table.concat(charges, ", "))
    tell("arrest.begin", { name = c.name })
end

local function begin(me: string)
    local mine = Native.vehicle(me)
    if mine == nil or Native.driver(mine) ~= me then
        tell("stop.in_car")
        return
    end
    local found = Target.ahead(me, mine, Yield.has)
    if found == nil then
        tell("stop.nobody")
        return
    end
    local mph = math.floor(Driving.speed(found.car) * MPH + 0.5)
    local reading = Radar.of(found.car)
    local limit = if reading ~= nil and reading.over then reading.limit else nil
    if reading ~= nil and limit ~= nil then
        mph = reading.mph
    end
    local taken = Driving.take(found.car, found.driver)
    if taken == nil then
        tell("stop.nobody")
        return
    end
    Yield.pause(taken.car)
    Plates.ask(taken.car)
    local who = known_of(taken)
    local case = Talk.new_case(who.person, if limit ~= nil or mph >= SPEEDING_MPH then { SPEEDING } else {})
    case.on_meet = function()
        CaseFile.meet(case, who, taken.car_model, Plates.of(taken.car))
    end
    case.on_act = function()
        CaseFile.acted(case)
    end
    case.on_arrest, case.on_out = arrest, step_out
    if who.checks == nil then
        who.checks = Checks.new(who.person.personality)
    end
    case.checks = who.checks
    now = { taken = taken, case = case, parked = false, marker = nil, prompt = Prompt.new(), outside = nil, custody = nil, sure = 0,
        check = CHECK_S, mark = 0, away = 0, armed = false, calm = 0, aimed = 0, hinted = false, at_gun = false }
    local s = now :: Current
    case.play = function(scene: string, done: () -> ()) act_out(s, scene, done) end
    State.now.stop.driver = taken.driver
    CaseFile.stopped(case, who, taken.car_model, taken.car)
    Events.emit("stop.stage", "pulling_over")
    tell(if limit ~= nil then "stop.pulling_over.over" else "stop.pulling_over", { mph = mph, limit = limit, key = Keybinds.label("stop", State.now.pad) })
end

-- With somebody under arrest the key asks once more: they would be free.
local function sure(s: Current): boolean
    local c = s.custody
    if c == nil then
        return true
    elseif Custody.moving(c) then
        tell("arrest.moving", { name = c.name })
        return false
    elseif s.sure > 0 then
        return true
    end
    s.sure = SURE_S
    tell("arrest.sure", { name = c.name, key = Keybinds.label("stop", State.now.pad) })
    return false
end

local function on_key()
    local me = player.ped
    local s = now
    if s ~= nil then
        if not sure(s) then
            return
        end
        let_go()
    elseif not duty.on then
        tell("car.off_duty")
    elseif me ~= nil and player.visible and not Native.is_dead(me) then
        begin(me)
    end
end

local function put_marker(s: Current, x: number, y: number, z: number, text: string)
    local id, err = GameUI.blip({ coords = { x = x, y = y, z = z }, style = WAYPOINT, color = COLOR, text = text })
    if id == nil then
        id, err = GameUI.blip({ coords = { x = x, y = y, z = z }, style = WAYPOINT, color = COLOR }) -- no text hook
    end
    if id == nil then
        Log.once("stop.marker", "stop: no marker: " .. tostring(err))
    end
    s.marker = id
end

-- With a prisoner in your car the marker shows the nearest station.
local function mark_station(s: Current)
    if s.marker ~= nil then
        pcall(GameUI.remove_blip, s.marker)
        s.marker = nil
    end
    local x, y = Native.position(s.taken.driver)
    local place = if x ~= nil and y ~= nil then Places.nearest(x, y) else nil
    if place ~= nil then
        put_marker(s, place.x, place.y, place.z, t("arrest.marker"))
    end
end

-- The marker shows which car it is. It is moved along until the car stands.
local function mark(s: Current, dt: number)
    s.mark -= dt
    if s.mark > 0 or (s.parked and s.marker ~= nil) then
        return
    end
    s.mark = MARK_S
    local x, y, z = Native.position(s.taken.car)
    if x == nil or y == nil or z == nil then
        return
    end
    if s.marker == nil then
        put_marker(s, x, y, z, t("stop.marker"))
    else
        Native.call("MAP::SET_BLIP_COORDS", "i32,v3->b", s.marker, x, y, z)
    end
end

-- TALK over the driver, or at the door of a truck, while you stand next to them on foot. They open the window when you come up.
local function offer_talk(s: Current, me: string, far: number?, dt: number)
    if Talk.is_on() or far == nil or far > TALK_M or Native.vehicle(me) ~= nil then
        Prompt.drop(s.prompt)
        return
    end
    Driving.window(s.taken, true)
    local driver = s.taken.driver
    local orders = s.armed and not Hands.are_up(driver)
    local text = if not orders then "stop.talk" elseif s.outside == nil then "stop.order_out" else "stop.order_hands"
    Prompt.offer(s.prompt, driver, t(text), dt, function()
        if now ~= s or s.custody ~= nil or Talk.is_on() then
            return
        elseif orders then
            order()
        else
            Talk.start(s.case, let_go)
        end
    end, function() return Window.spot(s.taken.car, s.taken.driver, s.taken.car_model) end)
end

local function booked(s: Current, c: Custody.Custody)
    local names = {}
    for _, id in c.charges do
        local offense = Person.offense(id)
        table.insert(names, if offense ~= nil then offense.name else id)
    end
    s.case.charges = c.charges
    finish("arrest.booked", { name = c.name, charges = table.concat(names, ", ") }, nil, true)
    Events.emit("stop.booked", { charges = c.charges })
end

local function hold_prisoner(s: Current, c: Custody.Custody, me: string, dt: number)
    s.sure = math.max(0, s.sure - dt)
    if Acting.is_on() then -- you search them
        Prompt.drop(c.prompt)
        return
    end
    local result = Custody.tick(c, me, distance(me, s.taken.driver) or math.huge, dt)
    if result == "aboard" then
        Driving.leave_car(s.taken)
        Yield.resume() -- on the way to the station the traffic makes way again
        mark_station(s)
        Events.emit("stop.stage", "transport")
    elseif result == "stuck" then
        Custody.cancel(c)
        s.custody = nil
        Events.emit("stop.stage", "parked")
        tell("arrest.stuck", { name = c.name })
    elseif result == "booked" then
        booked(s, c)
    end
end

-- True while they are on their way out of the car.
local function gets_out(s: Current, dt: number): boolean
    local o = s.outside
    if o == nil or o.stands then
        return false
    end
    local result = Outside.tick(o, dt)
    if result == "stands" then
        s.case.out = true
        if s.at_gun then
            s.calm = -RAISE_S
            Hands.up(s.taken.driver)
        end
        tell(if s.at_gun then "stop.hands_up" else "stop.stepped_out", { name = who_is(s) })
    elseif result == "stuck" then
        s.outside = nil
        tell("stop.step_out.stuck", { name = who_is(s) })
    end
    return result == nil
end

-- Is the car or the driver gone, or the driver where they should not be?
local function lost(s: Current): boolean
    if s.custody ~= nil then
        return Custody.lost(s.custody)
    end
    local why = Driving.lost(s.taken)
    return why ~= nil and not (why == "out" and s.outside ~= nil)
end

-- What ends a stop by itself. nil = go on.
local function over(s: Current, me: string?, far: number?): string?
    if not duty.on or me == nil or Native.is_dead(me) then
        return "stop.let_go"
    end
    s.away = if far ~= nil and far > LEFT_M then s.away + CHECK_S else 0
    return if s.away >= LEFT_S then "stop.too_far" else nil
end

function Stop.start()
    CaseFile.start()
    Checks.start()
    Events.on("key.stop", on_key)
    Events.on("key.order", order)
    Events.on("duty.changed", function(e: any)
        if not e.on then
            finish("stop.let_go")
        end
    end)
    Events.on("module.failed", function(name: any)
        if name == Stop.name then -- no more ticks for us
            finish("stop.let_go", nil, true)
            Driving.stop()
        end
    end)
end

function Stop.tick(dt: number)
    Driving.tick(dt)
    CaseFile.tick()
    local s = now
    if s == nil then
        return
    end
    local c = s.custody
    if lost(s) then -- every tick: nothing below may ask about a car that is gone
        finish("stop.gone")
        return
    end
    local me = player.ped
    s.check -= dt
    if s.check <= 0 then
        s.check = CHECK_S
        local why = over(s, me, if me ~= nil then distance(me, s.taken.driver) else nil)
        if why ~= nil then
            finish(why)
            return
        end
    end
    if me ~= nil then
        Acting.tick(me, dt)
        if now ~= s then
            return
        end
    end
    Hands.tick(dt)
    if c ~= nil then
        if me ~= nil then
            hold_prisoner(s, c, me, dt)
        end
        return
    end
    mark(s, dt)
    if s.parked then
        Driving.hold(s.taken, dt)
        if me ~= nil then
            local far = distance(me, s.taken.driver)
            look_at_gun(s, me, far, dt)
            if not gets_out(s, dt) then
                offer_talk(s, me, far, dt)
            end
        end
        Talk.tick(dt)
        return
    end
    local result = Driving.pull_over(s.taken, dt)
    if result == "parked" then
        s.parked = true
        CaseFile.parked(s.case)
        Plates.again() -- for a car that was not all there yet
        Events.emit("stop.stage", "parked")
        tell("stop.parked")
    elseif result == "failed" then
        finish("stop.failed")
    end
end

function Stop.stop(reason: string)
    if reason ~= "shutdown" then
        finish("stop.let_go", nil, true)
        Driving.stop()
    end
end

return Stop
