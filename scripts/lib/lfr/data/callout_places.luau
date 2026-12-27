--!strict
-- Where callouts happen: the kind of place as content/callouts.json names it, what the radio calls it, and a point there.
-- The points are from VISE's catalog of places (world_poi_catalog.hpp). They mark a counter, a speaker or a door, so people
-- are put on the ground around one, never on it (calls/people). The heights are not good enough to use.
-- A name has no colon and at most 48 letters.
export type Place = { kind: string, name: string, x: number, y: number }

local list: { Place } = {
    { kind = "drive_through", name = "the Taco Bomb in Port Gellhorn", x = -5229.2, y = 3529.5 },
    { kind = "drive_through", name = "the Marbles in West Vice-Dale County", x = -4389.2, y = 228.9 },
    { kind = "drive_through", name = "the Taco Bomb in West Kalaga", x = -4240.2, y = 7197.1 },
    { kind = "drive_through", name = "the Chacey's in Salton", x = -2303.7, y = 156.9 },
    { kind = "drive_through", name = "the drive-through in Millport", x = -1382.4, y = 6443.7 },
    { kind = "drive_through", name = "the Peewees in Rockridge", x = -1327.9, y = 511.5 },
    { kind = "drive_through", name = "the drive-through in Waning Sands", x = -1.0, y = 4217.8 },
    { kind = "drive_through", name = "the Taco Bomb in Belville", x = -1306.9, y = 2540.9 },
    { kind = "drive_through", name = "the Burger Shot downtown", x = -281.0, y = 170.9 },
    { kind = "drive_through", name = "the Burger Shot in Ocean Beach", x = 1720.6, y = 187.6 },
    { kind = "drive_through", name = "Pizza Pete", x = -601.4, y = 679.6 },
    { kind = "drive_through", name = "the Marshland Burger Shack", x = -3585.9, y = -2911.1 },
    { kind = "drive_through", name = "Buck's Burgers", x = -3774.4, y = 4922.4 },

    { kind = "beach_parking", name = "the Crystal Beach Club", x = 2084.0, y = 1372.9 },
    { kind = "beach_parking", name = "the Juice Hut in Ocean Beach", x = 2134.2, y = -35.2 },
    { kind = "beach_parking", name = "La Sombrilla in Ocean Beach", x = 2124.2, y = 315.5 },
    { kind = "beach_parking", name = "the A&L Surf Mart", x = 1945.0, y = 1314.8 },
    { kind = "beach_parking", name = "the Tipsy Palms Beach Bar", x = 586.4, y = -2105.1 },
    { kind = "beach_parking", name = "the Beach Club Cafe", x = 1669.1, y = -1650.7 },

    { kind = "shopping_center", name = "the 247 in Bayside", x = -419.9, y = 1620.9 },
    { kind = "shopping_center", name = "the 247 in Belville", x = -1798.2, y = 2701.9 },
    { kind = "shopping_center", name = "the 247 in Key Lento", x = -2000.4, y = -5352.8 },
    { kind = "shopping_center", name = "the 247 in Ocean Beach", x = 1801.1, y = 310.7 },
    { kind = "shopping_center", name = "the 247 in Waning Sands", x = -305.4, y = 4236.7 },
    { kind = "shopping_center", name = "the 247 in Washington Beach", x = 936.6, y = 2906.2 },
    { kind = "shopping_center", name = "the 247 in Hamlet", x = -2223.0, y = -3187.8 },
    { kind = "shopping_center", name = "the 247 in West Vice-Dale County", x = -4486.6, y = 223.7 },
    { kind = "shopping_center", name = "Bargain World", x = -6366.4, y = 2774.5 },
    { kind = "shopping_center", name = "the Shady Grove Mall", x = -791.7, y = -253.3 },
    { kind = "shopping_center", name = "the Tisha-Wocka Flea Market", x = -2799.2, y = 689.6 },
    { kind = "shopping_center", name = "the Vetiver Minimarket", x = -1007.7, y = 1540.9 },
    { kind = "shopping_center", name = "the Pelican Valley Center", x = -3815.3, y = -2650.4 },
    { kind = "shopping_center", name = "the store in Watson Bay", x = -4849.5, y = -3373.8 },
    { kind = "shopping_center", name = "Trotman's Supermarket", x = -1124.6, y = 6470.7 },
    { kind = "shopping_center", name = "Gellhorn Outfitters", x = -6746.8, y = 4041.3 },
    { kind = "shopping_center", name = "the Xero Food Mart in Salton", x = -1571.9, y = -88.5 },
    { kind = "shopping_center", name = "the Xero Food Mart in Southside", x = -1674.1, y = -2186.9 },
    { kind = "shopping_center", name = "the Xero Food Mart in Southwind", x = -6378.6, y = -6396.6 },
}

return list
