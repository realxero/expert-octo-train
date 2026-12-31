--!nonstrict
-- Real plate/CAD and queued records paths, with a stand-in for the plate reader and car.
local T = require("vise_test")
local Board = require("lfr/lookout/board")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local Store = require("lfr/core/store")
local Text = require("lfr/core/text")
local Native = require("lfr/world/native")
local Talk = require("lfr/stop/talk")
local Plates = require("lfr/stop/plates")
local Lookup = require("lfr/stop/lookup")
local CaseFile = require("lfr/stop/case_file")
local Pages = require("lfr/cad/pages")

local MODEL, EARLY, LATE, CLEAR = "0xE", "CAR 285", "CAR 252", "FWA 75V"

T.test("lookouts: exact model and plate, stable draw, next-shift review and stale tokens", function()
    local disk = {}
    local store = { get = function(k) return disk[k] end, set = function(k, v) disk[k] = v end }
    local b = Board.new(store)
    T.truthy(Board.initial(EARLY, MODEL))
    T.equal(Board.initial(EARLY, "0xD"), false)
    T.equal(Board.initial(LATE, MODEL), false)
    T.equal(Board.initial("bad input", MODEL), false)
    T.equal(b.add("bad input", MODEL, false), false)
    T.equal(b.add(LATE, "invalid", true), false)
    T.truthy(b.add(LATE, MODEL, false)); T.equal(b.add(LATE, MODEL, false), false)
    local early = b.find(LATE, MODEL)
    T.equal(b.resolve(early, nil), false)
    T.equal(b.find(LATE, "0xD"), nil)
    b = Board.new(store)
    T.equal(b.find(LATE, MODEL).ready, false)
    T.truthy(b.nextShift())
    T.equal(b.resolve(early, nil), false)
    local ready = b.find(LATE, MODEL)
    T.truthy(b.resolve(ready, nil))
    T.truthy(b.reported(LATE, MODEL))
    T.equal(b.resolve(ready, nil), false)
    T.equal(b.resolve(b.find(LATE, MODEL), "p-000000021"), false)
    T.equal(b.resolve(b.find(LATE, MODEL), nil), false)
    b.nextShift()
    T.truthy(b.resolve(b.find(LATE, MODEL), nil))
    T.equal(Board.new(store).find(LATE, MODEL).stage, "referred")
end)

