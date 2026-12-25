--!strict
-- Light bar and siren, each on its own: the bar can flash without the siren. What you see and hear needs no message.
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
local Arrow = require("lfr/duty/arrow")
local BarSide = require("lfr/duty/bar_side")
local Lamps = require("lfr/duty/lamps")
local Siren = require("lfr/duty/siren")

local Lights: Types.Module = { name = "lights" }

-- The game's five flash patterns by the names it has for them (from ViceNativeELS, MIT). A car has only some of them, and
-- one that it does not have stays dark although the game says it is on. 2 is the yellow lamps, see duty/arrow.
local PATTERNS = { 1, 3, 4, 5 }
local HASHES = { 0x4033CB99, 0xD3E033B7, 0x30A142F2, 0x4B149EA1, 0x27C96086 }
-- Yellow next to red and blue only at walking speed, to direct traffic: on below the first, off above the second.
local SLOW, NOT_SLOW = 2.24, 3.6 -- m/s: 5 and 8 miles an hour
local MUTE_S = 1
local CHECK_S = 0.9
local CHIRP_S = 0.8
local ASK_S = 1
local LONG_S = 0.3 -- between the steps of switching over

local duty = State.now.duty

local car: string? = nil -- the one these are about
local pattern = 0 -- 0 = off
local sound = false
local favourite = 1
local own: { number } = PATTERNS -- those this car has
local has_yellow: boolean? = nil -- pattern 2, nil = the game did not say (yet)
local ask_yellow = 0.0 -- until it is asked again
local next_mute, check = 0.0, 0.0
local amber = Lamps.OFF -- the side whose yellow lamps are on
local has_first = true -- pattern 1, the one that can show a single side
local slow = true
local fixes = 0
local steps: { { wait: number, go: (string) -> () } } = {}
local left_behind: { { car: string, wait: number } } = {} -- cars you changed from, their last lamps still have to go off

local function say(id: string)
    Events.emit("notice", { topic = "lights", id = id })
end

-- The game's lamp groups of the bar: pattern 1's, and those of the others (from VIbrant). Switched on by hand, as the
-- plugin has to, a group stays lit whatever the pattern says (seen in game, 2026-12-24). And switched off by hand it stays
-- dark whatever the pattern says: after a turn signal the car said "lit" and red and blue were gone (seen, 2026-12-25). So the
-- game gets each of them back.
local GROUPS = { 0xC84B7B84, 0xAF0295EA, 0x3DDD5275, 0x1B56E8B8 }
local touched: string? = nil -- the car whose groups the plugin has switched

local function by_hand(c: string, group: number): boolean
    local ok, flag = Native.call("VEHICLE::_GET_LIGHTS_FLAG", "h,u32->b", c, group)
    return ok and flag == true
end

local function release(c: string)
    if touched == c then
        touched = nil
    end
    for _, group in GROUPS do
        if by_hand(c, group) then
            -- What the on/off means here is not known: the second one only when the first did not help.
            for _, on in { false, true } do
                Native.call("VEHICLE::_SET_LIGHTS_TO_CONTROL_INPUT_STATE", "h,u32,b,i32,i32->", c, group, on, 0, 0)
                if not by_hand(c, group) then
                    break
                end
            end
            Log.info(string.format("lights: group %08X %s", group,
                if by_hand(c, group) then "could not be given back to the game" else "given back to the game"))
        end
    end
end

local function bar(c: string, n: number)
    if n > 0 and touched == c then
        release(c)
    end
    Native.call("VEHICLE::_SET_EMERGENCY_VEHICLE_SIREN_STATE", "h,i32,i32,i32->", c, n, 0, 0)
end

local function mute(c: string, on: boolean)
    Native.call("VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS", "h,b->", c, on)
end

local function switch(c: string, on: boolean)
    Native.call("VEHICLE::_SET_VEHICLE_SPECIAL_LIGHTS", "h,b->", c, on)
end

-- Lit, loud, and whether the game answered about the sound at all.
local function is_on(c: string): (boolean, boolean, boolean)
    local _, lit = Native.call("VEHICLE::IS_VEHICLE_SIREN_ON", "h->b", c)
    local ok, loud = Native.call("VEHICLE::IS_VEHICLE_SIREN_AUDIO_ON", "h->b", c)
    return lit == true, loud == true, ok and type(loud) == "boolean"
end

local function engine(c: string)
    local ok, runs = Native.call("VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING", "h->b", c)
    if ok and runs ~= true then
        Native.call("VEHICLE::SET_VEHICLE_ENGINE_ON", "h,b,b,b->", c, true, true, false)
    end
end

local function has_pattern(c: string, n: number): boolean
    local ok, has = Native.call("VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT", "h,u32->b", c, HASHES[n])
    return not ok or has ~= false
end

