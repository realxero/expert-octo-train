--!strict
-- How modules tell each other what happened, inside this script.
-- (vise.events is for other scripts and plugins; this one is only ours, keeps order and isolates errors.)
--
-- Events so far:
--   key.<id>            a binding from data/keys was pressed
--   duty.toggle         someone asks to go on or off duty
--   duty.at_station     { agency: string }: the same, asked at a station's marker
--   duty.changed        { on: boolean, agency: Agency?, station: boolean }
--   duty.refused        a text id saying why
--   car.bring           bring the patrol car
--   car.next            choose the next patrol car
--   car.copy            use the police car next to the player as the department's car
--   station.travel      go to the station at the waypoint
--   arrow.next          the yellow arrow's next setting
--   arrow.changed       its setting changed
--   bar.swap            left and right of the light bar change places on this car
--   bar.changed         they did
--   car.chosen          the choice changed
--   station.move_here   put the nearest station's marker where the player stands
--   notice              { topic: string, id: string, values: table?, slow: boolean? }: show this line of text, slow = give time to read
--   speech              { title: string, body: string }: what somebody says, as it is.
--                       reply names a game reaction for the final line. fragment keeps the full caption readable.
--                       introduction and farewell shorten its lifetime. binding is the current contact's optional
--                       local assignment. Never persist it. voice/voice adds voices: { [number]: Spoken }.
--   stop.stage          "pulling_over", "parked", "chase", "arrest", "transport" or nil: how far the traffic stop is
--   stop.ended          { stop: string?, warned: boolean, citations: { { id: string, fine: number } }, reason: boolean, improper: boolean, arrested: { string }? }:
--                       you let a driver go. reason: you knew of an offense. improper: you searched without a right to. arrested: they were
--                       under arrest, for these charges
--   stop.booked         { stop: string?, warrant: boolean, charges: { string }, improper: boolean }: the arrest reached booking or a confirmed pickup
--   chase.over          "caught", "surrendered", "lost" or "called_off"
--   case.closed         CaseFile.Closed: citations or an arrest went on record and go to court
--   call.over           { stop: string?, id: string, result: string, fits: boolean? }: a call ended "resolved", "missed", "cancelled", "declined" or
--                       "abandoned". fits: did your decision fit what happened, nil = nobody can say
--   court.filed         the id of a new case
--   court.decided       Docket.Verdict
--   court.history       persisted verdicts on load. Only credit a known profile and a previously unseen case.
--   call.request        the player asks dispatch for a call now
--   call.availability   boolean: available for automatic offers when free, or busy until the next check-in
--   backup.full         fill all remaining patrol slots, one new vehicle at a time
--   backup.request      somebody wants another unit: the menu, the key or a chase
--   contact.request     offer a voluntary conversation while on foot
--   backup.command      { token: number, order: string } for one unit ("hold", "regroup", "dismiss")
--   backup.dismiss      all units can go
--   backup.stage        { stage: string?, units: number }: State.now.backup changed
--   services.request    the id of a service in content/services.json: the player asks for a tow truck, an ambulance and so on
--   pickup.request      start or cancel a transport for the current cuffed pedestrian. No live handles in the request.
--   services.dismiss    all of those can go
--   radio.run           "plate" or "name": the player asks dispatch to run it
--   radio.wait          how many seconds the player keeps the radio in hand for an answer
--   setting.changed     { id: string, value: boolean }
--   keys.changed        the player picked another key
--   services.treated    { ped: string, model: string } EMS confirmed treatment of this patient
--   module.failed       the name of a module that was switched off after repeated errors
local Log = require("lfr/core/log")

local Events = {}

local listeners: { [string]: { (any) -> () } } = {}

function Events.on(name: string, fn: (any) -> ())
    local list = listeners[name]
    if list == nil then
        list = {}
        listeners[name] = list
    end
    table.insert(list, fn)
end

function Events.emit(name: string, payload: any?)
    local list = listeners[name]
    if list == nil then
        return
    end
    for _, fn in table.clone(list) do
        local ok, err = pcall(fn :: any, payload)
        if not ok then
            Log.info("event " .. name .. " failed: " .. tostring(err))
        end
    end
end

return Events
