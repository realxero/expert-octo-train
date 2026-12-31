--!strict
local Theme = require("lfr/ui/kit/theme")
local Paint = {}
export type Box = {x: number, y: number, w: number, h: number}
export type Command = {kind: string, x: number, y: number, w: number?, h: number?, radius: number?, text: string?, size: number?, color: {number}, weight: number?, align: number?}

function Paint.finite(n: any): boolean
    return type(n) == "number" and n == n and math.abs(n) < math.huge
end

function Paint.clamp(n: number, lo: number, hi: number): number
    return math.max(lo, math.min(hi, n))
end

function Paint.scale(w: number, h: number): number
    if not Paint.finite(w) or not Paint.finite(h) or w <= 0 or h <= 0 then return 0 end
    return math.min(Theme.maxScale, h / 1080, w / 960)
end

-- Approximate proportional advances in em, shared by fitting and wrapping.
-- The local mockup font (Inter regular/bold) is the calibration reference,
-- with modest rounding/safety margin. Actual VISE font metrics may differ.
local advance: {[number]: number} = {
    [32] = 0.30, [33] = 0.35, [34] = 0.58, [35] = 0.74, [36] = 0.68,
    [37] = 1.06, [38] = 0.77, [39] = 0.36, [40] = 0.40, [41] = 0.40,
    [42] = 0.58, [43] = 0.71, [44] = 0.35, [45] = 0.49, [46] = 0.35,
    [47] = 0.43, [48] = 0.70, [49] = 0.47, [50] = 0.66, [51] = 0.67,
    [52] = 0.70, [53] = 0.65, [54] = 0.68, [55] = 0.62, [56] = 0.68,
    [57] = 0.68, [58] = 0.35, [59] = 0.36, [60] = 0.71, [61] = 0.71,
    [62] = 0.71, [63] = 0.58, [64] = 1.06,
    [65] = 0.78, [66] = 0.69, [67] = 0.77, [68] = 0.77, [69] = 0.64,
    [70] = 0.62, [71] = 0.79, [72] = 0.78, [73] = 0.32, [74] = 0.61,
    [75] = 0.75, [76] = 0.60, [77] = 0.97, [78] = 0.79, [79] = 0.81,
    [80] = 0.69, [81] = 0.81, [82] = 0.70, [83] = 0.69, [84] = 0.70,
    [85] = 0.78, [86] = 0.78, [87] = 1.08, [88] = 0.77, [89] = 0.76,
    [90] = 0.69, [91] = 0.40, [92] = 0.43, [93] = 0.40, [94] = 0.70,
    [95] = 0.50, [96] = 0.47,
    [97] = 0.61, [98] = 0.66, [99] = 0.61, [100] = 0.66, [101] = 0.62,
    [102] = 0.42, [103] = 0.66, [104] = 0.65, [105] = 0.29, [106] = 0.29,
    [107] = 0.61, [108] = 0.29, [109] = 0.95, [110] = 0.65, [111] = 0.65,
    [112] = 0.66, [113] = 0.66, [114] = 0.44, [115] = 0.58, [116] = 0.42,
    [117] = 0.65, [118] = 0.63, [119] = 0.88, [120] = 0.61, [121] = 0.63,
    [122] = 0.60, [123] = 0.49, [124] = 0.39, [125] = 0.49, [126] = 0.71,
}

-- VISE v0.9.0 does not expose a Unicode library. Scan bounded bytes using
-- string.byte only; invalid sequences cannot leak partial code points.
local function splitPrefix(body: string, budget: number): (string, string)
    if budget <= 0 then return "", body end
    local i, used, length = 1, 0, #body
    while i <= length do
        local lead = string.byte(body, i)
        local width = 1
        if lead >= 194 and lead <= 223 then width = 2
        elseif lead >= 224 and lead <= 239 then width = 3
        elseif lead >= 240 and lead <= 244 then width = 4
        elseif lead >= 128 then return "?", "" end
        if i+width-1 > length then return "?", "" end
        for j = 1, width-1 do
            local byte = string.byte(body, i+j)
            if byte < 128 or byte > 191 then return "?", "" end
            if j == 1 and ((lead == 224 and byte < 160) or (lead == 237 and byte > 159)
                or (lead == 240 and byte < 144) or (lead == 244 and byte > 143)) then
                return "?", ""
            end
        end
        local a = advance[lead] or 1.0
        if used+a > budget then break end
        used = used+a
        i = i+width
    end
    return string.sub(body, 1, i-1), string.sub(body, i)
