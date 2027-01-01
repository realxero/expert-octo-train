--!strict
-- The traffic stop: from the key behind a car, through the talk at its window, until it drives on.
--
--   none -> pulling over -> parked -> none
--                              \-> arrest -> transport -> none   (stop/custody)
--              any of them -> chase -> arrest, or none when they get away   (stop/chase)
--
-- There is one stop at a time, and one way out of it, `finish`. Whatever ends it (you, the end of the shift, a dead or
-- vanished driver, a reload), the car and the driver go back to the game there.
-- Most drivers do as you say. A few run or resist, which waits for nobody: the arrest begins, and is broken off if they do.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Keybinds = require("lfr/core/keybinds")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Places = require("lfr/duty/places")
local Acting = require("lfr/stop/acting")
local Calm = require("lfr/stop/calm")
local CaseFile = require("lfr/stop/case_file")
local Chase = require("lfr/stop/chase")
local Checks = require("lfr/stop/checks")
local Custody = require("lfr/stop/custody")
local WalkIn = require("lfr/stop/walk_in")
local Driving = require("lfr/stop/driving")
local Gaze = require("lfr/stop/gaze")
local Hands = require("lfr/stop/hands")
local Known = require("lfr/stop/known")
local Outside = require("lfr/stop/outside")
local Person = require("lfr/stop/person")
local Plates = require("lfr/stop/plates")
local Prompt = require("lfr/stop/prompt")
local Focus = require("lfr/contacts/focus")
local driverBox = Focus.new()
local Radar = require("lfr/stop/radar")
local Talk = require("lfr/stop/talk")
local Target = require("lfr/stop/target")
local Window = require("lfr/stop/window")
local Yield = require("lfr/stop/yield")
local GameUI = require("game_ui")

local t = Text.t

local Lane = require("lfr/calls/lane")

local Stop: Types.Module = { name = "stop" }

local MPH = 2.23694
local SPEEDING_MPH = 85 -- too fast on any road there is; for a car the radar has no limit for
local SPEEDING = "lfr.offense.speeding"
local PACE_MPH = 10 -- so far above the limit you see it yourself, without the radar
local TALK_M = 5
local WALK_BACK_S = 60 -- to get to somebody who gave up far from you
local ORDER_M = 15 -- they hear you shout, with your gun drawn
local GUN = 4 -- the game's kinds of weapons: anything that shoots
local CALM_S = 1.5 -- the gun is away this long before they lower their hands
local RAISE_S = 3 -- they put them up first, whatever you hold meanwhile: the buttons for the order can change your weapon
local AIM_S = 1 -- your gun is out again this long: hands up again
local LEFT_M, LEFT_S = 150, 8 -- you drove off without letting them go
local KNOCKED_M = 15 -- a driver out of the seat this close to the car is still at the stop
local CHECK_S = 0.25
local MARK_S = 0.5
local SURE_S = 6 -- to press the key a second time, which sets a prisoner free
local COLOR, WAYPOINT = 0x333FC632, 0x85C4987B -- the colour and the kind of marker, as Leonida Dispatch has them: it is blue (seen)

type Current = {
    lane: Lane.Run?,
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
    seeks: boolean, -- you were told why it drives on
    at_gun: boolean, -- they were ordered out at gunpoint
    chase: Chase.Chase?, -- what they are up to. nil: they do as you say
    runs: string?, -- "vehicle" or "foot" while they do
    resists: boolean,
    approached: boolean, -- you have been at the window
    out_again: boolean, -- they were on their way out when it began
    hands: boolean, -- they gave up: hands up until you cuff them
}

