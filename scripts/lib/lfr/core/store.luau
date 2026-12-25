--!strict
-- Saved data without stutter (from Leonida Dispatch by Fritix).
-- vise.storage.set rewrites the whole file and makes the frame wait: 8 ms on a free disk, 200 ms and more while the
-- game saves too. Values wait in memory here and leave one at a time. Reading always gives the newest value.
-- A value the disk refuses goes on waiting. What still waits at a hot reload goes to the next version, see lfr.luau.
local Log = require("lfr/core/log")

local Store = {}

local HOLD_S = 0.4 -- lets the changes of one action gather
local GAP_S = 0.15 -- between two writes
local SLOW_MS = 30 -- a write this slow means the disk is busy...
local SLOW_GAP_S = 1.5 -- ...so give it time
local REFUSED_GAP_S = 30 -- the longest wait after a refused write: 2 s, 4 s, 8 s...
local LAST_TRIES = 3 -- for each value when the game closes

local waiting: { [string]: { value: any } } = {} -- value nil = remove the key
local order: { string } = {} -- keys waiting, oldest first
local wait_s = 0.0
local refused = 0 -- writes the disk refused, one after the other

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
    if refused > 0 then -- something new to write: do not sit out the long wait for the old one
        refused, wait_s = 0, math.min(wait_s, HOLD_S)
    end
    if waiting[key] == nil then
        if #order == 0 then
            wait_s = math.max(wait_s, HOLD_S)
        end
        table.insert(order, key)
    end
    waiting[key] = { value = copy(value) }
end

-- What was not written yet, for the next version of the script. `seen`: this version had read a value for the key. When
-- the file could not be read VISE gives nothing and refuses every write, and what we have is made from the defaults.
function Store.keep(): any
    local out = {}
    for _, key in order do
        table.insert(out, { key = key, value = copy(waiting[key].value), seen = vise.storage.get(key) ~= nil })
    end
    return out
end

function Store.restore(kept: any)
    if type(kept) ~= "table" then
        return
    end
    for _, w in kept do
        if type(w) == "table" and type(w.key) == "string" then
            if w.seen == false and vise.storage.get(w.key) ~= nil then
                Log.info("store: '" .. w.key .. "' stays as it is in the file, the version before could not read it")
            else
                Store.set(w.key, w.value)
            end
        end
    end
end

-- Writes the oldest waiting value. True when the disk was used. `again`: a refused value waits for another try.
local function write_one(again: boolean): boolean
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
    if ok and done ~= false then
        refused = 0
        return true
    end
    refused += 1
    if refused == 1 or not again then
        Log.info("store: '" .. key .. "' not saved: " .. tostring(done))
    end
    if again then
        table.insert(order, key) -- last, so that it does not hold up the others
        waiting[key] = { value = value }
    end
    return true
end

-- At most one write per tick.
function Store.tick(dt: number)
    wait_s = math.max(0, wait_s - dt)
    while wait_s <= 0 and #order > 0 do
        local key, t0 = order[1], vise.time.clock()
        if write_one(true) then
            local round = refused - #order -- below 0: others were not tried yet
            wait_s = if refused > 0 and round >= 0 then math.min(REFUSED_GAP_S, 2 ^ (round + 1)) else GAP_S
            local ms = (vise.time.clock() - t0) * 1000
            if ms >= SLOW_MS then
                wait_s = math.max(wait_s, SLOW_GAP_S)
                Log.info(string.format("store: disk busy, '%s' took %.0f ms", key, ms))
            end
        end
    end
end

-- Everything now: the game is closing.
function Store.flush()
    for try = 1, LAST_TRIES do
        for _ = 1, #order do
            write_one(try < LAST_TRIES)
        end
    end
end

return Store
