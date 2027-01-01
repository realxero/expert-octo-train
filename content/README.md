# Game content

The offenses, the driver personalities, the lines spoken at a traffic stop, what comes up at sobriety tests and searches, and the callouts with their radio. Edit these files, not the Luau ones made from them:

    python3 -I tools/content.py          # writes scripts/lib/lfr/data/{offenses,personalities,stop_lines,callouts,radio_lines,callout_scenes,evidence,pursuits}.luau
    python3 -I tools/content.py --check  # what CI runs: the content is sound and the Luau files are up to date

- **IDs are permanent.** Code and, later, saved records point at them. Never rename one or use it again for something else. Text, numbers and the count of rows may change freely.
- A line belongs to a `speaker` (`driver` or `officer`) and a `stage`. The mod asks for a stage by name, so lines for a stage it does not know yet do no harm.
- A driver's optional `reply` names a short game reaction. The allowed stages and words live in `DRIVER_REPLIES` in `tools/content.py`. Set `fragment` to `true` whenever it covers only part of an answer. Keep consent, identity, evidence and testimony out of these reactions.
- An interview scene can have `greetings` keyed by its existing participant IDs. Each entry has a `reply` and a plain `text_en` caption up to 60 characters. It plays once when that person's talk menu first opens and never advances an interview.
- `{offense}` in a line becomes the name of the offense in question. A line with it is only used when there is one.
- `flee_chance` and `resist_chance` of the personalities are not used: who runs or resists, how often and for how long is in `pursuits.json`. After a change run `python3 -I tests/pursuit-content.py` too: the tests have a copy. `honesty` is not used yet.
- `memory` becomes `scripts/lib/lfr/records/memory.luau`: how a stop changes the way a driver meets you again. `arrest` counts once they are booked. `rude_stop` waits for a way to be rude.
- A line of the stage `lying` needs a `topic`: `presence` (I was not there), `paperwork`, `payment`, `property` (not mine), `vehicle` (somebody else's car), or `general`, which fits any question. The mod only picks one that fits what was asked. No driver lies yet.
- `requires` in a line and `situation_modifiers` are for later steps: they are checked here, but the game does not get them.
- A callout in `callouts.json` can be played once it has a row in `callout-scenes.json`: what each person says for each outcome, and what the officer knows after hearing everybody. The kind of place needs rows in `scripts/lib/lfr/data/callout_places.luau` too. The others wait. Each ordinary scene also needs real actors or objects in `scripts/lib/lfr/data/callout_things.luau`, field steps in `data/fieldwork.luau` and matching strings in `text/en.luau`. `which` is the 1-based index of the specific created entity. A missing required entity must never be replaced with an unrelated object or a generic interview. Both gator outcomes are assistance contacts.
- `evidence.json` has what drivers have had or carry, how often they show it, agree or refuse, and what is said at tests and searches. After a change run `python3 -I tests/evidence-content.py` too: the tests have a copy.
- `court.json` has how strong each kind of evidence is, the odds, the sentences and what the court says. After a change raise `rules_version` and run `python3 -I tests/court-content.py`, which writes `scripts/lib/lfr/court/data.luau`. The codes of the offenses are in the save file: never change or reuse one.
- `radio-lines.json` may use `{unit}`, `{plate}`, `{location}` and `{offense}`.
- The statute references are not checked against the law. They stay here and do not go into the game.
