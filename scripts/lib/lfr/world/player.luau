--!strict
-- Keeps state.player up to date: the player's ped, and whether the game is on screen.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Native = require("lfr/world/native")

local Player: Types.Module = { name = "player" }

local CHECK_SCREEN_S = 0.25
local next_check = 0.0

function Player.tick(dt: number)
    local player = State.now.player
    player.ped = Native.player_ped()
    next_check -= dt
    if next_check <= 0 then
        next_check = CHECK_SCREEN_S
        local ok, shown = Native.call("CAMERA::IS_SCREEN_FADED_IN", "->b")
        player.visible = not ok or shown == true
    end
end

return Player