T.test("lookouts: six open cases survive overflow, then only resolved rows make room", function()
    T.wait(0)
    local disk, writes = nil, 0
    local b = Board.new({ get = function() return disk end, set = function(_, v) disk = v; writes += 1 end })
    for i = 1, 6 do T.truthy(b.add("ABC 12" .. i, "0x1234567890ABCDEF", true)) end
    local ok, why = b.add(LATE, MODEL, false)
    T.equal(ok, false); T.equal(why, "full"); T.equal(writes, 6)
    local first = b.list()[1]
    T.truthy(b.resolve(first, "s-000000032"))
    T.equal(b.resolve(first, "s-000000033"), false)
    T.truthy(b.add(CLEAR, MODEL, false))
    T.equal(#disk.rows, 6); T.equal(b.find(first.plate, first.model), nil)
    b.nextShift()
    T.truthy(b.resolve(b.find(CLEAR, MODEL), nil))
    T.equal(b.find(CLEAR, MODEL).stage, "clear")
    local size, nodes = 64, 3
    for _, row in disk.rows do
        size += 6
        for k, v in row do
            size += #k + #tostring(v) + 6
            nodes += 2
        end
    end
    T.truthy(size < 1024); T.truthy(nodes < 80)
end)

T.test("lookouts: corrupt, future and unreadable files stay untouched, ambiguous writes freeze", function()
    T.wait(0)
    local row = { stage = "stolen", ready = false, plate = EARLY, model = MODEL }
    local attempts = 0
    for _, raw in { false, { version = 2, rows = {} }, { version = 1, rows = { row, row } },
        { version = 1, rows = { [2] = row } },
        { version = 1, rows = { { stage = "located", ready = false, plate = LATE, model = MODEL } } } } do
        local b = Board.new({ get = function() return raw end, set = function() attempts += 1 end })
        T.equal(b.available(), false)
        T.equal(b.add(LATE, MODEL, false), false)
    end
    local b = Board.new({ get = function() error("read failed") end, set = function() attempts += 1 end })
    T.equal(b.available(), false); T.equal(b.add(LATE, MODEL, false), false)
    T.equal(attempts, 0)
    for _, throws in { false, true } do
        b = Board.new({ get = function() return nil end, set = function()
            attempts += 1
            if throws then error("uncertain") end
            return false
        end })
        T.equal(b.add(EARLY, MODEL, true), false); T.equal(b.available(), false)
        T.equal(#b.list(), 0); T.equal(b.add(EARLY, MODEL, true), false)
    end
    T.equal(attempts, 2)
end)

local ME, CAR = T.handle(1), T.handle(2)
local display, model
local tips, speech = {}, {}
Native.exists = function(h) return h == CAR or h == ME end
Native.model = function(h) return if h == CAR then model else "0xA" end
Plates.of = function(h) return if h == CAR then display else nil end
Events.on("notice", function(e) table.insert(tips, e.id) end)
Events.on("speech", function(e) table.insert(speech, e.body) end)
Lookup.start()

local function duty(on)
    State.now.duty.on = on
    Events.emit("duty.changed", { on = on })
end

local function fresh()
    T.wait(0)
    duty(false)
    for _, key in { Board.KEY, "lfr.records", "lfr.court", "lfr.career" } do Store.set(key, nil) end
    CaseFile.start()
    State.now.player.ped = ME
    duty(true)
    table.clear(tips); table.clear(speech)
end

local function stop(plate)
    display, model = plate, MODEL
    local c = Talk.new_case({ name = "Ana Test", age = 36, personality = "lfr.personality.friendly", license = "license.valid",
        registration = "registration.valid", insurance = "insurance.valid", visible = {}, papers = {} }, {})
    local known = { ped = "", model = "", person = c.person }
    CaseFile.stopped(c, known, model, CAR)
    CaseFile.parked(c)
    return c, known
end

local function button(key)
    for _, r in Pages.view("plate").rows do
        if r.label == Text.t(key) then return r.act end
    end
    return nil
end

T.test("lookouts: a radio theft report gives no charge, and only its own verified stop can send a sighting", function()
    fresh()
    local c, k = stop(EARLY)
    Lookup.run("plate", "radio"); Lookup.tick(5)
    T.equal(Lookup.plate.stolen, "stolen"); T.equal(Lookup.plate.owner_name, nil)
    T.truthy(string.find(string.lower(speech[#speech]), "stolen", 1, true))
    T.equal(tips[#tips], "bolo.match")
    T.equal(button("bolo.submit"), nil)
    CaseFile.meet(c, k, MODEL, display)
    T.equal(CaseFile.car().stolen, "stolen")
    T.equal(button("bolo.submit"), nil)
    c.papers = true
    local submit = button("bolo.submit")
    T.truthy(submit)
    model = "0xD"; submit(); model = MODEL
    display = CLEAR; submit(); display = EARLY
    T.equal(CaseFile.lookouts().list()[1].stage, "stolen")
    T.equal(#c.charges, 0); T.equal(#c.found, 0); T.equal(c.reason, nil)
    submit()
    local incident = CaseFile.close(c, true)
    local row = Board.new(Store).list()[1]
    T.equal(row.stage, "located"); T.equal(row.stop, incident)
    T.truthy(incident)
    submit(); T.equal(CaseFile.lookouts().list()[1].stop, incident)
    T.wait(0)
    Store.set("lfr.records", nil) -- the board write reached disk ahead of this incident
    CaseFile.start()
    local nextCase, nextKnown = stop(CLEAR)
    CaseFile.meet(nextCase, nextKnown, MODEL, display)
    T.truthy(CaseFile.close(nextCase, true) > incident)
end)

T.test("lookouts: flag a real return, restart, get a next-shift lead and refer it without a fabricated arrest", function()
    fresh()
    local c, k = stop(LATE)
    CaseFile.meet(c, k, MODEL, display)
    Lookup.run("plate", "computer"); Lookup.tick(2)
    local flag = button("bolo.flag")
    T.truthy(flag); flag()
    T.equal(button("bolo.review"), nil)
    CaseFile.close(c, true)
    CaseFile.start() -- a script reload is not another shift
    for _ = 1, 10 do CaseFile.tick() end
    T.equal(button("bolo.review"), nil)
    duty(false); duty(true)
    T.equal(tips[#tips], "bolo.ready")
    flag()
    local review = button("bolo.review")
    T.truthy(review); review(); review()
    T.equal(tips[#tips], "bolo.brief")
    T.equal(CaseFile.book().getVehicle(k.car).stolen, "stolen")
    T.equal(#CaseFile.lookouts().list(), 1); T.equal(button("bolo.refer"), nil)
    T.wait(0)
    duty(false); duty(true)
    local refer = button("bolo.refer")
    T.truthy(refer)
    c = stop(LATE)
    Lookup.run("plate", "computer"); Lookup.tick(2)
    T.equal(Lookup.plate.stolen, "stolen")
    T.equal(#c.charges, 0)
    CaseFile.close(c, true)
    duty(false); refer()
    T.equal(CaseFile.lookouts().list()[1].stage, "stolen")
    duty(true); button("bolo.refer")()
    T.equal(Board.new(Store).list()[1].stage, "referred")
end)

T.test("lookouts: an unreadable plate and a stale computer button cannot open an investigation", function()
    fresh()
    local c = stop(CLEAR)
    Lookup.run("plate", "computer"); Lookup.tick(2)
    local stale = button("bolo.flag")
    T.truthy(stale)
    CaseFile.close(c, true)
    c = stop(nil)
    Lookup.run("plate", "computer"); Lookup.tick(2)
    T.equal(button("bolo.flag"), nil)
    stale()
    T.equal(#CaseFile.lookouts().list(), 0)
    CaseFile.close(c, true)
end)
