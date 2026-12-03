--[[
    Cursor Stamina Bar (UE4SS Lua mod for Queen's Domain)

    Draws a copy of the stamina bar ("Power Meter" in the game's files, the short bar under HP)
    as an arc around the crosshair.

    How it works
    ------------
    The original bar lives in the HUD widget StatusCluster:
        PowerMeterBG   - Image, texture  /Game/UI/HUD/HUD_Content/HUD_PowerBar      (256x32)
        PowerMeterFill - Image, material /Game/UI/HUD/Widgets/HUDPowerBar; the game turns it into a
                         dynamic material instance and drives its parameters
                         (Fill, ChargeFill, ChargeActive, Active, Color, ChargeColor, ...).

    The arc is built from thin slices: every slice is an Image showing a narrow strip of a brush
    (FSlateBrush.UVRegion), placed on the circle and rotated along it.

    Fill: two layers, each its own instance of the same HUDPowerBar material with the game's
    parameters copied every frame, except the ones pinned so the material paints the whole strip:
      - stamina layer: Fill = 1, ChargeFill = -1 (all yellow, no charge);
      - charge layer on top: Fill = 1, ChargeFill = 2 (all charge colour while ChargeActive is on;
        while it is off the material paints it yellow, same as the layer under it).
    How much of each layer is visible is decided by geometry: slices up to the game's Fill (resp.
    min(ChargeFill, Fill)) are shown and the last one is cut exactly at that value, which gives a
    clean radial edge (the material itself draws a slanted, pixel-stepped edge).

    The arc is drawn inside a RetainerBox, so the configured opacity applies to it as a whole.

    Frame: taken from the HP bar texture (/Game/UI/HUD/Widgets/LifeBar/HUD_LifeBar): its top rim
    goes along the inner edge of the arc, its bottom bevel along the outer edge, two short pieces of
    the rim close the ends.

    The arc is added to the root canvas of the player HUD (FS_PlayerHUD), so it disappears together
    with the HUD; in addition it copies the visibility and opacity of the original bar every frame.
]]

local cfg = require("config")

local VERSION = "1.0.0"
local TAG = "[CursorStaminaBar] "
local function log(msg) print(TAG .. tostring(msg) .. "\n") end
-- Service messages: only with Debug = true in config (errors always go through log).
local function info(msg) if cfg.Debug then log(msg) end end

-------------------------------------------------------------------------------------------------
-- Texture layout (pixels), measured from the game's textures.
-------------------------------------------------------------------------------------------------

-- HUD_PowerBar / HUD_PowerBar_Mask, 256x32. The fill area is rows 6..20, a parallelogram whose
-- columns 76..233 are covered in every row; the stone body without slanted ends or bevel is 80..230.
local POWER = {
    texW = 256, texH = 32,
    rowTop = 6, rowBottom = 21,          -- [top, bottom)
    fillLeft = 76.5, fillRight = 233.5,
    bodyLeft = 80, bodyRight = 230,
    -- fallback frame: the light bevel under the power bar (used only if the HP texture is missing)
    rimTop = 21, rimBottom = 26, rimLeft = 80, rimRight = 230,
}

-- HUD_LifeBar, 1024x32: rows 1..4 = top rim (light at the outer edge), rows 27..31 = bottom bevel
-- (light next to the bar).
local LIFE = {
    texW = 1024, texH = 32,
    innerTop = 1, innerBottom = 5,
    outerTop = 27, outerBottom = 32,
    left = 60, right = 940,
}

-- Parameters of HUDPowerBar copied from the game's material instance to ours ("Fill" is not:
-- ours stays full, the fill amount is drawn with geometry).
local SCALAR_PARAMS = { "ChargeFill", "ChargeActive", "Active", "PixelSize", "Tilt" }
local VECTOR_PARAMS = { "Color", "ChargeColor" }

