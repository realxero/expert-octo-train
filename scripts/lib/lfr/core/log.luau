--!strict
-- Log lines, all starting with "lfr:".
-- VISE drops lines past 16 per tick and cuts them at 256 bytes, so lines wait here and leave a few at a time.
local Log = {}

local PREFIX = "lfr: "
local MAX_BYTES = 256
local PER_TICK = 10 -- below VISE's 16, which leaves room for its own libraries
local MAX_WAITING = 200

local waiting: { string } = {}
local dropped = 0
local told: { [string]: boolean } = {}

function Log.info(message: string)
    if #waiting >= MAX_WAITING then
        dropped += 1
        return
    end
    table.insert(waiting, string.sub(PREFIX .. message, 1, MAX_BYTES))
end

-- For problems that would repeat every tick: only the first line with this key is written.
function Log.once(key: string, message: string)
    if not told[key] then
        told[key] = true
        Log.info(message)
    end
end

-- Writes the oldest waiting lines. Called once per tick, and with no limit when the script goes away.
function Log.flush(limit: number?)
    local count = math.min(#waiting, limit or PER_TICK)
    for i = 1, count do
        vise.log(waiting[i])
    end
    if count > 0 then
        local rest = table.create(#waiting - count)
        table.move(waiting, count + 1, #waiting, 1, rest)
        waiting = rest
    end
    if dropped > 0 and #waiting == 0 then
        vise.log(PREFIX .. dropped .. " log line(s) dropped, too many at once")
        dropped = 0
    end
end

return Log
