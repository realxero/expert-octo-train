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

-- VISE v0.9.0 does not expose a Unicode library. Scan bounded bytes using
-- string.byte only; invalid sequences cannot leak partial code points.
local function splitPrefix(body: string, budget: number): (string, string)
    if budget <= 0 then return "", body end
    local i, count, length = 1, 0, #body
    while i <= length and count < budget do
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
        count = count+1
        i = i+width
    end
    return string.sub(body, 1, i-1), string.sub(body, i)
end

-- Conservative character budget without a text-measurement native.
function Paint.fit(value: any, budget: number): string
    if type(value) ~= "string" then return "UNKNOWN" end
    if budget <= 0 then return "" end
    local body = string.sub(value, 1, 1024):gsub("[%c]", " ")
    local lead, remaining = splitPrefix(body, budget)
    if remaining == "" then return lead end
    if budget < 4 then return string.rep(".", budget) end
    local clipped = splitPrefix(body, budget-3)
    return clipped .. "..."
end

function Paint.wrap(value: string, budget: number): (string, string)
    local body = string.sub(value, 1, 1024):gsub("[%c]", " ")
    if budget < 1 then return "", "" end
    local lead, remaining = splitPrefix(body, budget)
    if remaining == "" then return lead, "" end
    local split = string.match(lead, "^.*() ")
    if split and split > 1 then
        remaining = string.sub(lead, split+1) .. remaining
        lead = string.sub(lead, 1, split-1)
    end
    return lead, Paint.fit(remaining, budget)
end

function Paint.rect(out: {Command}, b: Box, color: {number}, radius: number?)
    table.insert(out, {kind = "rect", x = b.x, y = b.y, w = b.w, h = b.h, color = color, radius = radius or 0})
end

function Paint.label(out: {Command}, x: number, y: number, value: any, size: number, width: number, color: {number}, weight: number?, align: number?)
    local budget = math.floor(width / (size * 1.04))
    table.insert(out, {kind = "text", x = x, y = y, text = Paint.fit(value, budget), size = size, color = color, weight = weight or 1, align = align or 0})
end

function Paint.box(x: number, y: number, w: number, h: number): Box
    return {x = x, y = y, w = w, h = h}
end

function Paint.supported(ui: any): boolean
    return ui ~= nil and type(ui.viewport_size) == "function" and type(ui.draw_rect) == "function" and type(ui.draw_text_px) == "function"
end

-- Only drawing calls. No layout, state reads, input, registration or game calls.
function Paint.draw(ui: any, commands: {Command}): boolean
    if not Paint.supported(ui) then return false end
    for _, c in ipairs(commands) do
        local k = c.color
        if c.kind == "rect" then
            ui.draw_rect(c.x, c.y, c.w, c.h, k[1], k[2], k[3], k[4], c.radius)
        else
            if ui.draw_text_px(c.x, c.y, c.text, c.size, k[1], k[2], k[3], k[4], c.weight, c.align) == false then
                return false
            end
        end
    end
    return true
end

return Paint
