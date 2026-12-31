--!strict
-- Backup: you call for it over the radio, a patrol unit comes with lights and siren, gets out and stands by you until you
-- send it away. backup/unit is one unit, this module sends them, says what they do and marks them on the map.
--
-- Emit "backup.request", "backup.dismiss" or "backup.command" with the token from Backup.view.
--
-- Who comes: the department whose station is closest to you, as the area is theirs. The second unit is from your own one if
-- you are out of its area, else from the next one: mutual aid.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Text = require("lfr/core/text")
local Radio = require("lfr/callouts/radio")
local Content = require("lfr/callouts/content")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Officers = require("lfr/data/backup_officers")
local RadioLines = require("lfr/data/radio_lines")
local Garage = require("lfr/duty/garage")
local Places = require("lfr/duty/places")
local Unit = require("lfr/backup/unit")
local Icons = require("lfr/world/icons")
local Native = require("lfr/world/native")

local t = Text.t

local Backup = { name = "backup", start = nil :: any, tick = nil :: any, stop = nil :: any }

Backup.MAX = 2 -- units at a time

local AGAIN_S = 1.5 -- between two calls
local MARK_S, ICON_SIZE = 0.5, 1
local COAST_GUARD = "uscg" -- comes only when it is your own

local SAYS: { [string]: string } = { left = "backup.left", walks = "backup.walks", waits = "backup.waits", done = "backup.done" }

type Sent = { unit: Unit.Unit, marker: number?, token: number }
export type View = { token: number, stage: string, agency: string, held: boolean, ready: boolean }

local serial = 0 -- session-local, never give a replacement the previous unit's order
local rank: { [string]: number } = { making = 1, en_route = 2, stopping = 2, getting_out = 2, walking = 2, boarding = 2, on_scene = 3 }
local stages = { "requested", "en_route", "on_scene" }

local duty, player, shared = State.now.duty, State.now.player, State.now.backup
local sent: { Sent } = {}
local wait, mark = 0.0, 0.0
local off = false

-- The lines about backup, for the picker that dispatch uses for its calls as well.
-- at_stop: with those that speak of a traffic stop.
local function picker(at_stop: boolean): Radio.Picker
    local lines: Content.Index = { calls = {}, byId = {}, radio = {} }
    for _, line in RadioLines :: { Content.Line } do
        if string.find(line.situation, "backup", 1, true) ~= nil and (at_stop or string.find(line.text_en, "this stop", 1, true) == nil) then
            local key = Content.group(line.speaker, line.situation)
            local list = lines.radio[key] or {}
            table.insert(list, line)
            lines.radio[key] = list
        end
    end
    return Radio.new(lines, math.random)
end
local stop_lines, other_lines = picker(true), picker(false)

local function tell(id: string, values: { [string]: any }?)
    Events.emit("notice", { topic = "backup", id = id, values = values })
end

local function radio(situation: string)
    local agency = Agencies.get(duty.agency)
    local values = { unit = Assignment.unit(agency) }
    local first = Radio.first(situation)
    local parts = {}
    for _, speaker in { first, if first == "officer" then "dispatcher" else "officer" } do
        local line = (if State.now.stop.driver ~= nil then stop_lines else other_lines).pick(speaker, situation, values)
        if line ~= nil then
            table.insert(parts, t(if speaker == "officer" then "talk.you" else "call.dispatch", { line = line.text }))
        end
    end
    if #parts > 0 then
        Events.emit("speech", { title = t("call.radio"), body = table.concat(parts, "\n") })
    end
end

-- "requested", "en_route" or "on_scene": how far the one is that got furthest.
local function update()
    local best, n = 0, 0
    table.clear(shared.officers)
    for _, s in sent do
        local officer = Unit.officer(s.unit)
        if officer ~= nil then
            table.insert(shared.officers, officer)
        end
        local r = rank[s.unit.step]
        if r ~= nil then
            n += 1
            best = math.max(best, r)
        end
    end
    local stage = stages[best]
    if stage ~= shared.stage or n ~= shared.units then
        shared.stage, shared.units = stage, n
        Events.emit("backup.stage", { stage = stage, units = n })
    end
