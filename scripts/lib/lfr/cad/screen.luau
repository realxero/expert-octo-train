--!strict
-- How the police computer looks: a rugged laptop with the dispatch system on it. It turns a page into drawing commands for
-- the kit's Paint and calls nothing in the game. Sizes are pixels on a 1920 x 1080 screen.
local Text = require("lfr/core/text")
local Paint = require("lfr/ui/kit/paint")
local Pages = require("lfr/cad/pages")

local t = Text.t

local Screen = {}

-- Left of the parts of the HUD, and above what people say.
local X, Y, W, H = 40, 40, 1500, 830
local EDGE = 26 -- the case around the glass
local TOP, FOOT, SIDE = 58, 40, 250
local ROW, HEAD = 40, 44
local PAD = 22
Screen.ROWS = 15 -- as many fit

local C = {
    case = { 0.075, 0.08, 0.085, 1 }, rim = { 0.17, 0.18, 0.19, 1 },
    glass = { 0.02, 0.045, 0.085, 0.985 }, bar = { 0.04, 0.14, 0.29, 1 }, side = { 0.03, 0.075, 0.14, 1 },
    line = { 0.12, 0.24, 0.40, 1 }, chosen = { 0.10, 0.33, 0.62, 1 }, resting = { 0.07, 0.17, 0.30, 1 }, stripe = { 0.035, 0.07, 0.12, 1 },
    ink = { 0.90, 0.95, 1, 1 }, muted = { 0.55, 0.67, 0.80, 1 }, blue = { 0.45, 0.76, 1, 1 },
    good = { 0.40, 0.90, 0.60, 1 }, warn = { 1, 0.78, 0.30, 1 }, bad = { 1, 0.42, 0.40, 1 }, alert = { 0.52, 0.08, 0.09, 1 },
}
local TONES: { [string]: { number } } = { good = C.good, warn = C.warn, bad = C.bad }

export type Look = {
    tab: number,
    view: Pages.View,
    inside: boolean, -- the marker is on the page, not on the tabs
    at: number, -- the row it is on
    first: number, -- the first row that shows
    unit: string,
    clock: string?,
}

-- One size for everything, also on a narrow screen.
function Screen.scale(w: number, h: number): number
    if Paint.scale(w, h) <= 0 then
        return 0
    end
    return math.min(w / 1920, h / 1080)
end

function Screen.commands(w: number, h: number, look: Look): { Paint.Command }
    local out: { Paint.Command } = {}
    local s = Screen.scale(w, h)
    if s <= 0 then
        return out
    end
    local function rect(x: number, y: number, width: number, height: number, color: { number }, radius: number?)
        Paint.rect(out, Paint.box((X + x) * s, (Y + y) * s, width * s, height * s), color, (radius or 0) * s)
    end
    -- align: 0 left, 1 middle, 2 right
    local function text(x: number, y: number, what: string, size: number, width: number, color: { number }, weight: number?, align: number?)
        Paint.label(out, (X + x) * s, (Y + y) * s, what, size * s, width * s, color, weight, align)
    end
    rect(0, 0, W, H, C.case, 22)
    rect(7, 7, W - 14, H - 14, C.rim, 17)
    rect(10, 10, W - 20, H - 20, C.case, 15)
    rect(W / 2 - 4, 13, 8, 8, C.rim, 4) -- the camera
    local gx, gy, gw, gh = EDGE, EDGE, W - 2 * EDGE, H - 2 * EDGE
    rect(gx, gy, gw, gh, C.glass, 4)

    rect(gx, gy, gw, TOP, C.bar, 4)
    text(gx + PAD, gy + 21, t("cad.title"), 22, 700, C.ink, 2)
    text(gx + gw - PAD, gy + 22, look.unit .. (if look.clock ~= nil then "     " .. look.clock else ""), 20, 420, C.blue, 2, 2)

    rect(gx, gy + TOP, SIDE, gh - TOP - FOOT, C.side)
    for i, id in Pages.TABS do
        local y = gy + TOP + 16 + (i - 1) * 62
        if i == look.tab then
            rect(gx + 10, y, SIDE - 20, 52, if look.inside then C.resting else C.chosen, 4)
            rect(gx + 10, y, 5, 52, C.blue, 2)
        end
        text(gx + 30, y + 19, t("cad.tab." .. id), 19, SIDE - 50, if i == look.tab then C.ink else C.muted, if i == look.tab then 2 else 1)
    end

    local photo = look.view.portrait
    if photo ~= nil then
        local edge = 176
        local bx, by = gx + (SIDE - edge) / 2, gy + gh - FOOT - edge - 34
        rect(bx - 4, by - 4, edge + 8, edge + 8, C.rim, 4)
        table.insert(out, { kind = "image", text = photo, x = (X + bx) * s, y = (Y + by) * s,
            w = edge * s, h = edge * s, color = { 1, 1, 1, 1 } })
    end

    local px, pw = gx + SIDE + PAD, gw - SIDE - 2 * PAD
    local rows = look.view.rows
    text(px, gy + TOP + 17, look.view.title, 22, pw - 160, C.ink, 2)
    if #rows > Screen.ROWS then
        text(px + pw, gy + TOP + 19, string.format("%d / %d", look.at, #rows), 16, 150, C.muted, 1, 2)
    end
    local top = gy + TOP + HEAD + 10
    for i = look.first, math.min(#rows, look.first + Screen.ROWS - 1) do
        local r = rows[i]
        local y = top + (i - look.first) * ROW
        local on = look.inside and i == look.at
        if r.kind == "head" then
            text(px, y + 16, r.label, 16, pw * 0.7, C.blue, 2)
            if r.value ~= nil then
                text(px + pw, y + 16, r.value, 16, pw * 0.28, C.muted, 1, 2)
            end
            rect(px, y + ROW - 5, pw, 1, C.line)
            continue
        end
        local ink = C.ink
        if r.kind == "alert" then
            rect(px, y + 2, pw, ROW - 4, C.alert, 3)
        elseif on then
            rect(px, y + 2, pw, ROW - 4, C.chosen, 3)
        elseif r.kind == "action" and r.enabled ~= false then
            rect(px, y + 2, pw, ROW - 4, C.resting, 3)
        elseif r.kind == "note" or r.enabled == false then
            ink = C.muted
        elseif i % 2 == 0 then
            rect(px, y + 2, pw, ROW - 4, C.stripe, 3)
        end
        if on then
            rect(px, y + 2, 5, ROW - 4, C.ink, 2)
        end
        text(px + 16, y + 14, r.label, 18, if r.value ~= nil then pw * 0.62 else pw - 60, ink, if r.kind == "alert" or r.kind == "action" then 2 else 1)
        local arrow = if r.kind == "link" then "   >" else ""
        if r.value ~= nil or arrow ~= "" then
            text(px + pw - 16, y + 14, (r.value or "") .. arrow, 18, pw * 0.34, TONES[r.tone or ""] or (if on then C.ink else C.blue), 2, 2)
        end
    end
    if #rows > Screen.ROWS then
        local track = Screen.ROWS * ROW
        local thumb = track * Screen.ROWS / #rows
        rect(px + pw + 8, top, 5, track, C.line, 2)
        rect(px + pw + 8, top + (track - thumb) * (look.first - 1) / (#rows - Screen.ROWS), 5, thumb, C.blue, 2)
    end
    rect(gx, gy + gh - FOOT, gw, 1, C.line)
    text(gx + PAD, gy + gh - FOOT + 14, t("cad.keys"), 15, gw - 2 * PAD, C.muted)
    return out
end

return Screen
