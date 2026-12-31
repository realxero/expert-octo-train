--!strict
-- Abstract game-scene suitability only. The host certifies the safety flags,
-- supplies the places currently ahead, and must recheck them before any action.
local Scene = require("lfr/services/scene")
local Road = {}
local compatible: {[string]: boolean} = {car = true, suv = true, van = true, light_truck = true}

-- Staged gear unfolds for 0.55 seconds and the host allows another 0.45
-- seconds for the position readback. Keep a frame budget on top, plus the
-- normal safety margin. Units that still have to travel use the full setup.
Road.DEPLOY_S = 1.35
Road.SEARCH_S = 45

-- A moving search can wait out a junction or heavy traffic. It still belongs
-- to one vehicle and cannot even start on an excluded target.
function Road.stageable(service: string, chase: Scene.Chase?, water: boolean): string?
    if chase == nil or chase.rolling == false then return "no_chase" end
    if water then return "not_on_road" end
    if service == "spike_strip" and (not compatible[chase.vehicle_type] or chase.hostage or chase.child or chase.police_near) then
        return "unsafe_strip_target"
    end
    return nil
end

function Road.allowed(service: string, chase: Scene.Chase?, road: boolean, water: boolean, rules: {[string]: number}): string?
    local why = Road.stageable(service, chase, water)
    if why ~= nil or chase == nil then return why end
    if not road then return "not_on_road" end
    if chase.speed <= 0 or chase.people_nearby or chase.traffic > rules.max_traffic then return "unsafe_chase" end
    return nil
end

function Road.safe(service: string, c: Scene.Chase, p: Scene.Place, rules: {[string]: number}, setup: number): boolean
    if p.bridge or p.tunnel or p.junction or p.curve or p.near_people or not p.gap or not p.crew_clear
        or p.width < rules.min_width or p.lanes < rules.min_lanes or c.speed <= 0 then return false end
    local arrival = p.distance / c.speed
    if arrival <= setup + rules.safety_margin_s then return false end
    if service == "spike_strip" and p.police_eta <= arrival + rules.safety_margin_s then return false end
    return true
end

function Road.pick(service: string, c: Scene.Chase, rules: {[string]: number}, excluded: string?): Scene.Place?
    local best: Scene.Place? = nil
    local bestTime = math.huge
    for _, p in c.places do
        local setup = if c.rolling and p.travel_time == 0 then Road.DEPLOY_S else p.travel_time + rules.setup_s
        if p.id ~= excluded and Road.safe(service, c, p, rules, setup) then
            if p.travel_time < bestTime or (p.travel_time == bestTime and best ~= nil and p.id < best.id) then
                best, bestTime = p, p.travel_time
            end
        end
    end
    return best
end

return Road
