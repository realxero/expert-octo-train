--!strict
-- The uniform of your department, on your own body. The clothes come from one of its officers: someone nearby, or one
-- who is made for a moment behind you and never seen. Off duty you get your own clothes back. The game brings you back
-- without any clothes after a death in uniform, so the uniform is kept and put on again.
local Types = require("lfr/core/types")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Settings = require("lfr/core/settings")
local Uniforms = require("lfr/data/uniforms")
local Tags = require("lfr/data/clothes")
local Native = require("lfr/world/native")
local Nearby = require("lfr/world/nearby")

local Uniform: Types.Module = { name = "uniform" }

local LOOK_S = 0.2 -- between two looks for the officer we asked for
local OFFICER_S = 8 -- how long the game may take to make one
local DRESSED_S = 1 -- a new officer stands there without clothes for a moment
local LOAD_S = 6
local RETRY_S = 5 -- own clothes that did not come back are tried again
local WATCH_S, WATCH_EVERY_S = 30, 2 -- the way back from a death takes long, and when the clothes go is not known
local NO_ITEM = "0x0000000000000000"

local duty, kit = State.now.duty, State.now.kit

type Job = {
    step: string, -- "officer", "dressed", "load"
    ped: string, -- who gets dressed
    model: string?,
    officer: string?,
    ours: boolean, -- we made the officer, so we delete them
    known: { [string]: boolean },
    waited: number,
    look: number?, -- the outfit collection being put on
    request: string?,
    own: boolean, -- it is the own clothes going back on
}
local job: Job? = nil
local tried_for: string? = nil -- one try per shift and person, a failure must not repeat for the whole shift
local retry = 0.0
local died = false -- in uniform, and not back yet
local watch = 0.0 -- how much longer to look whether the clothes are still on

-- outfit collections --------------------------------------------------------------------------------------------------

local function release(look: number?)
    if look ~= nil then
        Native.call("MISC::_RELEASE_OUTFIT_COLLECTION", "i32->", look)
    end
end

-- A new collection with what this ped wears, body included.
local function look_of(ped: string): number?
    local ok, look = Native.call("MISC::_REQUEST_OUTFIT_COLLECTION", "->i32")
    if not ok or type(look) ~= "number" or look == 0 or look == -1 then
        return nil
    end
    local ok_copy, copied = Native.call("MISC::_COPY_PED_OUTFIT_TO_COLLECTION", "h,i32->b", ped, look)
    if ok_copy and copied == true then
        return look
    end
    release(look)
    return nil
end

-- "0x<variant><item>", the way the insert native takes them.
local function items_of(look: number): { string }
    local list: { string } = {}
    for i = 0, 255 do
        local ok, item = Native.call("VISE::_GET_OUTFIT_COLLECTION_ITEM", "i32,i32->u64", look, i)
        if not ok or type(item) ~= "string" or item == NO_ITEM then
            break
        end
        table.insert(list, item)
    end
    return list
end

-- Takes out everything with one of these tags and returns what that was.
local function take_out(look: number, tags: { number }): { string }
    local before = items_of(look)
    for _, tag in tags do
        for _ = 1, 40 do -- one item per call, false when none is left
            local ok, more = Native.call("MISC::_REMOVE_OUTFIT_COLLECTION_ITEMS_WITH_TAG", "i32,u32->b", look, tag)
            if not ok or more ~= true then
                break
            end
        end
    end
    local left: { [string]: boolean } = {}
    for _, item in items_of(look) do
        left[item] = true
    end
    local gone: { string } = {}
    for _, item in before do
        if not left[item] then
            table.insert(gone, item)
        end
    end
    return gone
end

local function insert(look: number, items: { string }): number
    local refused = 0
    for _, item in items do
        local ok, taken = Native.call("MISC::_INSERT_OUTFIT_COLLECTION_ITEM", "i32,u64->b", look, item)
        if not ok or taken ~= true then
            refused += 1
        end
    end
    return refused
end

