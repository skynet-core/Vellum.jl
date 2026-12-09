# ---------- drawing context ----------
# Transforms are post-multiplied. Clips capture the transform at clip time.
# Fill and stroke styles are converted at draw time. Restoring an empty
# state stack raises ArgumentError.

"""
    SomePaint

Accepted fill and stroke style values. A context resolves strings and color
values to Paint when drawing.
"""
const SomePaint = Union{Paint, ColorRGB, ColorRGBA, ColorRGBX, String}

"""
    ContextState

Saved drawing state. The mask and dash vector are copies, and the layer is
retained by reference. Text settings, including the baseline, are restored with
the state.
"""
struct ContextState
    fillStyle::SomePaint
    strokeStyle::SomePaint
    globalAlpha::Float32
    lineWidth::Float32
    miterLimit::Float32
    lineCap::LineCap
    lineJoin::LineJoin
    mat::Mat3
    mask::Union{Image,Nothing}
    layer::Union{Image,Nothing}
    font::String
    fontSize::Float32
    textAlign::HorizontalAlignment
    textBaseline::BaselineAlignment
    lineDash::Vector{Float32}
end

"""
    Context

Immediate drawing state over a caller-owned image. Paint, transforms, clips and
text settings initialize to the defaults used by `Context(image)`.
"""
mutable struct Context
    image::Image
    fillStyle::SomePaint
    strokeStyle::SomePaint
    globalAlpha::Float32
    lineWidth::Float32
    miterLimit::Float32
    lineCap::LineCap
    lineJoin::LineJoin
    font::String
    fontSize::Float32
    textAlign::HorizontalAlignment
    textBaseline::BaselineAlignment
    lineDash::Vector{Float32}
    path::Path
    mat::Mat3
    mask::Union{Image,Nothing}
    layer::Union{Image,Nothing}
    stateStack::Vector{ContextState}
    typefaces::Dict{String,Typeface} # ctx.font -> loaded typeface cache
end

"""
    Context(image::Image)

Borrow `image` as the immediate drawing target and initialize its painter
state.
"""
function Context(image::Image)
    return Context(
        image,
        Paint(rgba(0x00, 0x00, 0x00, 0xff)),
        Paint(rgba(0x00, 0x00, 0x00, 0xff)),
        Float32(1),
        Float32(1),
        Float32(10),
        ButtCap,
        MiterJoin,
        "",
        Float32(12),
        LeftAlign,
        AlphabeticBaseline,
        Vector{Float32}(),
        newPath(),
        mat3(),
        nothing,
        nothing,
        Vector{ContextState}(),
        Dict{String,Typeface}())
end

"""
    Context(width::Int, height::Int)

Allocate a new image with the given width and height in pixels and return its
drawing context.
"""
Context(width::Int, height::Int) = Context(newImage(width, height))

# ---------- state ----------

"""
    _ctxState(ctx::Context)

Capture the current state, retaining its layer and copying its clip mask.
"""
function _ctxState(ctx::Context)
    return ContextState(
        ctx.fillStyle, ctx.strokeStyle, ctx.globalAlpha,
        ctx.lineWidth, ctx.miterLimit, ctx.lineCap, ctx.lineJoin,
        ctx.mat,
        ctx.mask === nothing ? nothing : copy(ctx.mask),
        ctx.layer,
        ctx.font, ctx.fontSize, ctx.textAlign, ctx.textBaseline, copy(ctx.lineDash))
end

"""
    save(ctx::Context)

Save the drawing state, then copy active paints so later edits stay local. The
saved state has its own copy of the clip mask.
"""
function save(ctx::Context)
    push!(ctx.stateStack, _ctxState(ctx))
    if ctx.fillStyle isa Paint
        ctx.fillStyle = copy(ctx.fillStyle)
    end
    if ctx.strokeStyle isa Paint
        ctx.strokeStyle = copy(ctx.strokeStyle)
    end
    return nothing
end

"""
    saveLayer(ctx::Context)

Save the current state and start a fresh full-size layer. `restore` composites
the layer back onto the previous target.
"""
function saveLayer(ctx::Context)
    layer = newImage(ctx.image.width, ctx.image.height)
    push!(ctx.stateStack, _ctxState(ctx))
    ctx.layer = layer
    return nothing
end

"""
    restore(ctx::Context)

Restore the most recent drawing state and leave the current path in place.
Apply the saved mask to any completed layer before compositing it. An empty
stack raises `ArgumentError`.
"""
function restore(ctx::Context)
    isempty(ctx.stateStack) &&
        throw(ArgumentError("restore() with no saved state"))
    poppedLayer = ctx.layer
    poppedMask = ctx.mask
    state = pop!(ctx.stateStack)
    ctx.fillStyle = state.fillStyle
    ctx.strokeStyle = state.strokeStyle
    ctx.globalAlpha = state.globalAlpha
    ctx.lineWidth = state.lineWidth
    ctx.miterLimit = state.miterLimit
    ctx.lineCap = state.lineCap
    ctx.lineJoin = state.lineJoin
    ctx.font = state.font
    ctx.fontSize = state.fontSize
    ctx.textAlign = state.textAlign
    ctx.textBaseline = state.textBaseline
    ctx.lineDash = state.lineDash
    ctx.mat = state.mat
    ctx.mask = state.mask
    ctx.layer = state.layer
    if poppedLayer !== nothing && poppedLayer !== state.layer
        if poppedMask !== nothing
            draw(poppedLayer, poppedMask; blendMode = MaskBlend)
        end
        if ctx.layer !== nothing
            draw(ctx.layer, poppedLayer)
        else
            draw(ctx.image, poppedLayer)
        end
    end
    return nothing
end


"""
    getTransform(ctx::Context)

Current transform matrix.
"""
getTransform(ctx::Context) = ctx.mat

