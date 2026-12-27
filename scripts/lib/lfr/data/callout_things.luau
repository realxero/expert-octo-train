--!strict
-- What lies, stands or crawls at a callout besides its people. The hashes are from VISE's catalogs of animals, vehicles and
-- objects (MIT).
--   animal: near the people. object: at the feet of `beside`. crash: two of these cars, one runs into the back of the other.
--   only: just when this outcome is the true one, so that what you see fits what they say.
export type Thing = { kind: "animal" | "object" | "crash", models: { string }, beside: string?, only: string? }

local BAG = "0x54D3A6BA1BF1A5F2" -- vise-validate: model-hash; prop_am_beach_bag_01a

local things: { [string]: { Thing } } = {
    ["lfr.callout.gator_queue"] = {
        { kind = "animal", models = { "0xE16499EB1B7A6734" } }, -- vise-validate: model-hash; a_c_alligator_01
    },
    ["lfr.callout.beach_bag"] = {
        { kind = "object", models = { BAG }, beside = "holder" },
        { kind = "object", models = { BAG }, beside = "visitor", only = "lfr.callout.beach_bag.outcome.01" },
    },
    ["lfr.callout.parking_lot_bump"] = {
        { kind = "crash", models = {
            "0x3E06C57806FDECD2", "0xF859BABFBA9680C7", "0x334A71C4C0F2E29E", -- vise-validate: model-hash; Asterope, Intruder, Primo
            "0x096412BE222F408B", "0x72373068D9E0599E", "0x2559BA9E0E35B891", -- vise-validate: model-hash; Feroci, Stanier, Trotter
        } },
    },
}

return things
