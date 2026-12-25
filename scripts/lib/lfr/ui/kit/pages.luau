--!strict
local Theme = require("lfr/ui/kit/theme")
local Menu = require("lfr/ui/kit/menu")
local Pages = {}

local function row(id: string, label: string, kind: string, help: string): Menu.Row
    return {id = id, label = label, kind = kind, help = help}
end
local function folder(id: string, label: string, help: string): Menu.Row
    local r = row(id, label, "folder", help)
    r.page = id
    return r
end
local function choice(id: string, label: string, help: string, options: {string}): Menu.Row
    local r = row(id, label, "choice", help)
    r.options = options
    return r
end
local function slider(id: string, label: string, help: string, lo: number, hi: number, step: number): Menu.Row
    local r = row(id, label, "slider", help)
    r.min, r.max, r.step = lo, hi, step
    return r
end

-- A starting table. The integrator can append rows/pages before opening.
-- Domain IDs are requests for the host; they never call game modules here.
function Pages.make(): Menu.Pages
    local pages: Menu.Pages = {
        root = {title = "Main menu", rows = {
            folder("duty", "Duty", "Shift status, agency and uniform."),
            folder("car", "Patrol car", "Patrol vehicle and equipment."),
            folder("lights", "Lights and siren", "Emergency lighting and audible signals."),
            folder("stop", "Traffic stop", "Start a stop, inspect and resolve."),
            folder("radio", "Radio", "Dispatch, backup and calls."),
            folder("records", "Records", "Driver and vehicle records."),
            folder("settings", "Settings", "Personalize the interface."),
        }},
        duty = {title = "Duty", rows = {
            row("duty.active", "On duty", "switch", "Request a change in patrol duty."),
            row("duty.station", "Go to station", "button", "Request station navigation."),
        }},
        car = {title = "Patrol car", rows = {
            row("car.request", "Request patrol car", "button", "Request a patrol vehicle."),
            row("car.return", "Return patrol car", "button", "Request vehicle return."),
        }},
        lights = {title = "Lights and siren", rows = {
            row("lights.active", "Emergency lights", "switch", "Request emergency light change."),
            row("lights.siren", "Siren", "switch", "Request siren change."),
            choice("lights.tone", "Siren tone", "Choose an available siren tone.", {"Wail", "Yelp", "Priority"}),
            choice("lights.direction", "Turn direction", "Choose an amber direction.", {"Off", "Left", "Right", "Outward"}),
            row("lights.pattern", "Next pattern", "button", "Request the next supported pattern."),
        }},
        stop = {title = "Traffic stop", rows = {
            row("stop.start", "Initiate stop", "button", "Request a stop on the selected vehicle."),
            row("stop.end", "End stop", "button", "Request release of the current stop."),
            choice("stop.tone", "Officer tone", "Choose the tone of dialogue.", {"Friendly", "Neutral", "Firm"}),
        }},
        radio = {title = "Radio", rows = {
            row("radio.backup", "Request backup", "button", "Ask dispatch for assistance."),
            row("radio.accept", "Accept callout", "button", "Accept the offered call."),
            row("radio.decline", "Decline callout", "button", "Decline the offered call."),
        }},
        records = {title = "Records", rows = {
            row("records.plate", "Plate check", "button", "Request vehicle registration information."),
            row("records.license", "License check", "button", "Request driver license information."),
        }},
        settings = {title = "Settings", rows = {folder("hud", "Patrol HUD", "Move, resize or hide HUD parts.")}},
        hud = {title = "Patrol HUD", rows = {}},
    }
    for _, def in ipairs(Theme.widgets) do
        local id = "hud." .. def.id
        local name = string.sub(def.title, 1, 1) .. string.lower(string.sub(def.title, 2))
        table.insert(pages.hud.rows, folder(id, name, "Adjust this HUD part."))
        pages[id] = {title = name, rows = {
            row(id..".visible", "Visible", "switch", "Show or hide this HUD part."),
            slider(id..".x", "Horizontal position", "Move from left to right.", 0, 1, 0.025),
            slider(id..".y", "Vertical position", "Move from top to bottom.", 0, 1, 0.025),
            slider(id..".scale", "Size", "Change the size of this HUD part.", Theme.minWidgetScale, Theme.maxWidgetScale, 0.05),
        }}
    end
    return pages
end

return Pages
