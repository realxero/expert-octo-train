--!strict
-- Going on and off duty. On duty the police leave you alone and story missions wait; off duty everything goes back to
-- how it was.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")
local Agencies = require("lfr/data/agencies")
local Places = require("lfr/duty/places")
local Native = require("lfr/world/native")

local Duty: Types.Module = { name = "duty" }

local PROTECT_S = 0.3 -- the game resets the wanted limit and the police bit by itself, so they are set again
local DEFAULT_WANTED_CAP = 5
local CLEAR_MIN_S = 0.5 -- old stars get at least this long to go away...
local CLEAR_MAX_S = 3 -- ...and at most this long
local CONFIRM_S = 6

local duty = State.now.duty
local next_protect = 0.0
local clearing: number? = nil -- seconds since we started to clear stars, nil = no stars to clear
local exempt: string? = nil -- the ped the wanted system ignores because of us
local ignored: string? = nil -- the ped the police ignore because of us
local after = 0.0 -- seconds after the shift in which another body still gets its normal life back
local freed: string? = nil
local AFTER_S = 15
type Confirmation = { left: number, officer: string, driver: string?, prisoner: boolean, chase: boolean, call: boolean, token: number? }
local pending: Confirmation? = nil

-- Switches the wanted system off for one ped. Clearing the stars alone is not enough: a police station gives a new one
-- for trespassing right away, and it blinks (seen in game, 2026-12-23). The game sets nothing back by itself, so
-- another ped (a character switch) or the end of the shift must switch it on again.
local function exempt_from_wanted(ped: string?)
    local old = exempt
    if old ~= nil and old ~= ped and Native.exists(old) then
        Native.call("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b->", old, false)
    end
    exempt = ped
    if ped ~= nil then
        Native.call("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b->", ped, true)
    end
end

-- "The police ignore this one" also belongs to one ped. While you play as an officer your own character still had it, and
-- kept it after the shift: the police came and aimed, but did nothing (seen in game, 2026-12-24).
local function set_ignored(ped: string?)
    local old = ignored
    if old ~= nil and old ~= ped and Native.exists(old) then
        Native.call("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", old, false)
    end
    ignored = ped
    if ped ~= nil then
        Native.call("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", ped, true)
    end
end

-- Everything that keeps the police off one ped, taken back. Also when it was set by the version before a reload.
local function free(ped: string)
    Native.call("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b->", ped, false)
    Native.call("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b->", ped, false)
end

-- Story pause: MISC::SET_MISSION_FLAG. Cleared only when we set it, a real mission may be using it.
local function pause_story(on: boolean)
    if on or duty.story_paused then
        if Native.call("MISC::SET_MISSION_FLAG", "b->", on) then
            if duty.story_paused ~= on then
                Log.info("story missions " .. (if on then "paused" else "back"))
            end
            duty.story_paused = on
        end
    end
end

-- Stars from before the shift. The wanted system must still be on for this: switched off, it freezes the stars as they
-- are and the officers keep coming (seen in game, 2026-12-23).
local function start_clearing(ped: string)
    clearing = 0
    exempt_from_wanted(nil)
    Native.call("LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED", "h,b->", ped, false)
    Native.call("LAW::_END_LAW_RESPONSE_FOR_PED", "h->", ped)
end

local function stars_of(ped: string): number
    local ok, stars = Native.call("PLAYER::GET_PLAYER_WANTED_LEVEL", "h->i32", ped)
    return if ok and type(stars) == "number" then stars else 0
end

