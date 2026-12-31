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
