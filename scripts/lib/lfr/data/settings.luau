--!strict
-- The settings. Each one needs the lines setting.<id> and setting.<id>.help in text/en.
local Types = require("lfr/core/types")

local list: { Types.Setting } = {
    { id = "officer_body", default = false, locked = true },
    { id = "uniform", default = true },
    { id = "loadout", default = true },
    { id = "patrol_car", default = true },
    { id = "any_car", default = false },
    { id = "glow", default = true },
    { id = "gates", default = true },
    { id = "bystanders", default = true },
    { id = "hud", default = true },
    { id = "yield", default = true },
    { id = "runners", default = true },
    { id = "callouts", default = true },
    { id = "priority_calls", default = false },
    { id = "career", default = true },
    { id = "portraits", default = false },
    { id = "voices", default = true },
    { id = "native_replies", default = false },
    { id = "native_npc_only", default = true },
    { id = "assigned_replies", default = false },
    { id = "focus_contact", default = false },
    { id = "arrest_animation", default = true },
    { id = "search_props", default = true },
    { id = "check_animation", default = true },
    { id = "call_animation", default = true },
    { id = "service_animation", default = true },
    { id = "route_probe", default = false },
    { id = "radio_animation", default = true },
    { id = "station_icons", default = true },
    { id = "pause_story", default = true },
}

return list
