--!strict
-- Evidence and disposition after an incident. Dispatch text, random intent,
-- flight, owning a weapon and accepting a task never supply an allegation.
local Native = require("lfr/world/native")
local Text = require("lfr/core/text")
local Motion = require("lfr/armed/motion")
local Cues = require("lfr/armed/cues")
local Performance = require("lfr/calls/performance")
local Things = require("lfr/calls/things")
local Log = require("lfr/core/log")

local Casework = {}
local t = Text.t
type Point = { x: number, y: number, z: number }
export type File = {
    key: string, c: Cues.Control, ped: string, witness: string?, set: Things.Set?, phase: string,
    statement: boolean, checked: boolean, shot: boolean, threat: boolean, separated: boolean, identified: boolean,
    conflicting: boolean, harmless: boolean, unconfirmed: boolean?, time: number, origin: Point?, lifted: boolean, cue: Performance.Cue?,
}

type InquiryLines = { witness: string, follow: string, account: string }
local property: { [string]: InquiryLines } = {
    atm_robbery = { witness = "incident.uncertain.atm_robbery", follow = "incident.follow.atm_robbery",
        account = "incident.account.atm_robbery" },
    bank_robbery = { witness = "incident.uncertain.bank_robbery", follow = "incident.follow.bank_robbery",
        account = "incident.account.bank_robbery" },
    store_robbery = { witness = "incident.uncertain.store_robbery", follow = "incident.follow.store_robbery",
        account = "incident.account.store_robbery" },
}

function Casework.new(key: string, c: Cues.Control, ped: string, witness: string?, set: Things.Set?, harmless: boolean): File
    return { key = key, c = c, ped = ped, witness = witness, set = set,
        phase = if key == "drive_by" then "decide" else "witness", statement = false, checked = false,
        shot = false, threat = false, separated = false, identified = false, conflicting = false,
        harmless = harmless, time = 0, lifted = false }
end

-- Match the offense to what the officer has actually established.
function Casework.proof(f: File): { string }
    local proof: { string } = {}
    if f.harmless or f.unconfirmed then return proof end
    local positive = f.statement and not f.conflicting
    if property[f.key] then
        if not positive or not f.checked then return proof end
        table.insert(proof, "witness")
        if f.threat then table.insert(proof, "observation") end
    elseif f.key == "drive_by" or f.key == "shots_fired" then
        if f.shot then table.insert(proof, "observation") end
        if positive and (f.key ~= "drive_by" or f.identified) then table.insert(proof, "witness") end
    elseif f.key == "knife_threat" then
        if f.threat then table.insert(proof, "observation") end
        if positive then table.insert(proof, "witness") end
    elseif f.key == "hostage" and positive and f.separated then
        table.insert(proof, "witness")
        if f.threat then table.insert(proof, "observation") end
    end
    return proof
end

local function change(f: File, stage: string)
    f.phase, f.time = stage, 0
    Cues.hide(f.c)
    Log.info("armed: " .. f.key .. " " .. stage)
end

local function item(f: File): string?
    local set = f.set
    if set == nil then return nil end
    local h = set.made[1]
    if h == nil or not Native.same_model(h.entity, h.model) then return nil end
    return h.entity
end

-- A report without a confirmed weapon can only become a property inquiry
-- when its specific evidence is still there. No arrest or admission path.
function Casework.inquiry(key: string, c: Cues.Control, ped: string, w: string, set: Things.Set?): File?
    if not property[key] then return nil end
    local f = Casework.new(key, c, ped, w, set, false)
    if item(f) == nil then return nil end
    f.unconfirmed = true
    return f
end

function Casework.stop(f: File)
    Performance.stop(f.cue)
    f.cue = nil
    f.lifted, f.origin = false, nil
end

local function near(me: string, h: string): boolean
    return Native.vehicle(me) == nil and Motion.distance(me, h) <= 3.2 and Motion.sees(me, h)
        and not Motion.shot(me) and not Motion.down(me)
end

