--!strict
-- Native game prompts tied to the actual interaction target. No callback
-- may choose a nearby substitute. Only the keys for lock-on options are
-- masked, and only on frames with a verified, usable group.
-- VISE prompt and control references (MIT) are credited in NOTICE.md.
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")
local Settings = require("lfr/core/settings")
local Text = require("lfr/core/text")

local Focus = {}
export type Box = {
    target: string?, model: string?, key: string?, generation: number?, id: number?,
    ready: number, retry: number,
}
local out = buffer.create(32)
local LOCK, AIM = 0xF8982F00, 0xF84FA74F
local OPTIONS = { 0xF63A17F9, 0x26A18F47, 0x09A92B8B }
local HOLD_S = 0.16
local function default_provider(): any return vise.gameui end
Focus.provider = default_provider
-- Set up at script load, so neither contacts nor stops depend on a UI page.
Focus.busy = function(): boolean return false end

function Focus.new(): Box
    return { ready = 0, retry = 0 }
end

local function held(key: number): boolean
    local ok, down = Native.call("PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, key)
    return ok and down == true
end

function Focus.target(): string?
    if not Settings.get("focus_contact") or Focus.busy() or (not held(LOCK) and not held(AIM)) then return nil end
    buffer.fill(out, 0, 0)
    local ok, found = Native.call("PLAYER::GET_PLAYER_INTERACTION_TARGET_ENTITY", "i32,buf,b,b->b", 0, out, false, false)
    if not ok or found ~= true then return nil end
    local ped = buffer.readstring(out, 0, 16)
    if not vise.native.handle_valid(ped) or not Native.exists(ped) then return nil end
    local read, human = Native.call("ENTITY::IS_ENTITY_A_PED", "h->b", ped)
    return if read and human == true then ped else nil
end

local function generation(ui: any): number?
    if ui == nil or type(ui.generation) ~= "function" then return nil end
    local ok, n = pcall(ui.generation)
    return if ok and type(n) == "number" then n else nil
end

function Focus.drop(b: Box, shutdown: boolean?)
    local id, owner = b.id, b.generation
    b.id, b.target, b.model, b.key, b.generation = nil, nil, nil, nil, nil
    b.ready, b.retry = 0, 0
    if id ~= nil and not shutdown then
        local ui = Focus.provider()
        if owner ~= nil and generation(ui) == owner then pcall(ui.group_close, id) end
    end
end

local function unavailable(b: Box): (number?, boolean)
    Focus.drop(b)
    b.retry = 1.5
    Log.once("focus.unavailable", "contact: native prompts unavailable, keeping menu controls")
    return nil, false
end

-- Return the action number and whether this frame belongs to the group.
-- A group is consumed by one selection. Discard old ids on provider changes.
function Focus.poll(b: Box, ped: string, model: string, labels: { string }, dt: number): (number?, boolean)
    if b.retry > 0 then b.retry = math.max(0, b.retry - dt); return nil, false end
    local ui = Focus.provider()
    local gen = generation(ui)
    if gen == nil or type(ui.group) ~= "function" or type(ui.group_poll) ~= "function"
        or type(ui.group_close) ~= "function" then return unavailable(b) end
    local key = table.concat(labels, "\n")
    if b.target ~= ped or b.model ~= model or b.key ~= key or b.generation ~= gen then
        Focus.drop(b)
        b.target, b.model, b.key, b.generation = ped, model, key, gen
        return nil, true
    end
    b.ready += dt
    if b.ready < HOLD_S then return nil, true end
    local id = b.id
    if id == nil then
        local ok, made = pcall(ui.group, Text.t("focus.police"), labels)
        if not ok or type(made) ~= "number" or made <= 0 then return unavailable(b) end
        b.id = made
        Log.once("focus.open", "contact: police prompt group registered")
    else
        local ok, row = pcall(ui.group_poll, id)
        if not ok or type(row) ~= "number" or row < 0 or row > #labels or row % 1 ~= 0 then return unavailable(b) end
        if row > 0 then
            b.id = nil -- selection consumes this group
            Focus.drop(b)
            for _, keycode in OPTIONS do
                if not Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, keycode, false) then return unavailable(b) end
            end
            return row, true
        end
    end
    for _, keycode in OPTIONS do
        if not Native.call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, keycode, false) then return unavailable(b) end
    end
    return nil, true
end

return Focus
