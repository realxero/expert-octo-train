--!strict
-- One physical task list for each scene in content/callout-scenes.json.
-- which identifies a spawned thing in data/callout_things, never a nearby ambient prop.
export type Action = { op: string, which: number }
export type Plan = { key: string, animal: string?, behavior: string, actions: { Action } }

local work: { [string]: Plan } = {
    ["lfr.callout.gator_queue"] = { key = "field.gator_queue", animal = "alligator", behavior = "stress",
        actions = { { op = "cordon", which = 1 }, { op = "watch", which = 1 } } },
    ["lfr.callout.beach_bag"] = { key = "field.beach_bag", behavior = "fold",
        actions = { { op = "tag", which = 1 }, { op = "pair", which = 2 } } },
    ["lfr.callout.parking_lot_bump"] = { key = "field.parking_lot_bump", behavior = "stress",
        actions = { { op = "crash", which = 1 }, { op = "second", which = 2 } } },
    ["lfr.callout.pool_float"] = { key = "field.pool_float", behavior = "stress",
        actions = { { op = "clear", which = 1 } } },
    ["lfr.callout.sprinkler_feud"] = { key = "field.sprinkler_feud", behavior = "fold",
        actions = { { op = "move", which = 1 }, { op = "inspect", which = 1 } } },
    ["lfr.callout.unpaid_pump"] = { key = "field.unpaid_pump", behavior = "stress",
        actions = { { op = "tag", which = 1 } } },
    ["lfr.callout.last_song"] = { key = "field.last_song", behavior = "dance",
        actions = { { op = "quiet", which = 1 }, { op = "move", which = 1 } } },
    ["lfr.callout.plastic_date"] = { key = "field.plastic_date", behavior = "fold",
        actions = { { op = "inspect", which = 1 } } },
    ["lfr.callout.fruit_stand"] = { key = "field.fruit_stand", behavior = "fold",
        actions = { { op = "inspect", which = 1 } } },
    ["lfr.callout.tile_critic"] = { key = "field.tile_critic", behavior = "fold",
        actions = { { op = "tag", which = 1 } } },
    ["lfr.callout.patio_clubhouse"] = { key = "field.patio_clubhouse", behavior = "fold",
        actions = { { op = "move", which = 1 } } },
    ["lfr.callout.chair_holiday"] = { key = "field.chair_holiday", behavior = "fold",
        actions = { { op = "inspect", which = 1 }, { op = "clear", which = 1 } } },
    ["lfr.callout.lizard_tour"] = { key = "field.lizard_tour", animal = "iguana", behavior = "stress",
        actions = { { op = "watch", which = 1 }, { op = "collect", which = 2 } } },
    ["lfr.callout.squeegee_review"] = { key = "field.squeegee_review", behavior = "fold",
        actions = { { op = "tag", which = 1 } } },
    ["lfr.callout.human_turnstile"] = { key = "field.human_turnstile", behavior = "fold",
        actions = { { op = "move", which = 1 }, { op = "pass", which = 1 } } },
    ["lfr.callout.button_tax"] = { key = "field.button_tax", behavior = "fold",
        actions = { { op = "tag", which = 1 } } },
    ["lfr.callout.vip_lunch"] = { key = "field.vip_lunch", behavior = "stress",
        actions = { { op = "plate", which = 1 }, { op = "pass", which = 1 } } },
    ["lfr.callout.sandcastle_charge"] = { key = "field.sandcastle_charge", behavior = "stress",
        actions = { { op = "move", which = 1 }, { op = "tag", which = 1 } } },
}

return work
