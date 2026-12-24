--!strict
-- Things of ours that must go. The game says a car is deleted and leaves it standing (seen in game, 2026-12-24), so each
-- one is looked at again and asked for in another way until it is gone.
local Types = require("lfr/core/types")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Trash = { name = "trash", tick = nil :: any, stop = nil :: any }

local AGAIN_S = 0.7
local TRIES = 5

local list: { { entity: string, wait: number, tries: number } } = {}

function Trash.add(entity: string)
    Native.delete(entity)
    table.insert(list, { entity = entity, wait = AGAIN_S, tries = 0 })
end

local function again(entity: string, try: number)
    Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", entity, true, true)
    if try % 2 == 1 then
        Native.call("ENTITY::_DELETE_ENTITY_DEFERRED", "h->", entity)
    else
        Native.delete(entity)
    end
end

function Trash.tick(dt: number)
    for i = #list, 1, -1 do
        local t = list[i]
        t.wait -= dt
        if t.wait <= 0 then
            t.wait = AGAIN_S
            if not Native.exists(t.entity) then
                table.remove(list, i)
                if t.tries > 0 then
                    Log.info(string.format("trash: gone after %d more tries", t.tries))
                end
            elseif t.tries >= TRIES then
                table.remove(list, i)
                Log.info("trash: could not be deleted, left to the game")
                Native.freeze(t.entity, false)
                Native.let_go(t.entity)
            else
                t.tries += 1
                again(t.entity, t.tries)
            end
        end
    end
end

return Trash :: Types.Module & { add: (string) -> () }
