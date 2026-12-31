--!strict
-- Private draws are fixed at dispatch. Frame rate, failed tasks and UI polling cannot reroll a decision.
local Data = require("lfr/armed/data")
local Types = require("lfr/armed/types")
local Intent = {}
local L = Data.limits

export type Plan = {
    id: string, role: string, weapon: string, temper: Data.Temper, rolls: { number }, delay: number,
    relapse: boolean, offset: number, direction: string,
}
export type Scene = {
    definition: Data.Definition, mode: string, patience: number, cast: { Plan }, backup: number, offset: number,
}

function Intent.plan(id: string, facts: Types.Facts, random: () -> number): (Scene?, string?)
    if not Types.facts(facts) then return nil, "invalid_facts" end
    local def = Data.calls[id]
    if def == nil then return nil, "unknown_call" end
    if id == "lfr.armed.hostage" and not facts.hostage_unlocked then return nil, "locked" end
    if not table.find(def.places, facts.place) then return nil, "wrong_place" end
    local min = if id == "lfr.armed.store_robbery" or id == "lfr.armed.hostage" then 2 else 1
    if facts.capacity < min then return nil, "no_room" end
    local versions: { Data.Version } = {}
    for _, v in def.versions do
        if facts.version == nil or v.id == facts.version then
            if v.mode ~= "car" or facts.car then table.insert(versions, v)
            elseif facts.version ~= nil then return nil, "car_unavailable" end
        end
    end
    if #versions == 0 then return nil, "unknown_version" end
    local function draw(): number
        local n = random()
        if type(n) ~= "number" or not (n >= 0 and n < 1) then error("invalid_random") end
        return n
    end
    local v = versions[if #versions == 1 then 1 else math.floor(draw() * #versions) + 1]
    local cast: { Plan } = {}
    local count = math.min(#v.people, facts.capacity)
    local first: { number } = {}
    for i = 1, count do first[i] = draw() end
    for i = 1, count do
        local person = v.people[i]
        local temper = Data.tempers[person.temper]
        local rolls: { number } = { first[i] }
        for _ = 2, 16 do table.insert(rolls, draw()) end
        table.insert(cast, {
            id = "p" .. tostring(i), role = person.role, weapon = person.weapon, temper = temper, rolls = rolls,
            delay = L.sign_min_s + math.floor(draw() * (L.sign_max_s - L.sign_min_s)),
            relapse = draw() < temper.relapse, offset = math.floor(draw() * 120),
            direction = Data.directions[1 + math.floor(draw() * #Data.directions)],
        })
    end
    return { definition = def, mode = v.mode, patience = v.patience_s or L.patience_s,
        cast = cast, backup = facts.backup, offset = math.floor(draw() * 120) }, nil
end

-- A single weighted draw keeps incompatible outcomes mutually exclusive. Distance and pressure are
-- sampled at the time of the decision. Repeating an order has diminishing effect.
function Intent.decide(p: Plan, turn: number, frame: Types.Frame, units: number, choice: string?,
    attempts: number, holding: boolean, armed: boolean): string
    local t, row, player = p.temper, frame.people[p.id], frame.player
    local aid = math.min(3, units)
    local pressure = (if player.siren then 0.5 else 0) + (if player.gun_drawn then 0.25 else 0)
        + (if player.aiming_at == p.id then 0.4 else 0) + (if player.shooting then 1 else 0)
        + math.min(player.arrival_speed / 20, 1) * 0.45
    local near = math.clamp(1 - row.distance / 30, 0, 1)
    local talk = choice == "talk" or choice == "calm" or choice == "offer_deal"
    local order = choice == "order_drop_weapon" or choice == "order_hands_up"
    local boost = if choice == "offer_deal" then 2.6 elseif choice == "calm" then 2.2
        elseif choice == "talk" then 1.8 elseif order then 1.5 elseif choice == "wait_for_backup" then 0.65 else 0
    local calm = boost * (0.5 + near) / (1 + attempts)
    local compliance = t.give_up * (1 + calm + aid * 0.4 + (if order and player.gun_drawn then 0.5 else 0))
    local flight = t.run * (1.5 - near + pressure * 0.55 + attempts * 0.25)
    local conceal = t.hide * (1 + pressure + (if player.cover then 0.3 else 0))
    local threat = t.threaten * (1 + attempts * 0.4 + pressure)
    local attack = t.attack * (0.7 + near + pressure + (if choice == "order_assault" then 2 else 0))
    if talk then attack /= 1 + calm end
    if not armed then attack, threat = 0, 0 end
    if holding then conceal, threat = 0, 0 end
    local r = p.rolls[math.min(turn, #p.rolls)] * (compliance + flight + conceal + threat + attack)
    if r < compliance then return "give_up" end
    r -= compliance
    if r < flight then return "run" end
    r -= flight
    if r < conceal then return "hide" end
    r -= conceal
    if r < threat then return "threaten" end
    return if attack > 0 then "attack" else "run"
end

return Intent