local function examine(f: File, me: string, dt: number): string?
    local h = item(f)
    if h == nil then return "failed" end
    local key = if f.harmless then "fireworks" else f.key
    local id = "incident.item." .. key
    if f.phase == "find" then
        Cues.hint(f.c, id)
        if Cues.ask(f.c, me, id, near(me, h) and Motion.distance(me, h) <= 1.9, dt, nil) then
            f.origin = Motion.point(h)
            if f.origin == nil then return "failed" end
            Motion.face(me, h)
            local role = if f.key == "store_robbery" then "duffle" elseif f.key == "atm_robbery" then "small" else "kneel"
            f.cue = Performance.start(me, role, 2.4)
            change(f, "check")
        end
        return nil
    end
    local p, a = Motion.point(me), f.origin
    if p == nil or a == nil or (p.x - a.x)^2 + (p.y - a.y)^2 + (p.z - a.z)^2 > 2.35^2
        or Native.vehicle(me) ~= nil or Motion.down(me) or Motion.shot(me) then
        Casework.stop(f)
        change(f, "find")
        return nil
    end
    Performance.tick(f.cue, dt)
    local cue = f.cue
    if cue ~= nil and (cue.interrupted or cue.ped ~= me) then
        Casework.stop(f)
        change(f, "find")
        return nil
    end
    -- Leave the alarmed bank case and possible pyrotechnics on the ground.
    if not f.lifted and (f.key == "store_robbery" or f.key == "atm_robbery") then
        f.lifted = Performance.lift(f.cue, me, h)
    end
    if f.time < 2.4 then return nil end
    Casework.stop(f)
    f.checked = true
    Cues.tell("incident.found." .. key, nil)
    change(f, if f.key == "atm_robbery" then "return" elseif f.harmless or f.unconfirmed then "other" else "decide")
    return nil
end

function Casework.tick(f: File, me: string, dt: number): string?
    f.time += dt
    local w = f.witness
    if f.phase == "find" or f.phase == "check" then return examine(f, me, dt) end
    if f.phase == "witness" and w ~= nil then
        local key = if f.harmless then "fireworks" else f.key
        local label = "incident.ask." .. key
        Cues.hint(f.c, label)
        if Cues.ask(f.c, me, label, near(me, w), dt, nil) then
            Motion.face(w, me)
            local line = if f.unconfirmed then property[key].witness
                elseif f.conflicting then "incident.conflict." .. key else "incident.witness." .. key
            Cues.speak(f.c, w, t(line))
            f.statement = true
            change(f, if f.harmless or property[f.key] then "find" else "decide")
        end
    elseif f.phase == "other" and f.unconfirmed then
        if not f.statement or not f.checked or item(f) == nil then return "failed" end
        local label = property[f.key].follow
        Cues.hint(f.c, label)
        if Cues.ask(f.c, me, label, near(me, f.ped), dt, nil) then
            Motion.face(f.ped, me)
            Cues.speak(f.c, f.ped, t(property[f.key].account), nil, true)
            return "cleared"
        end
    elseif f.phase == "other" then
        Cues.hint(f.c, "incident.other")
        if Cues.ask(f.c, me, "incident.other", near(me, f.ped), dt, nil) then
            Cues.speak(f.c, f.ped, t("incident.box"), nil, true)
            return "cleared"
        end
    elseif f.phase == "return" and w ~= nil then
        Cues.hint(f.c, "incident.wallet")
        local h = item(f)
        if h == nil then return "failed" end
        if Cues.ask(f.c, me, "incident.wallet", near(me, w), dt, nil) then
            -- Check the owner first. The wallet is still where it was found.
            Cues.speak(f.c, w, t("incident.wallet_known"))
            change(f, if f.unconfirmed then "other" else "decide")
        end
    elseif f.phase == "decide" then
        local justified = #Casework.proof(f) > 0
        local choices = if justified then { "arrest", "release" } else { "release" }
        Cues.hint(f.c, if justified then "incident.decide" else "incident.no_charge")
        local pick = Cues.ask(f.c, me, "incident.review", near(me, f.ped), dt, choices)
        if justified and pick == "arrest" then return "arrest" end
        if pick == "release" then return "cleared" end
    end
    return nil
end

return Casework