"""
    setTransform(ctx::Context, m::Mat3)

Override the transform.
"""
function setTransform(ctx::Context, m::Mat3)
    ctx.mat = m
    return nothing
end

"""
    resetTransform(ctx::Context)

Reset to the identity.
"""
function resetTransform(ctx::Context)
    ctx.mat = mat3()
    return nothing
end


"""
    _ctxPathShapes(ctx::Context, path::Path)

Flatten the path for the current transform’s pixel scale and return its
contours in canvas coordinates for hit testing.
"""
function _ctxPathShapes(ctx::Context, path::Path)
    shapes = commandsToShapes(path, true, pixelScale(ctx.mat))
    if ctx.mat != mat3()
        for s in shapes
            for k in eachindex(s)
                s[k] = ctx.mat * s[k]
            end
        end
    end
    return shapes
end

"""
    isPointInPath(ctx::Context, path::Path, pos::Vec2, windingRule = NonZero)

Test the supplied canvas position against the supplied path after the context
transform, using the specified winding rule.
"""
function isPointInPath(ctx::Context, path::Path, pos::Vec2,
    windingRule = NonZero)
    return overlaps(_ctxPathShapes(ctx, path), pos, windingRule)
end

"""
    isPointInPath(ctx::Context, path::Path, x::Float32, y::Float32, windingRule = NonZero)

Test the supplied canvas position against the supplied path after the context
transform, using the specified winding rule.
"""
isPointInPath(ctx::Context, path::Path, x::Float32, y::Float32,
    windingRule = NonZero) =
    isPointInPath(ctx, path, Vec2(x, y), windingRule)
"""
    isPointInPath(ctx::Context, path::Path, x::Real, y::Real, windingRule = NonZero)

Test the supplied canvas position against the supplied path after the context
transform, using the specified winding rule.
"""
isPointInPath(ctx::Context, path::Path, x::Real, y::Real, windingRule = NonZero) = # T014
    isPointInPath(ctx, path, Vec2(Float32(x), Float32(y)), windingRule)

"""
    isPointInPath(ctx::Context, pos::Vec2, windingRule = NonZero)

Test the supplied canvas position against the current path after the context
transform, using the specified winding rule.
"""
isPointInPath(ctx::Context, pos::Vec2, windingRule = NonZero) =
    isPointInPath(ctx, ctx.path, pos, windingRule)

"""
    isPointInPath(ctx::Context, x::Float32, y::Float32, windingRule = NonZero)

Test the supplied canvas position against the current path after the context
transform, using the specified winding rule.
"""
isPointInPath(ctx::Context, x::Float32, y::Float32, windingRule = NonZero) =
    isPointInPath(ctx, ctx.path, Vec2(x, y), windingRule)
"""
    isPointInPath(ctx::Context, x::Real, y::Real, windingRule = NonZero)

Test the supplied canvas position against the current path after the context
transform, using the specified winding rule.
"""
isPointInPath(ctx::Context, x::Real, y::Real, windingRule = NonZero) = # T014
    isPointInPath(ctx, ctx.path, Vec2(Float32(x), Float32(y)), windingRule)

"""
    transform(ctx::Context, m::Mat3)

Post-multiply the current drawing transform by the supplied affine matrix.
"""
function transform(ctx::Context, m::Mat3)
    ctx.mat = ctx.mat * m
    return nothing
end

"""
    translate(ctx::Context, v::Vec2)

Post-multiply the current drawing transform by a translation in canvas units.
"""
function translate(ctx::Context, v::Vec2)
    ctx.mat = ctx.mat * translate(v)
    return nothing
end

"""
    translate(ctx::Context, x::Float32, y::Float32)

Post-multiply the current drawing transform by a translation in canvas units.
"""
translate(ctx::Context, x::Float32, y::Float32) =
    translate(ctx, Vec2(x, y))
"""
    translate(ctx::Context, x::Real, y::Real)

Post-multiply the current drawing transform by a translation in canvas units.
"""
translate(ctx::Context, x::Real, y::Real) = translate(ctx, Vec2(x, y)) # T014

"""
    scale(ctx::Context, v::Vec2)

Post-multiply the current drawing transform by the supplied axis scale factors.
"""
function scale(ctx::Context, v::Vec2)
    ctx.mat = ctx.mat * scale(v)
    return nothing
end

"""
    scale(ctx::Context, x::Float32, y::Float32)

Post-multiply the current drawing transform by the supplied axis scale factors.
"""
scale(ctx::Context, x::Float32, y::Float32) =
    scale(ctx, Vec2(x, y))
"""
    scale(ctx::Context, x::Real, y::Real)

Post-multiply the current drawing transform by the supplied axis scale factors.
"""
scale(ctx::Context, x::Real, y::Real) = scale(ctx, Vec2(x, y)) # T014

"""
    rotate(ctx::Context, angle::Float32)

Post-multiply the current drawing transform by a rotation by `angle` radians.
"""
function rotate(ctx::Context, angle::Float32)
    ctx.mat = ctx.mat * rotate(angle)
    return nothing
end
"""
    rotate(ctx::Context, angle::Real)

Post-multiply the current drawing transform by a rotation by `angle` radians.
"""
rotate(ctx::Context, angle::Real) = rotate(ctx, Float32(angle))

# ---------- path command wrappers ----------

"""
    beginPath(ctx::Context)

Replace the current path with an empty one.
"""
function beginPath(ctx::Context)
    ctx.path = newPath()
    return nothing
end

"""
    moveTo(ctx::Context, v::Vec2)

Start a new subpath at the supplied point in canvas units.
"""
function moveTo(ctx::Context, v::Vec2)
    moveTo(ctx.path, v)
    return nothing
end

