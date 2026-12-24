--!strict
-- Where the stations are: the list from data/agencies, with the spots the player corrected in game.
local Types = require("lfr/core/types")
local Store = require("lfr/core/store")
local Agencies = require("lfr/data/agencies")

local Places = { list = {} :: { Types.Place } }

local spots: { [string]: { x: number, y: number, z: number } } = {} -- place id -> corrected spot

function Places.distance(p: Types.Place, x: number, y: number): number
    return math.sqrt((p.x - x) ^ 2 + (p.y - y) ^ 2)
end

function Places.nearest(x: number, y: number): (Types.Place?, number)
    local best: Types.Place? = nil
    local best_d = math.huge
    for _, p in Places.list do
        local d = Places.distance(p, x, y)
        if d < best_d then
            best, best_d = p, d
        end
    end
    return best, best_d
end

function Places.move(place: Types.Place, x: number, y: number, z: number)
    place.x, place.y, place.z, place.door = x, y, z, true
    spots[place.id] = { x = x, y = y, z = z }
    Store.set("station_spots", spots)
end

do
    local saved = Store.get("station_spots")
    for _, p in Agencies.places do
        local place = table.clone(p)
        local s = if type(saved) == "table" then saved[p.id] else nil
        if type(s) == "table" and type(s.x) == "number" and type(s.y) == "number" and type(s.z) == "number" then
            place.x, place.y, place.z, place.door = s.x, s.y, s.z, true
            spots[p.id] = { x = s.x, y = s.y, z = s.z }
        end
        table.insert(Places.list, place)
    end
end

return Places
