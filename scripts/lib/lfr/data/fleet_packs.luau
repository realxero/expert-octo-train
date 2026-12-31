--!strict
-- Generated from sdk/fleets.json by tools/fleet-pack.py.
export type Agency = { id: string, cars: { string }, number: string, beat: string }
export type Pack = { id: string, name: string, version: string, agencies: { Agency } }

local packs: { Pack } = {
}

return packs