"""
    moveTo(ctx::Context, x::Float32, y::Float32)

Start a new subpath at the supplied point in canvas units.
"""
moveTo(ctx::Context, x::Float32, y::Float32) =
    moveTo(ctx, Vec2(x, y))
"""
    moveTo(ctx::Context, x::Real, y::Real)

Start a new subpath at the supplied point in canvas units.
"""
moveTo(ctx::Context, x::Real, y::Real) = moveTo(ctx, Vec2(x, y)) # T014

"""
    lineTo(ctx::Context, v::Vec2)

Append a straight segment from the current point to the supplied endpoint.
"""
function lineTo(ctx::Context, v::Vec2)
    lineTo(ctx.path, v)
    return nothing
end

"""
    lineTo(ctx::Context, x::Float32, y::Float32)

Append a straight segment from the current point to the supplied endpoint.
"""
lineTo(ctx::Context, x::Float32, y::Float32) =
    lineTo(ctx, Vec2(x, y))
"""
    lineTo(ctx::Context, x::Real, y::Real)

Append a straight segment from the current point to the supplied endpoint.
"""
lineTo(ctx::Context, x::Real, y::Real) = lineTo(ctx, Vec2(x, y)) # T014

"""
    bezierCurveTo(ctx::Context, c1::Vec2, c2::Vec2, to::Vec2)

Append a cubic Bézier segment with two controls and an endpoint in canvas
units.
"""
function bezierCurveTo(ctx::Context, c1::Vec2, c2::Vec2, to::Vec2)
    bezierCurveTo(ctx.path, c1, c2, to)
    return nothing
end

"""
    bezierCurveTo(ctx::Context, c1x::Float32, c1y::Float32, c2x::Float32, c2y::Float32, x::Float32, y::Float32)

Append a cubic Bézier segment with two controls and an endpoint in canvas
units.
"""
function bezierCurveTo(
    ctx::Context, c1x::Float32, c1y::Float32, c2x::Float32, c2y::Float32,
    x::Float32, y::Float32
)
    return bezierCurveTo(ctx, Vec2(c1x, c1y), Vec2(c2x, c2y), Vec2(x, y))
end
"""
    bezierCurveTo(ctx::Context, c1x::Real, c1y::Real, c2x::Real, c2y::Real, x::Real, y::Real)

Append a cubic Bézier segment with two controls and an endpoint in canvas
units.
"""
bezierCurveTo(ctx::Context, c1x::Real, c1y::Real, c2x::Real, c2y::Real,
    x::Real, y::Real) = # T014
    bezierCurveTo(ctx, Vec2(c1x, c1y), Vec2(c2x, c2y), Vec2(x, y))

"""
    quadraticCurveTo(ctx::Context, c::Vec2, to::Vec2)

Append a quadratic Bézier segment with one control and an endpoint in canvas
units.
"""
function quadraticCurveTo(ctx::Context, c::Vec2, to::Vec2)
    quadraticCurveTo(ctx.path, c, to)
    return nothing
end

"""
    quadraticCurveTo(ctx::Context, cpx::Float32, cpy::Float32, x::Float32, y::Float32)

Append a quadratic Bézier segment with one control and an endpoint in canvas
units.
"""
function quadraticCurveTo(
    ctx::Context, cpx::Float32, cpy::Float32, x::Float32, y::Float32
)
    return quadraticCurveTo(ctx, Vec2(cpx, cpy), Vec2(x, y))
end
"""
    quadraticCurveTo(ctx::Context, cpx::Real, cpy::Real, x::Real, y::Real)

Append a quadratic Bézier segment with one control and an endpoint in canvas
units.
"""
quadraticCurveTo(ctx::Context, cpx::Real, cpy::Real, x::Real, y::Real) = # T014
    quadraticCurveTo(ctx, Vec2(cpx, cpy), Vec2(x, y))

"""
    arc(ctx::Context, x::Float32, y::Float32, r::Float32, a0::Float32, a1::Float32; ccw::Bool = false)

Append a circular arc with center and radius in canvas units. Interpret the
angle endpoints in radians and `ccw` as the counterclockwise direction flag.
"""
function arc(
    ctx::Context, x::Float32, y::Float32, r::Float32, a0::Float32, a1::Float32;
    ccw::Bool = false
)
    arc(ctx.path, x, y, r, a0, a1; ccw = ccw)
    return nothing
end
"""
    arc(ctx::Context, x::Real, y::Real, r::Real, a0::Real, a1::Real; ccw::Bool = false)

Append a circular arc with center and radius in canvas units. Interpret the
angle endpoints in radians and `ccw` as the counterclockwise direction flag.
"""
arc(ctx::Context, x::Real, y::Real, r::Real, a0::Real, a1::Real; ccw::Bool = false) = # T014
    arc(ctx.path, x, y, r, a0, a1; ccw = ccw)

"""
    arc(ctx::Context, pos::Vec2, r::Float32, a::Vec2; ccw::Bool = false)

Append a circular arc with center and radius in canvas units. Interpret the
angle endpoints in radians and `ccw` as the counterclockwise direction flag.
"""
function arc(ctx::Context, pos::Vec2, r::Float32, a::Vec2; ccw::Bool = false)
    arc(ctx.path, pos, r, a; ccw = ccw)
    return nothing
end

"""
    arcTo(ctx::Context, x1::Float32, y1::Float32, x2::Float32, y2::Float32, radius::Float32)

Append lines and an arc tangent to the given corner segments. The radius is in
canvas units.
"""
function arcTo(
    ctx::Context, x1::Float32, y1::Float32, x2::Float32, y2::Float32,
    radius::Float32
)
    arcTo(ctx.path, x1, y1, x2, y2, radius)
    return nothing
