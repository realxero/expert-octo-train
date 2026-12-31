--!strict
-- Abstract game-scene suitability only. The host certifies the safety flags,
-- supplies the places currently ahead, and must recheck them before any action.
local Scene = require("lfr/services/scene")
local Road = {}
local compatible: {[string]: boolean} = {car = true, suv = true, van = true, light_truck = true}

function Road.allowed(service: string, chase: Scene.Chase?, road: boolean, water: boolean, rules: {[string]: number}): string?
    if chase == nil then return "no_chase" end
    if not road or water then return "not_on_road" end
    if chase.speed <= 0 or chase.people_nearby or chase.traffic > rules.max_traffic then return "unsafe_chase" end
    if service == "spike_strip" and (not compatible[chase.vehicle_type] or chase.hostage or chase.child or chase.police_near) then
        return "unsafe_strip_target"
    end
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
        if p.id ~= excluded and Road.safe(service, c, p, rules, p.travel_time + rules.setup_s) then
            if p.travel_time < bestTime or (p.travel_time == bestTime and best ~= nil and p.id < best.id) then
                best, bestTime = p, p.travel_time
            end
        end
    end
    return best
end

return Road
