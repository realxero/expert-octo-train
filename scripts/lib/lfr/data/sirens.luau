--!strict
-- Siren sounds of our own. The recordings are not part of the mod: they come from VIbrant and keep their own terms, see
-- scripts/lfr/sirens/README.md. Where a file is missing, the game's siren sounds instead.
-- round: after so many seconds the file starts over, while its last moment still fades out. tools/siren-loops.py makes the
-- files that way and prints the numbers.
export type Tone = { id: string, text: string, file: string?, round: number? }

local list: { Tone } = {
    { id = "wail", text = "siren.wail", file = "lfr/sirens/wail.wav", round = 122.1116 },
    { id = "sweep", text = "siren.sweep", file = "lfr/sirens/sweep.wav", round = 120.1342 },
    { id = "altsweep", text = "siren.altsweep", file = "lfr/sirens/altsweep.wav", round = 120.2107 },
    { id = "warning", text = "siren.warning", file = "lfr/sirens/warning.wav", round = 120.0666 },
    { id = "game", text = "siren.game", file = nil },
}

return list
