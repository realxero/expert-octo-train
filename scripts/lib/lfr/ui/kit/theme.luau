--!strict
-- All dimensions are logical pixels at a 1080p viewport.
return {
    color = {
        panel = {0.035, 0.055, 0.080, 0.97},
        header = {0.065, 0.10, 0.15, 1},
        row = {0.085, 0.12, 0.17, 1},
        selected = {0.10, 0.22, 0.31, 1},
        border = {0.18, 0.26, 0.34, 1},
        ink = {0.93, 0.96, 0.99, 1},
        muted = {0.66, 0.73, 0.80, 1},
        cyan = {0.31, 0.81, 0.96, 1},
        amber = {1, 0.70, 0.30, 1},
        red = {0.96, 0.34, 0.38, 1},
        green = {0.38, 0.88, 0.68, 1},
    },
    margin = 32, padding = 18, radius = 7,
    menuWidth = 584, header = 96, rowHeight = 48, footer = 126,
    maxRows = 9, minRows = 1, title = 26, body = 18, small = 14,
    subtitleLine = 24, previewGap = 24, previewHeader = 62,
    bar = 4, maxScale = 2, minWidgetScale = 0.65, maxWidgetScale = 1.5,
    widgets = {
        {id = "unit", title = "UNIT STATUS", w = 244, h = 80, x = 1, y = 0.27},
        {id = "lights", title = "LIGHTS / SIREN", w = 292, h = 94, x = 1, y = 0},
        {id = "direction", title = "TURN SIGNAL", w = 292, h = 94, x = 1, y = 0.12},
        {id = "stop", title = "TRAFFIC STOP", w = 244, h = 80, x = 1, y = 0.39},
        {id = "radar", title = "RADAR / MPH", w = 292, h = 116, x = 1, y = 0.515},
        {id = "subtitle", title = "COMMUNICATIONS", w = 740, h = 136, x = 0.5, y = 0.94},
    },
}
