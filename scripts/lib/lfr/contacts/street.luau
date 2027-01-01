--!strict
-- A voluntary conversation with an ordinary passer-by. We never claim a person, stop them from walking,
-- create a record, or infer anything about their identity or conduct from a refusal.
local Types = require("lfr/core/types")
local Settings = require("lfr/core/settings")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Ambient = require("lfr/voice/ambient")
local Assigned = require("lfr/voice/assigned")
local Focus = require("lfr/contacts/focus")
local Log = require("lfr/core/log")
local Nearby = require("lfr/world/nearby")
local Places = require("lfr/duty/places")
local Agencies = require("lfr/data/agencies")
local Models = require("lfr/data/people_models")
local Known = require("lfr/stop/known")
local Lookup = require("lfr/stop/lookup")
local Portrait = require("lfr/cad/portrait")
local GameUI = require("game_ui")

local Street = { name = "street", start = nil :: any, tick = nil :: any, stop = nil :: any }
Street.random = math.random :: () -> number

local t, now = Text.t, State.now
local TALK_M, LEAVE_M, TIME_S, AGAIN_S = 3, 5, 20, 8
local WAYS = { "way.n", "way.ne", "way.e", "way.se", "way.s", "way.sw", "way.w", "way.nw" }
local NO_CAR = string.rep("\0", 16)
local civilian: { [string]: boolean } = {}
for _, model in Models do civilian[model] = true end

type Guest = {
    binding: Assigned.Binding, change: (() -> ())?,
    me: string, ped: string, model: string, left: number, wait: number, check: number,
    focused: boolean?, introduced: boolean?, open: boolean, ticket: number, choice: number?, asked: { [number]: boolean },
}
local guest: Guest? = nil
local box = Focus.new()
local running, requested, cooldown = false, false, 0.0

local function notice(id: string)
    Events.emit("notice", { topic = "street", id = id })
end

-- Data-only callbacks. The actor is checked again from the tick before each answer.
local function finish(shutdown: boolean)
    local g = guest
    Focus.drop(box, shutdown)
    requested, guest = false, nil
    if g == nil then return end
    if now.call.with == g.ped then
        now.call.with, now.call.talking = nil, false
    end
    if g.open and not shutdown then
        g.open = false
        GameUI.close_menu()
    end
end

local function on_foot(ped: string): boolean
    local ok, car = Native.call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
    if not ok or (car ~= nil and car ~= NO_CAR) then return false end
    local alive, dead = Native.call("PED::IS_PED_DEAD_OR_DYING", "h,b->b", ped, true)
    local quiet, shooting = Native.call("PED::IS_PED_SHOOTING", "h->b", ped)
    return alive and dead == false and quiet and shooting == false
end

local function free(me: string): boolean
    return now.duty.on and now.player.visible and not now.computer and not now.custody.on and now.stop.driver == nil
        and now.stop.chase == nil and not now.stop.acting and now.call.stage == nil and Native.exists(me) and on_foot(me)
end

local function distance(me: string, ped: string): number
    local x, y, z = Native.position(me)
    local a, b, c = Native.position(ped)
    if x == nil or y == nil or z == nil or a == nil or b == nil or c == nil then return math.huge end
    local d = math.sqrt((x - a)^2 + (y - b)^2 + (z - c)^2)
    return if d >= 0 then d else math.huge
end

-- Same model pool as the callouts. A failed cop, mission, life or sight query never means permission.
local function willing_candidate(me: string, ped: string): boolean
    local ok, cop = Native.call("PED::_IS_PED_A_COP", "h->b", ped)
    if not ok or cop ~= false then return false end
    local known, mission = Native.call("ENTITY::IS_ENTITY_A_MISSION_ENTITY", "h->b", ped)
    if not known or mission ~= false or not on_foot(ped) then return false end
    local clear, visible = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_ENTITY", "h,h,b,b->b", me, ped, true, false)
    return clear and visible == true
end

local function candidate(me: string, ped: string, model: string): Guest
    return { binding = Assigned.new(), me = me, ped = ped, model = model, left = TIME_S, wait = 0.25, check = 0.2,
        open = false, ticket = 0, choice = nil, asked = {} }
end

local function nearest(me: string): Guest?
    local found: Guest? = nil
    local best = TALK_M
    for _, ped in Nearby.people(me) do
        if ped == me or not Native.exists(ped) then continue end
        local d = distance(me, ped)
        if d > best then continue end
        local model = Native.model(ped)
        if model ~= nil and civilian[model] and willing_candidate(me, ped) then
            best = d
            found = candidate(me, ped, model)
        end
    end
    return found
