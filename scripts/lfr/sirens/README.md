# Siren sounds

The recordings are not part of this mod. They come with [VIbrant](https://github.com/properrrr/VIbrant) by Proper, which has
them from siren packs: its credits say that they are not under its GPL-3.0 licence and that the names of the people who
recorded them are not known.

To use them, take the files from your own VIbrant download and put them here as:

| File | From VIbrant |
| --- | --- |
| `wail.wav` | `WAIL.wav` |
| `sweep.wav` | `SWEEP.wav`, repeated to about 6 seconds |
| `altsweep.wav` | `ALTSWEEP.wav`, repeated to about 6 seconds |
| `warning.wav` | `POLICE_WARNING.wav`, repeated to about 6 seconds |

To make them sound like a siren outside the car, as the game's own does, and not like one next to your ear:

`ffmpeg -i in.wav -af "highpass=f=350,lowpass=f=2600:p=1,lowpass=f=3400:p=1,aecho=0.9:0.55:38|73|121:0.28|0.18|0.10" out.wav`

Without them the game's own siren sounds.
