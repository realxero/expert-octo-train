--!strict
-- One of the game's own prompts over a person: asked for again when the game refused or dropped it.
local Log = require("lfr/core/log")
local GameUI = require("game_ui")

local Prompt = {}

local AGAIN_S = 1.5 -- after the game refused one

export type Prompt = { handle: any?, on: string?, wait: number }

function Prompt.new(): Prompt
    return { handle = nil, on = nil, wait = 0 }
end

function Prompt.drop(p: Prompt)
    local handle = p.handle
    p.handle, p.on = nil, nil
    if handle ~= nil then
        pcall(function()
            handle:remove()
        end)
    end
end

-- Call it as long as the prompt is to be there. at: a place for it instead of over the person, asked for each time it is made;
-- nil from there means over them.
function Prompt.offer(p: Prompt, ped: string, text: string, dt: number, press: () -> (),
    at: (() -> (number?, number?, number?))?)
    p.wait = math.max(0, p.wait - dt)
    if p.on ~= nil and p.on ~= text then
        Prompt.drop(p)
    end
    if p.wait > 0 or (p.handle ~= nil and p.handle:exists()) then
        return
    end
    Prompt.drop(p)
    local x: number?, y: number?, z: number? = nil, nil, nil
    if at ~= nil then
        x, y, z = at()
    end
    local handle, err = nil :: any, nil :: string?
    if x ~= nil and y ~= nil and z ~= nil then
        handle, err = GameUI.prompt_at(x, y, z, text, press)
    else
        handle, err = GameUI.prompt_on(ped, text, { x = 0, y = 0, z = 1 }, press)
    end
    if handle == nil then
        p.wait = AGAIN_S
        Log.once("stop.prompt", "stop: no prompt at the driver: " .. tostring(err))
        return
    end
    p.handle, p.on = handle, text
end

return Prompt
