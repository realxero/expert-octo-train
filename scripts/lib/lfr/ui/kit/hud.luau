--!strict
local Theme = require("lfr/ui/kit/theme")
local Paint = require("lfr/ui/kit/paint")
local t = require("lfr/core/text").t
local Hud = {}
export type Widget = typeof(Theme.widgets[1])
export type Placement = {x: number, y: number, scale: number, visible: boolean}
export type Config = {[string]: Placement}
-- over: how far above its street's limit it is, nil for normal traffic. speeding: far enough to stop it. posted: a sign says the limit.
export type RadarCar = {mph: number, over: number?, speeding: boolean?, limit: number?, posted: boolean?}
export type Radar = {limit: number?, posted: boolean?, front: RadarCar?, rear: RadarCar?}
export type Snapshot = {visible: boolean, vehicle: boolean?, unit: string?, status: string?, pursuit: boolean?, lights: string?, siren: string?, direction: string?, stopActive: boolean?, stopStage: string?, stopTitle: string?, radar: Radar?, subtitle: {speaker: string, text: string}?}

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

local definitions: {[string]: Widget} = {}
for _, def in ipairs(Theme.widgets) do definitions[def.id] = def end
local function docked(config: Config, id: string): boolean
    local p, def = config[id], definitions[id]
    return p.x == def.x and p.y == def.y
end

-- The six settings stay independent. Combine only untouched anchors of matching size.
local function together(config: Config, a: string, b: string): boolean
    return config[a].visible and config[b].visible and config[a].scale == config[b].scale
        and docked(config, a) and docked(config, b)
end

function Hud.mode(config: Config, snap: Snapshot?): string
    if snap then
        if snap.vehicle == false then return "foot" end
        if snap.lights == "off" and snap.siren == "off" and snap.direction == "off"
            and together(config, "lights", "direction") then return "idle" end
    end
    return "full"
end

-- Position the next item from the bottom of the previous one, including its scale.
-- Free placements continue to use the normalized x/y values in hud_layout.
function Hud.bounds(config: Config, w: number, h: number, mode: string?): {[string]: Paint.Box}
    local result: {[string]: Paint.Box} = {}
    local base = Paint.scale(w, h)
    if base <= 0 then return result end
    local margin, top = Theme.margin * base, Theme.stackTop * base
    for _, id in ipairs({"unit", "lights", "direction", "radar", "stop", "subtitle"}) do
        local p, def = config[id], definitions[id]
        local hidden = (mode == "foot" and (id == "lights" or id == "direction" or id == "radar"))
            or (mode == "idle" and id == "direction")
        if p and not hidden then
            local s = math.min(base*p.scale, (w-2*margin)/def.w, (h-2*margin)/def.h)
            local bw, bh = def.w*s, def.h*s
            local x, y = margin+(w-2*margin-bw)*p.x, margin+(h-2*margin-bh)*p.y
            if id ~= "subtitle" then
                -- Moving one widget must not pull the next one into its former slot.
                if p.y == def.y then y = top end
                if p.visible then
                    top = top + bh + Theme.stackGap*base
                    if id == "direction" or id == "radar" then top = top + 8*base end
                end
            end
            result[id] = Paint.box(x,y,bw,bh)
        end
    end
    return result
end

local function signal(value: string?): string
    if value == "on" then return t("hud.on") end
    if value == "off" then return t("hud.off") end
    return t("hud.unknown")
end

local c = Theme.color
local function drawAt(b: Paint.Box, width: number, out: {Paint.Command})
    local s = b.w / width
    local function rect(x: number, y: number, w: number, h: number, color: {number}, radius: number?)
        Paint.rect(out, Paint.box(b.x+x*s, b.y+y*s, w*s, h*s), color, (radius or 0)*s)
    end
    local function text(x: number, y: number, label: string, size: number, room: number, color: {number}, align: number?, weight: number?)
        Paint.label(out, b.x+x*s, b.y+y*s, label, size*s, room*s, color, weight or 2, align or 0)
    end
    return rect, text
end

