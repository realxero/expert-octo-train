--!nonstrict
local T = require("vise_test")
local Store = require("lfr/core/store")
local State = require("lfr/core/state")
local Calls = require("lfr/data/callouts")
local Fleets = require("lfr/data/fleet_packs")
local Agencies = require("lfr/data/agencies")
local Dispatch = require("lfr/callouts/dispatch")
local radio = require("lfr/data/radio_lines")
local offenses = require("lfr/data/offenses")
local personalities = require("lfr/data/personalities")

-- Stand in for the compiler outputs, independent of packs present in this checkout.
table.clear(Fleets)
table.insert(Fleets, { id = "coast", name = "Shore patrol", version = "1.2.3", agencies = {
    { id = "vcpd", cars = { "granger", "stanier_4" }, number = "31", beat = "coast" },
} })
local id = "lfr.callout.community.coast.test"
local extra = table.clone(Calls[1])
extra.id = id
table.insert(Calls, extra)
local disk = {}
local KEY = "lfr.packs"
Store.get = function(k) return disk[k] end
Store.set = function(k, v) disk[k] = v end
local Packs = require("lfr/community/packs")
local Assignment = require("lfr/duty/assignment")
local Garage = require("lfr/duty/garage")
local Real = require("lfr/duty/real_cars")
local Rows = require("lfr/ui/panel_rows")
local state = State.now
local vcpd = Agencies.get("vcpd")
local function reset()
    T.wait(0)
    table.clear(disk)
    state.duty.on, state.call.stage = false, nil
    Packs.start()
    Assignment.start()
end

T.test("packs: off-duty switches are independent and changes survive reload", function()
    reset()
    local pages = Rows.pages(function() end)
    local values = Rows.values(pages.packs, {})
    T.truthy(values["packs.fleet.coast"])
    T.truthy(values["packs.calls.coast"])
    Rows.act("packs.calls.coast", false)
    T.equal(Packs.allows(id), false)
    T.truthy(Packs.allows(Calls[1].id))
    T.truthy(Packs.fleet("vcpd"))
    local snapshot = disk[KEY]
    Packs.start()
    T.equal(snapshot.disabled["calls.coast"], true)
    T.equal(Packs.allows(id), false)
    state.duty.on = true
    T.equal(Rows.values(pages.packs, {})["packs.calls.coast.enabled"], false)
    Rows.act("packs.calls.coast", true)
    T.equal(Packs.allows(id), false)
    state.duty.on, state.call.stage = false, "offered"
    T.equal(Packs.set("calls.coast", true), false)
    state.call.stage = nil
    T.equal(Packs.set("fleet.unknown", false), false)
    T.truthy(Packs.set("calls.coast", true))
    T.truthy(Packs.allows(id))
end)

T.test("packs: garage keeps copied cars, skips duplicate presets and remembers explicit choices", function()
    reset()
    local old = Real.of
    Real.of = function() return {} end
    T.equal(Garage.chosen("vcpd").id, "granger")
    T.equal(Garage.next("vcpd").id, "stanier_4")
    T.equal(Garage.next("vcpd").id, "granger")
    T.truthy(Packs.set("fleet.coast", false))
    T.equal(Garage.chosen("vcpd").id, "stanier_4")
    T.truthy(Packs.set("fleet.coast", true))
    T.equal(Garage.chosen("vcpd").id, "granger")
    Real.of = function() return { { model = "0x1234", livery = 1 } } end
    local copy = Garage.next("vcpd")
    T.equal(copy.id, "stanier_4")
    T.truthy(Garage.next("vcpd").look)
    T.truthy(Packs.set("fleet.coast", false))
    T.truthy(Garage.chosen("vcpd").look)
    Real.of = old
end)

T.test("packs: assignment overrides follow the officer across deactivation and reset", function()
    reset()
    T.equal(Assignment.unit(vcpd), "VCPD 31")
    T.truthy(Assignment.prefers("vcpd", "boat_ramp"))
    T.truthy(Assignment.set("vcpd", "number", 3))
    T.truthy(Assignment.set("vcpd", "beat", 5))
    T.truthy(Packs.set("fleet.coast", false))
    Assignment.start()
    T.equal(Assignment.unit(vcpd), "VCPD 21")
    T.truthy(Assignment.prefers("vcpd", "highway"))
    T.truthy(Assignment.reset("vcpd"))
    Assignment.start()
    T.equal(Assignment.unit(vcpd), "VCPD 12")
    T.truthy(Assignment.prefers("vcpd", "bar"))
    T.truthy(Packs.set("fleet.coast", true))
    T.equal(Assignment.unit(vcpd), "VCPD 31")
end)

T.test("packs: unknown or damaged preferences preserve the save and leave built-in calls playable", function()
    reset()
    for _, bad in { false, { version = 2, disabled = {} }, { version = 1, disabled = { ["fleet.coast"] = 1 } },
        { version = 1, disabled = { ["calls."] = true } } } do
        disk[KEY] = bad
        Packs.start()
        T.equal(Packs.editable(), false)
        T.equal(Packs.set("calls.coast", false), false)
        T.equal(disk[KEY], bad)
        T.equal(Packs.allows(id), false)
        T.truthy(Packs.allows(Calls[1].id))
        T.equal(Packs.fleet("vcpd"), nil)
    end
    local prior = Store.get
    Store.get = function() error("unreadable") end
    Packs.start()
    T.equal(Packs.editable(), false)
    Store.get = prior
    disk[KEY] = nil
    Packs.start()
    local save = Store.set
    Store.set = function() return false end
    T.equal(Packs.set("fleet.coast", false), false)
    T.equal(Packs.editable(), false)
    T.equal(disk[KEY], nil)
    Store.set = save
end)

T.test("packs: capacity only forgets unavailable packs", function()
    reset()
    local off = { ["fleet.coast"] = true }
    for i = 1, 31 do off["calls.old" .. i] = true end
    disk[KEY] = { version = 1, disabled = off }
    Packs.start()
    T.truthy(Packs.set("calls.coast", false))
    T.equal(Packs.enabled("fleet.coast"), false)
    T.equal(disk[KEY].disabled["calls.old5"], nil)
end)

T.test("packs: dispatch filters manual and automatic choices before repeat fallback", function()
    reset()
    local time, enabled = 0, false
    local data = { callouts = { Calls[1] }, radio_lines = radio, offenses = offenses, personalities = personalities }
    local d = Dispatch.new(Store, function() return time end, function() return 0 end, data, function(i)
        return enabled and i == Calls[1].id
    end)
    for _ = 1, 200 do
        if d.status() ~= "loading" then break end
        T.wait(0)
        d.loadStep()
    end
    T.equal(d.status(), "ready")
    local ctx = { on_duty = true, available = true, location_types = { [Calls[1].location_type] = true } }
    local event, errorCode = d.startById(Calls[1].id, ctx)
    T.equal(event, nil)
    T.equal(errorCode, "disabled_callout")
    d.tick(ctx)
    time = 300
    event, errorCode = d.tick(ctx)
    T.equal(errorCode, "no_eligible_callout")
    T.equal(event, nil)
    enabled = true
    time = 350
    event = d.tick(ctx)
    T.equal(event.callout_id, Calls[1].id)
    d.decline(event.token)
    enabled = false
    time = 900
    d.tick(ctx)
    time = 1200
    event, errorCode = d.tick(ctx)
    T.equal(event, nil)
    T.equal(errorCode, "no_eligible_callout")
end)
