--!strict
-- The plugin's v2 protocol tags every vehicle lease and echoes it in replies. Bare legacy replies cannot be
-- attributed to a vehicle, so an old plugin leaves can() false and lights uses the native fallback.
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local BarSide = require("lfr/duty/bar_side")

local Lamps = { name = "lamps", start = nil :: any, tick = nil :: any, stop = nil :: any }

Lamps.OFF, Lamps.LEFT, Lamps.RIGHT, Lamps.BOTH = 0, 1, 2, 3

local ASK, ANSWER = "lfr:lamps", "lfr:lamps.answer"
local AGAIN_S, HELLO_S, ACK_S = 1, 5, 4
local RETRY_S, COOLDOWN_S, HEALTHY_S = 0.5, 10, 5
local LONGER, LONGEST_S = 3, 300 -- each refusal in a row makes the wait longer: a try interrupts the emergency lights
local LOSSES, MAX_REFUSALS = 3, 16

local running, listening, ready, hello_pending = false, false, false, false
local session, serial = "", 0
local clock, hello_at = 0.0, 0.0
local refused: { [string]: { till: number, wait: number } } = {} -- also after the wait, until the car works
local car: string? = nil -- desired car, including while retrying a lost lease
local side, alone, losses = 0, false, 0
local turned = false -- as the plugin was told for this lease
local lease: string? = nil
local next_send, deadline, retry_at = 0.0, 0.0, 0.0
local healthy_since: number? = nil
local awaiting_ack = false

local function hex(c: string): string
    return (string.gsub(c, ".", function(byte: string)
        return string.format("%02x", string.byte(byte))
    end))
end

local function send(c: string, id: string, s: number, only: boolean)
    -- 1 = the whole bar, 2 = left and right are the other way round on this car
    local how = (if only then 1 else 0) + (if turned then 2 else 0)
    vise.events.emit(ASK, string.format("v2 %s %s %d %d %s", session, id, s, how, hex(c)))
end

local function close()
    local c, id = car, lease
    lease, healthy_since, awaiting_ack = nil, nil, false -- invalidate before emitting; a reply may be synchronous in the test host
    if c ~= nil and id ~= nil then
        send(c, id, Lamps.OFF, false)
    end
end

local function cool(c: string)
    local before = refused[c]
    local count, earliest, evict = 0, math.huge, nil :: string?
    for h, r in refused do
        count += 1
        if r.till < earliest then
            earliest, evict = r.till, h
        end
    end
    if before == nil and count >= MAX_REFUSALS and evict ~= nil then
        refused[evict] = nil
    end
    local wait = if before ~= nil then math.min(before.wait * LONGER, LONGEST_S) else COOLDOWN_S
    refused[c] = { till = clock + wait, wait = wait }
end

function Lamps.can(c: string): boolean
    local r = refused[c]
    return running and ready and #c == 16 and (r == nil or r.till <= clock)
end

local function open(c: string)
    -- Do not reuse a generation within this session, even if the counter were ever exhausted.
    if serial >= 0xFFFFFFFF then
        ready, car, hello_at = false, nil, math.huge
        return
    end
    serial += 1
    local id = string.format("%08x", serial)
    turned = BarSide.turned(c)
    lease, next_send, deadline, awaiting_ack = id, clock + AGAIN_S, clock + ACK_S, true
    send(c, id, side, alone)
end

local function abandon(c: string)
    cool(c)
    close()
    car, losses = nil, 0
end

-- only = the whole bar is yellow, front and back. Otherwise the front flashes red and blue.
function Lamps.show(c: string, s: number, only: boolean)
    if not Lamps.can(c) or s < Lamps.LEFT or s > Lamps.BOTH then
        return
    end
    if c == car and side == s and alone == only then
        return -- tick owns retries and heartbeat timing
    end
    if c ~= car or alone ~= only then
        close()
    end
    -- Only the other way: the new number replaces the old one, without an "off" in between. An "off" makes the plugin
    -- switch the lamps of pattern 1 off, and with the emergency lights on it would then wait for them in vain.
    if c ~= car then
        losses = 0
    end
    car, side, alone = c, s, only
    retry_at = clock
    open(c)
end

function Lamps.clear()
    close()
    car, losses = nil, 0
end

local function answered(word: any)
    if not running or type(word) ~= "string" then
        return
    end
    if word == "ready2 " .. session and hello_pending then
        ready, hello_pending = true, false
        return
    elseif word == "off2 " .. session and hello_pending then
        ready, hello_pending = false, false
        Lamps.clear()
        return
    end
    local c, id = car, lease
    if c == nil or id == nil then
        return
    end
    local suffix = "2 " .. session .. " " .. id .. " " .. hex(c)
    if word == "yes" .. suffix then
        if not awaiting_ack then
            return
        end
        awaiting_ack, deadline = false, clock + ACK_S
        local since = healthy_since
        if since ~= nil then
            if clock - since >= HEALTHY_S then
                losses = 0 -- sustained recovery, not a momentary yes/lost loop
                refused[c] = nil
            end
            return -- one comes every second, the first is enough for the log
        end
        healthy_since = clock
    elseif word == "no" .. suffix then
        abandon(c)
    elseif word == "lost" .. suffix then
        losses += 1
        if losses >= LOSSES then
            abandon(c)
        else
            close() -- duplicate/late replies to this attempt are ignored
            retry_at = clock + RETRY_S
        end
    else
        return
    end
    Log.info("lamps: " .. string.sub(word, 1, 5))
end

function Lamps.start()
    if running then
        return
    end
    -- A fresh challenge separates reloads. No persistence or host-specific clock API is needed.
    session = string.format("%04x%04x%04x%04x", math.random(0, 65535), math.random(0, 65535),
        math.random(0, 65535), math.random(0, 65535))
    serial, ready, running, hello_at, hello_pending = 0, false, true, clock, false
    table.clear(refused)
    if not listening then
        vise.events.on(ANSWER, answered)
        listening = true
    end
end

function Lamps.tick(dt: number)
    if not running then
        return
    end
    clock += dt
    if not ready then
        if clock >= hello_at then
            hello_at, hello_pending = clock + HELLO_S, true
            vise.events.emit(ASK, "hello2 " .. session)
        end
        return
    end
    local c, id = car, lease
    if c == nil then
        return
    elseif not Native.exists(c) then
        Lamps.clear()
    elseif id == nil then
        if clock >= retry_at then
            open(c)
        end
    elseif clock >= deadline then
        abandon(c)
        ready, hello_at, hello_pending = false, clock + COOLDOWN_S, false
    elseif clock >= next_send then
        next_send, awaiting_ack = clock + AGAIN_S, true
        send(c, id, side, alone)
    end
end

function Lamps.stop()
    running, ready, hello_pending = false, false, false
    Lamps.clear()
end

return Lamps :: typeof(Lamps) & Types.Module
