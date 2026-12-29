--!strict
-- How long the parts of LFR take, for the log. VISE only says that all scripts together made the game wait, and only from
-- 17 ms up. This says which part it was, and what LFR costs when nothing goes wrong. It measures; it changes nothing.
local Log = require("lfr/core/log")

local Pace = {}

local SLOW_MS = 8 -- one part, in one tick: a quarter of a frame at 30 frames a second
local MAX_SLOW = 40 -- lines about that in one session
local EVERY_S = 60 -- between two summaries
local TOP = 3

local total: { [string]: number } = {} -- ms since the last summary
local ticks, all, worst, tick_ms, since = 0, 0.0, 0.0, 0.0, 0.0
local slow = 0

-- One part ran for so long.
function Pace.add(name: string, ms: number)
    total[name] = (total[name] or 0) + ms
    tick_ms += ms
    if ms >= SLOW_MS and slow < MAX_SLOW then
        slow += 1
        Log.info(string.format("pace: %s took %.0f ms", name, ms))
    end
end

-- After the last part of a tick.
function Pace.tick(dt: number)
    ticks += 1
    all += tick_ms
    worst = math.max(worst, tick_ms)
    tick_ms = 0
    since += dt
    if since < EVERY_S then
        return
    end
    local names: { string } = {}
    for name in total do
        table.insert(names, name)
    end
    table.sort(names, function(a, b)
        return total[a] > total[b]
    end)
    local most: { string } = {}
    for i = 1, math.min(TOP, #names) do
        table.insert(most, string.format("%s %.3f", names[i], total[names[i]] / ticks))
    end
    Log.info(string.format("pace: %.2f ms a tick, the longest %.1f, most of it: %s", all / ticks, worst, table.concat(most, ", ")))
    table.clear(total)
    ticks, all, worst, since = 0, 0, 0, 0
end

return Pace