-- One tick of clearing. Done when the game says there are none left.
local function clear_stars(ped: string, dt: number)
    local t = (clearing or 0) + dt
    clearing = t
    local stars = stars_of(ped)
    Native.call("PLAYER::SET_PLAYER_WANTED_LEVEL", "h,i32->", ped, 0)
    Native.call("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
    if (stars == 0 and t >= CLEAR_MIN_S) or t >= CLEAR_MAX_S then
        clearing = nil
        exempt_from_wanted(ped)
        Log.info(string.format("duty: wanted system off after %.1f s, stars left: %d", t, stars))
    end
end

local function protect(ped: string)
    if clearing == nil then
        exempt_from_wanted(ped)
    end
    Native.call("PLAYER::SET_MAX_WANTED_LEVEL", "i32->", 0)
    set_ignored(ped)
    Native.call("PLAYER::CLEAR_PLAYER_WANTED_LEVEL", "h->", ped)
    pause_story(Settings.get("pause_story"))
end

local function give_back(ped: string?)
    clearing = nil
    exempt_from_wanted(nil)
    set_ignored(nil)
    if ped ~= nil then
        free(ped)
    end
    local body = State.now.kit.body
    if body ~= nil and Native.exists(body.own) then
        free(body.own) -- who waits for you to come back
    end
    freed, after = ped, AFTER_S
    Native.call("PLAYER::SET_MAX_WANTED_LEVEL", "i32->", duty.saved_wanted_cap or DEFAULT_WANTED_CAP)
    duty.saved_wanted_cap = nil
    pause_story(false)
end

-- Why you cannot go on duty right now (a text id), or nil.
local function refusal(ped: string?): string?
    if vise.exports.has("leonida_responder.register_callouts") then
        return "duty.refused.old_mod"
    elseif ped == nil or not State.now.player.visible then
        return "duty.refused.not_ready"
    elseif Native.is_dead(ped) then
        return "duty.refused.dead"
    end
    return nil
end

-- `at`: the agency whose station marker was used, nil from the menu or a key.
local function go_on(at: string?)
    local ped = State.now.player.ped
    local why = refusal(ped)
    if why ~= nil or ped == nil then
        Log.info("duty: refused, " .. tostring(why))
        Events.emit("duty.refused", why)
        return
    end
    local ok, cap = Native.call("PLAYER::GET_MAX_WANTED_LEVEL", "->i32")
    duty.saved_wanted_cap = if ok and type(cap) == "number" and cap > 0 then cap else DEFAULT_WANTED_CAP
    local x, y = Native.position(ped)
    local place = if at == nil and x ~= nil and y ~= nil then Places.nearest(x, y) else nil
    local agency = Agencies.get(at or (if place ~= nil then place.agency else nil))
    duty.agency = if agency ~= nil then agency.id else nil
    duty.on = true
    next_protect = PROTECT_S
    start_clearing(ped)
    protect(ped)
    Log.info("duty: on, " .. (if agency ~= nil then agency.name else "no agency"))
    Events.emit("duty.changed", { on = true, agency = agency, station = at ~= nil })
end

local function go_off()
    duty.on, duty.agency = false, nil
    give_back(State.now.player.ped)
    Log.info("duty: off")
    Events.emit("duty.changed", { on = false, agency = nil, station = false })
end

local function on_call(): boolean
    local stage = State.now.call.stage
    return stage == "en_route" or stage == "on_scene"
end

local function same_work(q: Confirmation): boolean
    local now = State.now
    return now.player.ped == q.officer and now.stop.driver == q.driver and now.custody.on == q.prisoner
        and (now.stop.chase ~= nil) == q.chase and on_call() == q.call and (not q.call or now.call.token == q.token)
end

-- Only a player request comes through here. Removal and the modules' emergency cleanup do not wait for a second press.
local function confirmed(): boolean
    local now = State.now
    local ped, stop, prisoner, call = now.player.ped, now.stop, now.custody.on, on_call()
    if not prisoner and stop.driver == nil and stop.chase == nil and not call then
        return true
    elseif ped == nil or Native.is_dead(ped) then
        return true
    end
    local q = pending
    if q ~= nil and same_work(q) then
        return q.left < CONFIRM_S -- duplicate input in one tick is still only one press
    end
    local effects: { string } = {}
    if prisoner then
        table.insert(effects, Text.t("duty.confirm.prisoner"))
    end
    if stop.chase ~= nil then
        table.insert(effects, Text.t("duty.confirm.chase"))
    elseif stop.driver ~= nil and not prisoner then
        table.insert(effects, Text.t("duty.confirm.stop"))
    end
    if call then
        table.insert(effects, Text.t("duty.confirm.call"))
    end
    local choice: Confirmation = { left = CONFIRM_S, officer = ped, driver = stop.driver, prisoner = now.custody.on,
        chase = stop.chase ~= nil, call = call, token = now.call.token }
    pending = choice
    Events.emit("notice", { topic = "duty", id = "duty.confirm", slow = true,
        values = { effect = table.concat(effects, " "), seconds = CONFIRM_S } })
    return false
end

local function toggle(at: string?)
    if duty.on and not confirmed() then
        return
    end
    pending = nil
    if duty.on then
        go_off()
    else
        go_on(at)
    end
end

function Duty.start()
    Events.on("stop.stage", function(stage: any)
        if stage == nil or stage == "pulling_over" then
            pending = nil -- the same driver can be stopped again
        end
    end)
    Events.on("key.duty", function()
        toggle(nil)
    end)
    Events.on("duty.toggle", function()
        toggle(nil)
    end)
    Events.on("duty.at_station", function(e: any)
        toggle(e.agency)
    end)
    if duty.on then
        Log.info("duty: still on after the reload")
    end
end

function Duty.tick(dt: number)
    local q = pending
    if q ~= nil then
        q.left -= dt
        if q.left <= 0 or not duty.on or not State.now.player.visible or not same_work(q) then
            pending = nil
        end
    end
    local ped = State.now.player.ped
    if not duty.on then
        -- the officer's body goes a moment after the shift: the one you come back to is freed as the player, too
        if after > 0 then
            after -= dt
            if ped ~= nil and ped ~= freed then
                freed = ped
                free(ped)
                Log.info("duty: the police see you as before")
            end
        end
        return
    end
    next_protect -= dt
    if ped == nil then
        return
    end
    if clearing ~= nil then
        clear_stars(ped, dt)
    elseif stars_of(ped) > 0 then
        Log.once("duty.stars", "duty: star(s) came up on duty, clearing them")
        start_clearing(ped)
    end
    if next_protect <= 0 then
        next_protect = PROTECT_S
        protect(ped)
    end
end

function Duty.stop(reason: string)
    pending = nil
    -- "reload": the next version stays on duty. "shutdown": the game no longer takes calls.
    if reason == "removed" and duty.on then
        duty.on = false
        give_back(Native.player_ped())
    end
end

return Duty
