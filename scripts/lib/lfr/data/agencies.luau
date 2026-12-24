--!strict
-- Agencies and where they work. Coordinates come from the game (build 1.0.2.1), gathered by Leonida Patrol.
-- You join the agency of the nearest place, so the whole map belongs to someone.
local Types = require("lfr/core/types")

local list: { Types.Agency } = {
    { id = "klpd", name = "Key Lento Police Department", short = "KLPD", kind = "police" },
    { id = "hpd", name = "Hamlet Police Department", short = "HPD", kind = "police" },
    { id = "wbpd", name = "Watson Bay Police Department", short = "WBPD", kind = "police" },
    { id = "vcpd", name = "Vice City Police Department", short = "VCPD", kind = "police" },
    { id = "vbpd", name = "Vice Beach Police Department", short = "VBPD", kind = "police" },
    { id = "mcso", name = "Mariana County Sheriff's Department", short = "MCSO", kind = "sheriff" },
    { id = "lcso", name = "Leonard County Sheriff's Department", short = "LCSO", kind = "sheriff" },
    { id = "uscg", name = "Southwind National Coast Guard", short = "USCG", kind = "police" },
    { id = "vdpd", name = "Vice-Dale Police Department", short = "VDPD", kind = "police" },
    { id = "lhp", name = "Leonida Highway Patrol", short = "LHP", kind = "police" },
    { id = "pgpd", name = "Port Gellhorn Police Department", short = "PGPD", kind = "police" },
    { id = "noose", name = "NOOSE", short = "NOOSE", kind = "police" },
}

local places: { Types.Place } = {
    -- police and sheriff stations
    { agency = "klpd", x = -2770.49, y = -6238.07 }, -- key_lento_pd
    { agency = "uscg", x = -6233.28, y = -6804.36 }, -- coast_guard_southwind
    { agency = "wbpd", x = -4980.97, y = -3367.13 }, -- watson_bay_pd
    { agency = "mcso", x = -3979.07, y = -2426.96 }, -- mariana_county_so
    { agency = "hpd", x = -2662.40, y = -3541.31 }, -- hamlet_pd
    -- impound lots
    { agency = "lcso", x = -2888.3, y = 4299.7 }, -- Ambrosia
    { agency = "mcso", x = -7095.4, y = 248.7 }, -- Capri
    { agency = "hpd", x = -2678.0, y = -3583.6 }, -- Hamlet
    { agency = "klpd", x = -2779.9, y = -6201.7 }, -- Key Lento
    { agency = "lcso", x = 146.1, y = 4096.9 }, -- Leonard County
    { agency = "lhp", x = -2546.4, y = 7919.4 }, -- Leonida
    { agency = "pgpd", x = -6246.4, y = 3168.4 }, -- Port Gellhorn
    { agency = "vbpd", x = 1344.9, y = 2573.6 }, -- Vice Beach
    { agency = "vbpd", x = 1464.0, y = 381.6 }, -- Vice Beach
    { agency = "vcpd", x = -1253.7, y = -1382.9 }, -- Vice City
    { agency = "vdpd", x = -743.0, y = 719.2 }, -- Vice-Dale
}

local by_id: { [string]: Types.Agency } = {}
for _, a in list do
    by_id[a.id] = a
end

local Agencies = { list = list, places = places }

function Agencies.get(id: string?): Types.Agency?
    return if id ~= nil then by_id[id] else nil
end

function Agencies.nearest(x: number, y: number): Types.Agency?
    local best: Types.Place? = nil
    local best_d = math.huge
    for _, p in places do
        local d = (p.x - x) ^ 2 + (p.y - y) ^ 2
        if d < best_d then
            best, best_d = p, d
        end
    end
    return if best ~= nil then by_id[best.agency] else nil
end

return Agencies
