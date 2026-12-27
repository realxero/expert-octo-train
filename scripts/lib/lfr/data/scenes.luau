--!strict
-- What the sobriety tests and searches look like: one step after the other, each with the game's own clips.
-- The tests are scenes the game has for its own roadside stops. Which of the two plays the officer is known for the breath test
-- (Florinida FR) and taken over for the others. The names and lengths of the clips are from ragetools/vi-data.
export type Clip = { dict: number, clip: number, from: number? }
-- walk: what you go to first: "driver", "door" or "trunk" of their car. near: this close to the driver, metres.
-- facing: which way the driver turns: "you", "away" from you, or "along" the car.
export type Step = {
    walk: string,
    near: number?,
    facing: string?,
    hands: boolean?, -- the driver holds the hands up
    prop: string?, -- in your right hand
    you: Clip?,
    driver: Clip?, -- only when they stand outside
    seconds: number,
}

local OFFICER, DRIVER = 0x615E042D, 0xE2C086F4 -- action_ped_00, action_ped_01
-- scripted@non_interactive_events@vehicle@police_pulled_over@sobriety_test@...
local BREATH, ONE_LEG, WALK_TURN = 0x678251AA, 0xC5BB0F4A, 0x7482FDC8 -- breathalyzer_sober_g, one_leg_stand, walk_and_turn
-- gameplay@interaction_prop@looting@container@vertical@sml_item@stand@unarmed@duffle@rh@mid and @low: hands that go through things
local REACH: Clip = { dict = 0xF52FB58A, clip = 0x49F4AC81 } -- single_rf_base
local REACH_LOW: Clip = { dict = 0x0344EACF, clip = 0x49F4AC81 }

local TESTER = "0x1D6A46E6DAD581D1" -- vise-validate: model-hash; prop_am_breathalyser_01a
local PEN = "0x16DB610BFB31634C" -- vise-validate: model-hash; prop_am_ped_pen_01a

local scenes: { [string]: { Step } } = {
    -- the arm goes out to the driver after 4.6 s of this clip: a pen for the eyes to follow
    eye = { { walk = "driver", near = 1.1, facing = "you", prop = PEN, you = { dict = BREATH, clip = OFFICER, from = 0.2 }, seconds = 7 } },
    breath = { { walk = "driver", near = 1.1, facing = "you", prop = TESTER, you = { dict = BREATH, clip = OFFICER },
        driver = { dict = BREATH, clip = DRIVER }, seconds = 18.667 } },
    walk_turn = { { walk = "driver", near = 2, facing = "along", you = { dict = WALK_TURN, clip = OFFICER },
        driver = { dict = WALK_TURN, clip = DRIVER }, seconds = 28.333 } },
    one_leg = { { walk = "driver", near = 1.8, facing = "you", you = { dict = ONE_LEG, clip = OFFICER },
        driver = { dict = ONE_LEG, clip = DRIVER }, seconds = 23.333 } },
    person = {
        { walk = "driver", near = 0.8, facing = "away", hands = true, you = REACH, seconds = 3.833 },
        { walk = "driver", near = 0.8, hands = true, you = REACH_LOW, seconds = 3.4 },
    },
    prisoner = {
        { walk = "driver", near = 0.8, facing = "away", you = REACH, seconds = 3.833 },
        { walk = "driver", near = 0.8, you = REACH_LOW, seconds = 3.4 },
    },
    vehicle = {
        { walk = "door", you = REACH, seconds = 3.833 },
        { walk = "trunk", you = REACH_LOW, seconds = 3.4 },
    },
}

return scenes
