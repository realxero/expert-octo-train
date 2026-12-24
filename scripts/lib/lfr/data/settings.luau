--!strict
-- The settings. Each one needs the lines setting.<id> and setting.<id>.help in text/en.
local Types = require("lfr/core/types")

local list: { Types.Setting } = {
    { id = "pause_story", default = true },
}

return list
