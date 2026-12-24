--!strict
-- The names the game tags clothes and body parts with, so a uniform can change the clothes and leave the person alone.
-- From the uniform code of Leonida Dispatch by Fritix; every clothes name also exists with "alt" and "proxy" in front.
local function family(names: { string }): { number }
    local list: { number } = {}
    for _, name in names do
        for _, front in { "", "alt", "proxy" } do
            table.insert(list, vise.joaat(front .. name))
        end
    end
    return list
end

return {
    -- never taken from an officer, never taken off you
    person = family({ "heads", "head", "hair", "hairstyles", "beards", "beard", "mustaches", "mustache", "facialhair",
        "facial_hair", "browcolor", "scars", "freckles", "stubble", "goatees", "sideburns", "eyes", "skin", "teeth",
        "necklaces", "watches", "bracelets", "rings", "piercings" }),
    -- your own top only comes off when the uniform has one, the same for legs and shoes
    tops = family({ "fullbody", "dress", "costume", "swimsuit", "tops", "shirts", "tshirts", "tanktops", "sweatshirts",
        "hoodies", "basetops", "jackets", "coats" }),
    legs = family({ "bottoms", "pants", "shorts", "skirts", "basebottoms" }),
    feet = family({ "footwear", "boots", "shoes", "socks" }),
    rest = family({ "hats", "helmets", "shades", "goggles", "masks", "bandanas", "balaclava", "vests", "gilets",
        "handbags", "backpacks", "dufflebags", "slings", "bagstraps", "gloves", "headphones", "armortorso", "armorleg",
        "armorarm", "armorloadout", "neckwear", "ties", "belts", "belt", "holsters", "holster", "legholster",
        "utilitybelts", "beltattachment", "badges", "badge", "radios", "patches", "suspenders" }),
}
