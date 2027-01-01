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

T.test("settings: an older NPC voice preference stays mixed without an automatic save", function()
    local before = { native_replies = true, voices = true, uniform = false }
    vise.storage.set("settings", before)
    local Settings = require("lfr/core/settings")
    T.equal(Settings.get("native_replies"), true)
    T.equal(Settings.get("native_npc_only"), false)
    T.equal(Settings.get("uniform"), false)
    T.equal(Store.get("settings"), before)
    vise.storage.remove("settings")
end)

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

-- A separate backend allows deterministic fault injection without modifying VISE's real storage.
local function faulty_store()
    local disk, calls, logs = {}, {}, {}
    local failures = {}
    local function attempt(kind, key, value)
        table.insert(calls, { kind, key })
        local failure = failures[key]
        if failure == "throw" then error("disk error") end
        if failure == "false" then return false end
        disk[key] = value
        return true
    end
    local store = Store.new({
        get = function(key)
            if failures[key] == "read" then error("read error") end
            return disk[key]
        end,
        set = function(key, value) return attempt("set", key, value) end,
        remove = function(key) return attempt("remove", key, nil) end,
    }, function() return 0 end, function(line) table.insert(logs, line) end)
    return store, disk, calls, failures, logs
end

T.test("store: interruption survives revision, another successful key and reload until every write clears", function()
    local store, disk, _, failures = faulty_store()
    store.set("bad", "v1"); store.set("good", true)
    T.equal(store.interrupted(), false)
    failures.bad = "false"; store.tick(1)
    T.equal(store.interrupted(), true)
    store.set("bad", "v2"); store.tick(1)
    T.equal(disk.good, true); T.equal(store.interrupted(), true)
    local restored, after = faulty_store()
    restored.restore(store.keep())
    T.equal(restored.interrupted(), true)
    restored.tick(1); T.equal(restored.interrupted(), false); T.equal(after.bad, "v2")
    restored.set("ordinary", true); T.equal(restored.interrupted(), false)
    failures.bad = nil; T.truthy(store.flush()); T.equal(store.interrupted(), false)
end)

T.test("store: a returned failure retains the newest value and retries with backoff", function()
    local store, disk, calls, failures = faulty_store()
    failures.name = "false"
    store.set("name", "old")
    store.tick(1)
    T.equal(#calls, 1)
    T.equal(store.pending_count(), 1)
    T.equal(store.get("name"), "old")
    store.set("name", "new")
    store.tick(0.1)
    T.equal(#calls, 1)
    failures.name = nil
    store.tick(1)
    T.equal(disk.name, "new")
    T.equal(store.pending_count(), 0)
end)

T.test("store: a throwing write does not block other keys forever", function()
    local store, disk, calls, failures = faulty_store()
    failures.bad = "throw"
    store.set("bad", 1)
    store.set("good", 2)
    store.tick(1)
    store.tick(1)
    T.equal(disk.good, 2)
    T.equal(store.get("bad"), 1)
    T.equal(store.pending_count(), 1)
    failures.bad = nil
    store.tick(1)
    T.equal(disk.bad, 1)
    T.equal(store.pending_count(), 0)
end)

T.test("store: failed deletion remains a pending tombstone until the backend recovers", function()
    local store, disk, calls, failures = faulty_store()
    disk.name = "saved"
    failures.name = "false"
    store.set("name", nil)
    store.tick(1)
    T.equal(store.get("name"), nil)
    T.equal(disk.name, "saved")
    T.equal(store.pending_count(), 1)
    T.equal(calls[1][1], "remove")
    failures.name = nil
    store.tick(1)
    T.equal(disk.name, nil)
    T.equal(store.pending_count(), 0)
end)

T.test("store: a failed read preserves the pending value without attempting a write", function()
    local store, disk, calls, failures = faulty_store()
    failures.name = "read"
    store.set("name", 3)
    store.tick(1)
    T.equal(#calls, 0)
    T.equal(store.get("name"), 3)
    T.equal(store.pending_count(), 1)
    failures.name = nil
    store.tick(1)
    T.equal(disk.name, 3)
    T.equal(store.pending_count(), 0)
end)

-- Three tries for each at the end: it is the last chance, and nothing waits in between.
T.test("store: a permanent failure cannot trap flush, and a later flush can retry", function()
    local store, disk, calls, failures, logs = faulty_store()
    failures.bad = "throw"
    store.set("bad", 1)
    store.set("good", 2)
    T.equal(store.flush(), false)
    T.equal(#calls, 4) -- bad three times, good once
    T.equal(disk.good, 2)
    T.equal(store.get("bad"), 1)
    T.equal(store.pending_count(), 1)
    T.truthy(string.find(logs[#logs], "flush incomplete", 1, true))
    failures.bad = nil
    T.equal(store.flush(), true)
    T.equal(disk.bad, 1)
    T.equal(store.pending_count(), 0)
end)

T.test("store: repeated failures increase the retry delay up to a bounded maximum", function()
    local store, disk, calls, failures = faulty_store()
    failures.bad = "false"
    store.set("bad", 1)
    store.tick(1) -- failure 1, 0.5 s delay
    store.tick(1) -- failure 2, 1 s delay
    store.tick(0.5)
    T.equal(#calls, 2)
    store.tick(0.5) -- failure 3, 2 s delay
    T.equal(#calls, 3)
    for _ = 1, 5 do store.tick(10) end
    local before = #calls
    failures.bad = nil
    store.tick(5)
    T.equal(#calls, before + 1)
    T.equal(disk.bad, 1)
end)

T.test("store: a failed read at a reload keeps what is in the file", function()
    local store, disk, _, failures = faulty_store()
    disk.name = "saved"
    failures.name = "read"
    store.set("name", "made from defaults")
    local kept = store.keep()
    T.equal(kept, { { key = "name", value = "made from defaults", seen = false } })
    local after, disk2, _, failures2 = faulty_store()
    disk2.name = "saved"
    after.restore(kept)
    T.equal(after.pending_count(), 0)
    failures2.name = "read" -- still not readable: also then not replaced
    after.restore(kept)
    T.equal(after.pending_count(), 0)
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

T.test("pace: says which part was slow, and once a minute what all of it costs", function()
    local Pace, Log = require("lfr/core/pace"), require("lfr/core/log")
    Pace.tick(60) -- what the tests before left
    local info, lines = Log.info, {}
    Log.info = function(line) table.insert(lines, line) end
    Pace.add("quick", 0.2)
    Pace.add("snail", 131)
    Pace.tick(59)
    Pace.add("quick", 0.2)
    Pace.tick(1)
    Log.info = info
    T.equal(lines, { "pace: snail took 131 ms", "pace: 65.70 ms a tick, the longest 131.2, most of it: snail 65.500, quick 0.200" })
end)
