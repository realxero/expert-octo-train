--!nonstrict
-- After the shift the police must see everybody as before, also the one who waited while you played as an officer.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Native = require("lfr/world/native")
local Duty = require("lfr/duty/duty")

local JASON, OFFICER = T.handle(1), T.handle(2)
local ignored, exempt = {}, {}
Native.exists = function() return true end
Native.position = function() return 0, 0, 0 end
Native.call = function(name, _, ped, on)
    if name == "PLAYER::SET_POLICE_IGNORE_PLAYER" then ignored[ped] = on
    elseif name == "LAW::_SET_WANTED_ACTION_IGNORED_FOR_PED" then exempt[ped] = on
    elseif name == "PLAYER::GET_PLAYER_WANTED_LEVEL" then return true, 0
    end
    return true, nil
end
local now = State.now
now.player.ped, now.player.visible = JASON, true
Duty.start()
local function run(s) for _ = 1, math.ceil(s / 0.05) do Duty.tick(0.05) end end

T.test("the police leave you alone on duty, in whatever body, and only you", function()
    Events.emit("duty.toggle")
    run(2)
    T.equal(ignored[JASON], true)
    now.kit.body = { own = JASON, officer = OFFICER }
    now.player.ped = OFFICER
    run(1)
    T.equal(ignored[OFFICER], true)
    T.equal(ignored[JASON], false)
    T.equal(exempt[OFFICER], true)
    T.equal(exempt[JASON], false)
end)

T.test("after the shift nobody has it any more", function()
    ignored[JASON], exempt[JASON] = true, true -- left over from a version before a reload
    Events.emit("duty.toggle")
    T.equal(ignored, { [JASON] = false, [OFFICER] = false })
    T.equal(exempt, { [JASON] = false, [OFFICER] = false })
    -- and once more when you are back in your own skin, now as the player
    ignored[JASON], exempt[JASON] = true, true
    now.kit.body, now.player.ped = nil, JASON
    run(1)
    T.equal(ignored[JASON], false)
    T.equal(exempt[JASON], false)
end)

T.test("later another mod may use it, we do not touch it", function()
    run(20)
    ignored[OFFICER] = true
    now.player.ped = OFFICER
    run(5)
    T.equal(ignored[OFFICER], true)
end)