end
"""
    arcTo(ctx::Context, x1::Real, y1::Real, x2::Real, y2::Real, radius::Real)

Append lines and an arc tangent to the given corner segments. The radius is in
canvas units.
"""
arcTo(ctx::Context, x1::Real, y1::Real, x2::Real, y2::Real, radius::Real) = # T014
    arcTo(ctx.path, x1, y1, x2, y2, radius)

"""
    arcTo(ctx::Context, a::Vec2, b::Vec2, r::Float32)

Append lines and an arc tangent to the given corner segments. The radius is in
canvas units.
"""
function arcTo(ctx::Context, a::Vec2, b::Vec2, r::Float32)
    arcTo(ctx.path, a, b, r)
    return nothing
end

"""
    closePath(ctx::Context)

Close the current subpath and move its cursor to its starting point.
"""
function closePath(ctx::Context)
    closePath(ctx.path)
    return nothing
end

"""
    rect(ctx::Context, r::Rect)

Append the rectangle as a closed subpath in canvas coordinates.
"""
function rect(ctx::Context, r::Rect)
    rect(ctx.path, r)
    return nothing
end

"""
    rect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)

Append the rectangle as a closed subpath in canvas coordinates.
"""
function rect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)
    rect(ctx.path, x, y, w, h)
    return nothing
end
"""
    rect(ctx::Context, x::Real, y::Real, w::Real, h::Real)

Append the rectangle as a closed subpath in canvas coordinates.
"""
function rect(ctx::Context, x::Real, y::Real, w::Real, h::Real)
    rect(ctx.path, x, y, w, h)
    return nothing
end

"""
    ellipse(ctx::Context, c::Vec2, rx::Float32, ry::Float32)

Append a closed ellipse with its center and horizontal and vertical radii in
canvas units.
"""
function ellipse(ctx::Context, c::Vec2, rx::Float32, ry::Float32)
    ellipse(ctx.path, c, rx, ry)
    return nothing
end

"""
    ellipse(ctx::Context, x::Float32, y::Float32, rx::Float32, ry::Float32)

Append a closed ellipse with its center and horizontal and vertical radii in
canvas units.
"""
function ellipse(ctx::Context, x::Float32, y::Float32, rx::Float32, ry::Float32)
    ellipse(ctx.path, x, y, rx, ry)
    return nothing
end
"""
    ellipse(ctx::Context, x::Real, y::Real, rx::Real, ry::Real)

Append a closed ellipse with its center and horizontal and vertical radii in
canvas units.
"""
function ellipse(ctx::Context, x::Real, y::Real, rx::Real, ry::Real)
    ellipse(ctx.path, x, y, rx, ry)
    return nothing
end

"""
    roundedRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32, nw::Float32, ne::Float32, se::Float32, sw::Float32)

Append a closed rectangle with northwest, northeast, southeast, and southwest
corner radii in canvas units.
"""
function roundedRect(
    ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32,
    nw::Float32, ne::Float32, se::Float32, sw::Float32
)
    roundedRect(ctx.path, x, y, w, h, nw, ne, se, sw)
    return nothing
end

"""
    roundedRect(ctx::Context, r::Rect, nw::Float32, ne::Float32, se::Float32, sw::Float32)

Append a closed rectangle with northwest, northeast, southeast, and southwest
corner radii in canvas units.
"""
function roundedRect(
    ctx::Context, r::Rect, nw::Float32, ne::Float32, se::Float32, sw::Float32
)
    roundedRect(ctx.path, r, nw, ne, se, sw)
    return nothing
end
"""
    roundedRect(ctx::Context, x::Real, y::Real, w::Real, h::Real, nw::Real, ne::Real, se::Real, sw::Real)

Append a closed rectangle with northwest, northeast, southeast, and southwest
corner radii in canvas units.
"""
function roundedRect(
    ctx::Context, x::Real, y::Real, w::Real, h::Real, nw::Real, ne::Real,
    se::Real, sw::Real
)
    roundedRect(ctx.path, x, y, w, h, nw, ne, se, sw)
    return nothing
end

"""
    circle(ctx::Context, cx::Float32, cy::Float32, r::Float32)

Append a closed circle using the specified center and radius in canvas units.
"""
function circle(ctx::Context, cx::Float32, cy::Float32, r::Float32)
    circle(ctx.path, cx, cy, r)
    return nothing
end
"""
    circle(ctx::Context, cx::Real, cy::Real, r::Real)

Append a closed circle using the specified center and radius in canvas units.
"""
function circle(ctx::Context, cx::Real, cy::Real, r::Real)
    circle(ctx.path, cx, cy, r)
    return nothing
end

"""
    circle(ctx::Context, c::Circle)

Append a closed circle using the specified center and radius in canvas units.
"""
function circle(ctx::Context, c::Circle)
    circle(ctx.path, c)
    return nothing
end

"""
    polygon(ctx::Context, x::Float32, y::Float32, size::Float32, sides::Int)

Append a closed regular polygon with the requested center, radius, and number
of sides.
"""
function polygon(ctx::Context, x::Float32, y::Float32, size::Float32, sides::Int)
    polygon(ctx.path, x, y, size, sides)
    return nothing
end
"""
    polygon(ctx::Context, x::Real, y::Real, size::Real, sides::Int)

Append a closed regular polygon with the requested center, radius, and number
of sides.
"""
function polygon(ctx::Context, x::Real, y::Real, size::Real, sides::Int)
    polygon(ctx.path, x, y, size, sides)
    return nothing
end

"""
    polygon(ctx::Context, pos::Vec2, size::Float32, sides::Int)

Append a closed regular polygon with the requested center, radius, and number
of sides.
"""
function polygon(ctx::Context, pos::Vec2, size::Float32, sides::Int)
    polygon(ctx.path, pos, size, sides)
    return nothing
end

# ---------- drawing ----------

