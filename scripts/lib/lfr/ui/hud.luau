--!strict
-- Isolated renderer prototype. No native reads or controls are performed here.
-- The caller must provide an immutable, game-thread-published snapshot.
local Hud = {}

-- An illustrative directional sweep, not a lamp readback.
function Hud.approx_columns(direction: any, clock: any): {boolean}?
    if direction == "off" then return {false, false, false, false, false, false} end
    if direction ~= "left" and direction ~= "right" and direction ~= "out" then return nil end
    if type(clock) ~= "number" or clock ~= clock or clock < 0 or clock == math.huge then return nil end
    local step = math.floor((clock % 0.975) / 0.075)
    local columns = {}
    for i = 0, 5 do
        local distance = if direction == "out" then (if i >= 3 then i - 3 else 2 - i) * 2
            elseif direction == "right" then i else 5 - i
        columns[i + 1] = step > 0 and distance <= step
    end
    return columns
end

function Hud.draw(ui: any, snapshot: {visible: boolean, lights: string, direction: string, clock: any}?)
	if not snapshot or not snapshot.visible then
		return
	end
	local width, height = ui.viewport_size()
	if width <= 0 or height <= 0 then return end
	local s = math.min(1.5, width / 300, height / 1080)
	local x, y = width - 284 * s, height - 174 * s

    local function rect(dx: number, dy: number, w: number, h: number, r: number, g: number, b: number, a: number)
		ui.draw_rect(x + dx*s, y + dy*s, w*s, h*s, r, g, b, a, 4*s)
	end
    local function label(dx: number, dy: number, str: string, size: number, r: number, g: number, b: number, align: number?)
		ui.draw_text_px(x + dx*s, y + dy*s, str, size*s, r, g, b, 1, 1, align)
	end

	rect(0, 0, 260, 140, 0.03, 0.04, 0.05, 0.95)
	rect(4, 4, 252, 132, 0.12, 0.13, 0.15, 0.96)
	label(12, 8, "LFR CMD", 12, 0.75, 0.78, 0.82, 0)
	label(12, 30, "R/B", 14, 0.92, 0.94, 0.96, 0)
	local light = snapshot.lights
	if light == "on" then
		rect(180, 24, 68, 26, 0.12, 0.42, 0.72, 1)
	else
		rect(180, 24, 68, 26, 0.25, 0.27, 0.30, 1)
	end
	local lightText = light == "on" and "ON" or (light == "off" and "OFF" or "?")
	label(214, 29, lightText, 14, 1, 1, 1, 1)
	local direction = snapshot.direction
	local known = direction == "off" or direction == "left"
	known = known or direction == "out" or direction == "right"
	local dirText = not known and "DIR ?" or (direction == "off" and "DIR OFF" or "DIRECTION")
	label(12, 56, dirText, 11, 0.75, 0.78, 0.82, 0)

    local function button(dx: number, title: string, active: boolean)
		if active then
			rect(dx, 74, 76, 26, 0.95, 0.62, 0.12, 1)
			label(dx + 38, 79, title, 13, 0.08, 0.08, 0.08, 1)
		else
			rect(dx, 74, 76, 26, 0.38, 0.40, 0.43, 1)
			label(dx + 38, 79, title, 13, 0.94, 0.94, 0.94, 1)
		end
	end
	button(10, "< LEFT", direction == "left")
	button(92, "< OUT >", direction == "out")
	button(174, "RIGHT >", direction == "right")
    -- SWEEP ~ is a sketch of the requested direction, not the lamp phase.
    local columns = Hud.approx_columns(direction, snapshot.clock)
    label(12, 114, "SWEEP ~", 10, 0.75, 0.78, 0.82, 0)
    for i = 1, 6 do
        if columns and columns[i] then
            rect(92 + (i - 1) * 23, 116, 18, 7, 0.95, 0.62, 0.12, 1)
        else
            rect(92 + (i - 1) * 23, 116, 18, 7, 0.28, 0.29, 0.30, 1)
        end
    end
    if not columns then label(238, 112, "?", 11, 0.75, 0.78, 0.82, 0) end
end

-- Capture only published LFR state, not a physical-lamp reading.
function Hud.capture(now: any, vehicle: any): {visible: boolean, lights: string, direction: string, clock: any}?
    if now == nil or not now.duty.on or not now.player.visible or now.player.ped == nil
        or vehicle == nil or now.lights.car ~= vehicle then
        return nil
    end
    local light = if now.lights.red_blue == true then "on"
        elseif now.lights.red_blue == false then "off" else "?"
    local yellow = now.lights.yellow
    local direction = if yellow == 0 then "off" elseif yellow == 1 then "left"
        elseif yellow == 2 then "right" elseif yellow == 3 then "out" else "?"
    return { visible = true, lights = light, direction = direction, clock = now.clock }
end
return Hud
