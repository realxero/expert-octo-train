--!strict
-- The one state table. core/types says who owns which part; everyone else only reads.
local Types = require("lfr/core/types")

local state: Types.State = {
    clock = 0,
    player = { ped = nil, visible = false },
    pad = false,
    duty = { on = false, agency = nil, saved_wanted_cap = nil, story_paused = false },
}

local State = { now = state }

-- What a hot reload hands to the next version. Plain data only.
function State.keep(): any
    return { duty = table.clone(state.duty) }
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
    return true
end

return State
