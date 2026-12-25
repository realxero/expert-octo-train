--!nonstrict
-- The learned police cars in the save file: small, complete, and what the versions before wrote is still read.
local T = require("vise_test")
local Agencies = require("lfr/data/agencies")
local Departments = require("lfr/data/department_looks")
local Known = require("lfr/data/real_looks")
local Store = require("lfr/core/store")
local Saved = require("lfr/duty/saved_looks")
local RealCars = require("lfr/duty/real_cars")

local FILE = 65536
local MODEL = Departments[1].model

local function bytes(packed)
    local n = 0
    for agency, rows in packed do
        n += #agency + 6
        if type(rows) == "string" then n += #rows else for _, row in rows do n += #row + 3 end end
    end
    return n
end
local function learned(i) -- a car of its own: most parts as the others have them, some new
    local parts = Saved.parts_of(Departments[i % #Departments + 1].parts)
    for k = 1, 5 do parts[k * 7] = 0xA0000000 + i * 8 + k end
    return { model = MODEL, livery = 0xB0000000 + i, paint = if i % 3 == 0 then nil else 0xC0000000 + i, parts = parts }
end
local function old_form(look)
    local hex = {}
    for _, part in look.parts do table.insert(hex, string.format("%08X", part)) end
    return { model = look.model, livery = look.livery, paint = look.paint, parts = table.concat(hex) }
end

T.test("a car comes back as it was, parts in their order, with and without a paint", function()
    local looks = { vcpd = { learned(1), learned(2) }, hpd = { learned(3) } }
    local packed, left_out = Saved.pack(looks)
    T.equal(left_out, 0)
    local back, old = Saved.unpack(packed)
    T.equal(back, looks)
    T.equal(old, false)
end)

T.test("a car from data/ is only named, also when two differ in their parts alone", function()
    local looks = { x = {} }
    for i, row in Departments do
        T.wait(0)
        looks.x[i] = Saved.from_data(row)
    end
    for _, row in Known.looks do table.insert(looks.x, Saved.from_data(row)) end
    T.wait(0)
    local packed = Saved.pack(looks)
    T.equal(packed._parts, "")
    T.truthy(bytes(packed) < 100 * #looks.x, tostring(bytes(packed)))
    T.equal(Saved.unpack(packed), looks)
end)

T.test("the form before is read, and what data/ has is recognised", function()
    local a, b = Saved.from_data(Departments[2]), learned(4)
    local back, old = Saved.unpack({ vcpd = { old_form(a), old_form(b) } })
    T.equal(old, true)
    T.equal(back, { vcpd = { a, b } })
    T.truthy(string.find(Saved.pack(back).vcpd[1], " =", 1, true))
end)

T.test("every department full of learned cars: it stays small, and the first ones are kept", function()
    local looks = {}
    for i, agency in Agencies.list do
        if i % 4 == 0 then T.wait(0) end
        looks[agency.id] = {}
        for k = 1, 5 do looks[agency.id][k] = learned(i * 5 + k) end
    end
    T.wait(0)
    local packed, left_out = Saved.pack(looks) -- in one tick, or the mod is stopped
    T.wait(0)
    T.truthy(left_out > 0)
    T.truthy(bytes(packed) < FILE / 2, tostring(bytes(packed)))
    T.truthy(bytes(packed) > Saved.MAX_BYTES * 0.8, tostring(bytes(packed)))
    local back = Saved.unpack(packed)
    for id, list in looks do
        T.equal(back[id][1], list[1], id)
    end
end)

T.test("a damaged file: what makes no sense is left out", function()
    local packed = Saved.pack({ vcpd = { learned(1) }, hpd = { Saved.from_data(Departments[1]) } })
    T.equal(Saved.unpack(nil), {})
    T.equal(Saved.unpack("x"), {})
    T.equal(Saved.unpack({ _parts = "", vcpd = packed.vcpd }), { vcpd = {} })
    T.equal(Saved.unpack({ _parts = packed._parts, vcpd = { packed.vcpd[1] .. "A", 7, {}, "", "0x1 2 3" } }), { vcpd = {} })
    T.equal(Saved.unpack({ hpd = { string.gsub(packed.hpd[1], "=.*", "=00000000") } }), { hpd = {} })
end)

T.test("real cars: an old file is read and written again in the short form, once", function()
    local mine = learned(6)
    Store.set("real_cars", { capd = { old_form(mine) }, nobody = { old_form(mine) } })
    RealCars.start()
    T.equal(RealCars.of("capd")[1], mine)
    local saved = Store.get("real_cars")
    T.equal(type(saved.capd[1]), "string")
    T.equal(saved.nobody, nil)
    RealCars.start()
    T.equal(Store.get("real_cars"), saved)
    T.equal(RealCars.of("capd")[1], mine)
end)
