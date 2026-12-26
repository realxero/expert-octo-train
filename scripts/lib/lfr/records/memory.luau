--!strict
-- Made from content/driver-personalities.json by tools/content.py. Change that file, not this one.
-- base: how willing somebody is at first. The others are added to it after a stop.
export type Rule = { base: number, warning: number, citation: number, arrest: number, respectful: number, rude: number }

local rules: { [string]: Rule } = {
    ["lfr.personality.friendly"] = { base = 0.9, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
    ["lfr.personality.nervous"] = { base = 0.75, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
    ["lfr.personality.hostile"] = { base = 0.35, warning = 0.06, citation = -0.05, arrest = -0.1, respectful = 0.12, rude = -0.16 },
    ["lfr.personality.reserved"] = { base = 0.75, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
    ["lfr.personality.hurried"] = { base = 0.65, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
    ["lfr.personality.confused"] = { base = 0.75, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
    ["lfr.personality.charming"] = { base = 0.85, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
    ["lfr.personality.by_the_book"] = { base = 0.8, warning = 0.04, citation = -0.03, arrest = -0.08, respectful = 0.08, rude = -0.12 },
}

return rules
