--!strict
-- What the tow truck, the ambulance and the others look like, and who comes in them. The models, the versions of them and the
-- parts are from Florinida FR by ItsMK1 (GPL-3.0), where they were tried in the game.
export type Unit = {
    model: string,
    crew: { string }, -- the driver first
    preset: number?,
    parts: { number },
    siren: boolean,
    mps: number,
}

local list: { [string]: Unit } = {
    -- the flatbed: the version with the tow arm had mixed results there
    tow = {
        model = "0x3F0D910B190DB6FC", -- vise-validate: model-hash
        crew = { "0x4A2710A23AF0756A" }, -- vise-validate: model-hash
        preset = 0x689467FE, parts = {}, siren = false, mps = 15,
    },
    ems = {
        model = "0x3B0670BEA7102573", -- vise-validate: model-hash
        crew = { "0x903978ED51A7B94A", "0x903978ED51A7B94A" }, -- vise-validate: model-hash
        parts = { 0x019DEBE8, 0x2A264B7C, 0x70635E91, 0x06498244, 0xEAE097DB, 0xFD0A6811, 0xBDA35DB4, 0xF2AB3402 }, siren = true, mps = 20,
    },
    fire = {
        model = "0x9F174535F0776A5B", -- vise-validate: model-hash
        crew = { "0xA2102BF0222CBD53", "0xA2102BF0222CBD53" }, -- vise-validate: model-hash
        parts = { 0xCDD37F04 }, siren = true, mps = 18,
    },
    coroner = {
        model = "0x6D2E53BDC0867BE1", -- vise-validate: model-hash
        crew = { "0x903978ED51A7B94A", "0x903978ED51A7B94A" }, -- vise-validate: model-hash
        preset = 0x557B85F9, parts = { 0x8F0467FE, 0x5ECA4156, 0x0DA1FCC2, 0x995A7B57 }, siren = false, mps = 15,
    },
    helicopter = {
        model = "0x58FC7079F9A30ABA", -- vise-validate: model-hash
        crew = { "0xE101F0C412D99452" }, -- vise-validate: model-hash
        parts = { 0x196EFD32, 0x4B4B5159 }, siren = false, mps = 40,
    },
}

return list