-- You in the officer's clothes, as a new collection. nil when the uniform has no top or no trousers: better your own
-- clothes than half a uniform.
local function compose(me: string, officer: string): number?
    local theirs, mine = look_of(officer), look_of(me)
    if theirs == nil or mine == nil then
        release(theirs)
        release(mine)
        return nil
    end
    take_out(theirs, Tags.person)
    local tops, legs = take_out(theirs, Tags.tops), take_out(theirs, Tags.legs)
    local feet, rest = take_out(theirs, Tags.feet), take_out(theirs, Tags.rest)
    local unknown = items_of(theirs) -- could be a body part, so it stays with the officer
    release(theirs)
    Log.info(string.format("uniform: %d tops, %d trousers, %d shoes, %d more, %d unknown %s", #tops, #legs, #feet, #rest,
        #unknown, table.concat(unknown, " ", 1, math.min(#unknown, 6))))
    if #tops == 0 or #legs == 0 then
        release(mine)
        return nil
    end
    take_out(mine, Tags.tops)
    take_out(mine, Tags.legs)
    take_out(mine, Tags.rest)
    if #feet > 0 then
        take_out(mine, Tags.feet)
    end
    local refused = insert(mine, tops) + insert(mine, legs)
    if refused > 0 then
        Log.info("uniform: the game refused " .. refused .. " main piece(s)")
        release(mine)
        return nil
    end
    refused = insert(mine, feet) + insert(mine, rest)
    if refused > 0 then
        Log.info("uniform: worn without " .. refused .. " small piece(s)")
    end
    return mine
end

-- Without a top or without trousers.
local function is_bare(ped: string): boolean
    local look = look_of(ped)
    if look == nil then
        return false
    end
    local tops, legs = take_out(look, Tags.tops), take_out(look, Tags.legs)
    release(look)
    return #tops == 0 or #legs == 0
end

local function forget_uniform()
    release(kit.uniform_look)
    kit.uniform_look, died, watch = nil, false, 0
end

-- the job -------------------------------------------------------------------------------------------------------------

-- Ends the job. The look goes too, unless it is your own clothes that did not make it back on: those stay for a retry.
local function finish(keep_look: boolean)
    local j = job
    job = nil
    if j == nil then
        return
    end
    if j.ours and j.officer ~= nil then
        Native.delete(j.officer)
    end
    if not keep_look and j.look ~= kit.uniform_look then
        release(j.look)
    end
end

local change_back: () -> ()

local function failed(why: string)
    Log.info("uniform: " .. why)
    local own = job ~= nil and job.own
    finish(own)
    if own then
        return
    elseif kit.dressed ~= nil then -- the uniform did not go on again after a death: own clothes, then a new uniform
        change_back()
        return
    end
    release(kit.own_look)
    kit.own_look = nil
    Events.emit("notice", { topic = "uniform", id = "uniform.failed" })
end

local function put_on(j: Job, look: number)
    j.look, j.step, j.waited, j.request = look, "load", 0, nil
    local ok, taken = Native.call("VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", look)
    if not ok or taken ~= true then
        failed("the game refused to load the clothes")
    end
end

local function find_officer(j: Job): string?
    for _, ped in Nearby.people(j.ped) do
        if not j.known[ped] and Native.model(ped) == j.model and not Native.is_dead(ped) then
            return ped
        end
    end
    return nil
end

local function wear(me: string)
    local agency = duty.agency
    local uniform = if agency ~= nil then Uniforms[agency] else nil
    if uniform == nil or kit.dressed ~= nil then
        return
    end
    kit.own_look = look_of(me)
    if kit.own_look == nil then
        failed("your own clothes could not be copied")
        return
    end
    local ok, male = Native.call("PED::IS_PED_MALE", "h->b", me)
    local model = if ok and male == false then uniform.f or uniform.m else uniform.m
    local j: Job = { step = "dressed", ped = me, model = model, officer = nil, ours = false, known = {}, waited = DRESSED_S,
        look = nil, request = nil, own = false }
    job = j
    j.officer = find_officer(j)
    if j.officer ~= nil then
        Log.info("uniform: copied from an officer nearby")
        return
    end
    for _, ped in Nearby.people(me) do
        j.known[ped] = true
    end
    local x, y, z = Native.position(me)
    local ok_f, fx, fy = Native.call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", me)
    if x == nil or y == nil or z == nil or not ok_f or type(fx) ~= "number" then
        failed("no position")
        return
    end
    j.step, j.ours, j.waited = "officer", true, 0
    local ok_c, taken = Native.call("VISE::_CREATE_PED", "u64,v3,f32->i32", model, x - fx * 3, y - fy * 3, z, 0)
    if not ok_c or taken ~= 1 then
        failed("the game made no officer to copy from")
    end
end

function change_back()
    tried_for, retry = nil, RETRY_S
    if job ~= nil and not job.own then
        finish(false)
    end
    forget_uniform()
    local ped, own = kit.dressed, kit.own_look
    if ped == nil or own == nil or not Native.exists(ped) then
        release(own)
        kit.dressed, kit.own_look = nil, nil
        return
    end
    if job == nil then
        local j: Job = { step = "load", ped = ped, model = nil, officer = nil, ours = false, known = {}, waited = 0,
            look = own, request = nil, own = true }
        job = j
        put_on(j, own)
    end
end

local function step_officer(j: Job, dt: number)
    local before = j.waited
    j.waited += dt
    if math.floor(before / LOOK_S) == math.floor(j.waited / LOOK_S) then
        return
    end
    local ped = find_officer(j)
    if ped ~= nil then
        j.officer, j.step, j.waited = ped, "dressed", 0
        Native.call("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", ped, true, true)
        Native.call("ENTITY::SET_ENTITY_VISIBLE", "h,b->", ped, false)
        Native.call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", ped, false, false, false)
        Native.call("ENTITY::FREEZE_ENTITY_POSITION", "h,b->", ped, true)
    elseif j.waited > OFFICER_S then
        failed("the officer to copy from did not come")
    end
end

local function step_load(j: Job, dt: number)
    j.waited += dt
    if j.request == nil then
        local ok, request = Native.call("MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION", "i32->h", j.look)
        j.request = if ok then request else nil
    end
    local ok, ready = false, nil
    if j.request ~= nil then
        ok, ready = Native.call("MISC::_HAS_OUTFIT_REQUEST_LOADED", "h->b", j.request)
    end
    if not ok or ready ~= true then
        if j.waited > LOAD_S then
            failed("the clothes did not load in time")
        end
        return
    end
    Native.call("INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED", "h,h,b->b", j.ped, j.request, false)
    if j.own then
        kit.dressed, kit.own_look = nil, nil
        Log.info("uniform: own clothes back on")
    else
        kit.dressed, kit.uniform_look = j.ped, j.look
        Log.info("uniform: on, " .. tostring(duty.agency))
    end
    finish(false)
end

local function wanted(): boolean
    return duty.on and Settings.get("uniform") and not kit.changing and kit.body == nil
end

-- After a death in uniform: puts it on again as soon as you are back, and watches for a while.
local function step_return(me: string, dt: number)
    local look = kit.uniform_look
    if look == nil or job ~= nil or not wanted() then
        return
    end
    local again = false
    if died then
        if kit.dressed ~= nil and not Native.exists(kit.dressed) then
            kit.dressed = me -- the game made you anew
        end
        died, again, watch = false, true, WATCH_S
    elseif watch > 0 then
        local before = watch
        watch -= dt
        again = math.floor(before / WATCH_EVERY_S) ~= math.floor(watch / WATCH_EVERY_S) and kit.dressed == me
            and is_bare(me)
    end
    if again and kit.dressed == me then
        Log.info("uniform: back after a death, bare " .. tostring(is_bare(me)) .. ", on again")
        local j: Job = { step = "load", ped = me, model = nil, officer = nil, ours = false, known = {}, waited = 0,
            look = look, request = nil, own = false }
        job = j
        put_on(j, look)
    end
end

function Uniform.start()
    Events.on("duty.changed", function(e: any)
        if not e.on then
            change_back()
        end
    end)
    Events.on("setting.changed", function(e: any)
        if e.id == "uniform" and not e.value then
            change_back()
        end
    end)
end

function Uniform.tick(dt: number)
    local me = State.now.player.ped
    if me ~= nil and me == kit.dressed and Native.is_dead(me) then
        died = kit.uniform_look ~= nil
        return
    elseif me == nil or not State.now.player.visible then
        return
    end
    step_return(me, dt)
    local j = job
    if j == nil then
        if not wanted() then
            retry -= dt
            if kit.dressed ~= nil and retry <= 0 then
                change_back()
            end
        elseif kit.dressed == nil and tried_for ~= me then
            tried_for = me
            wear(me)
        end
        return
    end
    if not Native.exists(j.ped) then
        if not j.own then
            release(kit.own_look)
        end
        finish(false)
        forget_uniform()
        kit.dressed, kit.own_look = nil, nil
    elseif j.step == "officer" then
        step_officer(j, dt)
    elseif j.step == "dressed" then
        j.waited += dt
        local officer = j.officer
        if j.waited < DRESSED_S or officer == nil then
            return
        end
        local look = if Native.exists(officer) then compose(j.ped, officer) else nil
        if look == nil then
            failed("no uniform could be made from that officer")
        else
            put_on(j, look)
        end
    else
        step_load(j, dt)
    end
end

function Uniform.stop(reason: string)
    if reason == "shutdown" then
        return
    end
    local back = job ~= nil and job.own
    finish(back)
    if kit.dressed == nil then
        release(kit.own_look)
        kit.own_look = nil
    elseif reason == "removed" then
        -- no tick comes after this one, so there is no waiting for the clothes: try it at once
        local own = kit.own_look
        if own ~= nil and Native.call("VISE::_LOAD_OUTFIT_COLLECTION", "i32->b", own) then
            local ok, request = Native.call("MISC::_GET_APPEARANCE_OF_OUTFIT_COLLECTION", "i32->h", own)
            if ok then
                Native.call("INVENTORY::_APPLY_INVENTORY_ITEM_TO_PED", "h,h,b->b", kit.dressed, request, false)
            end
        end
    end
end

return Uniform
