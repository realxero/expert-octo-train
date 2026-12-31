--!nonstrict
local T = require("vise_test")
local State = require("lfr/core/state")
local Store = require("lfr/core/store")
local Events = require("lfr/core/events")
local Agencies = require("lfr/data/agencies")
local Assignment = require("lfr/duty/assignment")
local Backup = require("lfr/backup/backup")
local Rows = require("lfr/ui/panel_rows")
local Board = require("lfr/lookout/board")

local saved, orders, contacts = {}, {}, 0
local store = {
    get = function(key) return saved[key] end,
    set = function(key, value) saved[key] = value end,
}
Store.get, Store.set = store.get, store.set
Events.on("backup.command", function(e) table.insert(orders, e) end)
Events.on("contact.request", function() contacts += 1 end)
local now = State.now
local facts = { vehicle = false, lights = false, stage = nil }
local pages = Rows.pages(function() end)

T.test("assignment: dispatch defaults differ and personal choices survive a change of agency and reload", function()
    T.wait(0)
    Assignment.start()
    T.truthy(Assignment.prefers("lhp", "gas_station"))
    T.truthy(Assignment.prefers("uscg", "beach_parking"))
    T.truthy(Assignment.prefers("mcso", "residential"))
    T.equal(Assignment.prefers("mcso", "bar"), false)
    T.truthy(Assignment.prefers("vcpd", "bar"))
    T.equal(Assignment.unit(Agencies.get("vcpd")), "VCPD 12")
    now.duty.on, now.duty.agency = true, "vcpd"
    Rows.values(pages.duty_page, facts)
    Rows.act("patrol.number", 3)
    Rows.act("patrol.beat", 4)
    now.duty.agency = "mcso"
    Rows.act("patrol.number", 5)
    Assignment.start()
    T.equal(Assignment.unit(Agencies.get("vcpd")), "VCPD 21")
    T.equal(Assignment.unit(Agencies.get("mcso")), "MCSO 12")
    T.truthy(Assignment.prefers("vcpd", "beach_parking"))
    T.equal(Assignment.prefers("vcpd", "bar"), false)
    T.equal(Assignment.set("unknown", "beat", 1), false)
    T.equal(Assignment.set("vcpd", "number", 2.5), false)
    T.equal(Assignment.set("vcpd", "beat", 6), false)
end)

T.test("assignment: protect a damaged or newer file and refuse changes", function()
    T.wait(0)
    local key = "lfr.assignments"
    for _, bad in { "bad", { version = 2, choices = {} }, { version = 1, choices = { vcpd = { number = 0, beat = 1 } } } } do
        saved[key] = bad
        Assignment.start()
        T.equal(Assignment.set("vcpd", "number", 4), false)
        T.equal(saved[key], bad)
    end
    saved[key] = nil
    Assignment.start()
end)

T.test("radio: buttons send a single order to the unit displayed in that slot", function()
    T.wait(0)
    now.duty.on = true
    local first = { token = 12, agency = "VCPD", stage = "on_scene", ready = true, held = false }
    local second = { token = 16, agency = "MCSO", stage = "en_route", ready = false, held = false }
    local old = Backup.view
    Backup.view = function(i) return if i == 1 then first elseif i == 2 then second else nil end
    local before = now.backup.units
    now.backup.units = 2
    local values = Rows.values(pages.radio_page, facts)
    T.truthy(values["unit.hold.enabled"])
    T.equal(values["unit.regroup.enabled"], false)
    Rows.act("unit.hold")
    Rows.act("unit.hold")
    T.equal(orders, { { token = 12, order = "hold" } })
    Rows.values(pages.radio_page, facts)
    first.token = 20
    Rows.act("unit.hold") -- changed since display, ignore the old order
    Rows.act("backup_slot", 2)
    values = Rows.values(pages.radio_page, facts)
    T.equal(values["unit.hold.enabled"], false)
    T.truthy(values["unit.dismiss.enabled"])
    Rows.act("unit.hold")
    Rows.act("unit.dismiss")
    T.equal(orders, { { token = 12, order = "hold" }, { token = 16, order = "dismiss" } })
    first.held = true
    Rows.act("backup_slot", 1)
    T.truthy(Rows.values(pages.radio_page, facts)["unit.regroup.enabled"])
    Rows.act("unit.regroup")
    T.equal(orders[3], { token = 20, order = "regroup" })
    now.backup.units, Backup.view = before, old
end)

T.test("contacts: the menu offers a conversation only on foot during free patrol", function()
    T.wait(0)
    now.duty.on = true
    T.truthy(Rows.values(pages.root, facts)["street_contact.enabled"])
    T.truthy(Rows.closes("street_contact"))
    Rows.act("street_contact")
    T.equal(contacts, 1)
    facts.vehicle = true
    T.equal(Rows.values(pages.root, facts)["street_contact.enabled"], false)
    facts.vehicle, now.call.stage = false, "offered"
    T.equal(Rows.values(pages.root, facts)["street_contact.enabled"], false)
    now.call.stage, now.custody.on = nil, true
    T.equal(Rows.values(pages.root, facts)["street_contact.enabled"], false)
    now.custody.on = false
end)

T.test("soak: 120 changes of shift keep lookouts bounded and department choices separate", function()
    table.clear(saved)
    local previous = {}
    for shift = 1, 120 do
        T.wait(0)
        local agency = Agencies.list[1 + (shift - 1) % #Agencies.list].id
        Assignment.start()
        if previous[agency] then T.equal(Assignment.current(agency, "number"), previous[agency]) end
        local index = 1 + shift % 10
        T.truthy(Assignment.set(agency, "number", index))
        previous[agency] = index
        local board = Board.new(store)
        T.truthy(board.available())
        T.truthy(board.nextShift())
        for _, row in board.list() do
            if row.ready then T.truthy(board.resolve(row, nil)) end
        end
        T.truthy(board.add(string.format("LR%05d", shift), "0xA", false))
        T.equal(#board.list(), math.min(shift, Board.MAX))
        T.equal(#saved[Board.KEY].rows, math.min(shift, Board.MAX))
    end
end)
