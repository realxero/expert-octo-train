--!nonstrict
local T = require("vise_test")
local Native = require("lfr/world/native")
local Settings = require("lfr/core/settings")
local Portrait = require("lfr/cad/portrait")
local Age = require("lfr/data/age_bands")
local Models = require("lfr/data/people_models")
local Person = require("lfr/stop/person")
local Paint = require("lfr/ui/kit/paint")
local Screen = require("lfr/cad/screen")

T.test("identity: the civilian pool gets young adult IDs and older bodies keep plausible ages", function()
    for _, model in Models do
        local lo, hi = Age.range(model)
        T.equal(lo, 19); T.equal(hi, 31)
        T.equal(Person.make(function() return 0.99 end, model).age, 31)
    end
    T.equal(Age.draw("0x5CAAD4E2E9561012", 0), 54)
    T.equal(Age.draw("0x32EDCFD0174003E8", 1), 52)
    T.equal(Age.draw("unknown", 1), 41)
    T.equal(Person.again({ name = "Alex", age = 71, personality = "old", license = "license.valid" }, nil, nil, math.random).age, 71)
end)

local ped, me = T.handle(4), T.handle(1)
local id = { name = "Alex", license = "license.valid" }
local visible, model, calls, saved = true, "same", 0, nil
Native.exists = function(h) return h == ped end
Native.is_dead = function() return false end
Native.model = function() return model end
Native.call = function(name, _, ...)
    local a = { ... }
    if name == "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME" then return true, 16
    elseif name == "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE" then return true, 2, 3, 1.6
    elseif name == "ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD" then return true, visible
    elseif name == "GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD" then
        buffer.writef32(a[4], 0, 0.5); buffer.writef32(a[5], 0, 0.5 - (a[3] - 1.63) * 0.32)
        return true, true
    end
    return false
end
Portrait.screen = { capture_png = function(path, crop)
    calls += 1
    saved = { path = path, crop = crop }
    return true
end }
local function tick(person)
    Portrait.tick(person, me, 1920, 1080, 0.25)
end

T.test("portrait: opt-in, no card or wrong person or hidden face means no file", function()
    Settings.set("portraits", false)
    Portrait.offer(id, ped); tick(id)
    Settings.set("portraits", true)
    Portrait.offer({ license = "license.none" }, ped); tick(id)
    Portrait.offer(id, ped); tick(table.clone(id))
    Portrait.offer(id, ped); model = "changed"; tick(id)
    visible = false
    Portrait.offer(id, ped); for _ = 1, 10 do tick(id) end
    T.equal(calls, 0); T.equal(Portrait.path(id), nil)
    visible = true
end)

T.test("portrait: crop once and show only on that holder's page, with an optional texture", function()
    Settings.set("portraits", true)
    calls = 0; Portrait.reset()
    Portrait.offer(id, ped); tick(id); tick(id); Portrait.offer(id, ped); tick(id)
    T.equal(calls, 1)
    T.equal(saved.crop.w, saved.crop.h); T.truthy(saved.crop.w > 100 and saved.crop.w < 200)
    T.equal(saved.crop.max_width, 192)
    local path = Portrait.path(id)
    T.equal(path, "vise_exports/" .. saved.path); T.equal(Portrait.path(table.clone(id)), nil)
    local out = Screen.commands(1920, 1080, { view = { title = "Person", rows = {}, portrait = path },
        tab = 3, inside = true, at = 1, first = 1, unit = "test" })
    local ui = { viewport_size = function() end, draw_rect = function() end, draw_text_px = function() end }
    T.truthy(Paint.draw(ui, out))
    local picture = nil
    ui.draw_image = function(file) picture = file; return false end
    T.truthy(Paint.draw(ui, out)); T.equal(picture, path)
    tick(nil); T.equal(Portrait.path(id), nil)
    Settings.set("portraits", false)
end)