local function controls(b: Paint.Box, snap: Snapshot, idle: boolean, out: {Paint.Command})
    local rect, text = drawAt(b, 368, out)
    rect(0, 0, 368, 60, c.panel, 6)
    if idle then
        text(15, 24, t("hud.rb"), 16, 40, c.muted)
        text(59, 24, t("hud.off"), 16, 45, c.ink)
        text(111, 24, t("hud.siren"), 16, 62, c.muted)
        text(177, 24, t("hud.off"), 16, 45, c.ink)
        text(226, 24, t("hud.advisor"), 16, 86, c.muted)
        text(317, 24, t("hud.off"), 16, 45, c.ink)
        return
    end
    local lit, loud = snap.lights == "on", snap.siren == "on"
    rect(10, 7, 170, 46, lit and c.border or c.row, 5)
    rect(188, 7, 170, 46, loud and c.border or c.row, 5)
    rect(21, 22, 14, 12, lit and c.lampRed or c.border, 2)
    rect(37, 22, 14, 12, lit and c.lampBlue or c.border, 2)
    rect(21, 37, 30, 2, c.muted)
    for i, height in ipairs({9, 18, 26, 18, 9}) do
        rect(194+i*6, 30-height/2, 4, height, loud and c.cyan or c.muted, 2)
    end
    local lightKnown = snap.lights == "on" or snap.lights == "off"
    local sirenKnown = snap.siren == "on" or snap.siren == "off"
    text(62, lightKnown and 24 or 13, t("hud.rb"), 17, 47, c.ink)
    text(238, sirenKnown and 24 or 13, t("hud.siren"), 17, 65, c.ink)
    local function state(x: number, value: string?, active: boolean)
        if value == "on" or value == "off" then
            text(x, 23, signal(value), 18, 48, active and c.cyan or c.muted, 2)
        else
            text(x, 34, signal(value), 14, 111, c.muted, 2)
        end
    end
    state(170, snap.lights, lit)
    state(348, snap.siren, loud)
end

local function advisor(b: Paint.Box, direction: string?, out: {Paint.Command})
    local rect, text = drawAt(b, 368, out)
    rect(0, 0, 368, 54, c.panel, 6)
    text(16, 21, t("hud.advisor"), 16, 100, c.muted)
    local both = direction == "out" or direction == "hazard"
    local side = direction == "left" or direction == "right"
    local label = t("hud.unknown")
    if direction == "left" then label = t("hud.left")
    elseif direction == "right" then label = t("hud.right")
    elseif both then label = t("hud.both")
    elseif direction == "off" then label = t("hud.off") end
    -- A steady command symbol. The native fallback has no verified sweep direction.
    if side then
        for i = 0, 4 do
            for j = 0, 6 do
                local offset = math.abs(j-3)
                if direction == "right" then offset = 3-offset end
                rect(124+i*21+offset*3, 16+j*3, 7, 3.2, c.amber)
            end
        end
    else
        for i = 0, 6 do rect(124+i*15, 21, 11, 12, both and c.amber or c.border, 2) end
    end
    text(352, 21, label, 17, 122, (side or both) and c.amber or c.muted, 2)
end

local function source(posted: boolean?): string
    if posted then return t("hud.sign") end
    return t("hud.estimate")
end

local function radar(b: Paint.Box, r: Radar, out: {Paint.Command})
    local rect, text = drawAt(b, 368, out)
    rect(0, 0, 368, 160, c.panel, 6)
    text(16, 13, definitions.radar.title, 16, 320, c.muted)
    rect(14, 37, 340, 1, c.border)
    local front, rear = r.front, r.rear
    local split = front and rear and (front.limit ~= rear.limit or front.posted ~= rear.posted)
    local function reading(x: number, title: string, value: number?, color: {number})
        text(x, 51, title, 16, 106, c.muted, 1)
        text(x, 77, value and tostring(value) or "--", 40, 109, value and color or c.muted, 1)
    end
    local function side(x: number, title: string, car: RadarCar?)
        local color = c.ink
        if car and car.speeding then color = c.red elseif car and car.over then color = c.amber end
        reading(x, title, car and car.mph, color)
        if car and car.speeding then
            rect(x-49, 119, 98, 29, c.red, 4)
            text(x-42, 128, t("hud.speeding"), 16, 42, c.panel)
            if car.over then text(x+43, 128, "+"..tostring(car.over), 16, 47, c.panel, 2) end
        elseif car and car.over then
            text(x, 128, "+"..tostring(car.over), 17, 100, c.amber, 1)
        end
    end
    side(65, t("hud.front"), front)
    side(184, t("hud.rear"), rear)
    rect(124, 51, 1, 94, c.border)
    rect(243, 51, 1, 94, c.border)
    if split and front and rear then
        -- Keep both limits under the same heading, in target order, with their own sources.
        text(304, 51, t("hud.limit"), 16, 105, c.muted, 1)
        local function limit(y: number, car: RadarCar, name: string)
            text(254, y, name, 15, 19, c.muted)
            text(276, y, car.limit and tostring(car.limit) or "--", 16, 35, c.ink)
            if car.limit then text(357, y, source(car.posted), 14, 45, c.muted, 2) end
        end
        limit(86, front, t("hud.front_short"))
        limit(122, rear, t("hud.rear_short"))
    else
        local car = front or rear
        local value, posted = r.limit, r.posted
        if car then value, posted = car.limit, car.posted end
        reading(304, t("hud.limit"), value, c.ink)
        if value then text(304, 128, source(posted), 17, 105, c.muted, 1) end
    end