local PATH_STATUS_TICK = "/Game/UI/HUD/Widgets/StatusCluster.StatusCluster_C:Tick"
local PATH_POWER_TEX = "/Game/UI/HUD/HUD_Content/HUD_PowerBar.HUD_PowerBar"
local PATH_LIFE_TEX = "/Game/UI/HUD/Widgets/LifeBar/HUD_LifeBar.HUD_LifeBar"
local PATH_FILL_MAT = "/Game/UI/HUD/Widgets/HUDPowerBar.HUDPowerBar"
local HUD_CLASS = "FS_PlayerHUD_C"
local NAME_PREFIX = "CursorStaminaBar_"

local VIS_COLLAPSED, VIS_HIDDEN, VIS_HIT_TEST_INVISIBLE = 1, 2, 3
local OVERLAP = 0.6 -- slices overlap by this much (UI units) on each side to avoid hairline seams

-------------------------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------------------------

local function valid(o)
    if o == nil then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end

local function addr(o)
    if not valid(o) then return nil end
    return o:GetAddress()
end

local classCache = {}
local function class(path)
    local c = classCache[path]
    if not valid(c) then
        c = StaticFindObject(path)
        classCache[path] = c
    end
    return c
end

-- "Class /Path/To.Object:Sub.Object" -> "/Path/To.Object:Sub.Object"
local function pathOf(obj)
    local full = obj:GetFullName()
    return full:match("^%S+%s+(.+)$") or full
end

local function className(obj)
    local ok, n = pcall(function() return obj:GetClass():GetFName():ToString() end)
    return ok and n or ""
end

local function objName(obj)
    local ok, n = pcall(function() return obj:GetFName():ToString() end)
    return ok and n or ""
end

-- Widget of a UserWidget by its designer name (works whether or not it is exposed as a variable).
local function findWidget(userWidget, name)
    local ok, w = pcall(function() return userWidget[name] end)
    if ok and valid(w) then return w end
    local tree = userWidget.WidgetTree
    if valid(tree) then
        local found = StaticFindObject(pathOf(tree) .. "." .. name)
        if valid(found) then return found end
    end
    return nil
end

local function findOuterOfClass(obj, wanted)
    local o = obj:GetOuter()
    for _ = 1, 12 do
        if not valid(o) then return nil end
        if className(o) == wanted then return o end
        o = o:GetOuter()
    end
    return nil
end

local function isDynamicMaterial(o)
    return valid(o) and o:IsA(class("/Script/Engine.MaterialInstanceDynamic"))
end

local errorCount = 0
local function reportError(where, err)
    errorCount = errorCount + 1
    if errorCount <= 5 or errorCount % 600 == 0 then
        log(string.format("error in %s (#%d): %s", where, errorCount, tostring(err)))
    end
end

local fnameCache = {}
local function fname(s)
    local n = fnameCache[s]
    if not n then
        n = FName(s)
        fnameCache[s] = n
    end
    return n
end

-------------------------------------------------------------------------------------------------
-- State
-------------------------------------------------------------------------------------------------

local state = {
    enabled = true,
    sc = nil, scAddr = nil,          -- StatusCluster instance the arc is built for
    hud = nil,
    canvas = nil,
    fillSrc = nil, bgSrc = nil,
    layers = {}, fillLayer = nil, chargeLayer = nil, -- fill layers (see buildLayer)
    bodySegs = {}, fillTintSegs = {},
    debugKey = nil, debugTick = 0,
    lastVisible = nil, lastOpacity = nil,
    colorKeys = {},
    nextBuildTry = 0, tick = 0,
}

local buildId = tostring(os and os.time and os.time() or 0) .. "_" .. tostring(math.random(1000, 9999))
local uid = 0
local function newWidget(classPath, outer, base)
    uid = uid + 1
    local name = string.format("%s%s_%s_%d", NAME_PREFIX, base, buildId, uid)
    local obj = StaticConstructObject(class(classPath), outer, FName(name))
    if not valid(obj) then error("could not create " .. classPath) end
    return obj
end

