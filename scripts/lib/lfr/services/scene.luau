--!strict
-- All identifiers are session-local names supplied by the host, not game handles.
local Data = require("lfr/services/data")
local Scene = {}
Scene.MAX_PATROL = Data.limits.patrol_units

export type Vehicle = {id: string, player: boolean, police: boolean, occupants: number,
    evidence: boolean, released: boolean, unsafe: boolean}
export type Person = {id: string, hurt: boolean, dead: boolean, death_confirmed: boolean,
    trapped: boolean, missing: boolean, vehicle_id: string?}
export type Fire = {id: string, vehicle_id: string?}
export type Place = {id: string, distance: number, travel_time: number, width: number, lanes: number,
    bridge: boolean, tunnel: boolean, junction: boolean, curve: boolean, near_people: boolean,
    gap: boolean, crew_clear: boolean, police_eta: number}
export type Chase = {id: string, vehicle_id: string, vehicle_type: string, speed: number, heading: number,
    time: number, danger: number, traffic: number, people_nearby: boolean, hostage: boolean,
    child: boolean, police_near: boolean, places: {Place}, rolling: boolean?}
export type Input = {id: string, target_id: string?, search_id: string?, unit: string?, area: string?, plate: string?,
    on_duty: boolean, alive: boolean, far: boolean, on_foot: boolean, road: boolean, water: boolean,
    serious: boolean, backup_units: number, backup_stage: string?, vehicles: {Vehicle},
    people: {Person}, fires: {Fire}, chase: Chase?}

function Scene.number(v: any, lo: number, hi: number): boolean
    return type(v) == "number" and v == v and v >= lo and v <= hi
end

function Scene.integer(v: any, lo: number, hi: number): boolean
    return Scene.number(v, lo, hi) and v % 1 == 0
end

function Scene.id(v: any): boolean
    return type(v) == "string" and #v > 0 and #v <= 96 and string.match(v, "^[%w_.%-]+$") ~= nil
end

local function text(v: any): boolean
    return v == nil or (type(v) == "string" and #v > 0 and #v <= 96 and string.find(v, "[%c{}]") == nil)
end

local function flags(v: any, keys: {string}): boolean
    for _, k in keys do
        if type(v[k]) ~= "boolean" then return false end
    end
    return true
end

local function array(v: any, max: number): boolean
    if type(v) ~= "table" or getmetatable(v) ~= nil then return false end
    local n = 0
    for k in pairs(v) do
        n += 1
        if n > max or not Scene.integer(k, 1, max) then return false end
    end
    for i = 1, n do if v[i] == nil then return false end end
    return true
end

local function row(v: any): boolean
    return type(v) == "table" and getmetatable(v) == nil and Scene.id(v.id)
end

function Scene.vehicle(s: Input, id: string): Vehicle?
    for _, v in s.vehicles do if v.id == id then return v end end
    return nil
end

function Scene.person(s: Input, id: string): Person?
    for _, p in s.people do if p.id == id then return p end end
    return nil
end

function Scene.fire(s: Input, id: string): Fire?
    for _, f in s.fires do if f.id == id then return f end end
    return nil
end

function Scene.valid(s: any, max: number): boolean
    if not row(s) or not flags(s, {"on_duty", "alive", "far", "on_foot", "road", "water", "serious"})
        or not Scene.integer(s.backup_units, 0, Scene.MAX_PATROL)
        or (s.backup_stage ~= nil and s.backup_stage ~= "requested" and s.backup_stage ~= "en_route" and s.backup_stage ~= "on_scene")
        or (s.backup_units == 0) ~= (s.backup_stage == nil)
        or (s.target_id ~= nil and not Scene.id(s.target_id)) or (s.search_id ~= nil and not Scene.id(s.search_id))
        or not text(s.unit) or not text(s.area) or not text(s.plate)
        or not array(s.vehicles, max) or not array(s.people, max) or not array(s.fires, max) then return false end
    local ids: {[string]: boolean} = {}
    for _, v in s.vehicles do
        if not row(v) or ids[v.id] or not flags(v, {"player", "police", "evidence", "released", "unsafe"})
            or not Scene.integer(v.occupants, 0, 64) then return false end
        ids[v.id] = true
    end
    for _, p in s.people do
        if not row(p) or ids[p.id] or not flags(p, {"hurt", "dead", "death_confirmed", "trapped", "missing"})
            or (p.death_confirmed and not p.dead) or (p.dead and p.hurt)
            or (p.vehicle_id ~= nil and (not Scene.id(p.vehicle_id) or Scene.vehicle(s, p.vehicle_id) == nil)) then return false end
        ids[p.id] = true
    end
    for _, f in s.fires do
        if not row(f) or ids[f.id] or (f.vehicle_id ~= nil and (not Scene.id(f.vehicle_id) or Scene.vehicle(s, f.vehicle_id) == nil)) then return false end
        ids[f.id] = true
    end
    local c = s.chase
    if c ~= nil then
        if not row(c) or (c.rolling ~= nil and type(c.rolling) ~= "boolean") or not Scene.id(c.vehicle_id) or not Scene.id(c.vehicle_type)
            or not Scene.number(c.speed, 0, 150) or not Scene.number(c.heading, -360, 360)
            or not Scene.number(c.time, 0, 86400) or not Scene.integer(c.danger, 0, 3)
            or not Scene.integer(c.traffic, 0, 3) or not flags(c, {"people_nearby", "hostage", "child", "police_near"})
            or not array(c.places, max) then return false end
        local places: {[string]: boolean} = {}
        for _, p in c.places do
            if not row(p) or places[p.id] or not flags(p, {"bridge", "tunnel", "junction", "curve", "near_people", "gap", "crew_clear"})
                or not Scene.number(p.distance, 0, 20000) or not Scene.number(p.travel_time, 0, 600)
                or not Scene.number(p.width, 0, 100) or not Scene.integer(p.lanes, 1, 20)
                or not Scene.number(p.police_eta, 0, 600) then return false end
            places[p.id] = true
        end
    end
    return true
end

return Scene