# Discard an implicit drawing layer when painting or opacity adjustment fails.
"""
    _withDrawingLayer(draw!, ctx::Context, opacity=1f0)

Run the drawing callback in an isolated context layer, optionally apply
opacity, and composite on success. On failure discard the layer and restore the
saved state.
"""
function _withDrawingLayer(draw!, ctx::Context, opacity=1f0)
    saveLayer(ctx)
    try
        draw!(ctx.layer)
        opacity == 1f0 || applyOpacity(ctx.layer, opacity)
    catch
        ctx.layer = ctx.stateStack[end].layer
        restore(ctx)
        rethrow()
    end
    restore(ctx)
    return nothing
end

"""
    fill(ctx::Context, image::Image, path::Path, windingRule = NonZero)

Fill the path with the current fill style. When global alpha differs from one,
apply it through a temporary layer that is composited under the clip.
"""
function fill(ctx::Context, image::Image, path::Path, windingRule = NonZero)
    """
        paint!(target)

    Rasterize the fill onto the selected root image or temporary layer.
    """
    function paint!(target)
        fillPath(target, path, convert(Paint, ctx.fillStyle),
            transform = ctx.mat, windingRule = windingRule)
    end
    if ctx.globalAlpha == 1f0
        paint!(image)
    else
        _withDrawingLayer(paint!, ctx, ctx.globalAlpha)
    end
    return nothing
end

"""
    fill(ctx::Context, path::Path, windingRule = NonZero)

Fill `path` with the current fillStyle: a clip at the root goes through
saveLayer/draw into the layer/restore (where the clip applies); an active layer
draws into it; otherwise the root image. The style is converted at draw time,
so a hex string assigned to `ctx.fillStyle` works (except that it raises here,
not at assignment).
"""
function fill(ctx::Context, path::Path, windingRule = NonZero)
    if ctx.mask !== nothing && ctx.layer === nothing
        _withDrawingLayer(ctx) do layer
            fill(ctx, layer, path, windingRule)
        end
    elseif ctx.layer !== nothing
        fill(ctx, ctx.layer, path, windingRule)
    else
        fill(ctx, ctx.image, path, windingRule)
    end
    return nothing
end

"""
    fill(ctx::Context, windingRule = NonZero)

Fill the current path.
"""
function fill(ctx::Context, windingRule = NonZero)
    fill(ctx, ctx.path, windingRule)
    return nothing
end

"""
    stroke(ctx::Context, image::Image, path::Path)

Stroke the path with the current width, cap, join, miter limit, and dash
pattern. Apply global alpha through the same layer mechanism as fills.
"""
function stroke(ctx::Context, image::Image, path::Path)
    """
        paint!(target)

    Rasterize the stroke onto the selected root image or temporary layer.
    """
    function paint!(target)
        strokePath(target, path, convert(Paint, ctx.strokeStyle),
            transform = ctx.mat, strokeWidth = ctx.lineWidth,
            lineCap = ctx.lineCap, lineJoin = ctx.lineJoin,
            miterLimit = ctx.miterLimit, dashes = ctx.lineDash)
    end
    if ctx.globalAlpha == 1f0
        paint!(image)
    else
        _withDrawingLayer(paint!, ctx, ctx.globalAlpha)
    end
    return nothing
end

"""
    stroke(ctx::Context, path::Path)

Stroke `path`: mask/layer routing as `fill`.
"""
function stroke(ctx::Context, path::Path)
    if ctx.mask !== nothing && ctx.layer === nothing
        _withDrawingLayer(ctx) do layer
            stroke(ctx, layer, path)
        end
    elseif ctx.layer !== nothing
        stroke(ctx, ctx.layer, path)
    else
        stroke(ctx, ctx.image, path)
    end
    return nothing
end

"""
    stroke(ctx::Context)

Stroke the current path.
"""
function stroke(ctx::Context)
    return stroke(ctx, ctx.path)
end

"""
    clip(ctx::Context, path::Path, windingRule = NonZero)

Turn `path` into the current clipping region: the first clip allocates
`ctx.mask` and fills the path with an opaque white solid under OverwriteBlend;
every later clip fills under MaskBlend, which the rasterizer's clears-uncovered
pass intersects with the previous region. The fill captures the current
transform; later matrix changes leave the mask fixed.
"""
function clip(ctx::Context, path::Path, windingRule = NonZero)
    if ctx.mask === nothing
        ctx.mask = newImage(ctx.image.width, ctx.image.height)
        paint = Paint(rgba(0xff, 0xff, 0xff, 0xff); blendMode = OverwriteBlend)
        fillPath(ctx.mask, path, paint, transform = ctx.mat, windingRule = windingRule)
    else
        paint = Paint(rgba(0xff, 0xff, 0xff, 0xff); blendMode = MaskBlend)
        fillPath(ctx.mask, path, paint, transform = ctx.mat, windingRule = windingRule)
    end
    return nothing
end

"""
    clip(ctx::Context, windingRule = NonZero)

Clip to the current path.
"""
function clip(ctx::Context, windingRule = NonZero)
    clip(ctx, ctx.path, windingRule)
    return nothing
end

"""
    clearRect(ctx::Context, r::Rect)

Erase the rectangle under the current transform and clip. Global alpha and
paint are ignored.
"""
function clearRect(ctx::Context, r::Rect)
    _clearRect!(something(ctx.layer,ctx.image),r,ctx.mat,ctx.mask)
end

