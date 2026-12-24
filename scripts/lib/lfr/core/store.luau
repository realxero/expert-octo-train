--!strict
-- Saved data without stutter (from Leonida Dispatch by Fritix).
-- vise.storage.set rewrites the whole file and makes the frame wait: 8 ms on a free disk, 200 ms and more while the
-- game saves too. Values wait in memory here and leave one at a time. Reading always gives the newest value.
local Log = require("lfr/core/log")

local Store = {}

local HOLD_S = 0.4 -- lets the changes of one action gather
local GAP_S = 0.15 -- between two writes
local SLOW_MS = 30 -- a write this slow means the disk is busy...
local SLOW_GAP_S = 1.5 -- ...so give it time

local waiting: { [string]: { value: any } } = {} -- value nil = remove the key
local order: { string } = {} -- keys waiting, oldest first
local wait_s = 0.0

local function copy(v: any): any
    if type(v) ~= "table" then
        return v
    end
    local out: any = {}
    for k, x in v do
        out[k] = copy(x)
    end
    return out
end

local function same(a: any, b: any): boolean
    if type(a) ~= "table" or type(b) ~= "table" then
        return a == b
    end
    for k, x in a do
        if not same(x, b[k]) then
            return false
        end
    end
    for k in b do
        if a[k] == nil then
            return false
        end
    end
    return true
end

function Store.get(key: string): any
    local w = waiting[key]
    if w ~= nil then
        return copy(w.value)
    end
    return vise.storage.get(key)
end

function Store.set(key: string, value: any)
    if waiting[key] == nil then
        if #order == 0 then
            wait_s = math.max(wait_s, HOLD_S)
        end
        table.insert(order, key)
    end
    waiting[key] = { value = copy(value) }
end

-- Writes the oldest waiting value. True when the disk was used.
local function write_one(): boolean
    local key = table.remove(order, 1)
    if key == nil then
        return false
    end
    local value = waiting[key].value
    waiting[key] = nil
    if same(value, vise.storage.get(key)) then
        return false
    end
    local ok, done
    if value == nil then
        ok, done = pcall(vise.storage.remove, key)
    else
        ok, done = pcall(vise.storage.set, key, value)
    end
    if not ok or done == false then
        Log.info("store: '" .. key .. "' not saved: " .. tostring(done))
    end
    return true
end

-- At most one write per tick.
function Store.tick(dt: number)
    wait_s = math.max(0, wait_s - dt)
    while wait_s <= 0 and #order > 0 do
        local key, t0 = order[1], vise.time.clock()
        if write_one() then
            wait_s = GAP_S
            local ms = (vise.time.clock() - t0) * 1000
            if ms >= SLOW_MS then
                wait_s = SLOW_GAP_S
                Log.info(string.format("store: disk busy, '%s' took %.0f ms", key, ms))
            end
        end
    end
end

-- Everything now: the game is closing.
function Store.flush()
    while #order > 0 do
        write_one()
    end
end

return Store
