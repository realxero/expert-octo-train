local T = require("vise_test")
local Hud = require("lfr/ui/hud")
local calls = {}
local ui = {
	viewport_size = function() return 1920, 1080 end,
	draw_rect = function(...) table.insert(calls, {"rect", ...}) end,
	draw_text_px = function(...) table.insert(calls, {"text", ...}) end,
}

T.test("hidden snapshot draws nothing", function()
	calls = {}
	Hud.draw(ui, nil)
	T.equal(#calls, 0)
end)

T.test("on and left use active indication", function()
	calls = {}
	Hud.draw(ui, {visible = true, lights = "on", direction = "left"})
	T.equal(calls[6][4], "ON")
	T.equal(calls[7][4], "DIRECTION")
	T.equal(calls[8][6], 0.95)
	T.equal(calls[10][6], 0.38)
	T.equal(calls[12][6], 0.38)
end)

T.test("off and unknown remain distinct", function()
	calls = {}
	Hud.draw(ui, {visible = true, lights = "off", direction = "off"})
	T.equal(calls[6][4], "OFF")
	T.equal(calls[7][4], "DIR OFF")
	calls = {}
	Hud.draw(ui, {visible = true})
	T.equal(calls[6][4], "?")
	T.equal(calls[7][4], "DIR ?")
	T.equal(calls[8][6], 0.38)
	T.equal(calls[10][6], 0.38)
	T.equal(calls[12][6], 0.38)
end)

local function sample()
    return { duty = { on = true }, player = { visible = true, ped = "p" },
        lights = { car = "car", flashing = true, red_blue = true, yellow = 1 } }
end

T.test("capture hides outside the current duty vehicle", function()
    local now = sample()
    T.equal(Hud.capture(nil, "car"), nil)
    T.equal(Hud.capture(now, nil), nil)
    T.equal(Hud.capture(now, "other"), nil)
    now.duty.on = false
    T.equal(Hud.capture(now, "car"), nil)
    now.duty.on = true
    now.player.visible = false
    T.equal(Hud.capture(now, "car"), nil)
    now.player.visible = true
    now.player.ped = nil
    T.equal(Hud.capture(now, "car"), nil)
end)
T.test("capture maps every published direction and light state", function()
    local now = sample()
    local snap = Hud.capture(now, "car")
    T.equal(snap.visible, true)
    T.equal(snap.lights, "on")
    T.equal(snap.direction, "left")
    now.lights.red_blue = false
    now.lights.yellow = 0
    snap = Hud.capture(now, "car")
    T.equal(snap.lights, "off")
    T.equal(snap.direction, "off")
    now.lights.yellow = 2
    T.equal(Hud.capture(now, "car").direction, "right")
    now.lights.yellow = 3
    T.equal(Hud.capture(now, "car").direction, "out")
end)
T.test("red blue command is independent of amber", function()
	local now = sample()
	now.lights.red_blue = false
	T.equal(Hud.capture(now, "car").lights, "off")
	T.equal(Hud.capture(now, "car").direction, "left")
	now.lights.red_blue = nil
	T.equal(Hud.capture(now, "car").lights, "?")
end)
