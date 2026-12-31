--!strict
-- Only direct observations belong here. Intent, dialogue, orders and requests are never evidence.
local Types = require("lfr/armed/types")
local Record = {}
export type Page = { entries: { Types.Observation }, showing: { [string]: boolean } }

function Record.page(): Page
    return { entries = {}, showing = {} }
end

local function observe(page: Page, at: number, kind: string, seen: boolean)
    if seen and not page.showing[kind] then
        table.insert(page.entries, { kind = kind, at = at })
    end
    page.showing[kind] = seen
end

function Record.update(page: Page, at: number, r: Types.Reading)
    local seen = r.visible == true and r.exists and r.alive and not r.down and not r.cuffed
    observe(page, at, "aimed_at_officer", seen and r.aiming == true)
    observe(page, at, "attacked_officer", seen and r.attacking == true)
    observe(page, at, "fired_weapon", seen and r.shooting)
    observe(page, at, "held_hostage", seen and r.holding_hostage == true)
    observe(page, at, "threatened", seen and r.threatening == true)
    observe(page, at, "took_property", seen and r.took_property == true)
    observe(page, at, "displayed_weapon", seen and r.weapon_visible == true)
    observe(page, at, "dropped_weapon", seen and r.dropped_weapon == true)
end

function Record.shots(log: { Types.Force }, at: number, frame: Types.Frame, threats: { [string]: boolean })
    local p = frame.player
    local function shot(id: string?)
        local target = if id == "none" then nil else id
        table.insert(log, { person_id = target, at = at, threat = target ~= nil and threats[target] == true })
    end
    if p.shots ~= nil then
        for _, target in p.shots do shot(target) end
    elseif p.shooting then
        shot(p.aiming_at)
    end
end

-- Never hand a mutable reference to the internal record back to the caller.
function Record.copy(value: Types.Result): Types.Result
    local people: { Types.Account } = {}
    local force: { Types.Force } = {}
    for _, row in value.people do
        local events: { Types.Observation } = {}
        for _, e in row.conduct do table.insert(events, table.clone(e)) end
        table.insert(people, { id = row.id, status = row.status, conduct = events })
    end
    for _, s in value.force do table.insert(force, table.clone(s)) end
    return { outcome = value.outcome, people = people, force = force }
end

return Record
