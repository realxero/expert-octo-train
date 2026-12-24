--!nonstrict
-- The core modules by themselves (this test file has its own copy of them).
local T = require("vise_test")
local Text = require("lfr/core/text")
local Store = require("lfr/core/store")
local Events = require("lfr/core/events")
local Runner = require("lfr/core/runner")
local State = require("lfr/core/state")
local Agencies = require("lfr/data/agencies")

local FRAME = 1 / 40

T.test("text: fills in values and keeps unknown ones visible", function()
    T.equal(Text.t("duty.on.body", { agency = "100% Police" }), "On duty with 100% Police.")
    T.equal(Text.t("duty.on.body"), "On duty with {agency}.")
    T.equal(Text.t("duty.on.body", { other = 1 }), "On duty with {agency}.")
    T.equal(Text.t("no.such.line"), "no.such.line")
end)

T.test("text: another language, with English where a line is missing", function()
    T.equal(Text.use("es"), false)
    Text.add_language("es", { ["duty.on.title"] = "DE SERVICIO" })
    T.equal(Text.use("es"), true)
    T.equal(Text.t("duty.on.title"), "DE SERVICIO")
    T.equal(Text.t("duty.off.title"), "OFF DUTY")
    Text.use("en")
end)

T.test("store: reads give the new value at once, writes go out one per tick", function()
    for i = 1, 5 do
        Store.set("k" .. i, i)
    end
    T.equal(Store.get("k3"), 3)
    T.equal(vise.storage.get("k3"), nil)
    local function on_disk()
        local n = 0
        for i = 1, 5 do
            if vise.storage.get("k" .. i) ~= nil then n += 1 end
        end
        return n
    end
    local before = 0
    for _ = 1, 400 do
        Store.tick(FRAME)
        local now = on_disk()
        T.truthy(now - before <= 1)
        before = now
    end
    T.equal(before, 5)
end)

T.test("store: a table is saved as it was, and flush writes everything", function()
    local t = { a = 1 }
    Store.set("table", t)
    t.a = 2
    Store.set("k1", nil)
    Store.flush()
    T.equal(vise.storage.get("table"), { a = 1 })
    T.equal(vise.storage.get("k1"), nil)
end)

T.test("events: one listener that fails does not stop the next", function()
    local heard = 0
    Events.on("test", function() error("broken on purpose") end)
    Events.on("test", function(n) heard += n end)
    Events.emit("test", 2)
    T.equal(heard, 2)
end)

T.test("runner: a module that keeps failing is switched off, the others go on", function()
    local bad, good, failed = 0, 0, nil
    Events.on("module.failed", function(name) failed = name end)
    Runner.add({ name = "bad", tick = function() bad += 1; error("broken on purpose") end })
    Runner.add({ name = "good", tick = function() good += 1 end })
    for _ = 1, 20 do
        Runner.tick(FRAME)
    end
    T.equal(bad, Runner.MAX_ERRORS)
    T.equal(good, 20)
    T.equal(failed, "bad")
end)

T.test("state: nonsense from an older version is ignored", function()
    T.equal(State.restore(nil), false)
    T.equal(State.restore({ duty = 3 }), false)
    T.equal(State.restore({ duty = { on = "yes", saved_wanted_cap = "x" } }), true)
    T.equal(State.now.duty.on, false)
    T.equal(State.now.duty.saved_wanted_cap, nil)
end)

local Places = require("lfr/duty/places")
local function nearest_agency(x, y)
    return Agencies.get(Places.nearest(x, y).agency)
end

T.test("agencies: every place has one, and the nearest one is yours", function()
    for _, p in Agencies.places do
        T.truthy(Agencies.get(p.agency))
    end
    T.equal(nearest_agency(-2770, -6238).short, "KLPD")
    T.equal(nearest_agency(-743, 719).short, "VDPD")
end)

T.test("duty: taking the mod out of the folder mid-shift gives everything back", function()
    local Duty = require("lfr/duty/duty")
    T.fake("PLAYER::PLAYER_PED_ID", "h", 1)
    local duty = State.now.duty
    duty.on, duty.saved_wanted_cap, duty.story_paused = true, 3, true
    Duty.stop("reload")
    T.equal(duty.on, true)
    T.assert_not_called("MISC::SET_MISSION_FLAG")
    Duty.stop("removed")
    T.equal(duty.on, false)
    T.equal(T.calls("PLAYER::SET_MAX_WANTED_LEVEL", "i32")[1][1], 3)
    T.equal(T.calls("PLAYER::SET_POLICE_IGNORE_PLAYER", "h,b")[1][2], false)
    T.equal(T.calls("MISC::SET_MISSION_FLAG", "b")[1][1], false)
end)
