--!strict
local Theme = require("lfr/ui/kit/theme")
local Paint = require("lfr/ui/kit/paint")
local Menu = {}
export type Row = {id: string, label: string, help: string?, kind: string, page: string?, options: {string}?, min: number?, max: number?, step: number?, enabled: boolean?, value: string?}
export type Page = {title: string, rows: {Row}}
export type Pages = {[string]: Page}
export type Frame = {page: string, selected: number, first: number}
export type State = {pages: Pages, root: string, stack: {Frame}, opened: boolean}
export type Values = {[string]: any}
export type Intent = {id: string, kind: string, value: any?}
export type Layout = {scale: number, x: number, y: number, width: number, height: number, capacity: number}

function Menu.new(pages: Pages, root: string): State
    assert(pages[root] ~= nil, "missing menu root")
    return {pages = pages, root = root, stack = {{page = root, selected = 1, first = 1}}, opened = false}
end

function Menu.open(state: State)
    state.stack = {{page = state.root, selected = 1, first = 1}}
    state.opened = true
end

function Menu.close(state: State)
    state.opened = false
end

function Menu.layout(w: number, h: number): Layout?
    local s = Paint.scale(w, h)
    if s == 0 then return nil end
    local cap = math.min(Theme.maxRows, math.floor((h / s - 2 * Theme.margin - Theme.header - Theme.footer) / Theme.rowHeight))
    if cap < Theme.minRows then return nil end
    return {scale = s, x = Theme.margin*s, y = Theme.margin*s, width = Theme.menuWidth*s,
        height = (Theme.header + Theme.footer + cap*Theme.rowHeight)*s, capacity = cap}
end