"""
    _clearRect!(image::Image,r::Rect,transform::Mat3,mask)

Erase the transformed rectangle from the target image. Limit the erasure to the
clip mask when a mask is present.
"""
function _clearRect!(image::Image,r::Rect,transform::Mat3,mask)
    p = newPath()
    rect(p, r)
    if mask === nothing
        paint = Paint(rgba(0,0,0,0);blendMode=OverwriteBlend)
        fillPath(image,p,paint;transform)
    else
        erased = newImage(image.width,image.height)
        fillPath(erased,p,Paint(rgba(255,255,255,255));transform)
        draw(erased,mask;blendMode=MaskBlend)
        for offset in 1:4:length(image.data)
            keep = 255 - Int(erased.data[offset+3])
            for j in offset:offset+3
                image.data[j] = Int(image.data[j])*keep ÷ 255
            end
        end
    end
    return nothing
end

"""
    clearRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)

Erase the rectangle under the current transform and clip. Global alpha and
paint are ignored.
"""
function clearRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)
    clearRect(ctx, rect(x, y, w, h))
    return nothing
end
"""
    clearRect(ctx::Context, x::Real, y::Real, w::Real, h::Real)

Erase the rectangle under the current transform and clip. Global alpha and
paint are ignored.
"""
clearRect(ctx::Context, x::Real, y::Real, w::Real, h::Real) = # T014
    clearRect(ctx, rect(x, y, w, h))

"""
    fillRect(ctx::Context, r::Rect)

Fill the specified rectangle using the current fill state.
"""
function fillRect(ctx::Context, r::Rect)
    p = newPath()
    rect(p, r)
    fill(ctx, p)
    return nothing
end

"""
    fillRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)

Fill the specified rectangle using the current fill state.
"""
function fillRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)
    fillRect(ctx, rect(x, y, w, h))
    return nothing
end
"""
    fillRect(ctx::Context, x::Real, y::Real, w::Real, h::Real)

Fill the specified rectangle using the current fill state.
"""
fillRect(ctx::Context, x::Real, y::Real, w::Real, h::Real) = # T014
    fillRect(ctx, rect(x, y, w, h))

"""
    strokeRect(ctx::Context, r::Rect)

Stroke the outline of the rectangle with the current stroke state.
"""
function strokeRect(ctx::Context, r::Rect)
    p = newPath()
    rect(p, r)
    stroke(ctx, p)
    return nothing
end

"""
    strokeRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)

Stroke the outline of the rectangle with the current stroke state.
"""
function strokeRect(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)
    strokeRect(ctx, rect(x, y, w, h))
    return nothing
end
"""
    strokeRect(ctx::Context, x::Real, y::Real, w::Real, h::Real)

Stroke the outline of the rectangle with the current stroke state.
"""
strokeRect(ctx::Context, x::Real, y::Real, w::Real, h::Real) = # T014
    strokeRect(ctx, rect(x, y, w, h))

"""
    drawImage(ctx::Context, image::Image, dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32)

Draw the source image into the supplied destination rectangle in canvas
coordinates, applying the current transform and opacity. Reject nonfinite or
singular placement. Preserve the current fill style.
"""
function drawImage(
    ctx::Context, image::Image,
    dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32
)
    imageMat = ctx.mat * translate(Vec2(dx, dy)) * scale(Vec2(
        dWidth / Float32(image.width), dHeight / Float32(image.height)))
    savedFillStyle = ctx.fillStyle
    ctx.fillStyle = Paint(image,
        imageMat = imageMat)
    try
        p = newPath()
        rect(p, dx, dy, dWidth, dHeight)
        fill(ctx, p)
    finally
        ctx.fillStyle = savedFillStyle
    end
    return nothing
end

"""
    drawImage(ctx::Context, image::Image, dx::Float32, dy::Float32)

Draw the source image at its intrinsic size from the specified top-left canvas
position, using the current transform and opacity. Preserve the current fill
style.
"""
function drawImage(ctx::Context, image::Image, dx::Float32, dy::Float32)
    drawImage(ctx, image, dx, dy, Float32(image.width), Float32(image.height))
    return nothing
end
"""
    drawImage(ctx::Context, image::Image, dx::Real, dy::Real)

Draw the source image at its intrinsic size from the specified top-left canvas
position, using the current transform and opacity. Preserve the current fill
style.
"""
drawImage(ctx::Context, image::Image, dx::Real, dy::Real) = # T014
    drawImage(ctx, image, Float32(dx), Float32(dy))
"""
    drawImage(ctx::Context, image::Image, dx::Real, dy::Real, dWidth::Real, dHeight::Real)

Draw the source image into the supplied destination rectangle in canvas
coordinates, applying the current transform and opacity. Reject nonfinite or
singular placement. Preserve the current fill style.
"""
drawImage(ctx::Context, image::Image, dx::Real, dy::Real,
    dWidth::Real, dHeight::Real) = # T014
    drawImage(ctx, image, Float32(dx), Float32(dy), Float32(dWidth),
        Float32(dHeight))

"""
    drawImage(ctx::Context, image::Image, pos::Vec2)

Draw the source image at its intrinsic size from the specified top-left canvas
position, using the current transform and opacity. Preserve the current fill
style.
"""
function drawImage(ctx::Context, image::Image, pos::Vec2)
    drawImage(ctx, image, pos.x, pos.y)
    return nothing
end

"""
    drawImage(ctx::Context, image::Image, r::Rect)

Draw the source image into the supplied destination rectangle in canvas
coordinates, applying the current transform and opacity. Reject nonfinite or
singular placement. Preserve the current fill style.
"""
function drawImage(ctx::Context, image::Image, r::Rect)
    drawImage(ctx, image, r.x, r.y, r.w, r.h)
    return nothing
end