end

local function budgetFor(width: number, size: number): number
    if not Paint.finite(width) or not Paint.finite(size) or width <= 0 or size <= 0 then return 0 end
    return width / size
end

-- Width is in the same units as font size. Reserve room for the ellipsis.
function Paint.fit(value: any, width: number, size: number): string
    if type(value) ~= "string" then value = "UNKNOWN" end
    local budget = budgetFor(width, size)
    if budget <= 0 then return "" end
    local body = string.sub(value, 1, 1024):gsub("[%c]", " ")
    local lead, remaining = splitPrefix(body, budget)
    if remaining == "" then return lead end
    local dot = advance[46]
    if budget < dot*3 then return string.rep(".", math.floor(budget/dot)) end
    local clipped = splitPrefix(body, budget-dot*3)
    return clipped .. "..."
end

-- At most three lines. Preserve words where possible; only the last line
-- elides any remaining text. Use the same width estimate as Paint.label.
function Paint.wrap(value: string, width: number, size: number, maxLines: number): {string}
    local body = string.sub(value, 1, 1024):gsub("[%c]", " ")
    local budget = budgetFor(width, size)
    local result: {string} = {}
    if budget <= 0 then return result end
    local limit = math.max(1, math.min(3, math.floor(maxLines)))
    for line = 1, limit do
        if line == limit then
            table.insert(result, Paint.fit(body, width, size))
            break
        end
        local lead, remaining = splitPrefix(body, budget)
        if remaining == "" then table.insert(result, lead); break end
        -- Prefer a word boundary; if the next byte is a space the whole
        -- last word fits, so don't unnecessarily carry it to the next line.
        if string.sub(remaining, 1, 1) ~= " " then
            local split = string.match(lead, "^.*() ")
            if split and split > 1 then
                remaining = string.sub(lead, split+1) .. remaining
                lead = string.sub(lead, 1, split-1)
            end
        end
        if lead == "" then table.insert(result, Paint.fit(body, width, size)); break end
        table.insert(result, lead)
        body = string.gsub(remaining, "^ +", "")
        if body == "" then break end
    end
    return result
end

function Paint.rect(out: {Command}, b: Box, color: {number}, radius: number?)
    table.insert(out, {kind = "rect", x = b.x, y = b.y, w = b.w, h = b.h, color = color, radius = radius or 0})
end

function Paint.label(out: {Command}, x: number, y: number, value: any, size: number, width: number, color: {number}, weight: number?, align: number?)
    table.insert(out, {kind = "text", x = x, y = y, text = Paint.fit(value, width, size), size = size, color = color, weight = weight or 1, align = align or 0})
end

function Paint.box(x: number, y: number, w: number, h: number): Box
    return {x = x, y = y, w = w, h = h}
end

function Paint.supported(ui: any): boolean
    return ui ~= nil and type(ui.viewport_size) == "function" and type(ui.draw_rect) == "function" and type(ui.draw_text_px) == "function"
end

-- The kit measures text by the em, from the top of a capital letter. VISE measures it by the height of a whole line of
-- Segoe UI (ascent 2210, descent 514, capitals 1434, of 2048) and from the top of that line.
local LINE = (2210 + 514) / 2048
local ABOVE_CAPS = (2210 - 1434) / 2048

-- Only drawing calls. No layout, state reads, input, registration or game calls.
function Paint.draw(ui: any, commands: {Command}): boolean
    if not Paint.supported(ui) then return false end
    for _, c in ipairs(commands) do
        local k = c.color
        if c.kind == "image" then
            if type(ui.draw_image) == "function" then
                pcall(ui.draw_image, c.text, c.x, c.y, c.w, c.h, 1, 1, 1, 1)
            end
        elseif c.kind == "rect" then
            ui.draw_rect(c.x, c.y, c.w, c.h, k[1], k[2], k[3], k[4], c.radius)
        else
            local size = c.size or 0
            if ui.draw_text_px(c.x, c.y - size * ABOVE_CAPS, c.text, size * LINE, k[1], k[2], k[3], k[4], c.weight, c.align) == false then
                return false
            end
        end
    end
    return true
end

return Paint