end

local function can_come(id: string): boolean
    if Officers[id] == nil or (id == COAST_GUARD and duty.agency ~= COAST_GUARD) then
        return false
    end
    local _, sure = Garage.chosen(id)
    return sure -- no car in somebody else's paint
end

-- The departments that can send somebody, in the order they are asked.
function Backup.departments(x: number, y: number): { string }
    local near: { { id: string, far: number } } = {}
    local seen: { [string]: boolean } = {}
    local places = table.clone(Places.list)
    table.sort(places, function(a, b) return Places.distance(a, x, y) < Places.distance(b, x, y) end)
    for _, p in places do
        if not seen[p.agency] then
            seen[p.agency] = true
            if can_come(p.agency) then
                table.insert(near, { id = p.agency, far = Places.distance(p, x, y) })
            end
        end
    end
    local list: { string } = {}
    for _, n in near do
        table.insert(list, n.id)
    end
    local own = duty.agency
    if own ~= nil and Officers[own] ~= nil then -- yours always can, whatever its paint
        local i = table.find(list, own)
        if i == nil or i > 2 then
            if i ~= nil then
                table.remove(list, i)
            end
            table.insert(list, math.min(2, #list + 1), own)
        end
    end
    return list
end

local function active(): number
    local n = 0
    for _, s in sent do
        n += if s.unit.step ~= "gone" and s.unit.step ~= "returning" then 1 else 0
    end
    return n
end

local function choose(me: string): Types.Agency?
    local x, y = Native.position(me)
    if x == nil or y == nil then
        return nil
    end
    local there: { [string]: boolean } = {}
    for _, s in sent do
        if s.unit.step ~= "gone" and s.unit.step ~= "returning" then
            there[s.unit.agency.id] = true
        end
    end
    local list = Backup.departments(x, y)
    for _, id in list do
        if not there[id] then
            return Agencies.get(id)
        end
    end
    return Agencies.get(list[1])
end

-- Keep the second unit in its slot when the first leaves. No entity handles or game calls in the menu.
function Backup.view(slot: number): View?
    for _, s in sent do
        local u = s.unit
        local r = rank[u.step]
        if u.place + 1 == slot and r ~= nil then
            local view: View = { token = s.token, stage = stages[r], agency = u.agency.short,
                held = u.post ~= nil, ready = u.step == "on_scene" }
            return view
        end
    end
    return nil
end

-- A command targets one dispatch, never the car or the officer currently occupying its slot.
local function command(e: any)
    local me = player.ped
    if off or not duty.on or me == nil or not player.visible or type(e) ~= "table" or type(e.token) ~= "number"
        or (e.order ~= "hold" and e.order ~= "regroup" and e.order ~= "dismiss") or Native.is_dead(me) then
        return
    end
    for _, s in sent do
        local u = s.unit
        if s.token ~= e.token or rank[u.step] == nil then continue end
        local values: { [string]: any } = { agency = u.agency.short }
        if e.order == "dismiss" then
            Unit.leave(u)
            tell("backup.dismissed", values)
        elseif Unit.hold(u, e.order == "hold") then
            tell(if u.post ~= nil then "backup.hold" else "backup.regroup", values)
        else
            tell("backup.order_failed", values)
            return
        end
        update()
        return
    end
end

-- True when a unit was sent.
function Backup.request(): boolean
    local me = player.ped
    if off then
        radio("backup_unavailable")
        return false
    elseif not duty.on then
        tell("car.off_duty")
        return false
    elseif me == nil or not player.visible or Native.is_dead(me) or wait > 0 then
        return false
    elseif active() >= Backup.MAX then
        tell("backup.max")
        return false
    end
    for _, s in sent do
        if s.unit.step == "making" then -- one at a time: they are told apart by what is new around you
            tell("backup.busy")
            return false
        end
    end
    wait = AGAIN_S
    local agency = choose(me)
    if agency == nil then
        radio("backup_unavailable")
        return false
    end
    local officers = Officers[agency.id]
    local place = if Backup.view(1) == nil then 0 else 1
    local unit = Unit.new(agency, (Garage.chosen(agency.id)), officers[math.random(#officers)], place)
    serial += 1
    table.insert(sent, { unit = unit, marker = nil, token = serial })
    Log.info("backup: asked for, " .. agency.id)
    radio("request_backup")
    update()
    return true
end

function Backup.dismiss()
    local n = active()
    if n == 0 then
        tell("backup.none")
        return
    end
    for _, s in sent do
        Unit.leave(s.unit)
    end
    Events.emit("speech", { title = t("call.radio"), body = t("talk.you", { line = t(if n > 1 then "backup.thanks.all" else "backup.thanks") }) })
    update()
end

local function unmark(s: Sent)
    Icons.remove(s.marker)
    s.marker = nil
end

local function put_markers(dt: number)
    mark -= dt
    if mark > 0 then
        return
    end
    mark = MARK_S
    for _, s in sent do
        local car = Unit.marked(s.unit)
        local x, y, z = nil :: number?, nil :: number?, nil :: number?
        if car ~= nil then
            x, y, z = Native.position(car)
        end
        if x == nil or y == nil or z == nil then
            unmark(s)
        elseif s.marker == nil then
            s.marker = Icons.add("car", ICON_SIZE, x, y, z, t("backup.marker", { agency = s.unit.agency.short }))
        else
            Native.call("MAP::SET_BLIP_COORDS", "i32,v3->b", s.marker, x, y, z)
        end
    end
end

local function happened(s: Sent, what: string)
    local agency = s.unit.agency
    if what == "en_route" then
        radio("backup_en_route")
        tell(if agency.id == duty.agency then "backup.en_route" else "backup.en_route.other", { agency = agency.name })
    elseif what == "on_scene" then
        radio("backup_arrived")
    elseif what == "none" then
        radio("backup_unavailable")
    elseif what == "moved" then
        tell("backup.order_failed", { agency = agency.short })
    elseif what == "lost" then
        tell("backup.lost", { agency = agency.short })
    elseif what == "blocked" then
        tell("backup.blocked", { agency = agency.short })
    elseif what == "left" or what == "walks" or what == "waits" or what == "done" then
        tell(SAYS[what], { agency = agency.short })
    end
end

local function all_leave()
    for _, s in sent do
        Unit.leave(s.unit)
    end
    update()
end

local function drop_all()
    for _, s in sent do
        unmark(s)
        Unit.drop(s.unit)
    end
    table.clear(sent)
    update()
end

function Backup.start()
    Events.on("key.backup", Backup.request)
    Events.on("backup.request", Backup.request)
    Events.on("backup.dismiss", Backup.dismiss)
    Events.on("backup.command", command)
    Events.on("duty.changed", function(e: any)
        if not e.on then
            all_leave()
        end
    end)
    Events.on("module.failed", function(name: any)
        if name == Backup.name or name == "stop" then -- no more ticks for us, or nobody who watches the cars that leave
            off = true
            drop_all()
        end
    end)
end

function Backup.tick(dt: number)
    wait = math.max(0, wait - dt)
    if #sent == 0 then
        return
    end
    local me = player.ped
    if me ~= nil and Native.is_dead(me) then
        all_leave()
        me = nil
    end
    for i = #sent, 1, -1 do
        local s = sent[i]
        local what = Unit.tick(s.unit, me, dt)
        if what ~= nil then
            happened(s, what)
        end
        if s.unit.step == "gone" then
            unmark(s)
            table.remove(sent, i)
        end
    end
    put_markers(dt)
    update()
end

function Backup.stop(reason: string)
    if reason ~= "shutdown" then
        drop_all()
    end
end

return Backup :: typeof(Backup) & Types.Module
