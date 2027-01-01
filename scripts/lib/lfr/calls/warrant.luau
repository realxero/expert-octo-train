--!strict
-- A lost ID can lead to a warrant already in the player's records. The
-- caller, the card, the photo and the name are never authority to arrest.
local Native = require("lfr/world/native")
local Text = require("lfr/core/text")
local Types = require("lfr/core/types")
local People = require("lfr/calls/people")
local Models = require("lfr/data/people_models")
local Age = require("lfr/data/age_bands")
local Performance = require("lfr/calls/performance")
local CaseFile = require("lfr/stop/case_file")
local Talk = require("lfr/stop/talk")
local Lookup = require("lfr/stop/lookup")
local Known = require("lfr/stop/known")
local Schema = require("lfr/records/schema")
local Portrait = require("lfr/cad/portrait")
local Motion = require("lfr/armed/motion")
local Cues = require("lfr/armed/cues")

local Warrant = {}
local t = Text.t
export type Source = { model: string, who: Schema.Person, id: string, reference: string }
export type Check = {
    source: Source?, c: Cues.Control, ped: string, model: string, who: Types.Person, clerk: string,
    wallet: string, item: string, phase: string, time: number, case: Talk.Case?,
    cue: Performance.Cue?, lifted: boolean, home: { x: number, y: number, z: number }?,
}

-- The existing identity is selected before spawning. Never graft records
-- onto an unrelated ambient pedestrian or duplicate a person still in jail.
function Warrant.source(): Source?
    local b = CaseFile.book()
    if b == nil then return nil end
    for _, p in b.recent(32) do
        local ref = p.warrant.reference
        if p.warrant.status ~= "active" or ref == nil or Known.present(p.id) or p.license == "license.none"
            or p.license == "license.not_carried" then continue end
        for _, model in Models do
            local low, high = Age.range(model)
            if p.age >= low and p.age <= high then
                return { who = p, id = p.id, reference = ref, model = model }
            end
        end
    end
    return nil
end

function Warrant.assign(g: People.Group, source: Source)
    local customer, clerk = g.list[1], g.list[2]
    if clerk.model == source.model then clerk.model = customer.model end
    customer.model = source.model
end

function Warrant.new(c: Cues.Control, who: Types.Person, source: Source?, g: People.Group, wallet: string, model: string): Check
    Cues.hint(c, "incident.start.warrant_check")
    return { c = c, who = who, source = source, ped = assert(g.list[1].ped), model = g.list[1].model,
        clerk = assert(g.list[2].ped), wallet = wallet, item = model, time = 0, phase = "clerk", lifted = false }
end

local function exists(w: Check): boolean
    return Native.same_model(w.wallet, w.item)
end

local function put_back(w: Check)
    Performance.stop(w.cue)
    w.cue = nil
    w.lifted, w.home = false, nil
end

function Warrant.stop(w: Check)
    put_back(w)
    if w.case ~= nil then
        CaseFile.close(w.case, false)
        w.case = nil
    end
end

function Warrant.confirmed(w: Check): boolean
    local c, source, book = w.case, w.source, CaseFile.book()
    if c == nil or source == nil or book == nil or CaseFile.case() ~= c then return false end
    local p = book.getPerson(source.id)
    if p == nil or p.name ~= w.who.name or p.age ~= w.who.age or p.warrant.reference ~= source.reference
        or p.warrant.status ~= "active" then return false end
    local current = CaseFile.current()
    return current ~= nil and current.person == p.id and CaseFile.warrant(p) == "active"
end

-- The records module atomically clears this reference with the booking.
function Warrant.finish(w: Check, booked: boolean): string?
    local c = w.case
    if c == nil or (booked and not Warrant.confirmed(w)) then return nil end
    c.booked = booked
    local stop, served = CaseFile.close(c, true)
    w.case = nil
    return if served == booked then stop else nil
end

function Warrant.target(w: Check): string
    if w.phase == "clerk" then return w.clerk end
    if w.phase == "wallet" or w.phase == "read" then return w.wallet end
    return w.ped
end

local function change(w: Check, phase: string)
    Cues.hide(w.c)
    w.phase, w.time = phase, 0
end

