--!strict
-- All dimensions are logical pixels at a 1080p viewport.
return {
    color = {
        panel = {0.043, 0.082, 0.122, 0.97},
        header = {0.078, 0.137, 0.192, 1},
        row = {0.125, 0.196, 0.263, 1},
        selected = {0.098, 0.263, 0.376, 1},
        border = {0.208, 0.286, 0.353, 1},
        ink = {0.961, 0.976, 0.992, 1},
        muted = {0.714, 0.780, 0.839, 1},
        cyan = {0.525, 0.839, 1, 1},
        amber = {1, 0.773, 0.353, 1},
        red = {1, 0.525, 0.518, 1},
        green = {0.40, 0.878, 0.718, 1},
        lampRed = {1, 0.341, 0.306, 1},
        lampBlue = {0.259, 0.608, 1, 1},
    },
    margin = 32, padding = 18, radius = 7,
    menuWidth = 584, header = 96, rowHeight = 48, footer = 126,
    maxRows = 9, minRows = 1, title = 26, body = 18, small = 14,
    subtitleLine = 24, previewGap = 24, previewHeader = 62,
    bar = 4, maxScale = 2, minWidgetScale = 0.65, maxWidgetScale = 1.5,
    stackTop = 102, stackGap = 4, captionHeight = 136,
    widgets = {
        {id = "unit", title = "UNIT STATUS", w = 368, h = 50, x = 1, y = 0.075},
        {id = "lights", title = "LIGHTS / SIREN", w = 368, h = 60, x = 1, y = 0.125},
        {id = "direction", title = "TURN SIGNAL", w = 368, h = 54, x = 1, y = 0.2},
        {id = "stop", title = "TRAFFIC STOP", w = 368, h = 66, x = 1, y = 0.475},
        {id = "radar", title = "RADAR / MPH", w = 368, h = 160, x = 1, y = 0.3},
        {id = "subtitle", title = "COMMUNICATIONS", w = 740, h = 136, x = 0.5, y = 0.94},
    },
}
