--!strict
-- Seconds on the injected clock, distances in metres. Only the host sees the cast and state.
export type Facts = { place: string, capacity: number, backup: number, car: boolean, hostage_unlocked: boolean,
    version: string? }
export type Actor = { id: string, role: string, weapon: string, adult: boolean }
export type Reading = {
    exists: boolean, alive: boolean, down: boolean, distance: number, sees_player: boolean,
    in_car: boolean, cuffed: boolean, shooting: boolean,
    visible: boolean?, sees_officer: boolean?, weapon_visible: boolean?, aiming: boolean?, attacking: boolean?,
    threatening: boolean?, holding_hostage: boolean?, took_property: boolean?, dropped_weapon: boolean?,
}
export type Player = {
    alive: boolean, on_duty: boolean, left: boolean, gun_drawn: boolean, aiming_at: string?,
    shooting: boolean, cover: boolean, arrival_speed: number, siren: boolean, down: boolean?,
    shots: { string }?, -- one entry per shot, "none" when there was no identified target
}
export type Frame = {
    arrived: boolean, player: Player, people: { [string]: Reading }, backup: number?, officer_down: boolean?,
}
export type Action = {
    kind: string, token: number, person_id: string?, target_id: string?, partner_id: string?, text: string?, speaker: string?,
    direction: string?, duration: number?, choice: string?, reply: ("thanks" | "taunt")?,
}
export type Observation = { kind: string, at: number }
export type Force = { person_id: string?, at: number, threat: boolean }
export type Account = { id: string, status: string, conduct: { Observation } }
export type Result = { outcome: string, people: { Account }, force: { Force } }
export type Case = {
    cast: () -> { Actor },
    tick: (Frame) -> ({ Action }, string?),
    report: (string, number, string) -> (boolean, string?),
    choices: (string) -> { string },
    choose: (string, string) -> (boolean, string?),
    status: (string) -> (string?, number?),
    result: () -> Result?,
    close: () -> { Action },
}
export type Clock = () -> number
export type Engine = { begin: (string, Facts) -> (Case?, string?) }

local Types = {}

function Types.number(x: any, high: number): boolean
    return type(x) == "number" and x >= 0 and x <= high
end

local function count(n: any): boolean
    return Types.number(n, 1000) and n == math.floor(n)
end

function Types.facts(v: any): boolean
    return type(v) == "table" and type(v.place) == "string" and count(v.capacity) and count(v.backup)
        and type(v.car) == "boolean" and type(v.hostage_unlocked) == "boolean"
        and (v.version == nil or type(v.version) == "string")
end

local function flags(v: any, names: { string }, optional: boolean): boolean
    for _, key in names do
        if type(v[key]) ~= "boolean" and not (optional and v[key] == nil) then return false end
    end
    return true
end

local REQUIRED = { "exists", "alive", "down", "sees_player", "in_car", "cuffed", "shooting" }
local OPTIONAL = { "visible", "sees_officer", "weapon_visible", "aiming", "attacking", "threatening",
    "holding_hostage", "took_property", "dropped_weapon" }
local FLAGS = { "alive", "on_duty", "left", "gun_drawn", "shooting", "cover", "siren" }

function Types.frame(v: any, ids: { [string]: boolean }): boolean
    if type(v) ~= "table" or type(v.player) ~= "table" or type(v.people) ~= "table" or type(v.arrived) ~= "boolean"
        or (v.backup ~= nil and not count(v.backup)) or (v.officer_down ~= nil and type(v.officer_down) ~= "boolean") then
        return false
    end
    local p = v.player
    if not flags(p, FLAGS, false) or (p.down ~= nil and type(p.down) ~= "boolean")
        or not Types.number(p.arrival_speed, 1000) or (p.aiming_at ~= nil and not ids[p.aiming_at]) then return false end
    if p.shots ~= nil then
        if type(p.shots) ~= "table" or #p.shots > 64 then return false end
        local n = 0
        for i, target in p.shots do
            n += 1
            if not count(i) or i < 1 or i > #p.shots or (target ~= "none" and not ids[target]) then return false end
        end
        if n ~= #p.shots then return false end
    end
    for id, row in v.people do
        if not ids[id] or type(row) ~= "table" or not flags(row, REQUIRED, false)
            or not flags(row, OPTIONAL, true) or not Types.number(row.distance, 1000000) then return false end
    end
    if v.arrived and p.alive and p.on_duty and not p.left then
        for id in ids do if v.people[id] == nil then return false end end
    end
    return true
end

return Types
