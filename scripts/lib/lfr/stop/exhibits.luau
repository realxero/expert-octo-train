--!strict
-- Visible contents of an authorized search only. The public descriptions in content/evidence.json
-- decide the model. A prescription looks like any other packet until it has been checked.
-- Object names checked against ragetools' vi-data. See NOTICE.md.
local InHand = require("lfr/world/in_hand")
local Native = require("lfr/world/native")
local Log = require("lfr/core/log")

local Exhibits = {}
local models: { [string]: string } = {
    ["Bag of chips"] = "0xD6B8C65761EBAFA5", -- vise-validate: model-hash; prop_am_snack_chips_flamingos_01a
    ["Sunscreen"] = "0x0468CC458CA915ED", -- vise-validate: model-hash; prop_am_suncream_bombon_01a
    ["Sealed beer can"] = "0x278B7513E57E8ED7", -- vise-validate: model-hash; prop_am_beer_barracho_can_01a
    ["Opened beer can"] = "0x06D9DBBBB7DB662A", -- vise-validate: model-hash; prop_am_beer_barracho_can_01a_open
    ["Portable speaker"] = "0x0BC2D03B8F26694C", -- vise-validate: model-hash; prop_am_speaker_portable_01a
    ["Small unmarked packet"] = "0xA1360BD78B054A34", -- vise-validate: model-hash; prop_am_coke_bag_01a
    ["Handgun"] = "0xEAF18FAF9BCC5A1A", -- vise-validate: model-hash; w_preset_handgun_mid_01
}
local CASE = "0x1253C31C1605636A" -- vise-validate: model-hash; prop_am_hardcase_pistol_01a
local REACH_M = 0.25
type Item = { thing: InHand.Thing, raised: boolean, shown: boolean, missed: number, checked: boolean, probe: number, poll: number }
export type Group = { items: { Item }, car: string, model: string, hand: boolean, left: boolean, closest: number?, failed: boolean }

-- Keep small objects close to the door being opened. A second item and bulky gear
-- go in the trunk. Match our authored targets to the measured hinge, cargo
-- floor and side. The right front scene is mirrored, including the working hand.
function Exhibits.begin(labels: { string }, me: string, car: string, model: string,
    door: number, wide: number, back: number, shift: { x: number, y: number }?, floor: number?, sole: boolean?): Group
    local group: Group = { items = {}, car = car, model = model, hand = false, failed = false,
        left = shift ~= nil and door == 2 }
    local trunk = door == 5
    for i, label in labels do
        local object = models[label]
        if object == nil or (not sole and trunk ~= (label == "Portable speaker" or i % 2 == 0)) then continue end
        local n = #group.items
        local x = if trunk then (n % 3 - 1) * 0.26 else (if door < 2 then -1 else 1) * math.clamp(wide * 0.57, 0.35, 0.72)
        local y = if trunk then back + 0.45 + 0.22 * (n // 3) else (if door == 1 or door == 3 then -0.66 else 0.25) - n * 0.18
        local z = if trunk then 0.24 else 0.18
        if shift ~= nil then
            if trunk then
                x, y = 0.17 - (n % 3) * 0.22, back + 0.34 + (n // 3) * 0.2
            else
                local side = if door == 2 then 1 else -1
                x = side * math.clamp(0.42 + shift.x * side, 0.2, math.max(0.2, wide - 0.18))
                y = 0.28 + shift.y - n * 0.16
            end
            if floor ~= nil and floor < -0.12 and floor >= -1.25 then
                z = floor + (if trunk then 0.8 else 0.74)
            end
        end
        local thing = InHand.new(object, me)
        thing.mount = { car = car, x = x, y = y, z = z }
        table.insert(group.items, { thing = thing, raised = false, shown = false, missed = 0, checked = false, probe = 0, poll = 0 })
    end
    return group
end

function Exhibits.stop(group: Group)
    if #group.items > 0 then
        local nearest = group.closest
        Log.info(string.format("stop: exhibit %s hand %s, transfer %s", if group.left then "left" else "right",
            if nearest then string.format("%.0f cm", nearest * 100) else "unread", tostring(group.hand)))
    end
    for _, item in group.items do InHand.stop(item.thing) end
    table.clear(group.items)
end

function Exhibits.tick(group: Group, dt: number, fraction: number)
    if #group.items == 0 then return end
    if not Native.exists(group.car) or Native.model(group.car) ~= group.model then
        Exhibits.stop(group)
        return
    end
    for _, item in group.items do
        local prop = item.thing
        if not prop.over then
            InHand.tick(prop, dt)
            if prop.over and prop.made == nil and next(prop.seen) == nil and prop.model == models["Handgun"] then
                local fallback = InHand.new(CASE, prop.ped)
                fallback.mount = prop.mount
                item.thing = fallback
            end
            break -- one creation site at a time
        end
        local h = prop.made
        if h == nil or not Native.exists(h) or Native.model(h) ~= prop.model then continue end
        item.poll -= dt
        if not item.checked or item.poll <= 0 then
            local ok, on = Native.call("ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", h,
                if item.raised then prop.ped else group.car)
            if not ok or on ~= true then
                item.missed += dt
                item.checked = false
                if item.missed >= 0.4 then
                    Log.info("stop: exhibit attachment failed")
                    InHand.stop(prop)
                end
                continue
            end
            if not item.checked then
                Log.info(if item.raised then "stop: exhibit in hand" else "stop: exhibit in vehicle")
            end
            item.checked, item.shown, item.missed, item.poll = true, true, 0, 0.25
        end
        item.probe -= dt
        if item.shown and not group.hand and not group.failed and item.probe <= 0 and fraction >= 0.22 and fraction < 0.81 then
            item.probe = 0.06
            local raised, gap = InHand.lift(prop, group.left, REACH_M)
            if gap ~= nil then
                group.closest = math.min(group.closest or math.huge, gap)
                if gap <= REACH_M and not raised then group.failed = true end
            end
            if raised then
                group.hand, item.raised, item.checked = true, true, false
            end
        end
    end
end

return Exhibits
