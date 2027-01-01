--!strict
-- What the driver and the officer say. The lines are in data/stop_lines, made from content/, and are found by who speaks,
-- at which moment, and in which way: never by their place in the list, which may grow and change.
local Types = require("lfr/core/types")
local All = require("lfr/data/stop_lines")

local Lines = {}

type Wish = { personality: string?, tone: string?, again: string?, offense: string?, topic: string? }

local last: { [string]: string } = {} -- what was said last at that moment, so that it is not said twice in a row

local function fits(line: Types.Line, speaker: string, stage: string, wish: Wish): boolean
    return line.speaker == speaker and line.stage == stage and line.again == wish.again
        and (line.personality == nil or line.personality == wish.personality)
        and (line.tone == nil or line.tone == wish.tone)
        and (line.topic == nil or line.topic == "general" or line.topic == wish.topic)
        and (wish.offense ~= nil or string.find(line.text, "{offense}", 1, true) == nil)
end

-- nil when nobody wrote a line for that moment.
function Lines.pick(speaker: string, stage: string, wish: Wish, random: () -> number, from: { Types.Line }?): (string?, string?, boolean)
    local found: { Types.Line } = {}
    for _, line in from or All do
        if fits(line, speaker, stage, wish) then
            table.insert(found, line)
        end
    end
    local moment = speaker .. "." .. stage
    if #found > 1 then
        for i, line in found do
            if line.id == last[moment] then
                table.remove(found, i)
                break
            end
        end
    end
    local line = found[math.min(#found, math.floor(random() * #found) + 1)]
    if line == nil then
        return nil, nil, false
    end
    last[moment] = line.id
    local offense = string.gsub(string.lower(wish.offense or ""), "%%", "%%%%")
    -- Carry the reviewed cue with its own text, even when two selections
    -- at the same stage occur before playback.
    return (string.gsub(line.text, "{offense}", offense)), line.reply, line.fragment == true
end

return Lines
