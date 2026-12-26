# Game content

The offenses, the driver personalities and the lines spoken at a traffic stop. Edit these files, not the Luau ones made from them:

    python3 -I tools/content.py          # writes scripts/lib/lfr/data/{offenses,personalities,stop_lines}.luau
    python3 -I tools/content.py --check  # what CI runs: the content is sound and the Luau files are up to date

- **IDs are permanent.** Code and, later, saved records point at them. Never rename one or use it again for something else. Text, numbers and the count of rows may change freely.
- A line belongs to a `speaker` (`driver` or `officer`) and a `stage`. The mod asks for a stage by name, so lines for a stage it does not know yet do no harm.
- `{offense}` in a line becomes the name of the offense in question. A line with it is only used when there is one.
- `flee_chance`, `resist_chance` and `honesty` are carried over but not used yet: every driver stops.
- `memory` becomes `scripts/lib/lfr/records/memory.luau`: how a stop changes the way a driver meets you again. `arrest` counts once they are booked. `rude_stop` waits for a way to be rude.
- A line of the stage `lying` needs a `topic`: `presence` (I was not there), `paperwork`, `payment`, `property` (not mine), `vehicle` (somebody else's car), or `general`, which fits any question. The mod only picks one that fits what was asked. No driver lies yet.
- `requires` in a line and `situation_modifiers` are for later steps, and so are the callouts in `callouts.json` and the radio in `radio-lines.json` (`{unit}`, `{plate}`, `{location}`, `{offense}`): they are checked here, but the game does not get them.
- The statute references are not checked against the law. They stay here and do not go into the game.
