--!strict
-- Saved data without stutter (from Leonida Dispatch by Fritix).
-- vise.storage.set rewrites the whole file and makes the frame wait: 8 ms on a free disk, 200 ms and more while the
-- game saves too. Values wait in memory here and leave one at a time. Reading always gives the newest value.
local Log = require("lfr/core/log")

local HOLD_S = 0.4 -- lets the changes of one action gather
local GAP_S = 0.15 -- between two writes
local SLOW_MS = 30 -- a write this slow means the disk is busy...
local SLOW_GAP_S = 1.5 -- ...so give it time
local RETRY_BASE_S = 0.5
local RETRY_MAX_S = 5

type Backend = {
    get: (string) -> any,
    set: (string, any) -> any,
    remove: (string) -> any,
}
type Entry = { value: any, failures: number }
type Result = "unchanged" | "saved" | "failed"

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

-- The production instance uses VISE. Tests use an independent backend to inject failed reads and writes.
local function new(backend: Backend, clock: () -> number, log: (string) -> ())
    local Store = {}
    local waiting: { [string]: Entry } = {} -- value nil = remove the key
    local order: { string } = {} -- keys waiting, oldest first
    local wait_s = 0.0

    function Store.get(key: string): any
        local w = waiting[key]
        if w ~= nil then
            return copy(w.value)
        end
        return backend.get(key)
    end

    function Store.set(key: string, value: any)
        if waiting[key] == nil then
            if #order == 0 then
                wait_s = math.max(wait_s, HOLD_S)
            end
            table.insert(order, key)
        end
        waiting[key] = { value = copy(value), failures = 0 }
    end

    function Store.pending_count(): number
        return #order
    end

    local function requeue(key: string, entry: Entry, detail: any): number
        entry.failures += 1
        table.insert(order, key)
        local delay = math.min(RETRY_MAX_S, RETRY_BASE_S * 2 ^ math.min(entry.failures - 1, 8))
        -- Avoid flooding the log on disk failure; keep the dirty entry accessible through get().
        if entry.failures == 1 or entry.failures % 10 == 0 then
            log(string.format("store: '%s' not saved (attempt %d, retry scheduled): %s", key, entry.failures, tostring(detail)))
        end
        return delay
    end

    -- Do not clear a pending entry until the backend has acknowledged it (or it already matches).
    local function write_one(): (Result, number)
        local key = table.remove(order, 1)
        if key == nil then
            return "unchanged", 0
        end
        local entry = waiting[key]
        local read_ok, existing = pcall(backend.get, key)
        if not read_ok then
            return "failed", requeue(key, entry, existing)
        end

        local unchanged = same(entry.value, existing)
        if not unchanged then
            local ok, done
            if entry.value == nil then
                ok, done = pcall(backend.remove, key)
            else
                ok, done = pcall(backend.set, key, entry.value)
            end
            -- Preserve the existing VISE contract: a thrown error or explicit false is failure.
            if not ok or done == false then
                return "failed", requeue(key, entry, done)
            end
        end

        -- A newer revision, if queued while the backend was working, still needs to be saved.
        if waiting[key] == entry then
            waiting[key] = nil
        else
            table.insert(order, key)
        end
        return if unchanged then "unchanged" else "saved", 0
    end

    -- At most one write attempt per tick; a failed key moves behind the others.
    function Store.tick(dt: number)
        wait_s = math.max(0, wait_s - dt)
        while wait_s <= 0 and #order > 0 do
            local key, t0 = order[1], clock()
            local result, retry = write_one()
            if result ~= "unchanged" then
                wait_s = if result == "failed" then math.max(GAP_S, retry) else GAP_S
                local ms = (clock() - t0) * 1000
                if ms >= SLOW_MS then
                    wait_s = math.max(wait_s, SLOW_GAP_S)
                    log(string.format("store: disk busy, '%s' took %.0f ms", key, ms))
                end
            end
        end
    end

    -- At shutdown, try each queued key once. A permanently failing backend must not hang the game.
    -- Failed entries remain pending while the instance exists; this cannot guarantee persistence on exit.
    function Store.flush(): boolean
        local count = #order
        for _ = 1, count do
            local result, retry = write_one()
            if result == "failed" then
                wait_s = math.max(wait_s, retry)
            end
        end
        if #order > 0 then
            log(string.format("store: flush incomplete, %d unsaved key(s) remain", #order))
            return false
        end
        return true
    end

    return Store
end

local default = new({
    get = vise.storage.get,
    set = vise.storage.set :: any,
    remove = vise.storage.remove :: any,
}, vise.time.clock, Log.info)

return {
    get = default.get,
    set = default.set,
    tick = default.tick,
    flush = default.flush,
    pending_count = default.pending_count,
    new = new,
}
