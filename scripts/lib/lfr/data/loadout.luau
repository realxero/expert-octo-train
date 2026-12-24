--!strict
-- What an officer is handed at the start of a shift. Weapon keys from VISE's trainer.
local Types = require("lfr/core/types")

local list: { Types.Weapon } = {
    { hash = 0x5875B5DC, name = "pistol", ammo = 120 }, -- Klose K17
    { hash = 0xF591E1D5, name = "taser" }, -- Coil Shocker
    { hash = 0x304358ED, name = "baton" },
}

return list
