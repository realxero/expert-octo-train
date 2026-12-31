--!strict
-- Authored priority cases with a dedicated host, separate from the two-statement scenes.
export type Definition = { key: string, prop: boolean, offense: string, inquiry: boolean?, warrant: boolean?, traffic: boolean? }
local incidents: { [string]: Definition } = {
    ["lfr.callout.late_night_swerve"] = { key = "late_night_swerve", traffic = true, prop = true, offense = "lfr.offense.dui" },
    ["lfr.callout.warrant_check"] = { key = "warrant_check", warrant = true, prop = true, offense = "" }, -- service of an existing warrant adds no new offense
    ["lfr.callout.missing_sedan"] = { key = "missing_sedan", inquiry = true, prop = true, offense = "lfr.offense.vehicle_theft" },
    ["lfr.callout.store_alarm"] = { key = "store_alarm", inquiry = true, prop = true, offense = "lfr.offense.burglary" },
    ["lfr.callout.boat_ramp"] = { key = "boat_ramp", inquiry = true, prop = true, offense = "lfr.offense.battery" },
    ["lfr.callout.store_robbery"] = { key = "store_robbery", prop = true, offense = "lfr.offense.armed_robbery" },
    ["lfr.callout.shots_fired"] = { key = "shots_fired", prop = false, offense = "lfr.offense.reckless_discharge" },
    ["lfr.callout.bank_robbery"] = { key = "bank_robbery", prop = true, offense = "lfr.offense.armed_robbery" },
    ["lfr.callout.atm_robbery"] = { key = "atm_robbery", prop = true, offense = "lfr.offense.armed_robbery" },
    ["lfr.callout.drive_by"] = { key = "drive_by", prop = true, offense = "lfr.offense.reckless_discharge" },
    ["lfr.callout.knife_threat"] = { key = "knife_threat", prop = false, offense = "lfr.offense.assault" },
    ["lfr.callout.hostage"] = { key = "hostage", prop = false, offense = "lfr.offense.unlawful_restraint" },
}

return incidents
