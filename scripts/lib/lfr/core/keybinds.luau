--!strict
-- Turns key presses and controller buttons into "key.<id>" events. The combinations are in data/keys; the player's own
-- changes are saved under "keybinds".
local Types = require("lfr/core/types")
local Events = require("lfr/core/events")
local Log = require("lfr/core/log")
local Store = require("lfr/core/store")
local Data = require("lfr/data/keys")

type Chord = { key: string, alt: boolean, ctrl: boolean, shift: boolean }
type PadChord = { button: string, with: string?, hold: boolean, double: boolean }

local Keybinds = {}

Keybinds.HOLD_S = 0.35
Keybinds.DOUBLE_S = 0.3 -- between the two taps of a double one

local KEYS: { [string]: boolean } = {}
for c in string.gmatch("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789", ".") do
    KEYS[c] = true
end
for i = 1, 12 do
    KEYS["F" .. i] = true
end
for i = 0, 9 do
    KEYS["NUMPAD" .. i] = true
end

local BUTTONS: { [string]: boolean } = {
    A = true, B = true, X = true, Y = true, L3 = true, R3 = true,
    DPAD_UP = true, DPAD_DOWN = true, DPAD_LEFT = true, DPAD_RIGHT = true,
}

function Keybinds.parse_key(text: any): Chord?
    if type(text) ~= "string" then
        return nil
    end
    local c: Chord = { key = "", alt = false, ctrl = false, shift = false }
    for part in string.gmatch(string.upper(text), "[^+]+") do
        if part == "ALT" then
            c.alt = true
        elseif part == "CTRL" then
            c.ctrl = true
        elseif part == "SHIFT" then
            c.shift = true
        elseif c.key == "" and KEYS[part] then
            c.key = part
        else
            return nil
        end
    end
    return if c.key ~= "" then c else nil
end

function Keybinds.parse_pad(text: any): PadChord?
    if type(text) ~= "string" then
        return nil
    end
    local how, button_only = string.match(text, "^(%l+) ([%w_]+)$")
    if how ~= nil and button_only ~= nil then
        return if BUTTONS[button_only] and (how == "hold" or how == "double")
            then { button = button_only, with = nil, hold = how == "hold", double = how == "double" } else nil
    end
    if text == "L3+R3" then
        return { button = "R3", with = "L3", hold = false, double = false }
    end
    local with, button = string.match(text, "^([LR]B)%+([%w_]+)$")
    if with ~= nil and button ~= nil then
        return if BUTTONS[button] then { button = button, with = with, hold = false, double = false } else nil
    end
    return if BUTTONS[text] then { button = text, with = nil, hold = false, double = false } else nil
end

local function key_name(c: Chord): string
    return (if c.ctrl then "Ctrl+" else "") .. (if c.shift then "Shift+" else "") .. (if c.alt then "Alt+" else "") .. c.key
end

local function pad_name(c: PadChord): string
    return (if c.hold then "hold " elseif c.double then "double " else "") .. (if c.with ~= nil then c.with .. "+" else "") .. c.button
end

-- Every problem in a list of bindings, as sentences: unreadable combinations and ones used twice.
function Keybinds.problems(list: { Types.Binding }): { string }
    local found: { string } = {}
    local used: { [string]: string } = {}
    local function claim(id: string, what: string, name: string)
        local other = used[what .. name]
        if other ~= nil then
            table.insert(found, string.format("%s and %s both use %s %s", other, id, what, name))
        end
        used[what .. name] = id
    end
    for _, b in list do
        if b.key ~= nil then
            local c = Keybinds.parse_key(b.key)
            if c == nil then
                table.insert(found, b.id .. ": cannot read the key " .. b.key)
            else
                claim(b.id, "key", key_name(c))
            end
        end
        if b.pad ~= nil then
            local c = Keybinds.parse_pad(b.pad)
            if c == nil then
                table.insert(found, b.id .. ": cannot read the controller button " .. b.pad)
            else
                claim(b.id, "pad", pad_name(c))
            end
        end
    end
    return found
end

-- The bindings in use: data/keys with the player's changes on top.
local active: { Types.Binding } = {}
local key_chords: { [string]: Chord } = {}
local pad_chords: { [string]: PadChord } = {}

local function with_taken(list: { Types.Binding }): { Types.Binding }
    local all = table.clone(list)
    for _, b in Data.taken do
        table.insert(all, b)
    end
    return all
end

local function install(list: { Types.Binding })
    active = list
    table.clear(key_chords)
    table.clear(pad_chords)
    for _, b in list do
        if b.ready then
            local k, p = Keybinds.parse_key(b.key), Keybinds.parse_pad(b.pad)
            if k ~= nil then
                key_chords[b.id] = k
            end
            if p ~= nil then
                pad_chords[b.id] = p
            end
        end
    end
end

local function changed(saved: any): { Types.Binding }
    local list: { Types.Binding } = {}
    for _, b in Data.list do
        local copy = table.clone(b)
        local own = if type(saved) == "table" then saved[b.id] else nil
        if type(own) == "table" then
            if type(own.key) == "string" then
                copy.key = own.key
            end
            if type(own.pad) == "string" then
                copy.pad = own.pad
            end
        end
        table.insert(list, copy)
    end
    return list
end

-- Changes one binding (nil keeps that half). Refuses a combination that is unreadable or already used.
function Keybinds.set(id: string, key: string?, pad: string?): (boolean, string?)
    local saved = Store.get("keybinds")
    local own: any = if type(saved) == "table" then saved else {}
    local entry: any = if type(own[id]) == "table" then own[id] else {}
    entry.key = key or entry.key
    entry.pad = pad or entry.pad
    own[id] = entry
    local list = changed(own)
    local problem = Keybinds.problems(with_taken(list))[1]
    if problem ~= nil then
        return false, problem
    end
    Store.set("keybinds", own)
    install(list)
    return true, nil
