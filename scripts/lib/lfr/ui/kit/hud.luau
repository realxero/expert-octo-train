--!strict
local Theme = require("lfr/ui/kit/theme")
local Paint = require("lfr/ui/kit/paint")
local Hud = {}
export type Placement = {x: number, y: number, scale: number, visible: boolean}
export type Config = {[string]: Placement}
-- over: how far above its street's limit it is, nil for normal traffic. speeding: far enough to stop it. posted: a sign says the limit.
export type RadarCar = {mph: number, over: number?, speeding: boolean?}
export type Radar = {limit: number?, posted: boolean?, front: RadarCar?, rear: RadarCar?}
export type Snapshot = {visible: boolean, vehicle: boolean?, unit: string?, status: string?, lights: string?, siren: string?, direction: string?, stopActive: boolean?, stopStage: string?, stopTitle: string?, radar: Radar?, subtitle: {speaker: string, text: string}?}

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
    local hasStop = snap.stopActive == true or (snap.stopActive ~= false and snap.stopStage ~= nil and snap.stopStage ~= "")
    for _, def in ipairs(Theme.widgets) do
        local b, p = bds[def.id], config[def.id]
        if not b or not p or not p.visible or (def.id == "subtitle" and not snap.subtitle)
            or (def.id == "stop" and not hasStop) or (def.id == "radar" and not snap.radar)
            or (snap.vehicle == false and (def.id == "lights" or def.id == "direction" or def.id == "radar")) then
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
            text(14, 9, (def.id == "stop" and snap.stopTitle) or def.title, Theme.small, def.w-28, c.muted)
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
                text(14, 38, (snap.stopStage and snap.stopStage ~= "" and snap.stopStage) or "UNKNOWN", Theme.body, def.w-28, c.ink, 2)
            elseif def.id == "radar" and snap.radar then
                local r = snap.radar
                local function cell(i: number, label: string, value: number?, note: string?, color: {number}, noteColor: {number})
                    local x = 14+(i-1)*90
                    rect(x, 34, 84, 72, c.row, 4)
                    text(x+8, 40, label, Theme.small, 68, value and c.ink or c.muted)
                    text(x+8, 60, value and string.format("%d", value) or "--", Theme.title, 68, value and color or c.muted, 2)
                    if value and note then text(x+8, 88, note, Theme.small, 68, noteColor, 2) end
                end
                local function side(i: number, label: string, car: RadarCar?)
                    if car then
                        local color = c.cyan
                        if car.speeding then color = c.red elseif car.over then color = c.amber end
                        cell(i, label, car.mph, car.over and string.format("+%d", car.over) or nil, color, color)
                    else cell(i, label, nil, nil, c.muted, c.muted) end
                end
                cell(1, "LIMIT", r.limit, r.posted and "SIGN" or "EST.", c.ink, c.muted)
                side(2, "FRONT", r.front)
                side(3, "REAR", r.rear)
            elseif def.id == "subtitle" and snap.subtitle then
                text(14, 30, snap.subtitle.speaker, Theme.small, def.w-28, c.cyan, 2)
                local lines = Paint.wrap(snap.subtitle.text, def.w-28, Theme.body, 3)
                for i, line in ipairs(lines) do
                    text(14, 52+(i-1)*Theme.subtitleLine, line, Theme.body, def.w-28, c.ink)
                end
            end
        end
    end
end

-- A scaled, labeled viewport next to the settings menu. Sample data keeps
-- every visible part editable even when no traffic stop or subtitle is active.
-- Remapping the real cached bounds lets the player move a part anywhere
-- without the menu obscuring that location.
function Hud.preview(config: Config, w: number, h: number, bounds: {[string]: Paint.Box}, panel: Paint.Box,
    selected: string?, out: {Paint.Command}, s: number)
    local c = Theme.color
    local pad, header = Theme.padding*s, Theme.previewHeader*s
    local roomW, roomH = panel.w-2*pad, panel.h-header-2*pad
    if roomW <= 0 or roomH <= 0 or w <= 0 or h <= 0 then return end
    local scale = math.min(roomW/w, roomH/h)
    local pw, ph = w*scale, h*scale
    local px, py = panel.x+(panel.w-pw)/2, panel.y+header+pad
    Paint.rect(out, Paint.box(panel.x, panel.y, panel.w, header+ph+2*pad), c.panel, Theme.radius*s)
    Paint.label(out, panel.x+pad, panel.y+10*s, "HUD PREVIEW  /  SAMPLE DATA", Theme.body*s, roomW, c.cyan, 2)
    local caption = "Move, resize or hide a part to preview its layout."
    if selected and config[selected] then
        for _, def in ipairs(Theme.widgets) do
            if def.id == selected then
                caption = def.title .. "  /  " .. (config[selected].visible and "VISIBLE" or "HIDDEN")
                break
            end
        end
    end
    Paint.label(out, panel.x+pad, panel.y+36*s, caption, Theme.small*s, roomW, c.muted)
    Paint.rect(out, Paint.box(px, py, pw, ph), c.header, 0)
    local mapped: {[string]: Paint.Box} = {}
    for id, b in pairs(bounds) do
        mapped[id] = Paint.box(px+b.x*scale, py+b.y*scale, b.w*scale, b.h*scale)
    end
    local sample: Snapshot = {visible = true, unit = "LFR-12", status = "ON PATROL", lights = "on", siren = "off",
        direction = "left", stopActive = true, stopStage = "ID CHECK",
        radar = {limit = 40, posted = true, front = {mph = 63, over = 23, speeding = true}, rear = {mph = 38}},
        subtitle = {speaker = "DISPATCH / RADIO", text = "Plate comes back clear. No flags on that vehicle."}}
    Hud.prepare(config, w, h, sample, out, mapped)
    if selected and config[selected] and config[selected].visible and mapped[selected] then
        local b = mapped[selected]
        local edge = math.min(2*s, b.w/2, b.h/2)
        Paint.rect(out, Paint.box(b.x, b.y, b.w, edge), c.amber, 0)
        Paint.rect(out, Paint.box(b.x, b.y+b.h-edge, b.w, edge), c.amber, 0)
        Paint.rect(out, Paint.box(b.x, b.y, edge, b.h), c.amber, 0)
        Paint.rect(out, Paint.box(b.x+b.w-edge, b.y, edge, b.h), c.amber, 0)
    end
end

return Hud
