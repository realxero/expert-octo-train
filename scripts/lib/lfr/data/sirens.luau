--!strict
-- Siren sounds of our own. The recordings are not part of the mod: they come from VIbrant and keep their own terms, see
-- scripts/lfr/sirens/README.md. Where a file is missing, the game's siren sounds instead.
export type Tone = { id: string, text: string, file: string? }

local list: { Tone } = {
    { id = "wail", text = "siren.wail", file = "lfr/sirens/wail.wav" },
    { id = "sweep", text = "siren.sweep", file = "lfr/sirens/sweep.wav" },
    { id = "altsweep", text = "siren.altsweep", file = "lfr/sirens/altsweep.wav" },
    { id = "warning", text = "siren.warning", file = "lfr/sirens/warning.wav" },
    { id = "game", text = "siren.game", file = nil },
}

return list