end

local function say(question: string, response: string, reply: string?, fragment: boolean?)
    local g = guest
    Events.emit("speech", { title = t("street.person"), reply = reply, fragment = fragment, farewell = reply == "bye",
        binding = if g then g.binding else nil,
        body = t("talk.you", { line = question }) .. "\n" .. response })
end

local function respond(g: Guest, choice: number)
    if choice == 1 then
        if Street.random() < 0.5 then
            say(t("street.welfare"), t("street.fine"), "thanks", true)
        else
            say(t("street.welfare"), t("street.heat"))
        end
    elseif choice == 2 then
        if Street.random() < 0.3 then
            say(t("street.ask_name"), t("street.private"))
        else
            local name = Known.of(g.ped, g.model, nil).person.name
            g.introduced = true
            say(t("street.ask_name"), t("street.name", { name = string.match(name, "^%S+") or name }))
        end
    elseif choice == 3 then
        local x, y = Native.position(g.me)
        if x == nil or y == nil then finish(false); return end
        local place, m = Places.nearest(x, y)
        if place == nil then finish(false); return end
        local agency = Agencies.get(place.agency)
        if agency == nil then finish(false); return end
        local angle = math.atan2(place.x - x, place.y - y)
        local way = WAYS[math.floor(angle / (math.pi / 4) + 0.5) % 8 + 1]
        local line = if m < 81 then t("street.station.near", { agency = agency.name })
            else t("street.station", { agency = agency.name, way = t(way), miles = string.format("%.1f", m / 1609) })
        say(line, t("street.thanks"), "thanks")
    elseif choice == 4 and g.introduced then
        local who = Known.of(g.ped, g.model, nil).person
        if Street.random() < 0.3 then
            say(t("street.ask_id"), t("street.private"))
        elseif who.license == "license.none" or who.license == "license.not_carried" then
            say(t("street.ask_id"), t("street.no_id"))
        else
            say(t("street.ask_id"), t("street.show_id"))
            Lookup.hold(who)
            Portrait.offer(who, g.ped)
            Events.emit("notice", { topic = "call.id", id = "call.id", slow = true,
                values = { name = who.name, age = who.age, license = t("paper.shown") } })
        end
    end
    g.asked[choice] = true
    g.wait = 0.4
end

local function show(g: Guest)
    local rows: { any } = {
        { text = t("street.welfare"), enabled = not g.asked[1] },
        { text = t("street.ask_name"), enabled = not g.asked[2] },
        { text = t("street.directions"), enabled = not g.asked[3] },
        { text = t("street.ask_id"), enabled = g.introduced == true and not g.asked[4] },
        { text = t("street.leave"), enabled = true },
    }
    local label, change = Assigned.option(g.binding, g.ped)
    g.change = change
    if label and change then table.insert(rows, { text = label, enabled = true }) end
    g.ticket += 1
    local ticket = g.ticket
    local function choose(i: number)
        if guest == g and g.open and ticket == g.ticket and rows[i] ~= nil and rows[i].enabled then
            g.open, g.choice = false, i
        end
    end
    local first = 1
    while not rows[first].enabled do first += 1 end
    local ok = GameUI.menu(rows, { highlight = first, on_select = choose, on_cancel = function() choose(5) end })
    if ok then
        g.open = true
    else
        finish(false)
        notice("street.unavailable")
    end
end

local function begin(g: Guest): boolean
    guest = g
    Lookup.hold(nil)
    now.call.talking, now.call.with = true, g.ped
    cooldown = AGAIN_S
    if Street.random() < 0.2 then
        say(t("street.greet"), t("street.decline"), "bye", true)
        finish(false)
        return false
    end
    if Ambient.enabled() then
        Events.emit("speech", { title = t("street.person"), body = t("street.hello"), reply = "hello" })
    end
    return true
end

local function goodbye()
    if Ambient.enabled() then
        local g = guest
        Events.emit("speech", { title = t("street.person"), body = t("street.goodbye"), reply = "bye",
            binding = if g then g.binding else nil, farewell = true })
    end
    finish(false)
end