-- FSlateBrush.UVRegion is an FBox2D. Its bIsValid is a uint8 in this engine: writing `true` is
-- silently stored as 0 and the whole region is then ignored, so write 1 and check by reading back.
local function uvIsValid(img)
    local v = img.Brush.UVRegion.bIsValid
    return v == 1 or v == true
end

local function setUV(img, u0, v0, u1, v1)
    pcall(function()
        img.Brush.UVRegion = { Min = { X = u0, Y = v0 }, Max = { X = u1, Y = v1 }, bIsValid = 1 }
    end)
    local r = img.Brush.UVRegion
    if r.Min.X ~= u0 or r.Max.X ~= u1 or r.Min.Y ~= v0 or r.Max.Y ~= v1 then
        r.Min.X, r.Min.Y, r.Max.X, r.Max.Y = u0, v0, u1, v1
    end
    if not uvIsValid(img) then
        pcall(function() img.Brush.UVRegion.bIsValid = 1 end)
        if not uvIsValid(img) then pcall(function() img.Brush.UVRegion.bIsValid = true end) end
    end
end

-------------------------------------------------------------------------------------------------
-- Geometry
-------------------------------------------------------------------------------------------------

local cos, sin, atan, rad, deg, abs = math.cos, math.sin, math.atan, math.rad, math.deg, math.abs

local R = math.max(1, cfg.Radius or 33)
local T = math.max(1, cfg.BarThickness or 7)
local F = math.max(0, cfg.FrameThickness or 3)
local SPAN = rad(math.min(359, math.max(10, cfg.ArcDegrees or 180)))
local N = math.max(4, math.floor(cfg.Segments or 48))
local CENTER = rad(cfg.ArcCenterAngle or 90)
local SWEEP = (cfg.Reverse and 1 or -1) * SPAN
local A0 = CENTER - SWEEP / 2
local OX, OY = cfg.OffsetX or 0, cfg.OffsetY or 0
local OPACITY = math.min(1, math.max(0, cfg.Opacity or 0.8))
local SG = SWEEP > 0 and 1 or -1

local SEG_LEN = R * SPAN / N                                      -- slice length on the bar's centre line
local FILL_TEX_PER_SEG = (POWER.fillRight - POWER.fillLeft) / N   -- texels per fill slice

-- Point on the arc, outward normal and tangent (direction of filling) at fraction u.
local function frame(u, r)
    local th = A0 + u * SWEEP
    local c, s = cos(th), sin(th)
    return OX + r * c, OY + r * s, c, s, -SG * s, SG * c
end

-- Put an image on the canvas: centre (cx, cy), size w x h, local X axis along (ex, ey).
-- The texture's "down" (growing V) is pointed to (dyx, dyy), flipping the image if needed.
local function place(canvas, img, cx, cy, w, h, ex, ey, dyx, dyy)
    local slot = canvas:AddChildToCanvas(img)
    slot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    slot:SetAlignment({ X = 0.5, Y = 0.5 })
    slot:SetPosition({ X = cx, Y = cy })
    slot:SetSize({ X = w, Y = h })
    if ((-ey) * dyx + ex * dyy) < 0 then img:SetRenderScale({ X = 1, Y = -1 }) end
    img:SetRenderTransformAngle(deg(atan(ey, ex)))
    return slot
end

local function newImage(tree, base, resource, isMaterial)
    local img = newWidget("/Script/UMG.Image", tree, base)
    if isMaterial then img:SetBrushFromMaterial(resource) else img:SetBrushFromTexture(resource, false) end
    img:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    return img
end

