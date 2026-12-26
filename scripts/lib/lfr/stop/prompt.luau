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

-- Call it as long as the prompt is to be there.
function Prompt.offer(p: Prompt, ped: string, text: string, dt: number, press: () -> ())
    p.wait = math.max(0, p.wait - dt)
    if p.on ~= nil and p.on ~= text then
        Prompt.drop(p)
    end
    if p.wait > 0 or (p.handle ~= nil and p.handle:exists()) then
        return
    end
    Prompt.drop(p)
    local handle, err = GameUI.prompt_on(ped, text, { x = 0, y = 0, z = 1 }, press)
    if handle == nil then
        p.wait = AGAIN_S
        Log.once("stop.prompt", "stop: no prompt at the driver: " .. tostring(err))
        return
    end
    p.handle, p.on = handle, text
end

return Prompt
