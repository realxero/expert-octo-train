--!strict
-- Who speaks in which voice. s0 to s9 are the voices of Supertonic 3 (0 to 4 women, 5 to 9 men), k0 (woman) and k1 (man) two
-- of Kokoro, which the helper turns into radio. Stock voices are synthetic. Optional authorized civilian references live only on the user's PC.
-- pace: how fast, in percent.
export type Voice = { id: string, pace: number }

local v = {
    -- one of them has the shift
    dispatcher = { { id = "k0", pace = 105 }, { id = "k1", pace = 105 } } :: { Voice },
    -- you
    officer = {
        man = { { id = "s8", pace = 98 } },
        woman = { { id = "s2", pace = 98 } },
    } :: { [string]: { Voice } },
    -- at least two of each, so that two people at a call never sound the same
    person = {
        man = { { id = "s5", pace = 98 }, { id = "s6", pace = 97 }, { id = "s9", pace = 100 }, { id = "s7", pace = 98 } },
        woman = { { id = "s0", pace = 100 }, { id = "s1", pace = 98 }, { id = "s3", pace = 100 }, { id = "s4", pace = 98 } },
    } :: { [string]: { Voice } },
}

return v