end

local function speech(b: Paint.Box, speaker: string, lines: {string}, out: {Paint.Command})
    local rect, text = drawAt(b, 740, out)
    local offset = (3-#lines)*Theme.subtitleLine
    rect(0, offset, 740, Theme.captionHeight-offset, c.panel, 7)
    for i, height in ipairs({6, 13, 20, 13, 6}) do
        rect(10+i*5, offset+23-height/2, 3, height, c.cyan, 1)
    end
    text(53, offset+17, speaker, 17, 495, c.cyan)
    text(725, offset+18, definitions.subtitle.title, 14, 165, c.muted, 2)
    for i, line in ipairs(lines) do
        text(14, offset+48+(i-1)*Theme.subtitleLine, line, Theme.body, 712, c.ink, 0, 1)
    end
end

function Hud.prepare(config: Config, w: number, h: number, snap: Snapshot?, out: {Paint.Command}, cached: {[string]: Paint.Box}?, preview: boolean?, captions: {Paint.Command}?)
    if not snap or not snap.visible then return end
    local mode = Hud.mode(config, snap)
    local bounds = cached or Hud.bounds(config, w, h, mode)
    local hasStop = snap.stopActive == true or (snap.stopActive ~= false and snap.stopStage ~= nil and snap.stopStage ~= "")
    local merged = hasStop and not snap.stopTitle and not preview and together(config, "unit", "stop")
    local stage = (snap.stopStage and snap.stopStage ~= "" and snap.stopStage) or t("hud.unknown")
    if config.unit.visible and bounds.unit then
        local rect, text = drawAt(bounds.unit, 368, out)
        rect(0, 0, 368, 50, c.header, 6)
        for i, width in ipairs({23, 17, 11}) do rect(14, 8+i*7, width, 4, c.cyan, 1) end
        text(48, 17, snap.unit or t("hud.unknown"), 21, 138, c.ink)
        local status = (merged and stage) or snap.status or t("hud.unknown")
        local color = c.green
        if merged then color = snap.pursuit and c.red or c.amber
        elseif hasStop then color = c.cyan
        elseif not snap.status then color = c.muted end
        text(353, 19, status, 16, 166, color, 2)
    end
    if mode ~= "foot" then
        if config.lights.visible and bounds.lights then controls(bounds.lights, snap, mode == "idle", out) end
        if config.direction.visible and bounds.direction and mode ~= "idle" then advisor(bounds.direction, snap.direction, out) end
        if config.radar.visible and bounds.radar and snap.radar then radar(bounds.radar, snap.radar, out) end
    end
    if hasStop and not merged and config.stop.visible and bounds.stop then
        local rect, text = drawAt(bounds.stop, 368, out)
        rect(0, 0, 368, 66, c.panel, 6)
        text(16, 11, snap.stopTitle or definitions.stop.title, 16, 336, c.muted)
        text(16, 36, stage, 21, 336, snap.pursuit and c.red or c.ink)
    end
    if config.subtitle.visible and bounds.subtitle and snap.subtitle then
        local lines = Paint.wrap(snap.subtitle.text, 712, Theme.body, 3)
        speech(bounds.subtitle, snap.subtitle.speaker, lines, out)
        -- Menus and CAD reserve a fixed lane. Reuse the same lines without moving saved anchors.
        if captions then
            local s = Paint.scale(w, h)
            local width, height = 740*s, Theme.captionHeight*s
            local lane = Paint.box((w-width)/2, h-Theme.margin*s-height, width, height)
            speech(lane, snap.subtitle.speaker, lines, captions)
        end
    end
end

-- A scaled, labeled viewport next to the settings menu. Sample data keeps
-- every visible part editable even when no traffic stop or subtitle is active.
-- Remapping the real cached bounds lets the player move a part anywhere
-- without the menu obscuring that location.
function Hud.preview(config: Config, w: number, h: number, bounds: {[string]: Paint.Box}, panel: Paint.Box,
    selected: string?, out: {Paint.Command}, s: number)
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
        radar = {limit = 40, posted = true, front = {mph = 63, limit = 40, posted = true, over = 23, speeding = true}, rear = {mph = 38, limit = 40, posted = true}},
        subtitle = {speaker = "DISPATCH / RADIO", text = "Plate comes back clear. No flags on that vehicle."}}
    Hud.prepare(config, w, h, sample, out, mapped, true)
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
