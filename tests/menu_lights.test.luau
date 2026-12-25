--!nonstrict
-- The menu's rows together with the real lights, lamps and siren modules; the car and the plugin are stand-ins.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Settings = require("lfr/core/settings")
local Native = require("lfr/world/native")
local Parts = require("lfr/world/car_parts")
local Text = require("lfr/core/text")
local Lights = require("lfr/duty/lights")
local Lamps = require("lfr/duty/lamps")
local Arrow = require("lfr/duty/arrow")
local Siren = require("lfr/duty/siren")
local Menu = require("lfr/ui/f4_menu")

local CAR, YELLOW = T.handle(2), 0xD3E033B7
local says, sent, seq, slot = "yes", "", 0, nil
Native.exists = function() return true end
Native.vehicle = function() return CAR end
Native.position = function() return 0, 0, 0 end
Native.model = function() return nil end
Parts.is_emergency = function() return true end
Native.call = function(name, _, _, a)
    if name == "VEHICLE::_HAS_NAMED_VEHICLE_CONTROL_INPUT" then return true, a ~= YELLOW end
    return true, nil
end
vise.events.on("lfr:lamps", function(text)
    local s = string.match(text, "^hello2 (%x+)$")
    if s then vise.events.emit("lfr:lamps.answer", "ready2 " .. s) return end
    local token, id, side, _, hex = string.match(text, "^v2 (%x+) (%x+) (%d) (%d) (%x+)$")
    if side ~= "0" then vise.events.emit("lfr:lamps.answer", says .. "2 " .. token .. " " .. id .. " " .. hex) end
end)
Menu.link.sync = function(json) sent = json return true end
Menu.link.poll = function() local raw = slot slot = nil return raw and Menu.link.bridge:dispatch_command_json(raw) end

local function run(s)
    for _ = 1, math.ceil(s / 0.05) do
        for _, m in { Lamps, Lights, Siren, Arrow, Menu } do m.tick(0.05) end
    end
    T.wait(1)
end
local function click(page, id)
    seq += 1
    slot = string.format('{"session":"a","seq":%d,"menu_id":"%s","item_id":"%s","type":"action"}', seq, page, id)
    run(1.5)
end
local function has(text) return string.find(sent, '"' .. text .. '"', 1, true) ~= nil end
local function yellow(way) return has(Text.t("menu.yellow", { way = Text.t(way) })) end

State.now.player.ped, State.now.player.visible, State.now.duty.on = T.handle(1), true, true
for _, m in { Lamps, Lights, Siren, Arrow, Menu } do m.start() end

T.test("menu and lights: the row follows the turn signal", function()
    run(1)
    T.truthy(yellow("arrow.off"))
    click("lfr_3", "yellow")
    T.equal(Arrow.by_hand, Lamps.LEFT)
    T.truthy(yellow("arrow.left"))
end)

T.test("menu and lights: a setting changes while the signal runs, and the signal stays", function()
    click("lfr_3", "glow.off")
    T.equal(Settings.get("glow"), false)
    T.truthy(has("glow.on"))
    T.equal({ Arrow.by_hand, State.now.lights.yellow }, { Lamps.LEFT, Lamps.LEFT })
end)

T.test("menu and lights: the plugin says no, and the row goes back to off", function()
    click("lfr_3", "yellow")
    says = "no"
    click("lfr_3", "yellow") -- the next side is refused
    run(2)
    T.equal(Arrow.by_hand, Lamps.OFF)
    T.truthy(yellow("arrow.off"))
end)

T.test("menu and lights: the siren row follows the sound", function()
    click("lfr_3", "siren_tone")
    T.truthy(has(Text.t("menu.siren_tone", { tone = Text.t(Siren.tone()) })))
    T.equal(Siren.tone(), "siren.sweep")
end)
