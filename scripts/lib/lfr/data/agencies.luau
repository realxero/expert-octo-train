--!strict
-- Agencies and their stations. Coordinates come from the game (build 1.0.2.1), gathered by Leonida Patrol and VISE's
-- list of places. You join the agency of the nearest station, so the whole map belongs to someone.
local Types = require("lfr/core/types")

local list: { Types.Agency } = {
    { id = "klpd", name = "Key Lento Police Department", short = "KLPD", kind = "police" },
    { id = "hpd", name = "Hamlet Police Department", short = "HPD", kind = "police" },
    { id = "wbpd", name = "Watson Bay Police Department", short = "WBPD", kind = "police" },
    { id = "vcpd", name = "Vice City Police Department", short = "VCPD", kind = "police" },
    { id = "vbpd", name = "Vice Beach Police Department", short = "VBPD", kind = "police" },
    { id = "mcso", name = "Mariana County Sheriff's Department", short = "MCSO", kind = "sheriff" },
    { id = "lcso", name = "Leonard County Sheriff's Department", short = "LCSO", kind = "sheriff" },
    { id = "uscg", name = "National Coast Guard", short = "USCG", kind = "police" },
    { id = "vdpd", name = "Vice-Dale Police Department", short = "VDPD", kind = "police" },
    { id = "lhp", name = "Leonida Highway Patrol", short = "LHP", kind = "police" },
    { id = "pgpd", name = "Port Gellhorn Police Department", short = "PGPD", kind = "police" },
    { id = "abpd", name = "Ambrosia Police Department", short = "APD", kind = "police" },
    { id = "capd", name = "Capri Police Department", short = "CPD", kind = "police" },
    { id = "noose", name = "NOOSE", short = "NOOSE", kind = "police" },
}

-- Stations. "walked" = someone stood there in game. "map" = the game's own map point for the building. "lot" = only the
-- department's impound lot is known. The last two may be a few metres off: F4 > Put the station marker here fixes it.
local places: { Types.Place } = {
    { id = "key_lento", agency = "klpd", x = -2770.49, y = -6238.07, z = 3.83 }, -- walked
    { id = "southwind", agency = "uscg", x = -6233.28, y = -6804.36, z = 3.03 }, -- walked
    { id = "watson_bay", agency = "wbpd", x = -4980.97, y = -3367.13, z = 4.10 }, -- walked
    { id = "mariana_county", agency = "mcso", x = -3979.07, y = -2426.96, z = 26.52 }, -- walked
    { id = "hamlet", agency = "hpd", x = -2662.40, y = -3541.31, z = 10.45 }, -- walked
    { id = "vice_city", agency = "vcpd", x = -1276.3, y = -1414.8, z = 4.0 }, -- map
    { id = "vice_dale", agency = "vdpd", x = -793.5, y = 804.2, z = 5.6 }, -- map
    { id = "highway_patrol", agency = "lhp", x = -2529.1, y = 7934.0, z = 25.1 }, -- map
    { id = "coast_guard_west", agency = "uscg", x = -7556.7, y = 1984.6, z = 2.9 }, -- map
    { id = "coast_guard_vice", agency = "uscg", x = 1088.7, y = -49.8, z = 12.0 }, -- map
    { id = "vice_beach_north", agency = "vbpd", x = 1344.9, y = 2573.6, z = 3.2 }, -- lot
    { id = "vice_beach_south", agency = "vbpd", x = 1464.0, y = 381.6, z = 2.8 }, -- lot
    { id = "ambrosia", agency = "abpd", x = -2888.3, y = 4299.7, z = 24.3 }, -- lot
    { id = "capri", agency = "capd", x = -7095.4, y = 248.7, z = 7.4 }, -- lot
    { id = "leonard_county", agency = "lcso", x = 146.1, y = 4096.9, z = 4.8 }, -- lot
    { id = "port_gellhorn", agency = "pgpd", x = -6246.4, y = 3168.4, z = 6.7 }, -- lot
}

local by_id: { [string]: Types.Agency } = {}
for _, a in list do
    by_id[a.id] = a
end

local Agencies = { list = list, places = places }

function Agencies.get(id: string?): Types.Agency?
    return if id ~= nil then by_id[id] else nil
end

return Agencies
