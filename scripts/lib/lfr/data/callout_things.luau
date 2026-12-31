--!strict
-- What lies, stands or crawls at a callout besides its people. The hashes of cars and objects are from VISE's catalogs (MIT),
-- those of animals are made from the names in ragetools' vi-data. VISE's own name for the alligator, a_c_alligator_01, is not
-- in the game: it never loaded (Nate's log, 2026-12-27).
--   animal: near the people. The next model is tried when one does not load. object: at the feet of `beside`, m from them (0.7 without). crash: two of these cars, one runs into the back of the other.
--   only: just when this outcome is the true one, so that what you see fits what they say.
export type Thing = { kind: "animal" | "object" | "crash", models: { string }, beside: string?, only: string?, m: number?, parked: boolean?, roadway: boolean? }

local BAG = "0x54D3A6BA1BF1A5F2" -- vise-validate: model-hash; prop_am_beach_bag_01a

local things: { [string]: { Thing } } = {
    ["lfr.callout.warrant_check"] = {
        { kind = "object", models = { "0xBAAA505D66034FD3" }, beside = "witness", m = 1.2 }, -- vise-validate: model-hash; prop_am_wallet_mens_01a
    },
    ["lfr.callout.missing_sedan"] = {
        { kind = "crash", parked = true, models = {
            "0x3E06C57806FDECD2", "0xF859BABFBA9680C7", "0x334A71C4C0F2E29E", -- vise-validate: model-hash; Asterope, Intruder, Primo
        } },
    },
    ["lfr.callout.store_alarm"] = {
        { kind = "object", models = { "0x2C0846808CB3D8B8" }, beside = "subject", only = "lfr.callout.store_alarm.outcome.01", m = 1.3 }, -- vise-validate: model-hash; prop_am_bucket_cleaningsup_01a
        { kind = "object", models = { "0x4164F633C3194B9F" }, beside = "subject", only = "lfr.callout.store_alarm.outcome.02", m = 1.5 }, -- vise-validate: model-hash; prop_am_tool_crowbar_01a
    },
    ["lfr.callout.boat_ramp"] = {
        { kind = "object", models = { "0x045FA2AF544DC613" }, beside = "witness", m = 1.5 }, -- vise-validate: model-hash; prop_am_fishing_tacklebox_01a
    },
    ["lfr.callout.store_robbery"] = {
        { kind = "object", models = { "0xEA4BEE3A1CE77FE8" }, beside = "subject", m = 1.4 }, -- vise-validate: model-hash; prop_am_bag_player_duffle_gym_02a
    },
    ["lfr.callout.bank_robbery"] = {
        { kind = "object", models = { "0x273074FB26418A13" }, beside = "witness", m = 1.8 }, -- vise-validate: model-hash; prop_am_bag_briefcase_01a
    },
    ["lfr.callout.atm_robbery"] = {
        { kind = "object", models = { "0xBAAA505D66034FD3" }, beside = "witness", m = 1.1 }, -- vise-validate: model-hash; prop_am_wallet_mens_01a
    },
    ["lfr.callout.shots_fired"] = {
        { kind = "object", models = { "0x79B47A828FED0E8D" }, beside = "witness", only = "lfr.callout.shots_fired.outcome.01" }, -- vise-validate: model-hash; prop_am_box_cardboard_firework_empty_01a
    },
    ["lfr.callout.late_night_swerve"] = {
        { kind = "crash", parked = true, roadway = true, models = {
            "0x3E06C57806FDECD2", "0xF859BABFBA9680C7", "0x334A71C4C0F2E29E", -- vise-validate: model-hash; Asterope, Intruder, Primo
        } },
    },
    ["lfr.callout.drive_by"] = {
        { kind = "crash", parked = true, roadway = true, models = {
            "0x3E06C57806FDECD2", "0xF859BABFBA9680C7", "0x334A71C4C0F2E29E", -- vise-validate: model-hash; Asterope, Intruder, Primo
        } },
    },
    ["lfr.callout.gator_queue"] = {
        { kind = "animal", models = {
            "0xD824844D21A18524", "0x2BAC3FDB15AB81A9", "0xCC163C23E5B4C53A", -- vise-validate: model-hash; crr_alligator_american_m_00 to 02
        } },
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
    ["lfr.callout.pool_float"] = {
        { kind = "object", models = { "0x992C7F4DE2E27E16" }, beside = "driver", m = 1.6 }, -- vise-validate: model-hash; prop_am_inflatable_flamingo_01a
    },
    ["lfr.callout.sprinkler_feud"] = {
        { kind = "object", models = { "0xF75F3355C3059751" }, beside = "neighbor" }, -- vise-validate: model-hash; prop_am_garden_sprinkler_01a
    },
    ["lfr.callout.unpaid_pump"] = {
        { kind = "object", models = { "0x551B82612392C67E" }, beside = "customer" }, -- vise-validate: model-hash; prop_am_jerrycan_01a
    },
    ["lfr.callout.last_song"] = {
        { kind = "object", models = { "0x0BC2D03B8F26694C" }, beside = "singer" }, -- vise-validate: model-hash; prop_am_speaker_portable_01a
    },
    ["lfr.callout.plastic_date"] = {
        { kind = "object", models = { "0xA360419B7D42CBC1" }, beside = "customer" }, -- vise-validate: model-hash; prop_am_mannequin_01a
    },
    ["lfr.callout.fruit_stand"] = {
        { kind = "object", models = { "0xCB3DD24391BBEA11" }, beside = "vendor", m = 1.1 }, -- vise-validate: model-hash; prop_am_produce_crate_s_mango_01a
    },
    ["lfr.callout.tile_critic"] = {
        { kind = "object", models = { "0x32EE466DE8719CDC" }, beside = "manager", m = 1.1 }, -- vise-validate: model-hash; prop_am_paint_tin_01a
    },
    ["lfr.callout.patio_clubhouse"] = {
        { kind = "object", models = { "0xE5FE713520B499B4" }, beside = "customer", m = 1.6 }, -- vise-validate: model-hash; prop_am_barrier_rope_01a
    },
    ["lfr.callout.chair_holiday"] = {
        { kind = "object", models = { "0xEDF0F24D868DB247" }, beside = "beachgoer", m = 1.3 }, -- vise-validate: model-hash; prop_am_chair_fold_01a
    },
    ["lfr.callout.lizard_tour"] = {
        { kind = "animal", models = {
            "0xF5AFAB9D3DC3D199", "0x6C1530B04FACC889", "0x6DE86F7C80E4767B", -- vise-validate: model-hash; crr_iguana_green_m_00 to 02
        } },
        { kind = "object", models = { "0x2899297F284A0B60" }, beside = "neighbor", m = 1.3 }, -- vise-validate: model-hash; prop_am_animal_trap_01a
    },
    ["lfr.callout.squeegee_review"] = {
        { kind = "object", models = { "0x3BDD1591233E88C5" }, beside = "clerk", m = 0.95 }, -- vise-validate: model-hash; prop_am_cleaning_squeegee_01a
    },
    ["lfr.callout.human_turnstile"] = {
        { kind = "object", models = { "0x97C486D62A4673A8" }, beside = "patron", m = 1.2 }, -- vise-validate: model-hash; prop_am_cs_stanchion_clubparty_01a
    },
    ["lfr.callout.button_tax"] = {
        { kind = "object", models = { "0x0A5E893DA6D60A7E" }, beside = "clerk", m = 1.1 }, -- vise-validate: model-hash; prop_am_collect_shirt_tropical_01a
    },
    ["lfr.callout.sandcastle_charge"] = {
        { kind = "object", models = { "0x78E8F1CD860C6CB4" }, beside = "owner", m = 1.15 }, -- vise-validate: model-hash; prop_am_beach_bucket_01a
    },
    ["lfr.callout.vip_lunch"] = {
        { kind = "crash", parked = true, models = {
            "0x3E06C57806FDECD2", "0xF859BABFBA9680C7", "0x334A71C4C0F2E29E", -- vise-validate: model-hash; Asterope, Intruder, Primo
        } },
    },
}

return things