-- The game's own yellow is only used after a clear yes. No answer is not a no: it is asked again, see follow_arrow.
local function read_yellow(c: string)
    local ok, has = Native.call("VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT", "h,u32->b", c, HASHES[Arrow.PATTERN])
    has_yellow = if ok and type(has) == "boolean" then has else nil
    ask_yellow = ASK_S
end

local function read_patterns(c: string)
    local list: { number } = {}
    for _, n in PATTERNS do
        if has_pattern(c, n) then
            table.insert(list, n)
        end
    end
    read_yellow(c)
    has_first = has_pattern(c, 1)
    Log.info(string.format("lights: this car has the patterns %s, yellow %s", table.concat(list, " "),
        if has_yellow == nil then "unknown" else tostring(has_yellow)))
    own = if #list > 0 then list else PATTERNS
    favourite = if table.find(own, favourite) ~= nil then favourite else own[1]
end

-- The game's own siren is silent when it should be, and while one of our own sounds plays in its place.
local function silent(): boolean
    return not sound or Siren.custom()
end

local arrow = false -- the turn signal runs, which is the plugin's work
local alone = false -- on the whole bar, the emergency lights are off

local function yellow_off()
    if arrow then
        Lamps.clear()
    end
    amber, arrow, alone = Lamps.OFF, false, false
end

local function settled()
    check, fixes = CHECK_S, 0
    Log.info(string.format("lights: pattern %d, siren %s", pattern, tostring(sound)))
end

-- Only while the bar is off.
local function leftovers(c: string)
    for _, group in GROUPS do
        local ok, lit = Native.call("VEHICLE::_GET_LIGHTS_STATE", "h,u32->b", c, group)
        if ok and lit == true then
            Native.call("VEHICLE::_SET_LIGHTS_STATE", "h,u32,b,i32,i32->", c, group, false, 0, 0)
            Log.info(string.format("lights: group %08X was still lit, switched off", group))
        end
    end
    release(c)
end

-- The flash pattern the bar has now. The turn signal on the whole bar needs none.
local function shown(): number
    return if amber == Lamps.OFF then pattern elseif alone then 0 elseif arrow then 1 else Arrow.PATTERN
end

local function off(c: string)
    table.clear(steps)
    yellow_off()
    bar(c, 0)
    switch(c, false)
    Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", c, false)
    table.insert(steps, { wait = LONG_S, go = leftovers })
    pattern, sound, Arrow.by_hand = 0, false, Lamps.OFF
end

