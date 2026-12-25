--!strict
-- Made from content/driver-personalities.json by tools/content.py. Change that file, not this one.
local Types = require("lfr/core/types")

local list: { Types.Personality } = {
    { id = "lfr.personality.friendly", name = "Friendly", weight = 24, cooperation = 0.9, honesty = 0.9, patience = 0.8, flee_chance = 0.016, resist_chance = 0.024 },
    { id = "lfr.personality.nervous", name = "Nervous", weight = 18, cooperation = 0.75, honesty = 0.78, patience = 0.45, flee_chance = 0.032, resist_chance = 0.04 },
    { id = "lfr.personality.hostile", name = "Hostile", weight = 5, cooperation = 0.35, honesty = 0.55, patience = 0.25, flee_chance = 0.072, resist_chance = 0.096 },
    { id = "lfr.personality.reserved", name = "Reserved", weight = 15, cooperation = 0.75, honesty = 0.85, patience = 0.8, flee_chance = 0.016, resist_chance = 0.024 },
    { id = "lfr.personality.hurried", name = "Hurried", weight = 14, cooperation = 0.65, honesty = 0.65, patience = 0.3, flee_chance = 0.04, resist_chance = 0.032 },
    { id = "lfr.personality.confused", name = "Confused", weight = 10, cooperation = 0.75, honesty = 0.8, patience = 0.55, flee_chance = 0.016, resist_chance = 0.032 },
    { id = "lfr.personality.charming", name = "Charming", weight = 8, cooperation = 0.85, honesty = 0.4, patience = 0.7, flee_chance = 0.024, resist_chance = 0.032 },
    { id = "lfr.personality.by_the_book", name = "By the book", weight = 6, cooperation = 0.8, honesty = 0.95, patience = 0.75, flee_chance = 0.016, resist_chance = 0.024 },
}

return list
