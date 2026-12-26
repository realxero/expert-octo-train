--!strict
-- The Records page of our own menu: the car and driver of this stop, and below them everybody you stopped, newest first.
-- It only reads. The records belong to stop/case_file, and without them the page says why it is empty.
--
-- Each page is made anew while you look at it (Pages.refresh). The kit keeps the marker by its place in the list, and a page
-- under the open one stays as it is, because the kit still shows its title.
local State = require("lfr/core/state")
local Text = require("lfr/core/text")
local Schema = require("lfr/records/schema")
local CaseFile = require("lfr/stop/case_file")
local Person = require("lfr/stop/person")
local Menu = require("lfr/ui/kit/menu")

local t = Text.t

local Pages = {}

Pages.ROOT = "records_page"
local HERE = "now" -- in place of an id: the car of this stop, before it is on record
local EVERY_S = 1 -- a page you keep looking at is read again after this long

type Book = typeof(assert(CaseFile.book()))

-- What the records say, in a word that fits beside the row. What is not here is unknown.
local SHORT: { [string]: string } = {
    ["license.valid"] = "panel.records.valid", ["license.suspended"] = "panel.records.suspended",
    ["license.suspended_unaware"] = "panel.records.suspended", ["license.none"] = "panel.records.none",
    ["license.not_carried"] = "panel.records.not_carried",
    ["registration.valid"] = "panel.records.valid", ["registration.expired"] = "panel.records.expired",
    ["insurance.valid"] = "panel.records.valid", ["insurance.no_proof"] = "panel.records.no_proof",
    ["insurance.none"] = "panel.records.none",
    ["warrant.none"] = "panel.records.none", ["warrant.possible"] = "panel.records.possible",
    ["warrant.active"] = "panel.records.active", ["warrant.cleared"] = "panel.records.cleared",
    ["stolen.clear"] = "panel.records.no", ["stolen.stolen"] = "panel.records.yes",
    ["stop.open"] = "panel.records.now", ["stop.completed"] = "panel.records.let_go", ["stop.interrupted"] = "panel.records.interrupted",
}
-- Why there is nothing to show, and the line that explains it.
local PROBLEMS: { [string]: { string } } = {
    loading = { "panel.records.loading", "panel.records.loading.help" },
    unreadable = { "panel.records.unreadable", "panel.records.unreadable.help" },
    stopped = { "panel.records.stopped", "panel.records.stopped.help" },
}

local read_page: string? = nil
local read_at = -math.huge

local function short(id: string): string
    return t(SHORT[id] or "panel.records.unknown")
end

local function info(page: Menu.Page, id: string, label: string, value: string, help: string?)
    table.insert(page.rows, { id = "records." .. id, kind = "info", label = label, value = value, help = help or t("panel.records.info.help") })
end

-- page: nil when it cannot be opened now; help then says why.
local function folder(from: Menu.Page, id: string, label: string, value: string?, help: string, page: string?)
    table.insert(from.rows, { id = "records." .. id, kind = "folder", label = label, value = value, help = help, page = page,
        enabled = page ~= nil })
end

-- A page has to be there before a row can lead to it. It is filled once it is open.
local function lead(pages: Menu.Pages, id: string, title: string): string
    local page = pages[id]
    if page == nil then
        pages[id] = { title = title, rows = {} }
    else
        page.title = title
    end
    return id
end

local function offense(id: string): string
    local known = Person.offense(id)
    return if known ~= nil then known.name else id
end

-- What came of a stop, in one or two words for the list.
local function result(stop: Schema.Stop): string
    local o = stop.outcome
    if stop.status == "open" then
        return t("panel.records.now")
    elseif #o.charges > 0 or o.warrant_arrest then
        return t("panel.records.arrested")
    elseif #o.citations > 0 then
        return t("panel.records.cited")
    elseif #o.warnings > 0 or o.general_warning then
        return t("panel.records.warned")
    end
    return t("panel.records.nothing")
end

local function has_warrant(p: Schema.Person): boolean
    return p.warrant.status == "active" or p.warrant.status == "possible"
end

-- Why there is nobody to show, or nil when the records can be read.
local function problem(book: Book?): string?
    if book == nil then
        return "loading"
    end
    local status, usable = book.status()
    if usable then
        return nil
    end
    return if status == "loading" then "loading" elseif status == "write_uncertain" then "stopped" else "unreadable"
end

