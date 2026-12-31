--!strict
-- Opt-in, session-only sampling of VISE tick intervals. These are not GPU frame times.
-- Keep a bounded histogram and write aggregate counters to the existing local log.
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")

local PatrolTest = { name = "patrol_test", interval = 0.0, start = nil :: (() -> ())? }
local BUCKETS, WINDOW, DURATION = 500, 600, 3600
local bins: { number } = table.create(BUCKETS, 0)
local active, elapsed, checkpoint = false, 0.0, WINDOW
local frames, stalls, peak, units, failures = 0, 0, 0, 0, 0

local function clear()
    for i = 1, BUCKETS do bins[i] = 0 end
    frames, stalls, peak, units, failures = 0, 0, 0, 0, 0
end

-- Nearest rank, rounded up to a millisecond. Zero means no eligible samples.
local function percentile(p: number): number
    if frames == 0 then return 0 end
    local rank = math.ceil(frames * p / 100)
    for i = 1, BUCKETS do
        rank -= bins[i]
        if rank <= 0 then return i end
    end
    return BUCKETS
end

local function report(phase: string)
    Log.info(string.format("patrol-test %s t=%.1fs n=%d tick_ms p50=%d p95=%d p99=%d stalls=%d backup=%d/%d saves=%d/%d failed=%d",
        phase, elapsed, frames, percentile(50), percentile(95), percentile(99), stalls, State.now.backup.units, units,
        Store.pending_count(), peak, failures))
end

function PatrolTest.running(): boolean
    return active
end

function PatrolTest.set(on: boolean)
    if on == active then return end
    active = on
    if on then
        clear()
        elapsed, checkpoint = 0, WINDOW
        peak, units = Store.pending_count(), State.now.backup.units
        report("start")
    else
        report("stop")
    end
end

function PatrolTest.tick(_dt: number)
    if not active then return end
    local dt = PatrolTest.interval
    if not (dt > 0 and dt < 0.5) then
        stalls += 1
        return
    end
    local index = math.clamp(math.ceil(dt * 1000), 1, BUCKETS)
    bins[index] += 1
    frames += 1
    elapsed += dt
    peak = math.max(peak, Store.pending_count())
    units = math.max(units, State.now.backup.units)
    if elapsed >= DURATION then
        active = false
        report("complete")
        Events.emit("notice", { topic = "patrol_test", id = "patrol.test.done" })
    elseif elapsed >= checkpoint then
        report("sample")
        checkpoint += WINDOW
        clear()
    end
end

function PatrolTest.stop(_reason: string)
    PatrolTest.set(false)
end

Events.on("module.failed", function(name: any)
    if active then
        failures += 1
        if name == PatrolTest.name then active = false end
    end
end)

return PatrolTest