"""
    _cropDrawImage(image::Image, sx::Float32, sy::Float32, sWidth::Float32, sHeight::Float32, dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32)

Draw the sub-rect `(sx, sy, sWidth, sHeight)` of `image` into `(dx, dy, dWidth,
dHeight)`; coordinates truncate to integers for the sub-image.
"""
function _cropDrawImage(image::Image,
    sx::Float32, sy::Float32, sWidth::Float32, sHeight::Float32,
    dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32)
    all(isfinite, (sx, sy, sWidth, sHeight, dx, dy, dWidth, dHeight)) ||
        throw(ArgumentError("crop and destination must be finite"))
    coords = try
        (Int(trunc(sx)), Int(trunc(sy)),
         Int(trunc(sWidth)), Int(trunc(sHeight)))
    catch e
        e isa InexactError || rethrow()
        throw(ArgumentError("crop coordinates are not representable"))
    end
    x, y, w, h = coords
    x >= 0 && y >= 0 && w > 0 && h > 0 &&
        x <= image.width && y <= image.height &&
        w <= image.width - x && h <= image.height - y ||
        throw(ArgumentError("crop is outside the image or empty"))
    scaleX = dWidth / Float32(w)
    scaleY = dHeight / Float32(h)
    isfinite(scaleX) && isfinite(scaleY) && !iszero(scaleX) && !iszero(scaleY) ||
        throw(ArgumentError("destination scale must be finite and nonzero"))
    return subImage(image, x, y, w, h)
end

"""
    drawImage(ctx::Context, image::Image, sx::Float32, sy::Float32, sWidth::Float32, sHeight::Float32, dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32)

Draw a source crop into the destination rectangle under the current transform.
Crop coordinates truncate to source pixels. An out-of-bounds crop or invalid
destination raises `ArgumentError`. Preserve the current fill style.
"""
function drawImage(
    ctx::Context, image::Image,
    sx::Float32, sy::Float32, sWidth::Float32, sHeight::Float32,
    dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32
)
    sub = _cropDrawImage(image, sx, sy, sWidth, sHeight,
        dx, dy, dWidth, dHeight)
    savedFillStyle = ctx.fillStyle
    try
        drawImage(ctx, sub, dx, dy, dWidth, dHeight)
    finally
        ctx.fillStyle = savedFillStyle
    end
    return nothing
end
"""
    drawImage(ctx::Context, image::Image, sx::Real, sy::Real, sWidth::Real, sHeight::Real, dx::Real, dy::Real, dWidth::Real, dHeight::Real)

Draw a source crop into the destination rectangle under the current transform.
Crop coordinates truncate to source pixels. An out-of-bounds crop or invalid
destination raises `ArgumentError`. Preserve the current fill style.
"""
function drawImage(
    ctx::Context, image::Image,
    sx::Real, sy::Real, sWidth::Real, sHeight::Real,
    dx::Real, dy::Real, dWidth::Real, dHeight::Real
)
    drawImage(
        ctx, image,
        Float32(sx), Float32(sy), Float32(sWidth), Float32(sHeight),
        Float32(dx), Float32(dy), Float32(dWidth), Float32(dHeight))
    return nothing
end

"""
    drawImage(ctx::Context, image::Image, src::Rect, dest::Rect)

Draw a source crop into the destination rectangle under the current transform.
Crop coordinates truncate to source pixels. An out-of-bounds crop or invalid
destination raises `ArgumentError`. Preserve the current fill style.
"""
function drawImage(ctx::Context, image::Image, src::Rect, dest::Rect)
    drawImage(
        ctx, image,
        src.x, src.y, src.w, src.h, dest.x, dest.y, dest.w, dest.h)
    return nothing
end

"""
    strokeSegment(ctx::Context, seg::Segment)

Stroke the segment with the current stroke state and preserve the current path.
"""
function strokeSegment(ctx::Context, seg::Segment)
    p = newPath()
    moveTo(p, seg.at)
    lineTo(p, seg.to)
    stroke(ctx, p)
    return nothing
end

"""
    strokeSegment(ctx::Context, ax::Float32, ay::Float32, bx::Float32, by::Float32)

Stroke the segment with the current stroke state and preserve the current path.
"""
function strokeSegment(
    ctx::Context, ax::Float32, ay::Float32, bx::Float32, by::Float32
)
    strokeSegment(ctx, segment(Vec2(ax, ay), Vec2(bx, by)))
    return nothing
end
"""
    strokeSegment(ctx::Context, ax::Real, ay::Real, bx::Real, by::Real)

Stroke the segment with the current stroke state and preserve the current path.
"""
strokeSegment(ctx::Context, ax::Real, ay::Real, bx::Real, by::Real) = # T014
    strokeSegment(ctx, segment(Vec2(ax, ay), Vec2(bx, by)))


"""
    TextMetrics

Text measurements in pixels. `width` stores the horizontal typeset extent.
"""
struct TextMetrics
    width::Float32
end

"""
    _ctxFont(ctx::Context)

`newFont(ctx)`: load (and cache) the typeface for `ctx.font`, then build a
`Font` at `ctx.fontSize`. Raises if no font is set.
"""
function _ctxFont(ctx::Context)
    if ctx.font == ""
        throw(ArgumentError("No font has been set on this Context"))
    end
    if !haskey(ctx.typefaces, ctx.font)
        ctx.typefaces[ctx.font] = readTypeface(ctx.font)
    end
    font = newFont(ctx.typefaces[ctx.font])
    font.size = ctx.fontSize
    return font
end

"""
    _ctxSetPaint(font::Font, paint::SomePaint)

Set the temporary font’s paint to the supplied style, resolving color strings
before drawing.
"""
function _ctxSetPaint(font::Font, paint::SomePaint)
    font.paints = [convert(Paint, paint)]
    return nothing
end

