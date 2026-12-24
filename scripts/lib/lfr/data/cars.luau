--!strict
-- The patrol cars to choose from: a model and the game's own police version of it (VISE's vehicle catalog, from
-- Kerosene). Names with a department were read off the car in game; the others are not known yet. Copies of real cars
-- (duty/real_cars) come before these.
local Types = require("lfr/core/types")

local list: { Types.Car } = {
    { id = "stanier_1", name = "Stanier, Lummox County Sheriff", model = "stanierg2", preset = 0x8BDE041C },
    { id = "stanier_2", name = "Stanier, Hamlet Police", model = "stanierg2", preset = 0x2CA274DE },
    { id = "stanier_3", name = "Stanier, Sheriff", model = "stanierg2", preset = 0x7F8AE636 },
    { id = "stanier_4", name = "Stanier, Vice City Police", model = "stanierg2", preset = 0xD75192A7 },
    { id = "buffalo_1", name = "Buffalo 1", model = "buffalo6", preset = 0x845C4327 },
    { id = "buffalo_2", name = "Buffalo 2", model = "buffalo6", preset = 0x84F29776 },
    { id = "buffalo_3", name = "Buffalo 3", model = "buffalo6", preset = 0x6FCFC207 },
    { id = "gauntlet_1", name = "Gauntlet 1", model = "gauntlet4", preset = 0x087D0BC4 },
    { id = "gauntlet_2", name = "Gauntlet 2", model = "gauntlet4", preset = 0x829DF565 },
    { id = "coquette", name = "Coquette", model = "coquette4", preset = 0x5E3E0034 },
    { id = "lowline_1", name = "Lowline 1", model = "lowline", preset = 0x25A217E7 },
    { id = "lowline_2", name = "Lowline 2", model = "lowline", preset = 0xFEB8CA15 },
    { id = "lowline_3", name = "Lowline 3", model = "lowline", preset = 0xF8C7DE61 },
    { id = "lowline_4", name = "Lowline 4", model = "lowline", preset = 0xA8CE1EF9 },
    { id = "lowline_5", name = "Lowline 5", model = "lowline", preset = 0x8FAD92A8 },
    { id = "lowline_6", name = "Lowline 6", model = "lowline", preset = 0xAA183385 },
    { id = "granger", name = "Granger", model = "granger", preset = 0xF6263CCA },
    { id = "landstalker", name = "Landstalker, Belville Police", model = "landstalker2", preset = 0x82D4A58C, livery = 0x16451492 },
    { id = "bison_1", name = "Bison 1", model = "bison1800", preset = 0x272B583F },
    { id = "bison_2", name = "Bison 2", model = "bison1800", preset = 0x916E4C03 },
    { id = "montagne", name = "Montagne", model = "montagne", preset = 0xB6213FB3 },
    { id = "coast_guard", name = "Granger, Coast Guard (no lights)", model = "granger3600lx", preset = 0x09BB8533 },
}

-- The game's civilian version of a model, by the last 8 letters of the hash. A copy of a real car starts from this one:
-- the police versions sit on the model's police kit, which takes no paint, so the car stays black, and on the Stanier the
-- light bar stays dark. On the civilian kit every part of the real car goes on, paint and light bar included. Found and
-- checked in game by keiranross for Sorry Officer! (GPL-3.0).
local civilian: { [string]: number } = {
    ["5D528CAE"] = 0xF47867E5, -- Buffalo
    ["2349C98F"] = 0x228A1F1A, -- Stanier
    ["3FEF4C16"] = 0x06540D01, -- Lowline
    D879B1C4 = 0x6FCF6F64, -- Montagne
    ["9079F6FE"] = 0x11597203, -- Bison
    D376E60B = 0x0E744229, -- Landstalker
    ["3405B7E9"] = 0x4DA562B0, -- Coquette: the first of its civilian kit, as with the others
}

return {
    list = list,
    civilian = civilian,
    default = "stanier_1",
    -- Whose car it is, where that is known. The game made the Coast Guard's Granger without a light bar or a siren, so
    -- their white Montagne comes first once one was seen (duty/real_cars).
    of_agency = {
        uscg = "coast_guard",
        hpd = "stanier_2",
        vcpd = "stanier_4",
        lxso = "stanier_1",
        bvpd = "landstalker",
    } :: { [string]: string },
}