-- The native focus is independent of the short model list used by the
-- nearest-person menu. Verify human, non-player, civilian and line of sight.
-- A person can walk away without leaving a record, even after answering.
local function focus(me: string?, current: Guest?, dt: number)
    local function cancel()
        if current ~= nil then finish(false) else Focus.drop(box) end
    end
    if me == nil or not running or not now.duty.on or not now.player.visible or now.computer or now.custody.on
        or now.stop.driver ~= nil or now.stop.chase ~= nil or now.stop.acting or now.call.stage ~= nil
        or (current == nil and (cooldown > 0 or now.call.talking)) then cancel(); return end
    local ped = Focus.target()
    if ped == nil or ped == me or (current ~= nil and ped ~= current.ped) or not free(me)
        or distance(me, ped) > TALK_M or not willing_candidate(me, ped) or GameUI.is_menu_open() then
        cancel()
        return
    end
    local human, yes = Native.call("PED::IS_PED_HUMAN", "h->b", ped)
    local known, player = Native.call("PED::IS_PED_A_PLAYER", "h->b", ped)
    local model = Native.model(ped)
    if not human or yes ~= true or not known or player ~= false or model == nil
        or (current ~= nil and (current.me ~= me or model ~= current.model or now.call.with ~= ped)) then
        cancel()
        return
    end
    local g = current or candidate(me, ped, model)
    if current ~= nil then
        g.left -= dt
        if g.left <= 0 then finish(false); return end
        g.wait -= dt
        if g.wait > 0 then return end
    end
    local labels: { string }, choices: { number } = {}, {}
    local function add(i: number, label: string)
        if g.asked[i] then return end
        table.insert(labels, t(label))
        table.insert(choices, i)
    end
    if g.introduced then add(4, "focus.id") else add(2, "focus.name") end
    add(1, "focus.welfare")
    add(3, "focus.directions")
    if current ~= nil and #labels < 3 then add(5, "focus.leave") end
    local picked, available = Focus.poll(box, ped, model, labels, dt)
    if not available and current ~= nil then finish(false); notice("street.unavailable"); return end
    if picked == nil then return end
    local choice = choices[picked]
    if choice == nil or Focus.target() ~= ped or Native.model(ped) ~= model then cancel(); return end
    if current == nil then
        g.focused = true
        if not begin(g) then return end
    end
    Log.info("contact: focused question " .. tostring(choice))
    if choice == 5 then
        goodbye()
    else
        respond(g, choice)
        g.wait = 0.75
    end
end

function Street.start()
    running = true
    Events.on("contact.request", function()
        if running and guest == nil then requested = true end
    end)
    Events.on("duty.changed", function()
        finish(false)
    end)
    Events.on("stop.stage", function(stage: any)
        if stage ~= nil then finish(false) end
    end)
    Events.on("module.failed", function(name: any)
        if name == Street.name then
            running = false
            finish(false)
        end
    end)
end

function Street.tick(dt: number)
    cooldown = math.max(0, cooldown - dt)
    local me, g = now.player.ped, guest
    if requested then
        requested = false
        Focus.drop(box)
        if me == nil or not free(me) or now.call.talking then notice("street.busy"); return end
        if cooldown > 0 then notice("street.wait"); return end
        g = nearest(me)
        if g == nil then notice("street.none"); return end
        begin(g)
        return
    end
    if g == nil or g.focused then
        if Settings.get("focus_contact") then focus(me, g, dt)
        elseif g ~= nil then finish(false)
        elseif box.target ~= nil then Focus.drop(box) end
        return
    end
    g.left -= dt
    local choice = g.choice
    if g.left <= 0 or me == nil or me ~= g.me or not now.duty.on or not now.player.visible or now.call.stage ~= nil
        or now.custody.on or now.stop.driver ~= nil or now.call.with ~= g.ped then
        finish(false)
        return
    end
    g.check -= dt
    g.wait -= dt
    -- While the menu stands, sample the world five times per second. Always recheck on actions and reopens.
    if choice == nil and g.check > 0 and (g.open or g.wait > 0) then return end
    g.check = 0.2
    if not free(me) or not Native.exists(g.ped) or Native.model(g.ped) ~= g.model
        or distance(me, g.ped) > LEAVE_M or not willing_candidate(me, g.ped) then
        finish(false)
        return
    end
    if choice == 5 then
        goodbye()
    elseif choice == 6 then
        local change = g.change
        g.choice, g.change, g.wait = nil, nil, 0.4
        if change then change() end
    elseif choice ~= nil then
        g.choice = nil
        respond(g, choice)
    elseif not g.open and g.wait <= 0 then
        show(g)
    end
end

function Street.stop(reason: string)
    running = false
    finish(reason == "shutdown")
end

return Street :: typeof(Street) & Types.Module
