--!strict
-- What the sobriety tests and searches look like: one step after the other, each with the game's own clips.
-- The tests are scenes the game has for its own roadside stops. Which of the two plays the officer is known for the breath test
-- (Florinida FR) and taken over for the others. The names and lengths of the clips are from ragetools/vi-data.
export type Clip = { dict: number, clip: number, from: number? }
-- walk: what you go to first: "driver", "door" or "trunk" of their car. near: this close to the driver, metres.
-- out: the driver goes this far out from the side of the car first, metres, to have room or to lean on it.
-- facing: which way the driver turns: "you", "away" from you, "along" the car, or to the "car" with you right behind.
-- exact: you stand exactly that far away, and at the window right in front of the driver's face.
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
    again: boolean?, -- your clip starts over when it ends early
    other: string?, -- the scene to play when this one is not there (only in the first step)
    window: string?, -- the scene to play when the driver sits in the car (only in the first step)
    fingers: boolean?, -- the thing is held upright between two fingers of the left hand
}

local OFFICER, DRIVER = 0x615E042D, 0xE2C086F4 -- action_ped_00, action_ped_01
-- scripted@non_interactive_events@vehicle@police_pulled_over@sobriety_test@...
local BREATH, ONE_LEG, WALK_TURN = 0x678251AA, 0xC5BB0F4A, 0x7482FDC8 -- breathalyzer_sober_g, one_leg_stand, walk_and_turn
-- gameplay@interaction_prop@looting@container@vertical@sml_item@stand@unarmed@duffle@rh@mid and @low: hands that go through things
local REACH: Clip = { dict = 0xF52FB58A, clip = 0x49F4AC81 } -- single_rf_base
local REACH_LOW: Clip = { dict = 0x0344EACF, clip = 0x49F4AC81 }

-- The pat-down the game's officers do in the street, scripted@interactive_events@ie_cpdwn@ig2_patdown_tough_male_wall and
-- @ig6_patdown_tough_female_wall@arrest: idle, 26 s. How far the two stand apart is a guess until it was seen in the game.
local FRISK_MAN, FRISK_WOMAN, FRISKS, MAN, WOMAN = 0xAE1C83B5, 0x8CB5130C, 0x4F31CC5B, 0x64D80740, 0xBDFF2DB9

-- The light to follow, as the game's officers do it with a pencil, scripted@interactive_events@ie_duist@ig1_fail: penciltest,
-- seen in the game on 2026-12-27: about 1.3 m apart, a pencil upright in the left hand, from side to side, the drunk sways along.
local PENCIL_TEST, FOLLOW, FOLLOWED = 0x8815E94B, 0x8FDBFD98, 0x896CCB74 -- penciltest_cop, penciltest_drunk
local PENCIL = "0xCB62B6984BBE7C87" -- vise-validate: model-hash; prop_am_pencil_01a, 15 cm long on its x

local TESTER = "0x1D6A46E6DAD581D1" -- vise-validate: model-hash; prop_am_breathalyser_01a
local LIGHT = "0x3D08DE09C214409C" -- vise-validate: model-hash; prop_am_torch_02a, a flashlight 16 cm long
-- The tester stands on its z in the hand and points at the driver. The flashlight is long on its y: turned to lie the same way.
local LIGHT_GRIP = { -0.02, 0, 0.06, math.pi / 2, 0, 0 }

local scenes: { [string]: { Step } } = {
    eye = { { walk = "driver", near = 1.3, facing = "you", exact = true, prop = PENCIL, fingers = true,
        you = { dict = PENCIL_TEST, clip = FOLLOW }, seconds = 9.433, other = "eye_light", window = "eye_light" } },
    eye_signs = { { walk = "driver", near = 1.3, facing = "you", exact = true, prop = PENCIL, fingers = true,
        you = { dict = PENCIL_TEST, clip = FOLLOW }, driver = { dict = PENCIL_TEST, clip = FOLLOWED }, seconds = 9.433,
        other = "eye_light", window = "eye_light" } },
    -- At the window. The arm goes out to the driver after 4.6 s of this clip: a light for the eyes to follow. The fingers are made for the
    -- tester, about 4 cm thick; a pen was lost in them in the game on 2026-12-27.
    eye_light = { { walk = "driver", near = 1.1, facing = "you", exact = true, prop = LIGHT, grip = LIGHT_GRIP, you = { dict = BREATH, clip = OFFICER, from = 0.2 }, seconds = 7 } },
    -- at 1.1 m the tester ended about 0.35 m from the mouth in the game on 2026-12-27
    breath = { { walk = "driver", near = 0.8, facing = "you", exact = true, prop = TESTER, you = { dict = BREATH, clip = OFFICER },
        driver = { dict = BREATH, clip = DRIVER }, seconds = 18.667 } },
    walk_turn = { { walk = "driver", near = 2, out = 1.3, facing = "along", you = { dict = WALK_TURN, clip = OFFICER },
        driver = { dict = WALK_TURN, clip = DRIVER }, seconds = 28.333 } },
    one_leg = { { walk = "driver", near = 1.8, facing = "you", you = { dict = ONE_LEG, clip = OFFICER },
        driver = { dict = ONE_LEG, clip = DRIVER }, seconds = 23.333 } },
    person = { { walk = "driver", near = 0.6, out = 0.5, facing = "car", you = { dict = FRISK_MAN, clip = FRISKS },
        driver = { dict = FRISK_MAN, clip = MAN }, seconds = 12, other = "person_hands" } },
    person_woman = { { walk = "driver", near = 0.6, out = 0.5, facing = "car", you = { dict = FRISK_WOMAN, clip = FRISKS },
        driver = { dict = FRISK_WOMAN, clip = WOMAN }, seconds = 12, other = "person_hands" } },
    -- in the game the reaching clips ended after about 1.5 s
    person_hands = {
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

return scenes