function Warrant.tick(w: Check, me: string, dt: number): string?
    w.time += dt
    if not exists(w) then return "failed" end
    local h = Warrant.target(w)
    local near = Native.vehicle(me) == nil and Motion.distance(me, h) < 3.2 and Motion.sees(me, h)
        and not Motion.down(me) and not Motion.shot(me)
    if w.phase == "clerk" then
        if Cues.ask(w.c, me, "incident.ask.warrant_check", near, dt, nil) then
            Motion.face(w.clerk, me)
            Cues.speak(w.c, w.clerk, t("incident.witness.warrant_check"))
            change(w, "wallet")
        end
    elseif w.phase == "wallet" then
        Cues.hint(w.c, "wcheck.inspect")
        if Cues.ask(w.c, me, "wcheck.inspect", near and Motion.distance(me, h) <= 1.9, dt, nil) then
            w.home = Motion.point(h)
            if w.home == nil then return "failed" end
            Motion.face(me, h)
            w.cue = Performance.start(me, "small", 2.35)
            change(w, "read")
        end
    elseif w.phase == "read" then
        local home, here = w.home, Motion.point(me)
        if home == nil or here == nil or (home.x - here.x)^2 + (home.y - here.y)^2 + (home.z - here.z)^2 > 2.35^2
            or Native.vehicle(me) ~= nil or Motion.down(me) or Motion.shot(me) then
            put_back(w)
            change(w, "wallet")
            return nil
        end
        Performance.tick(w.cue, dt)
        local cue = w.cue
        if cue ~= nil and (cue.interrupted or cue.ped ~= me) then
            put_back(w)
            change(w, "wallet")
            return nil
        end
        if not w.lifted then w.lifted = Performance.lift(w.cue, me, w.wallet) end
        if w.time > 2.35 then
            put_back(w)
            change(w, "owner")
        end
    elseif w.phase == "owner" then
        Cues.hint(w.c, "wcheck.show")
        if Cues.ask(w.c, me, "wcheck.show", near, dt, nil) then
            local source = w.source
            if source ~= nil and (source.model ~= w.model or Known.present(source.id)) then return "lost" end
            local known: CaseFile.Known = { ped = w.ped, model = w.model, person = w.who,
                record = if source ~= nil then source.id else nil }
            w.case = CaseFile.identify(known)
            if w.case == nil then return "failed" end
            Known.remember(known)
            Motion.face(w.ped, me)
            Cues.speak(w.c, w.ped, t("wcheck.owner"))
            Lookup.hold(w.who)
            Portrait.offer(w.who, w.ped)
            change(w, "radio")
        end
    elseif w.phase == "radio" then
        Cues.hint(w.c, "wcheck.confirm")
        if Cues.ask(w.c, me, "wcheck.confirm", near and Lookup.busy() == nil, dt, nil) then
            Lookup.run("name", "radio")
            change(w, "wait")
        end
    elseif w.phase == "wait" then
        Cues.hint(w.c, "wcheck.wait")
        if Lookup.busy() ~= nil and w.time < 20 then return nil end
        local result, current = Lookup.person, CaseFile.current()
        if result == nil or current == nil or result.id ~= current.person or result.name ~= w.who.name or result.age ~= w.who.age then
            return "failed"
        end
        change(w, if result.warrant == "active" and Warrant.confirmed(w) then "serve" else "clear")
    elseif w.phase == "serve" then
        if not Warrant.confirmed(w) then
            change(w, "clear")
            Cues.tell("wcheck.invalid", nil)
            return nil
        end
        Cues.hint(w.c, "wcheck.match")
        if Cues.ask(w.c, me, "wcheck.decision", near, dt, { "serve" }) == "serve" then return "arrest" end
    elseif w.phase == "clear" then
        Cues.hint(w.c, "wcheck.clear")
        if Cues.ask(w.c, me, "wcheck.release", near, dt, nil) then
            -- The owner thanks the officer as the call closes. Never use
            -- the clerk or a replacement occupant of the owner's handle.
            if w.ped ~= me and w.ped ~= w.clerk and Native.same_model(w.ped, w.model)
                and not Native.is_dead(w.ped) and not Motion.down(w.ped) then
                Cues.speak(w.c, w.ped, t("wcheck.thanks"), "thanks", true)
            end
            return "cleared"
        end
    end
    return nil
end

return Warrant
