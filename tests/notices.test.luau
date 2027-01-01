--!nonstrict
-- The messages reach the game's box in a form that it takes.
local T = require("vise_test")
local State = require("lfr/core/state")
local Events = require("lfr/core/events")
local GameUI = require("game_ui")
local Notices = require("lfr/ui/notices")

local shown = {}
GameUI.notice = function(_, title, body) table.insert(shown, { title = title, body = body }) return #shown end

T.test("a shift report of several lines has no line break in the box", function()
    State.now.player.visible, State.now.player.ped = true, 1
    State.now.duty.on = true
    Notices.start()
    Events.emit("notice", { topic = "report", id = "career.report",
        values = { report = "Time on duty: 59 min\nOne stop: one ticket.\nYou earned 74 XP this shift." } })
    Notices.tick(10)
    T.equal(#shown, 1)
    T.equal(shown[1].body, "Your shift: Time on duty: 59 min. One stop: one ticket. You earned 74 XP this shift.")
    T.equal(string.find(shown[1].title .. shown[1].body, "%c"), nil)
end)

T.test("a message of one line stays as it is", function()
    table.clear(shown)
    State.now.subtitles = false
    Events.emit("speech", { title = "Dispatch", body = "Copy that" })
    Notices.tick(10)
    T.equal(shown[1].body, "Copy that")
end)

local function drain()
    for _ = 1, 6 do Notices.tick(10) end
end

T.test("fallback dialogue keeps each full exchange when ordinary tips fill the box", function()
    table.clear(shown)
    Events.emit("speech", { title = "A", body = "You: Who?\nDriver: Sam." })
    for i = 1, 4 do Events.emit("notice", { topic = "tip" .. i, id = "street.wait" }) end
    Events.emit("speech", { title = "B", body = "You: Where?\nAt the park." })
    Events.emit("notice", { topic = "tip5", id = "street.wait" })
    drain()
    local words = {}
    for _, n in shown do
        if n.title == "A" or n.title == "B" then table.insert(words, n.body) end
    end
    T.equal(words, { "You: Who? Driver: Sam.", "You: Where? At the park." })
    T.equal(#shown, 5)
end)

T.test("fallback radio skips superseded and expired lines just before display", function()
    table.clear(shown)
    local old = { current = true, expires = State.now.clock + 10 }
    local late = { current = true, expires = State.now.clock + 1 }
    local live = { current = true, expires = State.now.clock + 10 }
    Events.emit("speech", { title = "Radio", body = "Dispatch: Coming.\nCrew: Delayed.\nCrew: At scene.", radio = { old, late, live } })
    old.current = false
    State.now.clock += 2
    Notices.tick(10)
    T.equal(shown, { { title = "Radio", body = "Crew: At scene." } })
    table.clear(shown)
    Events.emit("speech", { title = "Radio", body = "Crew: On site.", radio = { live } })
    Events.emit("speech", { title = "Driver", body = "Hello." })
    live.current = false
    Notices.tick(10)
    T.equal(shown, { { title = "Driver", body = "Hello." } })
    local expired = { current = true, expires = State.now.clock + 1 }
    Events.emit("speech", { title = "Radio", body = "Crew: Checking.", radio = { expired } })
    State.now.clock += 2
    Notices.tick(10)
    Events.emit("speech", { title = "Witness", body = "Over there." })
    Notices.tick(0)
    T.equal(#shown, 2)
    T.equal(shown[2].body, "Over there.")
end)

T.test("ordinary notices cannot evict a full queue of replies but sign-off still has priority", function()
    table.clear(shown)
    for i = 1, 5 do Events.emit("speech", { title = "Driver", body = "Answer " .. i }) end
    Events.emit("notice", { topic = "tip", id = "street.wait" })
    Notices.tick(10)
    T.equal(shown[1].body, "Answer 1")
    Events.emit("notice", { topic = "duty", id = "duty.confirm", values = { effect = "End shift?", seconds = 10 } })
    Notices.tick(0)
    T.truthy(string.find(shown[2].body, "End shift?", 1, true))
    drain()
    T.equal(#shown, 6)
    for i = 2, 5 do T.equal(shown[i + 1].body, "Answer " .. i) end
end)
