--!strict
local Theme = require("lfr/ui/kit/theme")
local Paint = require("lfr/ui/kit/paint")
local Hud = {}
export type Placement = {x: number, y: number, scale: number, visible: boolean}
export type Config = {[string]: Placement}
export type Snapshot = {visible: boolean, unit: string?, status: string?, lights: string?, siren: string?, direction: string?, stopStage: string?, subtitle: {speaker: string, text: string}?}

function Hud.defaults(): Config
    local config: Config = {}
    for _, def in ipairs(Theme.widgets) do
        config[def.id] = {x = def.x, y = def.y, scale = 1, visible = true}
    end
    return config
end

function Hud.set(config: Config, id: string, key: string, value: any): boolean
    local p = config[id]
    if not p then return false end
    if key == "visible" and type(value) == "boolean" then p.visible = value; return true end
    if not Paint.finite(value) then return false end
    if key == "x" then p.x = Paint.clamp(value, 0, 1)
    elseif key == "y" then p.y = Paint.clamp(value, 0, 1)
    elseif key == "scale" then p.scale = Paint.clamp(value, Theme.minWidgetScale, Theme.maxWidgetScale)
    else return false end
    return true
end

function Hud.bounds(config: Config, w: number, h: number): {[string]: Paint.Box}
    local result: {[string]: Paint.Box} = {}
    local base = Paint.scale(w, h)
    if base <= 0 then return result end
    local margin = Theme.margin * base
    for _, def in ipairs(Theme.widgets) do
        local p = config[def.id]
        if p then
            local s = math.min(base*p.scale, (w-2*margin)/def.w, (h-2*margin)/def.h)
            local bw, bh = def.w*s, def.h*s
            result[def.id] = Paint.box(margin+(w-2*margin-bw)*p.x, margin+(h-2*margin-bh)*p.y, bw, bh)
        end
    end
    return result
end

local function signal(value: string?): string
    if value == "on" then return "ON" end
    if value == "off" then return "OFF" end
    return "UNKNOWN"
end

-- Host calls on snapshot or placement change. The host owns subtitle lifetime
-- and must clear stale vehicle/stop data before publishing a new snapshot.
function Hud.prepare(config: Config, w: number, h: number, snap: Snapshot?, out: {Paint.Command}, cached: {[string]: Paint.Box}?)
    if not snap or not snap.visible then return end
    local bds = cached or Hud.bounds(config, w, h)
    local c = Theme.color
    for _, def in ipairs(Theme.widgets) do
        local b, p = bds[def.id], config[def.id]
        if not b or not p or not p.visible or (def.id == "subtitle" and not snap.subtitle) then
            -- Hidden parts generate no commands.
        else
            local s = b.w / def.w
            local function rect(x: number, y: number, width: number, height: number, color: {number}, radius: number?)
                Paint.rect(out, Paint.box(b.x+x*s, b.y+y*s, width*s, height*s), color, (radius or 0)*s)
            end
            local function text(x: number, y: number, label: any, size: number, width: number, color: {number}, weight: number?)
                Paint.label(out, b.x+x*s, b.y+y*s, label, size*s, width*s, color, weight, 0)
            end
            rect(0, 0, def.w, def.h, c.panel, Theme.radius)
            rect(0, 0, Theme.bar, def.h, c.cyan, 2)
            text(14, 9, def.title, Theme.small, def.w-28, c.muted)
            if def.id == "unit" then
                text(14, 30, snap.unit or "UNKNOWN", Theme.body, def.w-28, c.ink, 2)
                text(14, 53, snap.status or "UNKNOWN", Theme.small, def.w-28, c.cyan, 1)
            elseif def.id == "lights" then
                local lights, siren = signal(snap.lights), signal(snap.siren)
                local lightColor, sirenColor = c.muted, c.muted
                if lights == "ON" then lightColor = c.cyan end
                if siren == "ON" then sirenColor = c.red end
                rect(14, 34, 128, 44, c.row, 4)
                rect(150, 34, 128, 44, c.row, 4)
                text(22, 39, "LIGHTS", Theme.small, 112, c.muted)
                text(22, 57, lights, Theme.small, 112, lightColor, 2)
                text(158, 39, "SIREN", Theme.small, 112, c.muted)
                text(158, 57, siren, Theme.small, 112, sirenColor, 2)
            elseif def.id == "direction" then
                local direction = snap.direction
                local label = "UNKNOWN"
                if direction == "left" then label = "< LEFT"
                elseif direction == "right" then label = "RIGHT >"
                elseif direction == "out" or direction == "hazard" then label = "< BOTH >"
                elseif direction == "off" then label = "OFF" end
                for i, item in ipairs({"left", "out", "right"}) do
                    local color = c.row
                    if direction == item or (item == "out" and direction == "hazard") then color = c.amber end
                    rect(14+(i-1)*90, 34, 84, 10, color, 3)
                end
                text(14, 52, label, Theme.body, def.w-28, c.ink, 2)
            elseif def.id == "stop" then
                text(14, 38, snap.stopStage or "UNKNOWN", Theme.body, def.w-28, c.ink, 2)
            elseif def.id == "subtitle" and snap.subtitle then
                text(14, 30, snap.subtitle.speaker, Theme.small, def.w-28, c.cyan, 2)
                -- Two lines, split at the nearest space; ellipsis if oversized.
                local budget = math.floor((def.w-28)/(Theme.body*1.04))
                local first, second = Paint.wrap(snap.subtitle.text, budget)
                text(14, 52, first, Theme.body, def.w-28, c.ink)
                if second ~= "" then text(14, 78, second, Theme.body, def.w-28, c.ink) end
            end
        end
    end
end

return Hud
