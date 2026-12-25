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

-- Conservative character budget without a text-measurement native.
-- Preserve complete UTF-8 code points and bound work on untrusted strings.
function Paint.fit(value: any, budget: number): string
    if type(value) ~= "string" then return "UNKNOWN" end
    if budget <= 0 then return "" end
    local s = string.sub(value, 1, 1024):gsub("[%c]", " ")
    local count = utf8.len(s)
    if count == nil then return "?" end
    if count <= budget then return s end
    if budget < 4 then return string.rep(".", budget) end
    local at = utf8.offset(s, budget - 2)
    if not at then return "?" end
    return string.sub(s, 1, at - 1) .. "..."
end

function Paint.wrap(value: string, budget: number): (string, string)
    local body = string.sub(value, 1, 1024):gsub("[%c]", " ")
    local len = utf8.len(body)
    if len == nil then return "?", "" end
    if budget < 1 then return "", "" end
    if len <= budget then return body, "" end
    local at = utf8.offset(body, budget+1) or #body+1
    local lead = string.sub(body, 1, at-1)
    local split = string.match(lead, "^.*() ")
    if split and split > 1 then at = split+1; lead = string.sub(lead, 1, split-1) end
    return lead, Paint.fit(string.sub(body, at), budget)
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
