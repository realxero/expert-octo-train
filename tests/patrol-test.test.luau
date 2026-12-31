--!nonstrict
local T = require("vise_test")
local Monitor = require("lfr/core/patrol_test")
local State = require("lfr/core/state")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Events = require("lfr/core/events")
local Rows = require("lfr/ui/panel_rows")
local lines, waiting, completed = {}, 0, 0
Log.info = function(line) table.insert(lines, line) end
Store.pending_count = function() return waiting end
Events.on("notice", function(e) if e.id == "patrol.test.done" then completed += 1 end end)

local function run(dt, n)
    Monitor.interval = dt
    for _ = 1, n do Monitor.tick(dt) end
end

T.test("patrol test: disabled until selected, reports ranks, stalls, peaks and cleanup on unload", function()
    T.wait(0)
    Rows.pages(function() end)
    run(0.018, 20)
    T.equal(#lines, 0)
    Rows.act("patrol.test", true)
    waiting, State.now.backup.units = 5, 2
    run(0.010, 90)
    waiting, State.now.backup.units = 0, 0
    run(0.024, 8)
    run(0.050, 2)
    run(0.5, 1)
    run(0 / 0, 1)
    Events.emit("module.failed", "example")
    Monitor.stop("reload")
    T.equal(Monitor.running(), false)
    T.equal(#lines, 2)
    T.truthy(string.find(lines[2], "n=100 tick_ms p50=10 p95=24 p99=50 stalls=2 backup=0/2 saves=0/5 failed=1", 1, true))
    T.equal(completed, 0)
end)

T.test("patrol test: an hour of simulated ticks closes six bounded windows and stops itself", function()
    T.wait(0)
    table.clear(lines)
    Monitor.set(true)
    -- Exact binary fraction so each ten-minute window contains exactly 38,400 samples.
    for _ = 1, 600 do
        run(1 / 64, 384)
        T.wait(0)
    end
    T.equal(Monitor.running(), false)
    T.equal(completed, 1)
    T.equal(#lines, 7)
    for i = 2, 7 do
        T.truthy(string.find(lines[i], "n=38400 tick_ms p50=16 p95=16 p99=16 stalls=0", 1, true))
    end
    T.truthy(string.find(lines[7], "complete t=3600.0s", 1, true))
    Monitor.set(false)
    run(0.2, 10)
    T.equal(#lines, 7)
end)
