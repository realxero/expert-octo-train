--!strict
-- What the sobriety tests and searches look like: one step after the other, each with the game's own clips.
-- The tests are scenes the game has for its own roadside stops. Which of the two plays the officer is known for the breath test
-- (Florinida FR) and taken over for the others. The names and lengths of the clips are from ragetools/vi-data.
local OwnClip = require("lfr/world/own_clip")
local Steer = require("lfr/world/steer")

export type Clip = { dict: number, clip: number, from: number?, own: string? } -- own: the name of ours, in data/own_clips
-- walk: what you go to first: "driver", "door" or "trunk" of their car. near: this close to the driver, metres.
-- out: the driver goes this far out from the side of the car first, metres, to have room.
-- facing: which way the driver turns: "you", "away" from you, or "aside": the walking clip turns left and goes 2.5 m that way,
-- so the driver looks to the right of the way along the car.
-- mouth: between these seconds your arm is steered, so that the tester's end is at their mouth.
-- exact: you stand exactly that far away.
-- grip: where the thing sits in the hand: x, y, z in metres and the turns around them in radians, as the hand sees it.
export type Step = {
    walk: string,
    near: number?,
    out: number?,
    facing: string?,
    hands: boolean?, -- the driver holds the hands up
    prop: string?, -- in your right hand
    exact: boolean?,
    grip: { number }?,
    you: Clip?,
    driver: Clip?, -- only when they stand outside
    seconds: number,
    mouth: { from: number, to: number, aim: Steer.Aim }?,
    again: boolean?, -- your clip starts over when it ends early
    fingers: boolean?, -- the thing is held upright between two fingers of the left hand
    upright: number?, -- from this second on the thing stands upright in your hand, or it is turned over
    you_right: Clip?, -- instead of yours on the right side of their car
    swing: { number }?, -- seconds in which the door opens, from and to, and in which it shuts
}

local OFFICER, DRIVER = 0x615E042D, 0xE2C086F4 -- action_ped_00, action_ped_01
-- scripted@non_interactive_events@vehicle@police_pulled_over@sobriety_test@...
local BREATH, ONE_LEG, WALK_TURN = 0x678251AA, 0xC5BB0F4A, 0x7482FDC8 -- breathalyzer_sober_g, one_leg_stand, walk_and_turn
-- gameplay@interaction_prop@looting@container@vertical@sml_item@stand@unarmed@duffle@rh@mid and @low: hands that go through things
local REACH: Clip = { dict = 0xF52FB58A, clip = 0x49F4AC81 } -- single_rf_base
local REACH_LOW: Clip = { dict = 0x0344EACF, clip = 0x49F4AC81 }

-- The light to follow, as the game's officers do it with a pencil, scripted@interactive_events@ie_duist@ig1_fail: penciltest,
-- seen in the game on 2026-12-27: about 1.3 m apart, a pencil upright in the left hand, from side to side, the drunk sways along.
local PENCIL_TEST, FOLLOW, FOLLOWED = 0x8815E94B, 0x8FDBFD98, 0x896CCB74 -- penciltest_cop, penciltest_drunk
local PENCIL = "0xCB62B6984BBE7C87" -- vise-validate: model-hash; prop_am_pencil_01a, 15 cm long on its x

local TESTER = "0x1D6A46E6DAD581D1" -- vise-validate: model-hash; prop_am_breathalyser_01a