local function current(state: State): Frame
    return state.stack[#state.stack]
end

local function rowAt(state: State, index: number): Row
    local rows = state.pages[current(state).page].rows
    if index > #rows then
        local label = "Back"
        if #state.stack == 1 then label = "Close menu" end
        return {id = "__back", label = label, kind = "back", help = "Return to the previous page."}
    end
    return rows[index]
end

local function count(state: State): number
    return #state.pages[current(state).page].rows + 1
end

function Menu.reveal(state: State, capacity: number)
    local frame = current(state)
    capacity = math.max(1, math.floor(capacity))
    frame.selected = Paint.clamp(frame.selected, 1, count(state))
    frame.first = Paint.clamp(frame.first, 1, math.max(1, count(state) - capacity + 1))
    if frame.selected < frame.first then frame.first = frame.selected end
    if frame.selected >= frame.first + capacity then frame.first = frame.selected - capacity + 1 end
end

local function back(state: State)
    if #state.stack == 1 then Menu.close(state) else table.remove(state.stack) end
end

local function enabled(row: Row, values: Values): boolean
    if row.enabled == false or values[row.id .. ".enabled"] == false then return false end
    if row.kind == "button" then return values[row.id .. ".enabled"] == true end
    if row.kind == "switch" then return type(values[row.id]) == "boolean" end
    if row.kind == "choice" then
        local n, options = values[row.id], row.options
        return options ~= nil and Paint.finite(n) and n == math.floor(n) and n >= 1 and n <= #options
    end
    if row.kind == "slider" then
        local lo, hi, step, n = row.min, row.max, row.step, values[row.id]
        return lo ~= nil and hi ~= nil and step ~= nil and Paint.finite(lo) and Paint.finite(hi) and Paint.finite(step)
            and hi > lo and step > 0 and Paint.finite(n) and n >= lo and n <= hi
    end
    return true
end

local function request(id: string, kind: string, value: any): Intent
    return {id = id, kind = kind, value = value}
end

-- Returns requests only. External values remain owned by the integrating feature.
function Menu.input(state: State, action: string, capacity: number, values: Values): Intent?
    if not state.opened or not Paint.finite(capacity) or capacity < 1 then return nil end
    local frame = current(state)
    local selectAction, leftAction, rightAction = action == "select", action == "left", action == "right"
    Menu.reveal(state, capacity)
    if action == "back" then back(state)
    elseif action == "up" then frame.selected = math.max(1, frame.selected - 1)
    elseif action == "down" then frame.selected = math.min(count(state), frame.selected + 1)
    elseif selectAction or leftAction or rightAction then
        local row = rowAt(state, frame.selected)
        if not enabled(row, values) then return nil end
        local n = values[row.id]
        if row.kind == "back" and selectAction then back(state)
        elseif row.kind == "folder" and selectAction then
            local target = row.page
            if target and state.pages[target] and #state.stack < 16 then
                for _, f in ipairs(state.stack) do if f.page == target then return nil end end
                table.insert(state.stack, {page = target, selected = 1, first = 1})
            end
        elseif row.kind == "button" and selectAction then return request(row.id, row.kind, nil)
        elseif row.kind == "switch" then
            local nextValue = not n
            if leftAction then nextValue = false elseif rightAction then nextValue = true end
            if n ~= nextValue then return request(row.id, row.kind, nextValue) end
        elseif row.kind == "choice" and row.options then
            local delta = 1
            if leftAction then delta = -1 end
            local nextValue = (n - 1 + delta) % #row.options + 1
            if n ~= nextValue then return request(row.id, row.kind, nextValue) end
        elseif row.kind == "slider" and not selectAction and row.min and row.max and row.step then
            local delta = row.step
            if leftAction then delta = -delta end
            local nextValue = Paint.clamp(n + delta, row.min, row.max)
            if n ~= nextValue then return request(row.id, row.kind, nextValue) end
        end
    end
    Menu.reveal(state, capacity)
    return nil
end

local function valueText(row: Row, values: Values): string
    if row.kind == "back" then return "< RETURN" end
    if row.kind == "info" then return row.value or "" end
    if not enabled(row, values) then return "UNAVAILABLE" end
    if row.kind == "folder" then
        if row.value then return row.value .. " >" end
        return "OPEN >"
    end
    if row.kind == "switch" then
        if values[row.id] then return "ON" end
        return "OFF"
    end
    if row.kind == "choice" and row.options then return "< " .. row.options[values[row.id]] .. " >" end
    if row.kind == "slider" then return string.format("< %.2f >", values[row.id]) end
    -- a button can show what it is set to
    local shown = values[row.id .. ".text"]
    if type(shown) == "string" then return shown end
    return "SELECT"
end

-- Builds commands on host update. Iterates only the visible rows.
function Menu.prepare(state: State, g: Layout, values: Values, out: {Paint.Command})
    if not state.opened then return end
    Menu.reveal(state, g.capacity)
    local f, s, c = current(state), g.scale, Theme.color
    local function rect(x: number, y: number, w: number, h: number, color: {number}, radius: number?)
        Paint.rect(out, Paint.box(g.x+x*s, g.y+y*s, w*s, h*s), color, (radius or 0)*s)
    end
    local function text(x: number, y: number, label: string, size: number, width: number, color: {number}, weight: number?, align: number?)
        Paint.label(out, g.x+x*s, g.y+y*s, label, size*s, width*s, color, weight, align)
    end
    local width = Theme.menuWidth
    local shown = math.min(count(state), g.capacity)
    rect(0, 0, width, Theme.header+shown*Theme.rowHeight+Theme.footer, c.panel, Theme.radius)
    rect(0, 0, width, Theme.header, c.header, Theme.radius)
    rect(0, 0, Theme.bar, Theme.header, c.cyan)
    text(18, 10, "LFR  /  PATROL CONTROL", Theme.small, width-36, c.cyan)
    local breadcrumb = ""
    for _, item in ipairs(state.stack) do
        if breadcrumb ~= "" then breadcrumb = breadcrumb .. " / " end
        breadcrumb = breadcrumb .. state.pages[item.page].title
    end
    text(18, 34, state.pages[f.page].title, Theme.title, width-36, c.ink, 2)
    text(18, 69, breadcrumb, Theme.small, width-36, c.muted)
    local total = count(state)
    for i = f.first, math.min(total, f.first + g.capacity - 1) do
        local row = rowAt(state, i)
        local y = Theme.header+(i-f.first)*Theme.rowHeight
        local active = i == f.selected
        local background = c.row
        if active then background = c.selected end
        rect(10, y+3, width-27, Theme.rowHeight-6, background, 4)
        if active then rect(10, y+3, Theme.bar, Theme.rowHeight-6, c.cyan, 2) end
        local foreground = c.ink
        if not enabled(row, values) then foreground = c.muted end
        text(24, y+17.5, row.label, Theme.body, width*0.66-24, foreground)
        local valueColor = c.muted
        if active then valueColor = c.cyan end
        text(width-32, y+19, valueText(row, values), Theme.small, width*0.31-16, valueColor, 1, 2)
        if enabled(row, values) and row.kind == "slider" and row.min and row.max then
            local ratio = Paint.clamp((values[row.id]-row.min)/(row.max-row.min), 0, 1)
            rect(width-150, y+37, 118, 4, c.border, 2)
            if ratio > 0 then rect(width-150, y+37, 118*ratio, 4, c.cyan, 2) end
        elseif enabled(row, values) and row.kind == "switch" then
            local color = c.border
            if values[row.id] then color = c.green end
            rect(width-112, y+17, 24, 14, color, 5)
            local knob = width-110
            if values[row.id] then knob = width-100 end
            rect(knob, y+19, 10, 10, c.ink, 4)
        end
    end
    if total > g.capacity then
        local track = g.capacity*Theme.rowHeight-8
        local thumb = track*g.capacity/total
        rect(width-10, Theme.header+4, 4, track, c.border, 2)
        rect(width-10, Theme.header+4+(track-thumb)*(f.first-1)/(total-g.capacity), 4, thumb, c.cyan, 2)
    end
    local foot = Theme.header+shown*Theme.rowHeight
    rect(0, foot, width, 1, c.border)
    text(18, foot+10, "HELP", Theme.small, 100, c.cyan)
    text(width-18, foot+10, tostring(f.selected) .. " / " .. tostring(total), Theme.small, 100, c.muted, 1, 2)
    local help = rowAt(state, f.selected).help or "Select an item."
    local lines = Paint.wrap(help, width-36, Theme.small, 2)
    for i, line in ipairs(lines) do
        text(18, foot+32+(i-1)*19, line, Theme.small, width-36, c.ink)
    end
    text(18, foot+77, "Arrows or D-pad: move and adjust", Theme.small, width-36, c.muted)
    text(18, foot+99, "Enter or A: select     Backspace or B: back", Theme.small, width-36, c.muted)
end

return Menu
