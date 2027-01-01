--!strict
-- Shapes shared by the modules. No code here, only types.

-- What every module may read. Each part has one owner, the only module that writes to it.
export type State = {
    -- owner: the entry script
    clock: number, -- seconds this version of the mod has been running
    -- owner: world/player
    player: {
        ped: string?, -- 16-byte handle, nil while there is no player
        visible: boolean, -- false on loading screens and fades
    },
    -- owner: core/device
    pad: boolean, -- true when the controller was used last
    -- owner: duty/duty
    duty: {
        on: boolean,
        agency: string?, -- id in data/agencies
        saved_wanted_cap: number?, -- the game's wanted limit before duty, given back afterwards
        story_paused: boolean, -- we set the mission flag, so we must clear it
    },
    -- owner: duty/officers. What was changed on duty and must be undone.
    officers: {
        marked: { [string]: number }, -- officer -> the player's group that cannot hurt them
        groups: { { ours: number, theirs: number, to_them: number, to_us: number } },
    },
    -- owner: duty/lights. What the light bar shows, for the glow and the siren sounds.
    lights: { car: string?, flashing: boolean, red_blue: boolean, yellow: number, siren: boolean },
    -- owner: stop/radar. on: you sit in your patrol car. limit: of the street you are on, in mph, nil = not known.
    -- posted: a sign says so, else it is the game's number for its traffic
    radar: { on: boolean, limit: number?, posted: boolean, front: RadarReading?, rear: RadarReading? },
    -- owner: stop/custody. on: you have somebody under arrest. car: the one they ride in or get into, not to be removed
    custody: { on: boolean, car: string? },
    -- owner: stop/stop. The driver you stopped, also once they are under arrest. acting: you act out a
    -- test or a search, so your hands are not free. chase: "vehicle" or "foot" while they run from you
    stop: { driver: string?, patient: string?, acting: boolean, chase: string? },
    -- owner: calls/calls. stage: "offered", "en_route", "on_scene" or nil. with: who you spoke to last.
    -- calls/interview owns talking and removes each heard slot from pending. Deadline uses the shared clock.
    -- calls/performance reserves the responding officer's hand during a gesture.
    call: {
        acting: string?, stage: string?, title: string?, talking: boolean, with: string?, automatic: boolean, priority: boolean,
        vehicle: string?, token: number?, place: string?, line: string?, deadline: number?, pending: { [string]: string },
    },
    -- owner: backup/backup. stage: "requested", "en_route", "on_scene" or nil, of the unit that got furthest, units: how many are
    -- on the way or there, officers: those on foot
    backup: { stage: string?, units: number, officers: { string } },
    -- owner: cad/cad. The computer of the patrol car is on the screen
    computer: boolean,
    -- owner: ui/panel. The HUD shows what people say, so the tip box need not.
    subtitles: boolean,
    -- What you were handed for the shift and give back afterwards.
    kit: {
        -- owner: duty/body
        changing: boolean, -- the player is about to get another body: hand out nothing yet
        body: { own: string, officer: string }?, -- playing as an officer, `own` waits out of sight
        -- owner: duty/uniform
        dressed: string?, -- the ped who wears the uniform
        own_look: number?, -- outfit collection with their own clothes
        uniform_look: number?, -- and one with the uniform on, to put it on again after a death
        -- owner: duty/gear
        armed: string?, -- the ped who got the weapons
        given: { number }, -- weapons handed out, not the ones they already had
        -- owner: duty/car
        car: string?, -- the patrol car
        car_real: boolean, -- one of the game's own, which was parked there: never delete it
        car_id: string?, -- which choice of the garage it is
    },
}

-- What the radar measured of one car.
export type RadarReading = {
    car: string, -- a handle, good only while the car exists
    side: string, -- "front" or "rear"
    mph: number,
    limit: number?, -- of the street that car is on, in mph. nil = not known
    posted: boolean, -- the limit is from a sign
    line: number?, -- faster than this is too fast for the limit and for the traffic there. nil without a limit
    over: boolean, -- it is speeding: clearly above the line, not only above the limit. Never without a limit
    at: number, -- State.now.clock
}

-- A module. `start` runs once on the first tick, `tick` every tick, `stop` when the script goes away.
export type Module = {
    name: string,
    start: (() -> ())?,
    tick: ((dt: number) -> ())?,
    stop: ((reason: string) -> ())?,
}

-- One row of data/keys.
export type Binding = {
    id: string,
    key: string?, -- "Alt+P"
    pad: string?, -- "LB+DPAD_UP", "DPAD_RIGHT" (a tap) or "hold DPAD_RIGHT"
    ready: boolean, -- false = the combination is reserved, the feature comes in a later step
}

-- One row of data/settings.
export type Setting = {
    id: string,
    default: boolean,
    locked: boolean?, -- cannot be used in this version, whatever is saved. Needs the line setting.<id>.locked
}

export type Agency = {
    id: string,
    name: string,
    short: string,
    kind: string, -- "police" or "sheriff"
}

-- A police station.
export type Place = {
    id: string,
    agency: string,
    x: number,
    y: number,
    z: number,
    door: boolean, -- the exact door is known
}

-- One row of data/cars.
export type Car = {
    id: string,
    name: string,
    model: string, -- the game's name for the model
    preset: number, -- the game's own police version of it: paint, light bar, equipment
    livery: number?, -- to use instead of the preset's
}

-- The look of a real police car, read from one in the world.
export type Look = {
    model: string, -- "0x..." model hash
    livery: number,
    paint: number?, -- the same livery comes on white, black and other cars. nil = not read, see parts
    parts: { number }, -- every part it has, paint included
}

-- A patrol car to choose: one of data/cars, or the copy of a real one.
export type Choice = {
    id: string,
    name: string,
    model: string, -- "0x..." model hash
    preset: number?,
    livery: number?,
    look: Look?,
}

-- One row of data/loadout.
export type Weapon = {
    hash: number,
    name: string,
    kind: string?, -- the game's name for the weapon type, where known
    ammo: number?, -- rounds, nil = takes none
    spare: boolean?, -- true: only for someone without a handgun
}

-- One row of data/offenses, made from content/.
export type Offense = {
    id: string,
    name: string,
    severity: string, -- "infraction", "misdemeanor" or "felony"
    category: string,
    fine_min: number,
    fine_max: number,
    warning: boolean, -- what an officer may do about it
    citation: boolean,
    arrest: boolean,
}

-- One row of data/personalities, made from content/.
export type Personality = {
    id: string,
    name: string,
    weight: number, -- how often it comes, relative to the others
    cooperation: number,
    honesty: number,
    patience: number,
    flee_chance: number,
    resist_chance: number,
}

-- One row of data/stop_lines, made from content/.
export type Line = {
    id: string,
    speaker: string, -- "driver" or "officer"
    stage: string,
    personality: string?, -- nil = anybody
    tone: string?, -- officers only
    again: string?, -- "good" or "bad": only for somebody who remembers you
    topic: string?, -- what it is about. nil = fits any question
    reply: string?, -- optional native reaction, chosen with this exact text
    fragment: boolean?, -- keep reading time for the full caption
    text: string,
}

-- Who sits at the wheel of a stopped car. Made up when you stop them; a guess at nothing in the game.
export type Person = {
    name: string,
    age: number,
    personality: string,
    license: string, -- the id of a text
    registration: string,
    insurance: string,
    visible: { string }, -- offenses you see at the window
    papers: { string }, -- offenses the papers show
}

return {}