local duty, player = State.now.duty, State.now.player
local now: Current? = nil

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
local function finish(why: string, values: { [string]: any }?, at_once: boolean?, by_you: boolean?): (string?, boolean)
    local s = now
    if s == nil then
        return nil, false
    end
    now = nil -- first, so that nothing below can end it twice
    Focus.drop(driverBox)
    State.now.stop.driver, State.now.stop.chase, State.now.stop.patient = nil, nil, nil
    Gaze.drop()
    if s.chase ~= nil then
        Chase.close(s.chase, if why == "chase.called_off" then "called_off" elseif not duty.on then "off_duty" else "stop_complete")
    end
    Calm.stop(s.prompt)
    Events.emit("stop.stage", nil)
    Log.info("stop: over, " .. why)
    Acting.stop()
    State.now.stop.acting = false
    Hands.drop()
    local c = s.custody
    if c ~= nil then
        Custody.release(c, at_once)
        why = ARRESTED[why] or why
        values = values or { name = c.name }
    elseif s.outside ~= nil or s.runs ~= nil or s.resists then
        Outside.release(s.taken, at_once)
    else
        Driving.release(s.taken, at_once)
    end
    Yield.resume()
    Talk.close()
    local record = if s.lane ~= nil then CaseFile.current() else nil
    local stop, warrant = CaseFile.close(s.case, by_you == true)
    if s.lane ~= nil then
        Lane.complete(s.lane, s.case, if record ~= nil then record.person else nil, stop, by_you == true)
    end
    if s.case.met and s.case.checks ~= nil then
        Log.info("stop: checks " .. Checks.summary(s.case.checks))
    end
    if s.marker ~= nil then
        pcall(GameUI.remove_blip, s.marker)
    end
    tell(why, values)
    return stop, warrant
end

local function improper(case: Talk.Case): boolean
    return case.checks ~= nil and Checks.improper(case.checks)
end