local scenes: { [string]: { Step } } = {
    eye = { { walk = "driver", near = 1.3, facing = "you", exact = true, prop = PENCIL, fingers = true,
        you = { dict = PENCIL_TEST, clip = FOLLOW }, seconds = 9.433 } },
    eye_signs = { { walk = "driver", near = 1.3, facing = "you", exact = true, prop = PENCIL, fingers = true,
        you = { dict = PENCIL_TEST, clip = FOLLOW }, driver = { dict = PENCIL_TEST, clip = FOLLOWED }, seconds = 9.433 } },
    -- In the recording of 2026-12-30 the clip alone holds the tester next to the cheek, 0.11 m beside the middle of the head, from
    -- second 5 to 11. Its tube sticks out on the side of its -x, halfway up. Where the lips are is measured on Nate's video. Only next to the car: this arm goes out at the height of a standing head, so at a window it went over the roof or over a rider.
    breath = { { walk = "driver", near = 0.9, facing = "you", exact = true, prop = TESTER, you = { dict = BREATH, clip = OFFICER },
        driver = { dict = BREATH, clip = DRIVER }, seconds = 18.667,
        mouth = { from = 4.7, to = 11.2, aim = { tip = { -0.074, 0.005, 0.062 }, ahead = 0.1, down = 0.05 } } } },
    walk_turn = { { walk = "driver", near = 2, out = 1.3, facing = "aside", you = { dict = WALK_TURN, clip = OFFICER },
        driver = { dict = WALK_TURN, clip = DRIVER }, seconds = 28.333 } },
    one_leg = { { walk = "driver", near = 1.8, facing = "you", you = { dict = ONE_LEG, clip = OFFICER },
        driver = { dict = ONE_LEG, clip = DRIVER }, seconds = 23.333 } },
    -- The game's own pat-down (ie_cpdwn) is made for a wall or a car at one exact place: without it the officer leaned on the hood
    -- and the driver on nothing, in the game on 2026-12-28. These hands on somebody who holds theirs up looked right.
    -- in the game the reaching clips ended after about 1.5 s
    person = {
        { walk = "driver", near = 0.8, facing = "away", hands = true, you = REACH, seconds = 3.833, again = true },
        { walk = "driver", near = 0.8, hands = true, you = REACH_LOW, seconds = 3.4, again = true },
    },
    prisoner = {
        { walk = "driver", near = 0.8, facing = "away", you = REACH, seconds = 3.833, again = true },
        { walk = "driver", near = 0.8, you = REACH_LOW, seconds = 3.4, again = true },
    },
    vehicle = {
        { walk = "door", you = REACH, seconds = 3.833, again = true },
        { walk = "trunk", you = REACH_LOW, seconds = 3.4, again = true },
    },
}

-- LFR's own, made in Blender (tools/own-scenes.py, tools/own-arrest-scenes.py). They are played instead of the scene without
-- "own_" in front, as long as the game shows them as they were made (world/own_clip). The driver has to stand outside.
local PEN_GRIP = { 0.039, 0.095, -0.015, 0, 0, math.pi / 2 } -- upright between the thumb and the first finger, held below its middle
local function eye(theirs: string): { Step }
    return { { walk = "driver", near = 1, facing = "you", exact = true, prop = PENCIL, grip = PEN_GRIP,
        you = OwnClip.clip("own_eye_you"), driver = OwnClip.clip(theirs), seconds = 16 } }
end
scenes.own_eye = eye("own_eye_them")
scenes.own_eye_signs = eye("own_eye_drunk_them")
scenes.own_person = { { walk = "driver", near = 0.947, facing = "away", exact = true, you = OwnClip.clip("own_patdown_you"),
    driver = OwnClip.clip("own_patdown_them"), seconds = 19.5 } }
-- The tester stands in your fist, its tube over the first finger and towards their mouth. Two turns, so tools/clip-view.py draws it, and
-- `upright` looks whether the game takes them the same way.
scenes.own_breath = { { walk = "driver", near = 0.8, facing = "you", exact = true, prop = TESTER,
    grip = { 0.009, -0.012, -0.05, math.pi / 2, 0, math.pi }, upright = 1.6, you = OwnClip.clip("own_breath_you"),
    driver = OwnClip.clip("own_breath_them"), seconds = 12 } }
-- Their arms stay in the cuffs.
scenes.own_prisoner = { { walk = "driver", near = 0.95, facing = "away", exact = true, you = OwnClip.clip("own_frisk_you"), seconds = 15 } }
scenes.own_vehicle = {
    { walk = "door", you = OwnClip.clip("own_front_you"), you_right = OwnClip.clip("own_front_right_you"), seconds = 14.2,
        swing = { 0.8, 1.6, 12.6, 13.5 } },
    { walk = "trunk", you = OwnClip.clip("own_trunk_you"), seconds = 12 },
}

return scenes
