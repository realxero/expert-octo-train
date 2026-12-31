--!strict
-- One local crop per ID presentation, opt-in. The screen API is Windows-only in VISE 1.2.2.
-- The files live in the scripts export directory. No images, filenames or handles are saved in the case.
local Types = require("lfr/core/types")
local Settings = require("lfr/core/settings")
local Log = require("lfr/core/log")
local Native = require("lfr/world/native")

local Portrait = { screen = (vise :: any).screen :: any }
type Request = { who: Types.Person, ped: string, model: string, left: number, wait: number }
local pending: Request? = nil
local last: Types.Person? = nil
local image: string? = nil
local session = ""
local count = 0
local MAX = 24 -- VISE caches each texture until shutdown
local HEAD = vise.joaat("SKEL_Head")
local sx, sy = buffer.create(16), buffer.create(16)

local function project(x: number, y: number, z: number, w: number, h: number): (number?, number?)
    buffer.fill(sx, 0, 0)
    buffer.fill(sy, 0, 0)
    local ok, seen = Native.call("GRAPHICS::GET_SCREEN_COORD_FROM_WORLD_COORD", "v3,buf,buf->b", x, y, z, sx, sy)
    if ok and seen == true then
        local u, v = buffer.readf32(sx, 0), buffer.readf32(sy, 0)
        if u >= 0 and u <= 1 and v >= 0 and v <= 1 then return u * w, v * h end
    end
    return nil, nil
end

function Portrait.reset()
    pending, image, last = nil, nil, nil
end

function Portrait.offer(who: Types.Person, ped: string?)
    if last == who and image ~= nil then return end
    Portrait.reset()
    if not Settings.get("portraits") or ped == nil or not Native.exists(ped) or count >= MAX
        or who.license == "license.none" or who.license == "license.not_carried" then return end
    local model = Native.model(ped)
    if model ~= nil then
        pending = { who = who, ped = ped, model = model, left = 1.8, wait = 0.15 }
    end
end

function Portrait.path(who: Types.Person?): string?
    return if who ~= nil and last == who and Settings.get("portraits") then image else nil
end

-- Called in the game tick after the ID question has closed. No native calls in the HUD callback.
function Portrait.tick(who: Types.Person?, me: string?, w: number, h: number, dt: number)
    local r = pending
    if not Settings.get("portraits") or (last ~= nil and who ~= last) then Portrait.reset() return end
    if r == nil then return end
    r.left -= dt
    r.wait -= dt
    if who ~= r.who or r.left <= 0 or me == nil or not Native.exists(r.ped)
        or Native.model(r.ped) ~= r.model or Native.is_dead(r.ped) then
        pending = nil
        return
    end
    if r.wait > 0 or w < 640 or h < 360 then return end
    r.wait = 0.2
    local screen = Portrait.screen
    if screen == nil or type(screen.capture_png) ~= "function" then
        Log.once("cad.portrait", "cad: no local portrait capture on this host")
        pending = nil
        return
    end
    local ok, bone = Native.call("ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", r.ped, HEAD)
    if not ok or type(bone) ~= "number" or bone < 0 then return end
    local found, x, y, z = Native.call("ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", r.ped, bone)
    if not found or type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return end
    local clear, visible = Native.call("ENTITY::HAS_ENTITY_CLEAR_LOS_TO_COORD", "h,v3,b,b->b", me, x, y, z, true, false)
    if not clear or visible ~= true then return end
    local cx, cy = project(x, y, z + 0.03, w, h)
    local _, top = project(x, y, z + 0.27, w, h)
    if cx == nil or cy == nil or top == nil then return end
    local half = math.floor(cy - top + 0.5)
    if half < 22 or half > math.min(320, h * 0.28) then return end
    local left, up = math.floor(cx - half), math.floor(cy - half)
    if left < 0 or up < 0 or left + half * 2 > w or up + half * 2 > h then return end
    pending = nil -- one synchronous export at most, never retry on a file or host error
    if session == "" then session = string.format("%06x%06x", math.random(1, 0xFFFFFF), math.random(1, 0xFFFFFF)) end
    count += 1
    local name = "lfr_ids/" .. session .. "_" .. count .. ".png"
    local called, done = pcall(screen.capture_png, name, {
        x = left, y = up, w = half * 2, h = half * 2, max_width = 192, max_height = 192,
    })
    if called and done == true then
        last, image = who, "vise_exports/" .. name
        Log.info("cad: ID portrait captured")
    else
        Log.once("cad.capture", "cad: portrait declined, using the text ID")
    end
end

return Portrait