local function fill_list(pages: Menu.Pages, page: Menu.Page, book: Book)
    local here = CaseFile.current()
    local car = CaseFile.car()
    local driver = if here ~= nil and here.papers then book.getPerson(here.person) else nil
    folder(page, "plate", t("panel.records.plate"), if car ~= nil then car.plate else nil,
        t(if car ~= nil then "panel.records.plate.help" else "panel.records.plate.none"),
        if car ~= nil then lead(pages, "records.car." .. (car.id or HERE), car.plate) else nil)
    folder(page, "license", t("panel.records.license"), nil,
        t(if driver ~= nil then "panel.records.license.help" else "panel.records.license.none"),
        if driver ~= nil then lead(pages, "records.person." .. driver.id, driver.name) else nil)
    local nobody = true
    for _, p in book.recent(Schema.MAX_PEOPLE) do
        -- whom you are talking to you only know once you have seen the papers
        if here == nil or here.papers or p.id ~= here.person then
            nobody = false
            folder(page, p.id, p.name, if has_warrant(p) then t("panel.records.warrant_short") else result(p.history[#p.history]),
                t("panel.records.person.help", { age = p.age, stops = #p.history }), lead(pages, "records.person." .. p.id, p.name))
        end
    end
    if nobody then
        info(page, "nobody", t("panel.records.nobody"), "", t("panel.records.nobody.help"))
    end
end

local function fill_person(pages: Menu.Pages, page: Menu.Page, book: Book, id: string)
    local p = book.getPerson(id)
    if p == nil then
        info(page, "gone", t("panel.records.gone"), "", t("panel.records.gone.help"))
        return
    end
    info(page, "age", t("panel.records.age"), tostring(p.age))
    info(page, "its_license", t("panel.records.license_row"), short(p.license))
    info(page, "warrant", t("panel.records.warrant"), short("warrant." .. p.warrant.status))
    local last = p.history[#p.history]
    local car = if last.vehicle_id ~= nil then book.getVehicle(last.vehicle_id) else nil
    if car ~= nil then
        folder(page, "car", t("panel.records.car"), car.plate, t("panel.records.car.help"),
            lead(pages, "records.car." .. car.id, car.plate))
    end
    for i = #p.history, 1, -1 do
        local stop, ago = p.history[i], #p.history - i
        local title = if ago == 0 then t("panel.records.last_stop") else t("panel.records.stop", { n = ago + 1 })
        folder(page, stop.id, title, result(stop), t("panel.records.stop.help"),
            lead(pages, "records.stop." .. p.id .. "." .. stop.id, title))
    end
end

local function fill_car(page: Menu.Page, book: Book, id: string)
    local v = if id == HERE then CaseFile.car() else book.getVehicle(id)
    if v == nil then
        info(page, "gone", t(if id == HERE then "panel.records.over" else "panel.records.gone"), "",
            t(if id == HERE then "panel.records.over.help" else "panel.records.gone.help"))
        return
    end
    info(page, "its_plate", t("panel.records.plate_row"), v.plate)
    info(page, "owner", t("panel.records.owner"), v.owner_name or t("panel.records.unknown"))
    info(page, "registration", t("panel.records.registration"), short(v.registration))
    info(page, "insurance", t("panel.records.insurance"), short(v.insurance))
    info(page, "stolen", t("panel.records.stolen"), short("stolen." .. v.stolen))
end

local function fill_stop(page: Menu.Page, book: Book, person: string, id: string)
    local p = book.getPerson(person)
    local stop: Schema.Stop? = nil
    if p ~= nil then
        for _, h in p.history do
            if h.id == id then
                stop = h
            end
        end
    end
    if stop == nil then
        info(page, "gone", t("panel.records.gone"), "", t("panel.records.gone.help"))
        return
    end
    local o = stop.outcome
    for i, c in o.citations do
        info(page, "citation" .. i, offense(c.id), t("panel.records.fine", { fine = c.fine }), t("panel.records.citation.help",
            { offense = offense(c.id) }))
    end
    for i, w in o.warnings do
        info(page, "warning" .. i, offense(w), t("panel.records.warned"), t("panel.records.warning.help", { offense = offense(w) }))
    end
    if o.general_warning then
        info(page, "general", t("panel.records.general"), t("panel.records.warned"))
    end
    for i, c in o.charges do
        info(page, "charge" .. i, offense(c), t("panel.records.arrested"))
    end
    if o.warrant_arrest then
        info(page, "warrant_arrest", t("panel.records.warrant"), t("panel.records.arrested"))
    end
    if #page.rows == 0 then
        info(page, "nothing", t("panel.records.no_action"), "")
    end
    info(page, "end", t("panel.records.end"), short("stop." .. stop.status), t("panel.records.end.help"))
end

-- Makes the page anew that is open, if it is one of these. Called before each picture and each press of a button.
function Pages.refresh(pages: Menu.Pages, id: string)
    local clock = State.now.clock
    if id == read_page and clock - read_at < EVERY_S and clock >= read_at then
        return
    end
    read_page, read_at = id, clock
    local page = pages[id]
    if page == nil or (id ~= Pages.ROOT and string.sub(id, 1, 8) ~= "records.") then
        return
    end
    local book = CaseFile.book()
    local why = problem(book)
    page.rows = {}
    if book == nil or why ~= nil then
        local lines = PROBLEMS[why or "loading"]
        info(page, "problem", t(lines[1]), "", t(lines[2]))
        return
    end
    local kind, rest = string.match(id, "^records%.(%a+)%.(.+)$")
    if kind == nil or rest == nil then
        for old in pages do -- nothing is open below the list now
            if string.sub(old, 1, 8) == "records." then
                pages[old] = nil
            end
        end
        fill_list(pages, page, book)
    elseif kind == "person" then
        fill_person(pages, page, book, rest)
    elseif kind == "car" then
        fill_car(page, book, rest)
    else
        local person, stop = string.match(rest, "^(.-)%.(.+)$")
        fill_stop(page, book, person or "", stop or "")
    end
end

return Pages