end

function Keybinds.reset()
    Store.set("keybinds", nil)
    install(changed(nil))
end

-- The next key data/keys offers for a binding. One that another binding has is passed over.
function Keybinds.next_key(id: string)
    for _, choice in Data.choices do
        if choice.id == id then
            local at = 0
            for _, b in active do
                if b.id == id then
                    at = table.find(choice.keys, b.key or "") or 0
                end
            end
            for i = 1, #choice.keys do
                if Keybinds.set(id, choice.keys[(at + i - 1) % #choice.keys + 1], nil) then
                    Log.info("keybinds: " .. id .. " is " .. Keybinds.label(id, false))
                    Events.emit("keys.changed")
                    return
                end
            end
        end
    end
end

local BUTTON_NAMES = {
    DPAD_UP = "D-pad Up", DPAD_DOWN = "D-pad Down", DPAD_LEFT = "D-pad Left", DPAD_RIGHT = "D-pad Right",
}

-- What to press for a binding, as the player reads it: "Alt+P" or "hold D-pad Right".
function Keybinds.label(id: string, pad: boolean): string
    for _, b in active do
        if b.id == id then
            local text = (if pad then b.pad or b.key else b.key or b.pad) or ""
            return (string.gsub(string.gsub(text, "DPAD_%u+", BUTTON_NAMES), "%+", " + "))
        end
    end
    return ""
end

-- Button press in progress: since when, and whether it already did something.
local down: { [string]: { t: number, spent: boolean } } = {}

-- only: the one binding that counts, nil = all
local function read_keys(only: string?)
    for id, c in key_chords do
        if (only == nil or id == only) and vise.input.just_pressed(c.key) and c.alt == vise.input.is_down("ALT") and c.ctrl == vise.input.is_down("CTRL")
            and c.shift == vise.input.is_down("SHIFT") then
            Events.emit("key." .. id)
        end
    end
end

local function fire_pad(button: string, with: string?, hold: boolean, double: boolean?)
    for id, c in pad_chords do
        if c.button == button and c.with == with and c.hold == hold and c.double == (double == true) then
            Events.emit("key." .. id)
        end
    end
end

-- A tap that may still become a double one: how long to wait for the second.
local tapped: { [string]: number } = {}

local function has_double(button: string): boolean
    for _, c in pad_chords do
        if c.double and c.button == button then
            return true
        end
    end
    return false
end

local function tap(button: string)
    if tapped[button] ~= nil then
        tapped[button] = nil
        fire_pad(button, nil, false, true)
    elseif has_double(button) then
        tapped[button] = Keybinds.DOUBLE_S
    else
        fire_pad(button, nil, false)
    end
end

local sticks = false -- both pressed and already done

-- Both sticks: a combination of its own, so neither a tap nor a hold of one of them.
local function read_sticks()
    local both = vise.input.pad_is_down("L3") and vise.input.pad_is_down("R3")
    if both and not sticks then
        tapped["L3"] = nil
        tapped["R3"] = nil
        down.L3, down.R3 = { t = 0, spent = true }, { t = 0, spent = true }
        fire_pad("R3", "L3", false)
    end
    sticks = both
end

local function read_pad(dt: number)
    read_sticks()
    for button, left in tapped do
        if down[button] == nil then
            tapped[button] = left - dt
            if left - dt <= 0 then
                tapped[button] = nil
                fire_pad(button, nil, false)
            end
        end
    end
    local lb, rb = vise.input.pad_is_down("LB"), vise.input.pad_is_down("RB")
    local with: string? = if lb and not rb then "LB" elseif rb and not lb then "RB" else nil
    for button in BUTTONS do
        local press = down[button]
        if vise.input.pad_is_down(button) then
            if press == nil then
                -- with a shoulder button it is a combination from the start, never a tap or a hold
                down[button] = { t = 0, spent = lb or rb }
                if with ~= nil then
                    fire_pad(button, with, false)
                end
            elseif not press.spent then
                press.t += dt
                if lb or rb then
                    press.spent = true
                elseif press.t >= Keybinds.HOLD_S then
                    press.spent = true
                    tapped[button] = nil
                    fire_pad(button, nil, true)
                end
            end
        elseif press ~= nil then
            down[button] = nil
            if not press.spent then
                tap(button)
            end
        end
    end
end

function Keybinds.tick(dt: number)
    read_keys()
    if vise.input.pad_connected() then
        read_pad(dt)
    else
        table.clear(down)
        table.clear(tapped)
    end
end

-- Instead of tick while our own menu has the buttons. Only the key `only` still works. A button that is down now does
-- nothing afterwards either, until it is pressed again.
function Keybinds.tick_quiet(only: string)
    read_keys(only)
    table.clear(down)
    table.clear(tapped)
    if vise.input.pad_connected() then
        for button in BUTTONS do
            if vise.input.pad_is_down(button) then
                down[button] = { t = 0, spent = true }
            end
        end
        sticks = down.L3 ~= nil and down.R3 ~= nil
    end
end

do
    local list = changed(Store.get("keybinds"))
    local problem = Keybinds.problems(with_taken(list))[1]
    if problem ~= nil then
        Log.info("keybinds: saved keys not used, " .. problem)
        list = changed(nil)
    end
    install(list)
end

return Keybinds
