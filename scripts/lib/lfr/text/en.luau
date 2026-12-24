--!strict
-- Every line the player can read, in English. Translators work from this file.
-- {name} is filled in by the mod: keep it as it is in a translation.
local lines: { [string]: string } = {
    ["mod.name"] = "Leonida First Responder",

    ["ready.title"] = "Leonida First Responder",
    ["ready.body"] = "Leonida First Responder is ready. Go on duty: {key}",

    ["duty.on.title"] = "ON DUTY",
    ["duty.on.body"] = "On duty with {agency}.",
    ["duty.on.body_no_agency"] = "On duty.",
    ["duty.off.title"] = "OFF DUTY",
    ["duty.off.body"] = "Off duty. Your shift is over.",
    ["duty.refused.title"] = "CAN'T GO ON DUTY",
    ["duty.refused.old_mod"] = "The old version is still installed. Remove leonida_responder.luau from the scripts folder.",
    ["duty.refused.not_ready"] = "Wait until the game has loaded.",
    ["duty.refused.dead"] = "You can't start a shift right now.",

    ["station.go_on"] = "Go on duty",
    ["station.go_off"] = "Go off duty",
    ["station.moved"] = "The marker of {agency} is now where you stand.",

    ["uniform.failed"] = "No uniform this time. You keep your own clothes.",
    ["gear.no_room"] = "No room for: {names}. Your own weapons were left alone.",

    ["car.ready"] = "Your patrol car is parked nearby. It is on your map.",
    ["car.off_duty"] = "Go on duty first.",
    ["car.busy"] = "Your patrol car is on its way.",
    ["car.no_road"] = "No road near here. Try again somewhere else from the F4 menu.",
    ["car.other_paint"] = "No {agency} car seen yet, so this one has other paint. Yours will match once you have seen one drive by.",
    ["car.copied"] = "Your {agency} patrol car now looks like this one.",
    ["car.nothing_to_copy"] = "Stand next to a police car first.",
    ["car.real"] = "{agency} car {n}",

    ["travel.no_waypoint"] = "Set a waypoint on a station first.",
    ["travel.not_a_station"] = "The waypoint is not on a station.",
    ["travel.no_door"] = "The door of this station is not known yet. Drive there and put the marker at the door from the F4 menu.",
    ["travel.on_foot"] = "Get out of the vehicle first.",
    ["car.failed"] = "The patrol car did not come. Try again from the F4 menu.",

    ["module.failed.title"] = "SOMETHING BROKE",
    ["module.failed.body"] = "Part of the mod ({name}) stopped. Please send vise.log.",

    ["menu.help"] = "Duty, patrol car and settings",
    ["menu.duty.help"] = "Start or end your shift",

    ["menu.car_bring"] = "Bring my patrol car",
    ["menu.car_bring.help"] = "Parks it on the nearest road. Only on duty",
    ["menu.car_copy"] = "Copy the police car next to me",
    ["menu.car_copy.help"] = "Your department's patrol car gets the same model, paint and lights. Only on duty",
    ["menu.travel"] = "Go to the station at my waypoint",
    ["menu.travel.help"] = "Puts you at the door instead of on the roof",
    ["menu.car_next"] = "Patrol car: {car}",
    ["menu.car_next.help"] = "Choose the next one. Each department remembers its own",
    ["menu.station_here"] = "Put the station marker here",
    ["menu.station_here.help"] = "Moves the nearest station's marker to where you stand",

    ["setting.uniform"] = "Wear the uniform on duty",
    ["setting.uniform.help"] = "Your department's uniform. Off duty you get your own clothes back",
    ["setting.loadout"] = "Get duty weapons",
    ["setting.loadout.help"] = "Pistol, taser and baton. Your own weapons are left alone",
    ["setting.patrol_car"] = "Patrol car waits at the station",
    ["setting.patrol_car.help"] = "When you start your shift at a station's marker",
    ["setting.station_icons"] = "Show the stations",
    ["setting.station_icons.help"] = "Badges on the map and over the station doors",
    ["setting.pause_story"] = "Pause story missions on duty",
    ["setting.pause_story.help"] = "Keeps story missions from starting during a shift",

    ["key.duty"] = "On duty",
    ["key.stop"] = "Pull over or stop someone",
    ["key.computer"] = "Computer",
    ["key.lights"] = "Emergency lights",
    ["key.light_pattern"] = "Next light pattern",
    ["key.siren"] = "Siren",
    ["key.transport"] = "Call prisoner transport",
    ["key.accept"] = "Accept a call",
    ["key.decline"] = "Decline a call",
    ["key.end_call"] = "End the current call",
    ["key.radio"] = "Radio",
    ["key.backup"] = "Backup",
    ["key.hud"] = "Show or hide the HUD",
}

return lines
