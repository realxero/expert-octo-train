--!strict
-- What an officer is handed at the start of a shift, in this order. You can carry two handguns and the taser is one of
-- them, so it goes first; whoever has a gun of their own needs no second one. Weapon keys from VISE's trainer.
local Types = require("lfr/core/types")

local list: { Types.Weapon } = {
    { hash = 0xF591E1D5, name = "taser", kind = "weapon_special_stungun" }, -- Coil Shocker
    { hash = 0x304358ED, name = "baton", kind = "weapon_melee_baton" },
    { hash = 0x5875B5DC, name = "pistol", ammo = 120, quiet = true }, -- Klose K17
}

return list
