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

    ["module.failed.title"] = "SOMETHING BROKE",
    ["module.failed.body"] = "Part of the mod ({name}) stopped. Please send vise.log.",

    ["menu.help"] = "Duty and settings",
    ["menu.duty.help"] = "Start or end your shift",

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
