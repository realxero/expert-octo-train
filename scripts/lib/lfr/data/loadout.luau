--!strict
-- What an officer is handed at the start of a shift, in this order. You can carry two handguns and the taser is one of
-- them, so whoever has a gun of their own gets no second one.
local Types = require("lfr/core/types")

local list: { Types.Weapon } = {
    { hash = 0x304358ED, name = "baton", kind = "weapon_melee_baton" },
    { hash = 0x5875B5DC, name = "pistol", ammo = 120, spare = true }, -- Klose K17
    { hash = 0xF591E1D5, name = "taser", ammo = 20, kind = "weapon_special_stungun" }, -- Coil Shocker
}

-- The game's handguns (VISE's weapon catalog, from Kerosene).
local handguns: { number } = {
    0x63701876, 0x29EB8AE0, 0x362C337E, 0xB46F4EFE, 0x5875B5DC, 0x58A6DAA2, 0x9FCAD864, 0xA0F6D6A7, -- pistols
    0x63900E61, 0xB0942FB7, 0x796A1F2A, 0xA96D4140, 0x40C2BFB8, -- revolvers
}

return { list = list, handguns = handguns }