-- A band of N slices along the arc at radius rc, thickness h, showing texture columns
-- [texL, texR] and rows [rowTop, rowBottom). vTowardOutside: texture "down" points away from
-- the crosshair.
local function buildBand(canvas, tree, base, res, isMaterial, texW, texH, texL, texR, rowTop, rowBottom,
                         rc, h, vTowardOutside, out)
    local segLen = rc * SPAN / N
    local dTex = (texR - texL) / N
    local ovTex = OVERLAP * dTex / segLen
    for i = 0, N - 1 do
        local t0 = texL + i * dTex - ovTex
        local t1 = texL + (i + 1) * dTex + ovTex
        local x, y, nx, ny, tx, ty = frame((i + 0.5) / N, rc)
        local img = newImage(tree, base, res, isMaterial)
        setUV(img, t0 / texW, rowTop / texH, t1 / texW, rowBottom / texH)
        local dyx, dyy = nx, ny
        if not vTowardOutside then dyx, dyy = -nx, -ny end
        place(canvas, img, x, y, segLen + 2 * OVERLAP, h, tx, ty, dyx, dyy)
        if out then out[#out + 1] = img end
    end
end

-- Frame texture choice: HP bar rims, or the power bar bevel as a fallback.
local function frameSpec(powerTex)
    local lifeTex = StaticFindObject(PATH_LIFE_TEX)
    if valid(lifeTex) then
        return {
            tex = lifeTex, texW = LIFE.texW, texH = LIFE.texH, left = LIFE.left, right = LIFE.right,
            -- inner band: top rim, rows go from the outer light edge toward the bar = outward
            inner = { top = LIFE.innerTop, bottom = LIFE.innerBottom, vTowardOutside = true },
            -- outer band: bottom bevel, rows go from the bar outward = outward
            outer = { top = LIFE.outerTop, bottom = LIFE.outerBottom, vTowardOutside = true },
            -- end caps: top rim, rows go toward the bar
            cap = { top = LIFE.innerTop, bottom = LIFE.innerBottom, vTowardBar = true },
        }
    end
    info("HP bar texture not found, using the power bar bevel for the frame")
    return {
        tex = powerTex, texW = POWER.texW, texH = POWER.texH, left = POWER.rimLeft, right = POWER.rimRight,
        inner = { top = POWER.rimTop, bottom = POWER.rimBottom, vTowardOutside = false },
        outer = { top = POWER.rimTop, bottom = POWER.rimBottom, vTowardOutside = true },
        cap = { top = POWER.rimTop, bottom = POWER.rimBottom, vTowardBar = false },
    }
end

-------------------------------------------------------------------------------------------------
-- Building the arc
-------------------------------------------------------------------------------------------------

local function removeOldArcs(root)
    local n = root:GetChildrenCount()
    for i = n - 1, 0, -1 do
        local child = root:GetChildAt(i)
        if valid(child) and objName(child):sub(1, #NAME_PREFIX) == NAME_PREFIX then
            child:RemoveFromParent()
        end
    end
end

-- A fill layer: our own instance of the bar material (with `pinned` parameters fixed), N slices
-- over the bar and one extra slice for the partly filled leading edge. All start hidden.
local function buildLayer(canvas, tree, fillMat, name, pinned)
    -- a hidden image owns the instance and stays in the tree, so nothing is garbage-collected
    local maker = newImage(tree, name .. "MidOwner", fillMat, true)
    canvas:AddChildToCanvas(maker)
    maker:SetVisibility(VIS_COLLAPSED)
    local mid = maker:GetDynamicMaterial()
    if not isDynamicMaterial(mid) then error("could not create a material instance for " .. name) end
    for p, v in pairs(pinned) do mid:SetScalarParameterValue(fname(p), v) end

    local segs = {}
    buildBand(canvas, tree, name, mid, true, POWER.texW, POWER.texH, POWER.fillLeft, POWER.fillRight,
        POWER.rowTop, POWER.rowBottom, R, T, true, segs)
    local shown = {}
    for i, img in ipairs(segs) do
        img:SetVisibility(VIS_COLLAPSED)
        shown[i] = false
    end
    local edge = newImage(tree, name .. "Edge", mid, true)
    local x, y, nx, ny, tx, ty = frame(0, R)
    local edgeSlot = place(canvas, edge, x, y, 1, T, tx, ty, nx, ny)
    edge:SetVisibility(VIS_COLLAPSED)

    return {
        mid = mid, maker = maker, pinned = pinned, params = {},
        segs = segs, shown = shown, edge = edge, edgeSlot = edgeSlot, edgeShown = false, last = nil,
    }
end

local function build(sc)
    local fillSrc = findWidget(sc, "PowerMeterFill")
    local bgSrc = findWidget(sc, "PowerMeterBG")
    if not (fillSrc and bgSrc) then error("PowerMeterFill / PowerMeterBG not found in StatusCluster") end

    local hud = findOuterOfClass(sc, HUD_CLASS) or FindFirstOf(HUD_CLASS)
    if not valid(hud) then error(HUD_CLASS .. " not found") end
    local tree = hud.WidgetTree
    local root = tree.RootWidget
    if not (valid(root) and root:IsA(class("/Script/UMG.CanvasPanel"))) then
        error("HUD root is not a CanvasPanel")
    end

    local powerTex = bgSrc.Brush.ResourceObject
    if not valid(powerTex) then powerTex = StaticFindObject(PATH_POWER_TEX) end
    -- the parent material of the game's fill (the game's brush holds either it or its instance)
    local fillMat = fillSrc.Brush.ResourceObject
    if isDynamicMaterial(fillMat) then fillMat = fillMat.Parent end
    if not valid(fillMat) then fillMat = StaticFindObject(PATH_FILL_MAT) end
    if not (valid(powerTex) and valid(fillMat)) then error("power bar brushes are not ready") end

    if valid(state.canvas) then state.canvas:RemoveFromParent() end
    removeOldArcs(root)

    -- The arc is drawn inside a RetainerBox: it is first rendered as a whole into a texture and
    -- that texture is drawn with the configured opacity. (Opacity set on a plain panel applies to
    -- every slice separately, so the overlaps between slices would show as darker lines and the
    -- background would show through the fill.) The box only covers the arc, centred on screen.
    local half = math.ceil(R + T / 2 + F + 4 + math.max(abs(OX), abs(OY)))
    local retainer = newWidget("/Script/UMG.RetainerBox", tree, "Retainer")
    retainer:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    local rslot = root:AddChildToCanvas(retainer)
    rslot:SetAnchors({ Minimum = { X = 0.5, Y = 0.5 }, Maximum = { X = 0.5, Y = 0.5 } })
    rslot:SetAlignment({ X = 0.5, Y = 0.5 })
    rslot:SetPosition({ X = 0, Y = 0 })
    rslot:SetSize({ X = 2 * half, Y = 2 * half })
    rslot:SetZOrder(50)

    local canvas = newWidget("/Script/UMG.CanvasPanel", tree, "Canvas")
    canvas:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    retainer:AddChild(canvas)

    -- 1. Dark stone background.
    local bodySegs = {}
    buildBand(canvas, tree, "Body", powerTex, false, POWER.texW, POWER.texH, POWER.bodyLeft, POWER.bodyRight,
        POWER.rowTop, POWER.rowBottom, R, T, true, bodySegs)

    -- 2. Fill (stamina, yellow) and on top of it the attack charge (blue, ChargeColor).
    -- Each layer is our own instance of the game's material with its own value pinned so that the
    -- material paints the whole strip; how much of it is shown is decided by geometry.
    local fillLayer = buildLayer(canvas, tree, fillMat, "Fill", { Fill = 1.0, ChargeFill = -1.0 })
    local chargeLayer = buildLayer(canvas, tree, fillMat, "Charge", { Fill = 1.0, ChargeFill = 2.0 })
    local fillSegs = fillLayer.segs

    -- 3. Frame.
    if F > 0 then
        local fs = frameSpec(powerTex)
        local function rimTexRange(rc, rows)
            -- keep texels roughly square, but never past the usable part of the texture
            local want = rc * SPAN * rows / F
            local avail = fs.right - fs.left
            local len = math.min(avail, want)
            local l = fs.left + (avail - len) / 2
            return l, l + len
        end
        local rIn = R - T / 2 - F / 2
        local l, r = rimTexRange(rIn, fs.inner.bottom - fs.inner.top)
        buildBand(canvas, tree, "RimIn", fs.tex, false, fs.texW, fs.texH, l, r, fs.inner.top, fs.inner.bottom,
            rIn, F, fs.inner.vTowardOutside)
        local rOut = R + T / 2 + F / 2
        l, r = rimTexRange(rOut, fs.outer.bottom - fs.outer.top)
        buildBand(canvas, tree, "RimOut", fs.tex, false, fs.texW, fs.texH, l, r, fs.outer.top, fs.outer.bottom,
            rOut, F, fs.outer.vTowardOutside)

        -- End caps: a short piece of the rim across the bar, closing each end.
        local capRows = fs.cap.bottom - fs.cap.top
        local capLen = T + 2 * F
        local capTex = capLen * capRows / F
        local cl = fs.left + (fs.right - fs.left) * 0.4
        for _, u in ipairs({ 0, 1 }) do
            local ex, ey, enx, eny, etx, ety = frame(u, R)
            local away = (u == 0) and -1 or 1             -- direction (along the tangent) away from the bar
            local cx = ex + etx * away * (F - OVERLAP) / 2
            local cy = ey + ety * away * (F - OVERLAP) / 2
            local dyx, dyy = -etx * away, -ety * away     -- toward the bar
            if not fs.cap.vTowardBar then dyx, dyy = -dyx, -dyy end
            local img = newImage(tree, "Cap", fs.tex, false)
            setUV(img, cl / fs.texW, fs.cap.top / fs.texH, (cl + capTex) / fs.texW, fs.cap.bottom / fs.texH)
            place(canvas, img, cx, cy, capLen, F + OVERLAP, enx, eny, dyx, dyy)
        end
    end

    -- Read one UV region back once, to make sure the brush edit really landed.
    local probe = fillSegs[1].Brush.UVRegion
    info(string.format("built: %d slices, radius %.1f, bar %.1f, frame %.1f; UV check %.3f..%.3f valid=%s",
        N, R, T, F, probe.Min.X, probe.Max.X, tostring(probe.bIsValid)))

    state.sc, state.scAddr, state.hud = sc, sc:GetAddress(), hud
    state.canvas, state.fillSrc, state.bgSrc = retainer, fillSrc, bgSrc -- top widget of the arc
    state.layers = { fillLayer, chargeLayer }
    state.fillLayer, state.chargeLayer, state.bodySegs = fillLayer, chargeLayer, bodySegs
    state.fillTintSegs = {}
    for _, layer in ipairs(state.layers) do
        state.fillTintSegs[#state.fillTintSegs + 1] = layer.edge
        for _, img in ipairs(layer.segs) do state.fillTintSegs[#state.fillTintSegs + 1] = img end
    end
    state.debugKey, state.debugTick = nil, 0
    state.lastVisible, state.lastOpacity = nil, nil
    state.colorKeys = {}
end

-------------------------------------------------------------------------------------------------
-- Per-frame sync
-------------------------------------------------------------------------------------------------

-- Visibility and accumulated opacity of a widget and everything above it.
local function chainState(widget)
    local opacity = 1.0
    local w = widget
    for _ = 1, 48 do
        if not valid(w) then break end
        local v = w:GetVisibility()
        if v == VIS_COLLAPSED or v == VIS_HIDDEN then return false, 0 end
        opacity = opacity * w:GetRenderOpacity()
        local p = w:GetParent()
        if not valid(p) then
            -- top of a UserWidget's tree: continue with the UserWidget that owns it
            local t = w:GetOuter()
            p = valid(t) and t:GetOuter() or nil
            if not (valid(p) and p:IsA(class("/Script/UMG.UserWidget"))) then p = nil end
        end
        w = p
    end
    return true, opacity
end

-- Copy the game's material parameters to our layers (except each layer's pinned ones) and return
-- the game's values that the geometry needs.
local function syncMaterial()
    local gm = state.fillSrc.Brush.ResourceObject
    if not isDynamicMaterial(gm) then -- the game has not touched the bar yet: material defaults
        return { Fill = 1.0, ChargeFill = 0.0, ChargeActive = 0.0 }
    end
    local values = {}
    for _, p in ipairs(SCALAR_PARAMS) do values[p] = gm:K2_GetScalarParameterValue(fname(p)) end
    values.Fill = gm:K2_GetScalarParameterValue(fname("Fill"))
    local colors = {}
    for _, p in ipairs(VECTOR_PARAMS) do
        local c = gm:K2_GetVectorParameterValue(fname(p))
        colors[p] = { R = c.R, G = c.G, B = c.B, A = c.A }
        colors[p].key = string.format("%.4f %.4f %.4f %.4f", c.R, c.G, c.B, c.A)
    end
    for _, layer in ipairs(state.layers) do
        local cache = layer.params
        for _, p in ipairs(SCALAR_PARAMS) do
            local v = values[p]
            if layer.pinned[p] == nil and cache[p] ~= v then
                layer.mid:SetScalarParameterValue(fname(p), v)
                cache[p] = v
            end
        end
        for _, p in ipairs(VECTOR_PARAMS) do
            local c = colors[p]
            if cache[p] ~= c.key then
                layer.mid:SetVectorParameterValue(fname(p), { R = c.R, G = c.G, B = c.B, A = c.A })
                cache[p] = c.key
            end
        end
    end
    return values
end

-- With Debug = true in config: log the game's values while they change (at most twice a second).
local function debugValues(v)
    if not cfg.Debug or state.tick - state.debugTick < 30 then return end
    local key = string.format("Fill=%.2f ChargeFill=%.2f ChargeActive=%.2f Active=%.2f",
        v.Fill or -1, v.ChargeFill or -1, v.ChargeActive or -1, v.Active or -1)
    if key ~= state.debugKey then
        state.debugKey, state.debugTick = key, state.tick
        info(key)
    end
end

local function setShown(img, shown)
    img:SetVisibility(shown and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED)
end

-- Show a layer's slices up to fraction f and cut the leading one exactly at f.
local function drawLayer(layer, f)
    f = math.min(1, math.max(0, f or 0))
    if layer.last and abs(f - layer.last) < 0.0002 then return end
    layer.last = f

    local x = f * N
    local k = math.min(N, math.floor(x + 1e-6))   -- whole slices
    local part = (x - k) * SEG_LEN                -- length of the partial slice
    for i = 1, N do
        local shown = i <= k
        if layer.shown[i] ~= shown then
            setShown(layer.segs[i], shown)
            layer.shown[i] = shown
        end
    end

    local edgeShown = k < N and part > 0.25
    if edgeShown then
        -- from the slice start (minus the usual overlap behind it) to exactly f
        local len = part + OVERLAP
        local u = (k + (part - OVERLAP) / 2 / SEG_LEN) / N
        local cx, cy, _, _, tx, ty = frame(u, R)
        layer.edgeSlot:SetPosition({ X = cx, Y = cy })
        layer.edgeSlot:SetSize({ X = len, Y = T })
        layer.edge:SetRenderTransformAngle(deg(atan(ty, tx)))
        local t0 = POWER.fillLeft + k * FILL_TEX_PER_SEG - OVERLAP * FILL_TEX_PER_SEG / SEG_LEN
        local t1 = POWER.fillLeft + (k * SEG_LEN + part) * FILL_TEX_PER_SEG / SEG_LEN
        setUV(layer.edge, t0 / POWER.texW, POWER.rowTop / POWER.texH, t1 / POWER.texW, POWER.rowBottom / POWER.texH)
    end
    if edgeShown ~= layer.edgeShown then
        setShown(layer.edge, edgeShown)
        layer.edgeShown = edgeShown
    end
end

local function mirrorColors(key, src, segs)
    local c = src.ColorAndOpacity
    local tint = src.Brush.TintColor
    local s = tint.SpecifiedColor
    local k = string.format("%.3f %.3f %.3f %.3f|%.3f %.3f %.3f %.3f|%d",
        c.R, c.G, c.B, c.A, s.R, s.G, s.B, s.A, tint.ColorUseRule)
    if state.colorKeys[key] == k then return end
    state.colorKeys[key] = k
    local color = { R = c.R, G = c.G, B = c.B, A = c.A }
    local slate = { SpecifiedColor = { R = s.R, G = s.G, B = s.B, A = s.A }, ColorUseRule = tint.ColorUseRule }
    for _, img in ipairs(segs) do
        img:SetColorAndOpacity(color)
        img:SetBrushTintColor(slate)
    end
end

local function hudInViewport(hud)
    local ok, r = pcall(function() return hud:IsInViewport() end)
    return not ok or r
end

local function onTick(sc)
    if not valid(sc) then return end
    state.tick = state.tick + 1

    local scAddr = sc:GetAddress()
    if scAddr ~= state.scAddr or not valid(state.canvas) then
        -- Another StatusCluster ticking while ours is alive and on screen: leave ours alone.
        if scAddr ~= state.scAddr and valid(state.sc) and valid(state.canvas) and hudInViewport(state.hud) then
            return
        end
        if state.tick < state.nextBuildTry then return end
        local ok, err = pcall(build, sc)
        if not ok then
            state.nextBuildTry = state.tick + 120
            reportError("build", err)
            return
        end
    end

    local visible, opacity = chainState(state.fillSrc)
    visible = visible and state.enabled
    if visible ~= state.lastVisible then
        state.canvas:SetVisibility(visible and VIS_HIT_TEST_INVISIBLE or VIS_COLLAPSED)
        state.lastVisible = visible
    end
    if not visible then return end

    opacity = opacity * OPACITY
    if state.lastOpacity == nil or abs(opacity - state.lastOpacity) > 0.004 then
        state.canvas:SetRenderOpacity(opacity)
        state.lastOpacity = opacity
    end

    local v = syncMaterial()
    debugValues(v)
    drawLayer(state.fillLayer, v.Fill)
    -- The charge layer copies ChargeActive, so while the game does not show the charge it paints
    -- the same yellow as the fill layer under it. It never goes past the stamina fill.
    drawLayer(state.chargeLayer, math.min(v.ChargeFill or 0, v.Fill or 0))

    -- Tints of the original images (normally plain white; copied in case the game flashes them).
    if not state.colorsBroken then
        local ok, err = pcall(function()
            mirrorColors("fill", state.fillSrc, state.fillTintSegs)
            mirrorColors("body", state.bgSrc, state.bodySegs)
        end)
        if not ok then
            state.colorsBroken = true
            reportError("colors (tint mirroring disabled)", err)
        end
    end
end

-------------------------------------------------------------------------------------------------
-- Startup: hook StatusCluster's Tick once its blueprint is loaded.
-------------------------------------------------------------------------------------------------

local hooked = false
local function tryHook()
    if hooked then return end
    if not valid(StaticFindObject(PATH_STATUS_TICK)) then return end
    local ok, err = pcall(RegisterHook, PATH_STATUS_TICK, function(self)
        local ok2, e = pcall(onTick, self:get())
        if not ok2 then reportError("tick", e) end
    end)
    if ok then
        hooked = true
        info("hooked StatusCluster tick")
    else
        reportError("RegisterHook", err)
    end
end

LoopAsync(1000, function()
    if hooked then return true end
    ExecuteInGameThread(tryHook)
    return false
end)

if cfg.ToggleKey and Key and Key[cfg.ToggleKey] then
    RegisterKeyBind(Key[cfg.ToggleKey], function()
        state.enabled = not state.enabled
        info(state.enabled and "shown" or "hidden")
    end)
end

info("loaded " .. VERSION)