"""
    _ctxFillTextImage(ctx::Context, image::Image, text::String, at::Vec2)

Rasterize text using the configured fill baseline. Use an isolated layer when
global alpha differs from one.
"""
function _ctxFillTextImage(ctx::Context, image::Image, text::String, at::Vec2)
    font = _ctxFont(ctx)
    # Canvas positions text relative to the alphabetic baseline by default.
    var_at = at
    if ctx.textBaseline === MiddleBaseline
        var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
            (ascent(font.typeface) - descent(font.typeface)) /
            Float32(2) * scale(font))))
    elseif ctx.textBaseline === AlphabeticBaseline
        var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
            ascent(font.typeface) * scale(font))))
    elseif ctx.textBaseline === IdeographicBaseline ||
        ctx.textBaseline === BottomBaseline
        var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
            (ascent(font.typeface) - descent(font.typeface)) *
            scale(font))))
    end
    _ctxSetPaint(font, ctx.fillStyle)
    """
        paint!(target)

    Fill the configured glyphs on the selected root image or temporary layer.
    """
    function paint!(target)
        fillText(
            target, font, text,
            transform = ctx.mat * translate(var_at),
            hAlign = ctx.textAlign)
    end
    if ctx.globalAlpha == 1f0
        paint!(image)
    else
        _withDrawingLayer(paint!, ctx, ctx.globalAlpha)
    end
    return nothing
end

"""
    fillText(ctx::Context, text::String, at::Vec2)

Draw text at the supplied canvas position and fill glyphs relative to the
current text baseline. Use the active font, alignment and paint. An unset font
raises `ArgumentError`.
"""
function fillText(ctx::Context, text::String, at::Vec2)
    if ctx.mask !== nothing && ctx.layer === nothing
        _withDrawingLayer(ctx) do layer
            _ctxFillTextImage(ctx, layer, text, at)
        end
    elseif ctx.layer !== nothing
        _ctxFillTextImage(ctx, ctx.layer, text, at)
    else
        _ctxFillTextImage(ctx, ctx.image, text, at)
    end
    return nothing
end

"""
    fillText(ctx::Context, text::String, x::Float32, y::Float32)

Draw text at the supplied canvas position and fill glyphs relative to the
current text baseline. Use the active font, alignment and paint. An unset font
raises `ArgumentError`.
"""
function fillText(ctx::Context, text::String, x::Float32, y::Float32)
    fillText(ctx, text, Vec2(x, y))
    return nothing
end
"""
    fillText(ctx::Context, text::String, x::Real, y::Real)

Draw text at the supplied canvas position and fill glyphs relative to the
current text baseline. Use the active font, alignment and paint. An unset font
raises `ArgumentError`.
"""
fillText(ctx::Context, text::String, x::Real, y::Real) = # T014
    fillText(ctx, text, Vec2(x, y))

"""
    _ctxStrokeTextImage(ctx::Context, image::Image, text::String, at::Vec2)

Rasterize text using the alphabetic baseline and the current stroke geometry.
Use an isolated layer when global alpha differs from one.
"""
function _ctxStrokeTextImage(ctx::Context, image::Image, text::String,
    at::Vec2)
    font = _ctxFont(ctx)
    var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
        ascent(font.typeface) * scale(font))))
    _ctxSetPaint(font, ctx.strokeStyle)
    """
        paint!(target)

    Stroke the configured glyphs on the selected root image or temporary layer.
    """
    function paint!(target)
        strokeText(
            target, font, text,
            transform = ctx.mat * translate(var_at),
            strokeWidth = ctx.lineWidth, hAlign = ctx.textAlign,
            lineCap = ctx.lineCap, lineJoin = ctx.lineJoin,
            miterLimit = ctx.miterLimit, dashes = ctx.lineDash)
    end
    if ctx.globalAlpha == 1f0
        paint!(image)
    else
        _withDrawingLayer(paint!, ctx, ctx.globalAlpha)
    end
    return nothing
end

"""
    strokeText(ctx::Context, text::String, at::Vec2)

Draw text at the supplied canvas position and stroke glyph outlines relative to
the alphabetic baseline. Use the active font, alignment and paint. An unset
font raises `ArgumentError`.
"""
function strokeText(ctx::Context, text::String, at::Vec2)
    if ctx.mask !== nothing && ctx.layer === nothing
        _withDrawingLayer(ctx) do layer
            _ctxStrokeTextImage(ctx, layer, text, at)
        end
    elseif ctx.layer !== nothing
        _ctxStrokeTextImage(ctx, ctx.layer, text, at)
    else
        _ctxStrokeTextImage(ctx, ctx.image, text, at)
    end
    return nothing
end

"""
    strokeText(ctx::Context, text::String, x::Float32, y::Float32)

Draw text at the supplied canvas position and stroke glyph outlines relative to
the alphabetic baseline. Use the active font, alignment and paint. An unset
font raises `ArgumentError`.
"""
function strokeText(ctx::Context, text::String, x::Float32, y::Float32)
    strokeText(ctx, text, Vec2(x, y))
    return nothing
end
"""
    strokeText(ctx::Context, text::String, x::Real, y::Real)

Draw text at the supplied canvas position and stroke glyph outlines relative to
the alphabetic baseline. Use the active font, alignment and paint. An unset
font raises `ArgumentError`.
"""
strokeText(ctx::Context, text::String, x::Real, y::Real) = # T014
    strokeText(ctx, text, Vec2(x, y))

"""
    measureText(ctx::Context, text::String)

Measure the horizontal typeset width in pixels. A missing font raises
`ArgumentError`.
"""
function measureText(ctx::Context, text::String)
    font = _ctxFont(ctx)
    bounds = layoutBounds(typeset(font, text))
    return TextMetrics(bounds.x)
end

"""
    setLineDash(ctx::Context, lineDash::Vector{Float32})

Set the dash pattern from a copy of the supplied vector.
"""
function setLineDash(ctx::Context, lineDash::Vector{Float32})
    ctx.lineDash = copy(lineDash)
    return nothing
end

"""
    getLineDash(ctx::Context)

Return a copy of the current dash pattern.
"""
getLineDash(ctx::Context) = copy(ctx.lineDash)