local function let_go()
    local s = now
    if s == nil then
        return
    end
    local case = s.case
    local stop: string? = nil
    if not case.warned and #case.cited == 0 then
        stop = finish("stop.let_go", nil, nil, true)
    else
        local sum = 0
        for _, c in case.cited do
            sum += c.fine
        end
        stop = finish("stop.done", { warning = t(if case.warned then "stop.yes" else "stop.no"), count = #case.cited, sum = sum }, nil, true)
    end
    Events.emit("stop.ended", { stop = stop, warned = case.warned, citations = case.cited, improper = improper(case),
        reason = case.reason ~= nil or case.chosen ~= nil or #case.found > 0, arrested = if s.custody ~= nil then s.custody.charges else nil })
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
    if s.chase ~= nil then
        Chase.moment(s.chase, "step_out")
    end
    tell("stop.step_out", { name = who_is(s) })
end

-- With your gun drawn: out of the car with their hands up, or only the hands when they stand there already.
local function order()
    local s = now
    local me = player.ped
    if s == nil or me == nil or not s.parked or s.custody ~= nil or s.resists or not s.armed or Native.vehicle(me) ~= nil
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
        and not Acting.is_on() and not Talk.is_on() and s.runs == nil and not s.resists then
        s.calm = -RAISE_S
        Hands.up(s.taken.driver)
    end
end

local function act_out(s: Current, scene: string, done: (completed: boolean) -> ())
    local me = player.ped
    if me == nil then
        done(false)
    else
        if scene == "prisoner" and s.custody ~= nil then
            Custody.wait(s.custody)
        end
        local checks = s.case.checks
        Acting.start(scene, me, s.taken.driver, s.taken.car, s.taken.car_model, s.custody ~= nil or s.case.out, done,
            if scene == "vehicle" and checks ~= nil then checks.vehicle_items else nil)
        State.now.stop.acting = Acting.is_on()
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
    Gaze.drop()
    local k = s.case.checks
    local c = Custody.begin(s.taken, who_is(s), charges, if k ~= nil and Checks.can_search_prisoner(k)
        then function(retry: () -> ()) Talk.search_prisoner(s.case, charges, retry) end else nil,
        function(moment: string)
            if moment == "cuffing" then
                s.hands = false
                Hands.drop()
            end
            if s.chase ~= nil then
                Chase.moment(s.chase, moment)
            end
        end)
    s.custody, s.outside, s.case.out = c, nil, false
    Events.emit("stop.stage", "arrest")
    Log.info("arrest: for " .. table.concat(charges, ", "))
    tell("arrest.begin", { name = c.name })
end

local function begin(me: string, report: Lane.Run?)
    local mine = Native.vehicle(me)
    if mine == nil or Native.driver(mine) ~= me then
        tell("stop.in_car")
        return
    end
    local found = Target.ahead(me, mine, function(car: string): boolean
        return (report ~= nil and report.car == car) or Yield.has(car)
    end)
    if found == nil then
        tell(if report == nil then "stop.nobody" else "lane.wrong")
        return
    end
    local mph = math.floor(Driving.speed(found.car) * MPH + 0.5)
    local pace = mph -- of the car in front of you, now
    local reading = Radar.of(found.car)
    local limit = if reading ~= nil and reading.over then reading.limit else nil
    if reading ~= nil and limit ~= nil then
        mph = reading.mph
    end
    local taken: Driving.Taken?
    local identity: CaseFile.Known? = nil
    if report == nil then
        taken = Yield.adopt(found.car, found.driver) or Driving.take(found.car, found.driver)
    else
        taken, identity = Lane.adopt(report, me, found.car, found.driver)
    end
    if taken == nil then
        tell(if report == nil then "stop.nobody" else "lane.wrong")
        return
    end
    Yield.pause(taken.car)
    Plates.ask(taken.car)
    local who = identity or Known.of(taken.driver, taken.driver_model, taken.car_model)
    local case = Talk.new_case(who.person, if limit ~= nil or mph >= SPEEDING_MPH then { SPEEDING } else {})
    if limit ~= nil then
        Talk.prove(case, SPEEDING, "measurement")
    end
    if pace >= (if limit ~= nil then limit + PACE_MPH else SPEEDING_MPH) then
        Talk.prove(case, SPEEDING, "observation")
    end
    if report ~= nil then Lane.notice(report, case) end
    local claimed = taken
    case.on_meet = function()
        CaseFile.meet(case, who, claimed.car_model, Plates.of(claimed.car))
    end
    case.on_act = function()
        CaseFile.acted(case)
    end
    case.on_arrest, case.on_out = arrest, step_out
    if who.checks == nil then
        who.checks = Checks.new(who.person.personality)
    end
    case.checks = who.checks
    if who.checks then who.checks.binding = case.binding end
    now = { taken = taken, lane = report, case = case, parked = false, marker = nil, prompt = Prompt.new(), outside = nil, custody = nil, sure = 0,
        check = CHECK_S, mark = 0, away = 0, armed = false, calm = 0, aimed = 0, hinted = false, seeks = false, at_gun = false,
        chase = if report ~= nil then nil else Chase.new(taken, who.person, who.checks), runs = nil, resists = false, approached = false, out_again = false, hands = false }
    local s = now :: Current
    local ch = s.chase
    if ch ~= nil then
        case.can_calm = function() return Chase.can_calm(ch) end
        case.on_calm = function()
            Calm.say("talk_down", who_is(s))
            ch.case.choose("talk_down")
        end
    end
    case.play = function(scene: string, done: (completed: boolean) -> ()) act_out(s, scene, done) end
    State.now.stop.driver = taken.driver
    Events.emit("k9.bind", { taken = taken, checks = case.checks })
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

-- The same key calls off a chase.
local function call_off(s: Current, ch: Chase.Chase)
    if s.sure > 0 then
        Chase.radio(ch, "called_off")
        finish("chase.called_off", { name = who_is(s) })
        Events.emit("chase.over", "called_off")
    else
        s.sure = SURE_S
        tell("chase.sure", { key = Keybinds.label("stop", State.now.pad) })
    end
end

local function on_key()
    local me = player.ped
    local s = now
    if s ~= nil and s.runs ~= nil and s.chase ~= nil then
        call_off(s, s.chase)
    elseif s ~= nil then
        if not sure(s) then
            return
        end
        let_go()
    elseif not duty.on then
        tell("car.off_duty")
    elseif me ~= nil and player.visible and not Native.is_dead(me) then
        local report = Lane.pending()
        if State.now.call.priority and report == nil then
            tell("incident.active")
            return
        end
        begin(me, report)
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
    if Talk.is_on() or Acting.is_on() or far == nil or far > TALK_M or Native.vehicle(me) ~= nil then
        Focus.drop(driverBox)
        Prompt.drop(s.prompt)
        return
    end
    Driving.window(s.taken, true)
    local driver = s.taken.driver
    local orders = s.armed and not Hands.are_up(driver)
    local text = if not orders then "stop.talk" elseif s.outside == nil then "stop.order_out" else "stop.order_hands"
    local function press()
        if now ~= s or s.custody ~= nil or Talk.is_on() then
            return
        elseif orders then
            order()
        else
            Talk.start(s.case, let_go)
        end
    end
    local focused = if player.visible then Focus.target() else nil
    if focused ~= nil then
        if focused ~= driver or not Native.exists(driver) or Native.model(driver) ~= s.taken.driver_model then
            Focus.drop(driverBox)
            Prompt.drop(s.prompt)
            return
        end
        local chosen, shown = Focus.poll(driverBox, driver, s.taken.driver_model, { t(text) }, dt)
        if shown then
            Prompt.drop(s.prompt)
            if chosen == 1 and Focus.target() == driver and Native.model(driver) == s.taken.driver_model then press() end
            return
        end
    else
        Focus.drop(driverBox)
    end
    Prompt.offer(s.prompt, driver, t(text), dt, press, function() return Window.spot(s.taken.car, s.taken.driver, s.taken.car_model) end)
end

local function names_of(ids: { string }, wanted: boolean?): string
    local names = if wanted then { t("talk.warrant") } else {}
    for _, id in ids do
        local offense = Person.offense(id)
        table.insert(names, if offense ~= nil then offense.name else id)
    end
    return table.concat(names, ", ")
end

local function booked(s: Current, c: Custody.Custody)
    s.case.charges, s.case.booked = c.charges, true
    local stop, warrant = finish(if c.transferred then "pickup.complete" else "arrest.booked", { name = c.name, charges = names_of(c.charges, Talk.wanted(s.case)) }, nil, true)
    Events.emit("stop.booked", { stop = stop, warrant = warrant, charges = c.charges, improper = improper(s.case) })
end

local function hold_prisoner(s: Current, c: Custody.Custody, me: string, dt: number)
    s.sure = math.max(0, s.sure - dt)
    if Acting.is_on() then -- you search them
        Prompt.drop(c.prompt)
        return
    end
    -- Recheck a warrant-only arrest before Custody can hand the driver over at the station.
    if #c.charges == 0 and (c.step == "booking" or s.check == CHECK_S) and not Talk.wanted(s.case) and not Custody.moving(c) then
        finish("arrest.warrant_changed")
        return
    end
    local result = Custody.tick(c, me, distance(me, s.taken.driver) or math.huge, dt)
    if s.hands and c.step == "stands" and not Hands.are_up(s.taken.driver) then
        Hands.up(s.taken.driver)
    end
    if result == "aboard" then
        if s.chase ~= nil then -- in the back of your car it is over
            Chase.close(s.chase, "stop_complete")
            s.chase = nil
        end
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
        c.name = s.case.person.name -- found out by now, also when they gave you no papers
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

local function parked(s: Current)
    s.parked = true
    CaseFile.parked(s.case)
    Plates.again() -- for a car that was not all there yet
    Events.emit("stop.stage", "parked")
end

-- The driver lies or stands next to the car without being told: somebody ran into them. The stop goes on as if they had
-- stepped out.
local function knocked_out(s: Current): boolean
    if Native.vehicle(s.taken.driver) ~= nil or not Driving.near_car(s.taken, KNOCKED_M) then
        return false
    end
    Log.info("stop: the driver was knocked out of the seat, it goes on")
    Talk.close()
    Acting.stop()
    State.now.stop.acting = false
    Prompt.drop(s.prompt)
    if not s.parked then
        parked(s)
    end
    s.at_gun, s.outside = false, Outside.fallen(s.taken)
    return true
end

-- Is the car or the driver gone, or the driver where they should not be?
local function lost(s: Current): boolean
    if s.runs ~= nil or s.resists then
        return not Driving.driver_here(s.taken) or Native.is_dead(s.taken.driver)
    elseif s.custody ~= nil then
        return Custody.lost(s.custody)
    end
    local why = Driving.lost(s.taken)
    return why ~= nil and not (why == "out" and (s.outside ~= nil or knocked_out(s)))
end

local function runs(s: Current, ch: Chase.Chase, mode: string)
    Log.info("stop: they run, " .. mode)
    s.runs, s.resists, s.parked, s.sure, s.hands = mode, false, false, 0, false
    Talk.close()
    Calm.stop(s.prompt)
    Acting.stop()
    State.now.stop.acting = false
    Hands.drop()
    Gaze.drop()
    s.outside, s.case.out = nil, false
    if s.custody ~= nil then
        Custody.hold(s.custody)
    end
    Yield.resume()
    State.now.stop.chase = mode
    Events.emit("stop.stage", "chase")
    Chase.say(ch, "start", who_is(s), true, s.case.binding, s.case.voice_record)
    local pad = State.now.pad
    tell(if mode == "vehicle" then "chase.car" else "chase.foot",
        { name = who_is(s), key = Keybinds.label("stop", pad), backup = Keybinds.label("backup", pad) })
end

-- Surrender ends the chase. Only findings or an existing arrest justify taking custody.
local function captured(s: Current, ch: Chase.Chase, how: string)
    s.runs, s.resists, s.parked, s.sure, s.away = nil, false, true, 0, LEFT_S - WALK_BACK_S
    s.chase, State.now.stop.chase = nil, nil
    Yield.pause(s.taken.car)
    if Native.vehicle(s.taken.driver) ~= nil then
        Driving.lock(s.taken)
    end
    Talk.meet(s.case)
    Chase.say(ch, if how == "caught" then "caught" else "giving_up", who_is(s), true, s.case.binding, s.case.voice_record)
    local ids = Chase.findings(ch)
    local c = s.custody
    local charges = if c ~= nil then c.charges else {}
    Talk.charge(s.case, charges, ids)
    if c == nil and #charges == 0 then
        -- Keep the roadside options open, including dismissal. A driver on foot may be far from the original car.
        Hands.drop()
        s.at_gun, s.mark = false, 0
        if Native.vehicle(s.taken.driver) == nil then
            local outside = Outside.fallen(s.taken)
            outside.stands = true
            s.outside, s.case.out = outside, true
        end
        parked(s)
        tell("chase.no_arrest", { name = who_is(s) })
        return
    end
    if c ~= nil then
        Custody.resume(c)
        Events.emit("stop.stage", "arrest")
    else
        arrest(charges)
    end
    s.hands = how == "surrendered" and (c == nil or not c.cuffed)
    s.mark = 0
    tell(if how == "caught" then "chase.held" else "chase.caught", { name = who_is(s), charges = names_of(charges, Talk.wanted(s.case)) })
end

-- What the driver just did, see Chase.tick.
local function turn(s: Current, ch: Chase.Chase, what: string)
    local c = s.custody
    if what == "flees" then
        runs(s, ch, Chase.mode(ch) or "foot")
    elseif what == "drives_again" then
        s.runs, State.now.stop.chase = "vehicle", "vehicle"
        tell("chase.drives_again", { name = who_is(s) })
    elseif what == "bails" then
        s.runs, State.now.stop.chase = "foot", "foot"
        Chase.radio(ch, "bailing_out")
        tell("chase.bails", { name = who_is(s) })
    elseif what == "resists" then
        s.resists, s.out_again, s.hands = true, s.outside ~= nil and not s.outside.stands, false
        Talk.close()
        Prompt.drop(s.prompt)
        Hands.drop()
        if s.out_again then
            s.outside = nil
        end
        if c ~= nil then
            Custody.hold(c)
        end
        tell(if Native.vehicle(s.taken.driver) == s.taken.car then "chase.refuses" else "chase.resists", { name = who_is(s) })
    elseif what == "surrendered" or what == "caught" then
        captured(s, ch, what)
        Events.emit("chase.over", what)
    elseif s.runs ~= nil then
        Chase.radio(ch, "lost")
        finish("chase.lost", { name = who_is(s) })
        Events.emit("chase.over", "lost")
    elseif s.resists then -- "complies", or nobody knows any more: the stop goes on
        s.resists = false
        Calm.stop(s.prompt)
        Talk.charge(s.case, if c ~= nil then c.charges else {}, Chase.findings(ch))
        if c ~= nil then
            Custody.resume(c)
        elseif s.out_again then
            s.outside = Outside.begin(s.taken)
        end
        tell("chase.complies", { name = who_is(s) })
    end
end

-- The marker stays where you saw them last.
local function mark_chase(s: Current, ch: Chase.Chase, dt: number)
    s.mark -= dt
    if s.mark > 0 or not ch.seen then
        return
    end
    s.mark = MARK_S
    local x, y, z = Native.position(s.taken.driver)
    if x == nil or y == nil or z == nil then
        return
    elseif s.marker == nil then
        put_marker(s, x, y, z, t("stop.marker"))
    else
        Native.call("MAP::SET_BLIP_COORDS", "i32,v3->b", s.marker, x, y, z)
    end
end

-- Every tick. True while they run or resist: then nothing else goes on.
local function chases(s: Current, me: string, far: number?, dt: number): boolean
    local ch = s.chase
    if ch == nil or (Acting.is_on() and s.runs == nil) or (s.custody ~= nil and s.custody.step == "booking") then
        return false
    end
    local what = Chase.tick(ch, me, dt)
    if what ~= nil then
        turn(s, ch, what)
    end
    if now ~= s or s.chase == nil then
        return true
    elseif s.runs ~= nil then
        s.sure = math.max(0, s.sure - dt)
        mark_chase(s, ch, dt)
        return true
    elseif s.resists then
        if Native.driver(s.taken.car) == s.taken.driver then
            Driving.hold(s.taken, dt)
        end
        Calm.tick(s.prompt, s.taken.driver, ch.case, who_is(s), far ~= nil and far <= TALK_M and Native.vehicle(me) == nil, dt)
        return true
    end
    return false
end

-- What ends a stop by itself. nil = go on.
local function over(s: Current, me: string?, far: number?): string?
    if not duty.on or me == nil or Native.is_dead(me) then
        return "stop.let_go"
    end
    if s.runs ~= nil then
        return nil -- how far they get is up to lfr/pursuit
    end
    s.away = if far ~= nil and far > LEFT_M then s.away + CHECK_S else 0
    return if s.away >= LEFT_S then "stop.too_far" else nil
end

function Stop.start()
    CaseFile.start()
    Checks.start()
    Chase.start()
    Events.on("key.stop", on_key)
    Events.on("services.treated", function(e: any)
        if type(e) == "table" then Lane.helped(e.ped, e.model) end
    end)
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
            WalkIn.stop()
        end
    end)
end

function Stop.tick(dt: number)
    Driving.tick(dt)
    WalkIn.tick(dt)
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
        State.now.stop.acting = Acting.is_on()
        if now ~= s then
            return
        end
    end
    Hands.tick(dt)
    if me ~= nil and chases(s, me, distance(me, s.taken.driver), dt) then
        Focus.drop(driverBox)
        return
    end
    if me == nil or c ~= nil or not s.parked then Focus.drop(driverBox) end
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
            if s.lane ~= nil and far ~= nil and far <= TALK_M and Native.vehicle(me) == nil then Lane.at_window(s.lane) end
            if s.chase ~= nil and not s.approached and far ~= nil and far <= TALK_M and Native.vehicle(me) == nil then
                s.approached = true
                Chase.moment(s.chase, "approach")
            end
            look_at_gun(s, me, far, dt)
            local moving = gets_out(s, dt)
            Gaze.tick(s.taken.driver, me, far, not moving and not Acting.is_on(), dt)
            if not moving then
                offer_talk(s, me, far, dt)
            else
                Focus.drop(driverBox)
            end
        end
        Talk.tick(dt)
        return
    end
    local result = Driving.pull_over(s.taken, dt)
    if result == "parked" then
        parked(s)
        tell("stop.parked")
    elseif result == "failed" then
        finish("stop.failed")
    elseif not s.seeks and Driving.seeks(s.taken) then
        s.seeks = true
        tell("stop.seeks")
    end
end

function Stop.stop(reason: string)
    Focus.drop(driverBox, reason == "shutdown")
    if reason ~= "shutdown" then
        finish("stop.let_go", nil, true)
        Driving.stop()
        WalkIn.stop()
    end
end

return Stop
