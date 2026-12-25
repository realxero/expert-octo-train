--!strict
-- Made from content/driver-personalities.json by tools/content.py. Change that file, not this one.
local Types = require("lfr/core/types")

local list: { Types.Personality } = {
    { id = "lfr.personality.friendly", name = "Friendly", weight = 24, cooperation = 0.9, honesty = 0.8, patience = 0.8, flee_chance = 0.002, resist_chance = 0.003 },
    { id = "lfr.personality.nervous", name = "Nervous", weight = 18, cooperation = 0.75, honesty = 0.8, patience = 0.45, flee_chance = 0.004, resist_chance = 0.005 },
    { id = "lfr.personality.hostile", name = "Hostile", weight = 5, cooperation = 0.35, honesty = 0.75, patience = 0.25, flee_chance = 0.009, resist_chance = 0.012 },
    { id = "lfr.personality.reserved", name = "Reserved", weight = 15, cooperation = 0.75, honesty = 0.8, patience = 0.8, flee_chance = 0.002, resist_chance = 0.003 },
    { id = "lfr.personality.hurried", name = "Hurried", weight = 14, cooperation = 0.65, honesty = 0.8, patience = 0.3, flee_chance = 0.005, resist_chance = 0.004 },
    { id = "lfr.personality.confused", name = "Confused", weight = 10, cooperation = 0.75, honesty = 0.8, patience = 0.55, flee_chance = 0.002, resist_chance = 0.004 },
    { id = "lfr.personality.charming", name = "Charming", weight = 8, cooperation = 0.85, honesty = 0.75, patience = 0.7, flee_chance = 0.003, resist_chance = 0.004 },
    { id = "lfr.personality.by_the_book", name = "By the book", weight = 6, cooperation = 0.8, honesty = 0.85, patience = 0.75, flee_chance = 0.002, resist_chance = 0.003 },
}

return list
