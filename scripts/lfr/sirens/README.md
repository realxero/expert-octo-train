# Siren sounds

The recordings are not part of this mod. They come with [VIbrant](https://github.com/properrrr/VIbrant) by Proper, which has
them from siren packs: its credits say that they are not under its GPL-3.0 licence and that the names of the people who
recorded them are not known.

To use them, take the recordings from your own VIbrant download and let the script make the four files:

`python3 tools/siren-loops.py <VIbrant's folder VIbrant-Sirens> scripts/lfr/sirens`

It finds where each recording can run into its own start without a click, repeats it for two minutes, makes it sound like a
siren outside the car, as the game's own does, and makes all four equally loud. It prints the length of a round for
`scripts/lib/lfr/data/sirens.luau`: after that time the next round starts while the last one fades out.

Without them the game's own siren sounds.
