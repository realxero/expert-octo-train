--!strict
-- The one state table. core/types says who owns which part; everyone else only reads.
local Types = require("lfr/core/types")

local state: Types.State = {
    clock = 0,
    player = { ped = nil, visible = false },
    pad = false,
    duty = { on = false, agency = nil, saved_wanted_cap = nil, story_paused = false },
    officers = { marked = {}, groups = {} },
    lights = { car = nil, flashing = false, red_blue = false, yellow = 0, siren = false },
    radar = { on = false, limit = nil, posted = false, front = nil, rear = nil },
    custody = { on = false, car = nil },
    stop = { driver = nil, patient = nil, acting = false, chase = nil },
    call = { acting = nil, stage = nil, title = nil, talking = false, with = nil, automatic = true, priority = false,
        vehicle = nil, token = nil, place = nil, line = nil, deadline = nil, pending = {} },
    backup = { stage = nil, units = 0, officers = {} },
    computer = false,
    subtitles = false,
    kit = { changing = false, body = nil, dressed = nil, own_look = nil, uniform_look = nil, armed = nil, given = {}, car = nil, car_real = false, car_id = nil },
}

local State = { now = state }

-- What a hot reload hands to the next version. Plain data only.
function State.keep(): any
    return { duty = table.clone(state.duty), officers = state.officers, kit = state.kit }
end

-- Takes over what the previous version kept. Anything unexpected is ignored.
function State.restore(kept: any): boolean
    if type(kept) ~= "table" or type(kept.duty) ~= "table" then
        return false
    end
    local old, duty = kept.duty, state.duty
    duty.on = old.on == true
    duty.agency = if type(old.agency) == "string" then old.agency else nil
    duty.saved_wanted_cap = if type(old.saved_wanted_cap) == "number" then old.saved_wanted_cap else nil
    duty.story_paused = old.story_paused == true
    local officers = kept.officers
    if type(officers) == "table" and type(officers.marked) == "table" and type(officers.groups) == "table" then
        for ped, group in officers.marked do
            state.officers.marked[ped] = group
        end
        for _, g in officers.groups do
            table.insert(state.officers.groups, g)
        end
    end
    local kit = kept.kit
    if type(kit) == "table" then
        local mine = state.kit
        if type(kit.dressed) == "string" and type(kit.own_look) == "number" then
            mine.dressed, mine.own_look = kit.dressed, kit.own_look
            mine.uniform_look = if type(kit.uniform_look) == "number" then kit.uniform_look else nil
        end
        if type(kit.armed) == "string" and type(kit.given) == "table" then
            mine.armed, mine.given = kit.armed, kit.given
        end
        if type(kit.body) == "table" and type(kit.body.own) == "string" and type(kit.body.officer) == "string" then
            mine.body = kit.body
        end
        mine.car = if type(kit.car) == "string" then kit.car else nil
        mine.car_real = kit.car_real == true
        mine.car_id = if type(kit.car_id) == "string" then kit.car_id else nil
    end
    return true
end

return State
