-- Cursor Stamina Bar settings.
-- All sizes are in UI units (at 1920x1080 one unit is one pixel; at other resolutions the game
-- scales them itself).
-- Restart the game after editing.
return {
    -- Distance from the crosshair to the middle of the bar.
    Radius = 33,

    -- Thickness of the bar itself (the part that fills).
    BarThickness = 7,

    -- Thickness of the stone frame around the bar. 0 = no frame.
    FrameThickness = 3,

    -- How much of the circle the bar takes, in degrees (180 = half).
    ArcDegrees = 180,

    -- Where the middle of the arc is, seen from the crosshair, in degrees:
    -- 90 = below, 270 = above, 180 = left, 0 = right.
    ArcCenterAngle = 90,

    -- false: the bar fills counterclockwise
    -- (for an arc below that is left to right, like the original bar;
    -- for an arc above it is right to left).
    -- true: the other way (for an arc above that is left to right).
    Reverse = false,

    -- Offset of the arc's centre from the screen centre (if the crosshair is not exactly centred).
    OffsetX = 0,
    OffsetY = 0,

    -- Opacity (alpha) of the arc, 0..1: 1 = opaque, 0.8 = 80%.
    -- Multiplied by the opacity of the original bar.
    Opacity = 0.8,

    -- How many slices the bar is cut into. More = smoother curve.
    Segments = 48,

    -- Key that hides/shows the arc. nil = no key.
    ToggleKey = "F7",

    -- true: write service messages and the bar's values to ue4ss\UE4SS.log (for debugging).
    Debug = false,
}