-- A car whose lights are yours from now on.
local function adopt(c: string)
    local before = car
    if before ~= nil and before ~= c and (shown() > 0 or amber ~= Lamps.OFF or #steps > 0) and Native.exists(before) then
        -- nothing looks after that one any more: its siren would come back, and the end of the shift would not reach it
        off(before)
        table.insert(left_behind, { car = before, wait = LONG_S })
        Log.info("lights: another car, those of the one before are off")
    end
    yellow_off()
    table.clear(steps)
    car, slow = c, true
    Arrow.by_hand = Lamps.OFF
    Arrow.forget()
    BarSide.forget()
    read_patterns(c)
    -- switched on with the game's own button before?
    local lit, loud = is_on(c)
    pattern, sound = if lit then favourite else 0, lit and loud
    if not lit then
        release(c) -- from a version of this script before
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
        return nil -- on foot these buttons are the game's
    elseif c ~= car then
        if not Parts.is_emergency(c) then
            say("lights.none")
            return nil
        end
        adopt(c)
    end
    return c
end

local function flash(c: string, n: number)
    engine(c)
    Native.call("VEHICLE::SET_VEHICLE_KEEP_ENGINE_ON_WHEN_ABANDONED", "h,b->", c, true)
    yellow_off()
    pattern, favourite = n, n
    bar(c, n)
    mute(c, silent())
    next_mute = MUTE_S
end

-- The siren off, the light bar stays.
local function quiet(c: string)
    table.clear(steps)
    sound = false
    flash(c, if pattern > 0 then pattern else favourite)
    settled()
end

-- Another pattern. A lit bar goes dark when it gets one at once, so it is switched off for a moment.
local function change(c: string, n: number)
    table.clear(steps)
    local lit = shown() > 0 or amber ~= Lamps.OFF
    yellow_off()
    pattern, favourite = n, n -- the turn signal comes back by itself, see follow_arrow
    if lit then
        bar(c, 0)
        table.insert(steps, { wait = LONG_S, go = function(now: string)
            flash(now, n)
        end })
    else
        flash(c, n)
    end
    settled()
end

local function toggle_lights()
    local c = current()
    if c == nil then
        return
    elseif sound then
        quiet(c)
    elseif pattern > 0 then
        off(c)
        settled()
    else
        change(c, favourite)
    end
end

local function next_pattern()
    local c = current()
    if c == nil then
        return
    end
    change(c, if pattern == 0 then favourite else own[(table.find(own, pattern) or 0) % #own + 1])
end

local function toggle_siren()
    local c = current()
    if c == nil then
        return
    elseif sound then
        quiet(c)
        return
    end
    engine(c)
    -- the siren only starts from a clean state
    table.clear(steps)
    yellow_off()
    sound = true
    local n = if pattern > 0 then pattern else favourite
    pattern = n
    bar(c, 0)
    table.insert(steps, { wait = LONG_S, go = function(now: string) switch(now, false) end })
    table.insert(steps, { wait = LONG_S, go = function(now: string)
        mute(now, silent())
        switch(now, true)
    end })
    table.insert(steps, { wait = LONG_S, go = function(now: string) flash(now, n) end })
    settled()
    check = CHECK_S * 2
end

-- Lights and siren together, and both off again.
local function toggle_both()
    local c = current()
    if c ~= nil and sound then
        off(c)
        settled()
    elseif c ~= nil then
        toggle_siren()
    end
end

-- can() allows a request, not a guarantee that the plugin knows this car. The plugin checks its pattern-1
-- lamp table and can refuse it; the game's pattern 2 is independent of that request.
local function directional(c: string): boolean
    return has_first and Lamps.can(c)
end

-- The turn signal from the menu, one step on. It lasts until it is taken back or the lights go off.
local function toggle_yellow()
    local c = current()
    if c == nil then
        return
    end
    local sides = directional(c)
    if not sides and has_yellow == nil then
        read_yellow(c)
    end
    if not sides and not has_yellow then
        Arrow.by_hand = Lamps.OFF
        return
    end
    -- off, left, right, both; without the plugin only off and both
    Arrow.by_hand = if sides then (Arrow.by_hand + 1) % 4 elseif Arrow.by_hand == Lamps.OFF then Lamps.BOTH else Lamps.OFF
end

local function chirp()
    local c = current()
    if c == nil or sound then
        return
    end
    engine(c)
    mute(c, false)
    Native.call("AUDIO::BLIP_SIREN", "h->", c)
    next_mute = CHIRP_S -- a lit bar goes silent again after this
    Log.info("lights: chirp")
end

local function hazards()
    local c = current()
    if c ~= nil then
        Arrow.hazards(c)
    end
end

-- Another siren sound without the menu, while you hear it.
local function next_siren()
    if current() ~= nil and sound then
        Events.emit("siren.next")
    end
end

function Lights.start()
    Events.on("key.lights", toggle_lights)
    Events.on("key.light_pattern", next_pattern)
    Events.on("key.siren", toggle_siren)
    Events.on("key.code3", toggle_both)
    Events.on("key.chirp", chirp)
    Events.on("key.hazards", hazards)
    Events.on("key.siren_sound", next_siren)
    Events.on("lights.yellow", toggle_yellow)
    Events.on("bar.swap", function()
        local c = current()
        if c ~= nil then
            BarSide.swap(c)
            if arrow then
                table.clear(steps)
                yellow_off() -- follow_arrow starts it again, the other way round
            end
        end
    end)
    Events.on("siren.changed", function()
        if car ~= nil and sound and Native.exists(car) then
            mute(car, silent())
            if not silent() then
                -- The game's siren takes over, often long after the last look at the car: look again.
                check, fixes = math.max(check, CHECK_S), 0
            end
        end
    end)
    Events.on("duty.changed", function(e: any)
        if not e.on and car ~= nil and Native.exists(car) and (shown() > 0 or amber ~= Lamps.OFF) then
            off(car)
        end
    end)
end

-- L3 is the horn, and in a police car the game's own light bar button. On duty it is ours, so the game is asked to leave
-- it alone, which holds for one tick.
local HORN = vise.joaat("INPUT_VEH_HORN")
local seat: string? = nil
local seat_is_police = false

local function look_at_seat(me: string)
    local c = Native.vehicle(me)
    if c ~= seat then
        seat = c
        seat_is_police = c ~= nil and (c == State.now.kit.car or Parts.is_emergency(c))
        if c ~= nil and seat_is_police and c ~= car and Parts.is_emergency(c) then
            adopt(c) -- so the bar follows the blinker without a button pressed first
        end
    end
    if seat_is_police and State.now.pad then
        Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, HORN, true)
    end
end

local function is_slow(c: string): boolean
    local ok, speed = Native.call("ENTITY::GET_ENTITY_SPEED", "h->f32", c)
    if ok and type(speed) == "number" then
        slow = speed < (if slow then NOT_SLOW else SLOW)
    end
    return slow
end

-- The turn signal, as long as the blinker or the menu wants it:
--   emergency lights off   the whole bar, front and back
--   on, at walking speed   an arrow at the back, red and blue in front: directing traffic
--   on, faster             nothing yellow
-- Not with the siren on: changing the pattern would interrupt it.
local function follow_arrow(c: string)
    if sound then
        return
    end
    if has_yellow == nil and ask_yellow <= 0 then
        read_yellow(c)
    end
    local sides = directional(c)
    if not sides and not has_yellow then
        Arrow.by_hand = Lamps.OFF -- a refused plugin request cannot fall back on a missing native pattern
    end
    local want = if sides or has_yellow then Arrow.wanted(c) else Lamps.OFF
    local whole = pattern == 0
    if want ~= Lamps.OFF and not whole and not is_slow(c) then
        want = Lamps.OFF
    end
    local runs = want ~= Lamps.OFF and sides
    if want ~= Lamps.OFF and not runs then
        -- all the game has: both sides, with white to the front. Not for a mere blinker.
        want = if not has_yellow or (whole and Arrow.by_hand == Lamps.OFF) then Lamps.OFF else Lamps.BOTH
    end
    whole = whole and runs
    if want == amber and runs == arrow and whole == alone then
        return
    elseif runs and arrow and whole == alone then -- only the other way
        amber = want
        Lamps.show(c, want, whole)
        return
    end
    yellow_off()
    bar(c, 0)
    amber, arrow, alone = want, runs, whole
    if want == Lamps.OFF and pattern == 0 then
        switch(c, false)
        table.insert(steps, { wait = LONG_S, go = leftovers })
        return
    end
    table.insert(steps, { wait = LONG_S, go = function(now: string)
        if amber ~= Lamps.OFF then
            engine(now)
        end
        if not alone then
            bar(now, shown())
            mute(now, true)
        end
        if arrow then
            touched = now
            Lamps.show(now, amber, alone)
        end
        Log.info(string.format("lights: turn signal %d, %s", amber, if not arrow then "the game's" elseif alone then "whole bar" else "back"))
    end })
end

-- What the car really does. The game's own button can have changed it at the same time.
local function compare(c: string)
    local lit, loud, heard = is_on(c)
    Log.info(string.format("lights: the car says lit %s, loud %s", tostring(lit), tostring(loud)))
    if fixes >= 2 or (loud == not silent() and (lit or shown() == 0) and (shown() > 0 or not lit)) then
        return
    end
    fixes += 1
    check = CHECK_S
    if shown() == 0 then
        off(c)
    elseif loud and silent() then
        mute(c, true)
    elseif not lit then
        bar(c, shown())
    elseif heard and not loud and not silent() then
        -- Only the mute flag, which is apart from the lights: switching a lit bar off and on again is not needed for it.
        mute(c, false)
    end
end

local told = Lamps.OFF

local function publish()
    if Arrow.by_hand ~= told then
        told = Arrow.by_hand
        Events.emit("arrow.changed") -- for the menu
    end
    local now = State.now.lights
    now.car, now.flashing, now.yellow, now.siren = car, shown() > 0 or amber ~= Lamps.OFF, amber, sound
    -- Selected R/B command, not verified physical lamps.
    now.red_blue = pattern > 0
end

local function finish_left_behind(dt: number)
    for i = #left_behind, 1, -1 do
        local old = left_behind[i]
        old.wait -= dt
        if old.wait <= 0 or old.car == car then
            table.remove(left_behind, i)
            if old.car ~= car and Native.exists(old.car) then
                leftovers(old.car)
            end
        end
    end
end

function Lights.tick(dt: number)
    if #left_behind > 0 then
        finish_left_behind(dt)
    end
    publish()
    local me = State.now.player.ped
    if me ~= nil and duty.on then
        look_at_seat(me)
    end
    local c = car
    if c == nil then
        return
    elseif not Native.exists(c) then
        yellow_off()
        car, pattern, sound, Arrow.by_hand = nil, 0, false, Lamps.OFF
        table.clear(steps)
        return
    end
    ask_yellow = math.max(0, ask_yellow - dt)
    if duty.on then
        Arrow.watch(c) -- also during the steps and with the siren on, so that no change of side is missed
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
    if shown() > 0 and silent() then
        next_mute -= dt
        if next_mute <= 0 then
            next_mute = MUTE_S
            mute(c, true)
        end
    end
    if check > 0 then
        check -= dt
        if check <= 0 then
            compare(c)
        end
    elseif duty.on then
        follow_arrow(c)
    end
end

function Lights.stop(reason: string)
    if reason == "shutdown" then
        return
    end
    -- No tick comes after this one, so the last lamps cannot wait for their moment.
    finish_left_behind(math.huge)
    local c = car
    if c ~= nil and (shown() > 0 or amber ~= Lamps.OFF or #steps > 0) and Native.exists(c) then
        off(c)
        leftovers(c)
        table.clear(steps)
    end
end

return Lights
