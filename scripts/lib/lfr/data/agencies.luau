--!strict
-- Agencies and their stations. Coordinates come from the game (build 1.0.2.1), gathered by Leonida Patrol, in
-- game by Nate, and from the landmark list of gtadb.org (CC BY 4.0). You join the agency of the nearest station, so the whole map belongs to someone.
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
    { id = "wspd", name = "Waning Sands Police Department", short = "WSPD", kind = "police" },
    { id = "bvpd", name = "Belville Police Department", short = "BPD", kind = "police" },
    { id = "kcso", name = "Kelly County Sheriff's Department", short = "KCSO", kind = "sheriff" }, -- no station known
    { id = "lxso", name = "Lummox County Sheriff's Department", short = "LXSO", kind = "sheriff" }, -- no station known
    { id = "noose", name = "NOOSE", short = "NOOSE", kind = "police" },
}

-- Stations. door = true: someone stood at that door in game. The others come from a list of map points and can be off,
-- so their prompt appears anywhere near the building until the player puts the marker at the door (F4).
local places: { Types.Place } = {
    { id = "key_lento", agency = "klpd", x = -2770.49, y = -6238.07, z = 3.83, door = true },
    { id = "southwind", agency = "uscg", x = -6233.28, y = -6804.36, z = 3.03, door = true },
    { id = "watson_bay", agency = "wbpd", x = -4980.97, y = -3367.13, z = 4.10, door = true },
    { id = "mariana_county", agency = "mcso", x = -3979.14, y = -2426.56, z = 26.34, door = true },
    { id = "hamlet", agency = "hpd", x = -2662.30, y = -3541.08, z = 10.45, door = true },
    { id = "vice_city", agency = "vcpd", x = -1256.73, y = -1414.53, z = 5.77, door = true },
    { id = "vice_dale", agency = "vdpd", x = -791.26, y = 804.66, z = 5.73, door = true },
    { id = "highway_patrol", agency = "lhp", x = -2529.1, y = 7934.0, z = 25.1, door = true },
    { id = "coast_guard_vice", agency = "uscg", x = 943.57, y = -16.62, z = 5.19, door = true },
    { id = "vice_beach_north", agency = "vbpd", x = 1385.93, y = 2609.66, z = 3.71, door = true },
    { id = "vice_beach_south", agency = "vbpd", x = 1522.73, y = 409.36, z = 5.12, door = true },
    { id = "ambrosia", agency = "abpd", x = -2844.06, y = 4327.75, z = 23.82, door = true },
    { id = "capri", agency = "capd", x = -7017.04, y = 198.68, z = 9.43, door = true },
    { id = "port_gellhorn", agency = "pgpd", x = -6247.07, y = 3121.51, z = 6.23, door = true },
    { id = "waning_sands", agency = "wspd", x = 144.2, y = 4109.0, z = 4.8, door = false },
    { id = "belville", agency = "bvpd", x = -1451.8, y = 2860.5, z = 15, door = false },
    { id = "leonard_belville", agency = "lcso", x = -1568.0, y = 2538.1, z = 15, door = false },
    { id = "leonard_waning_sands", agency = "lcso", x = -26.3, y = 4260.8, z = 5, door = false },
    { id = "coast_guard_west", agency = "uscg", x = -7556.7, y = 1984.6, z = 2.9, door = false },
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
