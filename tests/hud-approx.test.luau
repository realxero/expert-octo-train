local T = require('vise:test')
local Hud = require('lfr/ui/hud')
T.test('approximate sweep and capture', function()
    local function allOff(c) for i = 1, 6 do assert(c[i] == false) end end
    allOff(Hud.approx_columns("off", nil))
    allOff(Hud.approx_columns("left", 0))
    assert(Hud.approx_columns("?", 1) == nil)
    assert(Hud.approx_columns("left", nil) == nil)
    assert(Hud.approx_columns("left", 0/0) == nil)
    local l = Hud.approx_columns("left", 0.08)
    local r = Hud.approx_columns("right", 0.08)
    local o = Hud.approx_columns("out", 0.08)
    assert(not l[1] and l[5] and l[6])
    assert(r[1] and r[2] and not r[6])
    assert(not o[1] and o[3] and o[4] and not o[6])
    local now = {clock = 0.08, duty = {on = true}, player = {visible = true, ped = 1}, lights = {car = 2, red_blue = true, yellow = 1}}
    local snap = Hud.capture(now, 2)
    assert(snap.clock == 0.08 and snap.direction == "left" and snap.lights == "on")
    assert(Hud.capture(now, 3) == nil)
    local rects, labels = {}, {}
    local ui = { viewport_size = function() return 1920, 1080 end, draw_rect = function(...) table.insert(rects, {...}) end, draw_text_px = function(...) table.insert(labels, {...}) end }
    Hud.draw(ui, snap)
    local found = false
    for _, v in labels do if v[3] == "SWEEP ~" then found = true end end
    assert(found and #rects >= 10)
    local before = #rects
    Hud.draw(ui, nil)
    assert(#rects == before)
end)