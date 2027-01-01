--!strict
-- An optional licensed performance is assigned by the player to a single
-- contact. It never participates in the random civilian cast. No handle,
-- record or recording leaves this module for the speech helper.
local Settings = require("lfr/core/settings")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")
local Text = require("lfr/core/text")

local Assigned = {}
local slots = ""
local generation = 0
export type Binding = { ped: string?, model: string?, slot: string?, generation: number? }

function Assigned.enabled(): boolean
    return Settings.get("assigned_replies") and not Settings.get("native_npc_only")
end

function Assigned.new(): Binding
    return {}
end

-- The helper advertises only successfully prepared civilian slots. An
-- older helper never advertises any. Never infer readiness from a filename.
function Assigned.reset()
    slots = ""
    generation += 1
end

function Assigned.available(): boolean
    return slots ~= ""
end

function Assigned.receive(digits: string)
    if digits == slots then return end
    Assigned.reset()
    if #digits > 8 or not string.match(digits, "^[01345679]+$") then return end
    for i = 2, #digits do
        if string.byte(digits, i) <= string.byte(digits, i - 1) then return end
    end
    slots = digits
end

local function options(ped: string): string
    local ok, male = Native.call("PED::IS_PED_MALE", "h->b", ped)
    if not ok or type(male) ~= "boolean" then return "" end
    return (string.gsub(slots, if male then "[0134]" else "[5679]", ""))
end

-- Run at request time and again before playback. A change of person,
-- model, assigned slot or helper invalidates already generated speech.
function Assigned.voice(b: Binding?, ped: string, model: string): string?
    if not Assigned.enabled() or b == nil or b.generation ~= generation or b.slot == nil
        or #b.slot ~= 1 or b.ped ~= ped or b.model ~= model or ped == State.now.player.ped or not Native.exists(ped) then return nil end
    local choices = options(ped)
    if not string.find(choices, b.slot, 1, true) then return nil end
    return "p" .. b.slot
end

-- A menu reads the options when it opens. Its callback changes data only.
-- The owner must still be talking to this person when invoking the action.
function Assigned.option(b: Binding?, ped: string?): (string?, (() -> ())?)
    if not Assigned.enabled() or not Assigned.available() or not Settings.get("voices") or b == nil
        or ped == nil or ped == State.now.player.ped or not Native.exists(ped) or Native.is_dead(ped) then return nil, nil end
    local model = Native.model(ped)
    if model == nil then return nil, nil end
    local choices = options(ped)
    if choices == "" then return nil, nil end
    local slot = if b.generation == generation and b.ped == ped and b.model == model then b.slot else nil
    local position = if slot then string.find(choices, slot, 1, true) else nil
    local index = (position or 0) + 1
    local at_open, target = generation, b
    local label = if position and slot then "p" .. slot else Text.t("voice.unassigned")
    return Text.t("voice.assign", { slot = label }), function()
        if generation ~= at_open or not Assigned.enabled() then return end
        target.slot = if index <= #choices then string.sub(choices, index, index) else nil
        target.ped, target.model, target.generation = ped, model, at_open
    end
end

return Assigned
