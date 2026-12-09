# ---------- recording and replay ----------
#
# The display list records core-kernel
# invocations (fillPath/strokePath/clear/draw-image lowering + group ops),
# so CPU replay re-executes exactly the calls the immediate pipeline would
# have made: default-size replay is byte-identical to direct drawing by
# construction, and other sizes scale the logical canvas in vector space.
#
# Snapshot rules (record boundary): paths deep-copied, paints deep-copied
# (gradient arrays + image payload), stroke settings copied, per-op tform,
# cumulative clip lists shared by reference (clip paths are never mutated
# after recording), text lowered to glyph outline paths at record time.
# Recording is one-shot; the finished Picture owns its data.

# ---------- op records ----------

"""
    PicOp

Base type for commands and scope records in a picture display list.
"""
abstract type PicOp end

"""
    PicClip

Store the path and winding rule for a clip in picture coordinates under the
identity transform. The caller supplies the path reference.
"""
struct PicClip
    path::Path
    windingRule::WindingRule
    transform::Mat3
end
"""
    PicClip(path::Path, rule::WindingRule)

Store the path and winding rule for a clip in picture coordinates under the
identity transform. The caller supplies the path reference.
"""
PicClip(path::Path, rule::WindingRule) = PicClip(path,rule,mat3())

"""
    FillOp

A filled outline with owned path and paint, a picture-space transform, and the
rule for contour winding.
"""
struct FillOp <: PicOp
    path::Path
    paint::Paint
    tform::Mat3
    windingRule::WindingRule
end

"""
    StrokeOp

An owned outline path, its paint, transform and stroke parameters. Width and
dash lengths use picture units.
"""
struct StrokeOp <: PicOp
    path::Path
    paint::Paint
    tform::Mat3
    width::Float32
    cap::LineCap
    join::LineJoin
    miterLimit::Float32
    dashes::Vector{Float32}
end

"""
    ClearOp

Create an erasure command with an empty clip list and the supplied picture-
space transform.
"""
struct ClearOp <: PicOp
    r::Rect
    tform::Mat3
    clips::Vector{PicClip}
end
"""
    ClearOp(r::Rect,tform::Mat3)

Create an erasure command with an empty clip list and the supplied picture-
space transform.
"""
ClearOp(r::Rect,tform::Mat3) = ClearOp(r,tform,PicClip[])

"""
    DrawImageOp

A captured source image and its destination rectangle. `imageMat` maps source
pixels to picture space and `tform` maps the destination path.
"""
struct DrawImageOp <: PicOp
    image::Image
    imageMat::Mat3
    tform::Mat3
    r::Rect
end

"""
    DocumentImageOp

Dense crop owned by a retained document export. `imageMat` maps its top-left
pixel coordinates into the document, and `sampling` records the viewer's
requested resampling. Multiple placements can share `image`.
"""
struct DocumentImageOp <: PicOp
    image::Image
    imageMat::Mat3
    sampling::Symbol
end

"""
    GroupStart

Open an isolated scratch layer. Its opacity is applied once when the group
closes.
"""
struct GroupStart <: PicOp
    opacity::Float32
end

"""
    GroupEnd

Composite one scratch layer onto the parent, using the clip entries captured
when the group closes. Clips are in logical picture coordinates.
"""
struct GroupEnd <: PicOp
    clips::Vector{PicClip}
end

# ---------- picture / recorder ----------

"""
    Picture

View of a finished display list. `size` gives its logical dimensions and `ops`
holds the captured operations in paint order.
"""
struct Picture
    ops::Vector{PicOp}
    size::Vec2
end

# ---------- recording context ----------

"""
    RecState

Saved recording state, including the paint references, copied clip list and
dash vector, and the explicit layer depth at the time of the save.
"""
struct RecState
    fillStyle::SomePaint
    strokeStyle::SomePaint
    globalAlpha::Float32
    lineWidth::Float32
    miterLimit::Float32
    lineCap::LineCap
    lineJoin::LineJoin
    mat::Mat3
    clips::Vector{PicClip}
    layerDepth::Int
    font::String
    fontSize::Float32
    textAlign::HorizontalAlignment
    textBaseline::BaselineAlignment
    lineDash::Vector{Float32}
end

"""
    RecordingContext

Draw into a stateful command recorder. Path and paint are snapshotted at draw
time, and the recorder rejects mutation once its picture is finished.
"""
mutable struct RecordingContext
    size::Vec2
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
    clips::Vector{PicClip}
    layer::Int
    stateStack::Vector{RecState}
    typefaces::Dict{String,Typeface}
    ops::Vector{PicOp}
    finished::Bool
end

"""
    PictureRecorder

One-shot picture recorder. Draw on `ctx`, then call `finishRecording` to obtain
the captured display list.
"""
mutable struct PictureRecorder
    ctx::RecordingContext
end

"""
    RecordingContext(width::Int, height::Int)

Initialize a recorder state with an empty path and display list for the given
logical dimensions.
"""
function RecordingContext(width::Int, height::Int)
    return RecordingContext(
        Vec2(Float32(width), Float32(height)),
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
        PicClip[],
        0,
        RecState[],
        Dict{String,Typeface}(),
        PicOp[],
        false)
end

"""
    PictureRecorder(width::Int, height::Int)

Open a new recorder with its own drawing state and an empty display list of the
given logical size.
"""
function PictureRecorder(width::Int, height::Int)
    return PictureRecorder(RecordingContext(width, height))
end

"""
    finishRecording(r::PictureRecorder)

Consume the recorder: returns the Picture and blocks further drawing (one-shot
contract; drawing on a finished recorder raises ArgumentError). Unclosed
saveLayer groups are allowed: as in the immediate pipeline, their content is
never composited and the replay discards it.
"""
function finishRecording(r::PictureRecorder)
    r.ctx.finished && throw(ArgumentError("recorder already finished"))
    p = Picture(r.ctx.ops, r.ctx.size)
    r.ctx.finished = true
    return p
end

# ---------- internals ----------

"""
    _recCheck(rctx::RecordingContext)

Reject drawing on a finished recorder.
"""
function _recCheck(rctx::RecordingContext)
    rctx.finished && throw(ArgumentError("recorder already finished"))
    return nothing
end

"""
    _snapPaint(sp::SomePaint)

Snapshot a SomePaint: convert at the record boundary (a bad color string raises
here, before any op is appended), deep-copy the paint, and copy the referenced
image so the Picture is self-contained.
"""
function _snapPaint(sp::SomePaint)
    p = copy(convert(Paint, sp))
    if p.image !== nothing
        p.image = copy(p.image)
    end
    return p
end

"""
    _recBegin(rctx::RecordingContext, opacity::Float32)

Begin a group scope (explicit saveLayer or an implicit Context wrapper).
"""
_recBegin(rctx::RecordingContext, opacity::Float32) =
    push!(rctx.ops, GroupStart(opacity))

"""
    _recEnd(rctx::RecordingContext)

Close a group scope with the ambient clip list at restore time.
"""
_recEnd(rctx::RecordingContext) =
    push!(rctx.ops, GroupEnd(copy(rctx.clips)))

"""
    _recWrap(rctx::RecordingContext, f)

Call `f()` inside the implicit clip and opacity groups used by the immediate
context. Truncate appended operations to the entry length if the callback
raises.
"""
function _recWrap(rctx::RecordingContext, f)
    start = length(rctx.ops)
    implicit = !isempty(rctx.clips) && rctx.layer == 0
    alpha = rctx.globalAlpha != Float32(1)
    try
        implicit && _recBegin(rctx, Float32(1))
        alpha && _recBegin(rctx, rctx.globalAlpha)
        f()
        alpha && _recEnd(rctx)
        implicit && _recEnd(rctx)
    catch
        resize!(rctx.ops,start)
        rethrow()
    end
    return nothing
end

"""
    _recFont(rctx::RecordingContext)

Load the configured typeface on its first use and construct a font at the
current pixel size. An unset font raises `ArgumentError`.
"""
function _recFont(rctx::RecordingContext)
    if rctx.font == ""
        throw(ArgumentError("No font has been set on this Context"))
    end
    if !haskey(rctx.typefaces, rctx.font)
        rctx.typefaces[rctx.font] = readTypeface(rctx.font)
    end
    font = newFont(rctx.typefaces[rctx.font])
    font.size = rctx.fontSize
    return font
end

# ---------- state ----------

"""
    _recState(rctx::RecordingContext; layerDepth::Int = rctx.layer)

Snapshot recording state, including the current transform and copies of the
clip list and dash vector. Record the supplied saved layer depth.
"""
function _recState(rctx::RecordingContext; layerDepth::Int = rctx.layer)
    return RecState(
        rctx.fillStyle, rctx.strokeStyle, rctx.globalAlpha,
        rctx.lineWidth, rctx.miterLimit, rctx.lineCap, rctx.lineJoin,
        rctx.mat,
        copy(rctx.clips),
        layerDepth,
        rctx.font, rctx.fontSize, rctx.textAlign, rctx.textBaseline, copy(rctx.lineDash))
end

"""
    save(rctx::RecordingContext)

Mirror of `Context.save` (snapshot pushed, then the solid paints are re-copied
in place).
"""
function save(rctx::RecordingContext)
    _recCheck(rctx)
    push!(rctx.stateStack, _recState(rctx))
    if rctx.fillStyle isa Paint
        rctx.fillStyle = copy(rctx.fillStyle)
    end
    if rctx.strokeStyle isa Paint
        rctx.strokeStyle = copy(rctx.strokeStyle)
    end
    return nothing
end

"""
    saveLayer(rctx::RecordingContext)

Mirror of `Context.saveLayer`: push state (parent layer depth) and open a group
scope. `restore` closes it.
"""
function saveLayer(rctx::RecordingContext)
    _recCheck(rctx)
    push!(rctx.stateStack, _recState(rctx; layerDepth = rctx.layer))
    rctx.layer += 1
    _recBegin(rctx, Float32(1))
    return nothing
end

"""
    restore(rctx::RecordingContext)

Restore the saved state and close the group opened by a matching layer save.
"""
function restore(rctx::RecordingContext)
    _recCheck(rctx)
    isempty(rctx.stateStack) &&
        throw(ArgumentError("restore() with no saved state"))
    state = pop!(rctx.stateStack)
    if rctx.layer > state.layerDepth
        _recEnd(rctx)
    end
    rctx.fillStyle = state.fillStyle
    rctx.strokeStyle = state.strokeStyle
    rctx.globalAlpha = state.globalAlpha
    rctx.lineWidth = state.lineWidth
    rctx.miterLimit = state.miterLimit
    rctx.lineCap = state.lineCap
    rctx.lineJoin = state.lineJoin
    rctx.font = state.font
    rctx.fontSize = state.fontSize
    rctx.textAlign = state.textAlign
    rctx.textBaseline = state.textBaseline
    rctx.lineDash = state.lineDash
    rctx.mat = state.mat
    rctx.clips = state.clips
    rctx.layer = state.layerDepth
    return nothing
end

# ---------- transforms ----------

"""
    transform(rctx::RecordingContext, m::Mat3)

Post-multiply the current drawing transform by the supplied affine matrix. The
recorder must remain open.
"""
function transform(rctx::RecordingContext, m::Mat3)
    _recCheck(rctx)
    rctx.mat = rctx.mat * m
    return nothing
end

"""
    translate(rctx::RecordingContext, v::Vec2)

Post-multiply the current drawing transform by a translation in canvas units.
The recorder must remain open.
"""
function translate(rctx::RecordingContext, v::Vec2)
    _recCheck(rctx)
    rctx.mat = rctx.mat * translate(v)
    return nothing
end
"""
    translate(rctx::RecordingContext, x::Float32, y::Float32)

Post-multiply the current drawing transform by a translation in canvas units.
The recorder must remain open.
"""
translate(rctx::RecordingContext, x::Float32, y::Float32) =
    translate(rctx, Vec2(x, y))
"""
    translate(rctx::RecordingContext, x::Real, y::Real)

Post-multiply the current drawing transform by a translation in canvas units.
The recorder must remain open.
"""
translate(rctx::RecordingContext, x::Real, y::Real) =
    translate(rctx, Vec2(x, y))

"""
    scale(rctx::RecordingContext, v::Vec2)

Post-multiply the current drawing transform by the supplied axis scale factors.
The recorder must remain open.
"""
function scale(rctx::RecordingContext, v::Vec2)
    _recCheck(rctx)
    rctx.mat = rctx.mat * scale(v)
    return nothing
end
"""
    scale(rctx::RecordingContext, x::Float32, y::Float32)

Post-multiply the current drawing transform by the supplied axis scale factors.
The recorder must remain open.
"""
scale(rctx::RecordingContext, x::Float32, y::Float32) =
    scale(rctx, Vec2(x, y))
"""
    scale(rctx::RecordingContext, x::Real, y::Real)

Post-multiply the current drawing transform by the supplied axis scale factors.
The recorder must remain open.
"""
scale(rctx::RecordingContext, x::Real, y::Real) = scale(rctx, Vec2(x, y))

"""
    rotate(rctx::RecordingContext, angle::Float32)

Post-multiply the current drawing transform by a rotation by `angle` radians.
The recorder must remain open.
"""
function rotate(rctx::RecordingContext, angle::Float32)
    _recCheck(rctx)
    rctx.mat = rctx.mat * rotate(angle)
    return nothing
end
"""
    rotate(rctx::RecordingContext, angle::Real)

Post-multiply the current drawing transform by a rotation by `angle` radians.
The recorder must remain open.
"""
rotate(rctx::RecordingContext, angle::Real) = rotate(rctx, Float32(angle))

"""
    setTransform(rctx::RecordingContext, m::Mat3)

`rctx.mat = m` (mirror of `Context.setTransform`).
"""
function setTransform(rctx::RecordingContext, m::Mat3)
    _recCheck(rctx)
    rctx.mat = m
    return nothing
end

"""
    getTransform(rctx::RecordingContext)

The current transform (mirror of `Context.getTransform`).
"""
getTransform(rctx::RecordingContext) = rctx.mat

"""
    resetTransform(rctx::RecordingContext)

`rctx.mat = mat3()` (mirror of `Context.resetTransform`).
"""
function resetTransform(rctx::RecordingContext)
    _recCheck(rctx)
    rctx.mat = mat3()
    return nothing
end

# ---------- path builders (delegate to the current path, as Context) ----------

"""
    beginPath(rctx::RecordingContext)

Replace the current path with an empty one. The recorder must remain open.
"""
function beginPath(rctx::RecordingContext)
    _recCheck(rctx)
    rctx.path = newPath()
    return nothing
end

"""
    moveTo(rctx::RecordingContext, v::Vec2)

Start a new subpath at the supplied point in canvas units. The recorder must
remain open.
"""
function moveTo(rctx::RecordingContext, v::Vec2)
    _recCheck(rctx)
    moveTo(rctx.path, v)
    return nothing
end
"""
    moveTo(rctx::RecordingContext, x::Float32, y::Float32)

Start a new subpath at the supplied point in canvas units. The recorder must
remain open.
"""
moveTo(rctx::RecordingContext, x::Float32, y::Float32) =
    moveTo(rctx, Vec2(x, y))
"""
    moveTo(rctx::RecordingContext, x::Real, y::Real)

Start a new subpath at the supplied point in canvas units. The recorder must
remain open.
"""
moveTo(rctx::RecordingContext, x::Real, y::Real) = moveTo(rctx, Vec2(x, y))

"""
    lineTo(rctx::RecordingContext, v::Vec2)

Append a straight segment from the current point to the supplied endpoint. The
recorder must remain open.
"""
function lineTo(rctx::RecordingContext, v::Vec2)
    _recCheck(rctx)
    lineTo(rctx.path, v)
    return nothing
end
"""
    lineTo(rctx::RecordingContext, x::Float32, y::Float32)

Append a straight segment from the current point to the supplied endpoint. The
recorder must remain open.
"""
lineTo(rctx::RecordingContext, x::Float32, y::Float32) =
    lineTo(rctx, Vec2(x, y))
"""
    lineTo(rctx::RecordingContext, x::Real, y::Real)

Append a straight segment from the current point to the supplied endpoint. The
recorder must remain open.
"""
lineTo(rctx::RecordingContext, x::Real, y::Real) = lineTo(rctx, Vec2(x, y))

"""
    bezierCurveTo(rctx::RecordingContext, c1::Vec2, c2::Vec2, to::Vec2)

Append a cubic Bézier segment with two controls and an endpoint in canvas
units. The recorder must remain open.
"""
function bezierCurveTo(rctx::RecordingContext, c1::Vec2, c2::Vec2, to::Vec2)
    _recCheck(rctx)
    bezierCurveTo(rctx.path, c1, c2, to)
    return nothing
end
"""
    bezierCurveTo(rctx::RecordingContext, c1x::Float32, c1y::Float32, c2x::Float32, c2y::Float32, x::Float32, y::Float32)

Append a cubic Bézier segment with two controls and an endpoint in canvas
units. The recorder must remain open.
"""
function bezierCurveTo(
    rctx::RecordingContext, c1x::Float32, c1y::Float32, c2x::Float32,
    c2y::Float32, x::Float32, y::Float32
)
    return bezierCurveTo(rctx, Vec2(c1x, c1y), Vec2(c2x, c2y), Vec2(x, y))
end
"""
    bezierCurveTo(rctx::RecordingContext, c1x::Real, c1y::Real, c2x::Real, c2y::Real, x::Real, y::Real)

Append a cubic Bézier segment with two controls and an endpoint in canvas
units. The recorder must remain open.
"""
bezierCurveTo(rctx::RecordingContext, c1x::Real, c1y::Real, c2x::Real,
    c2y::Real, x::Real, y::Real) =
        bezierCurveTo(rctx, Vec2(c1x, c1y), Vec2(c2x, c2y), Vec2(x, y))

"""
    quadraticCurveTo(rctx::RecordingContext, c::Vec2, to::Vec2)

Append a quadratic Bézier segment with one control and an endpoint in canvas
units. The recorder must remain open.
"""
function quadraticCurveTo(rctx::RecordingContext, c::Vec2, to::Vec2)
    _recCheck(rctx)
    quadraticCurveTo(rctx.path, c, to)
    return nothing
end
"""
    quadraticCurveTo(rctx::RecordingContext, cpx::Float32, cpy::Float32, x::Float32, y::Float32)

Append a quadratic Bézier segment with one control and an endpoint in canvas
units. The recorder must remain open.
"""
function quadraticCurveTo(
    rctx::RecordingContext, cpx::Float32, cpy::Float32, x::Float32, y::Float32
)
    return quadraticCurveTo(rctx, Vec2(cpx, cpy), Vec2(x, y))
end
"""
    quadraticCurveTo(rctx::RecordingContext, cpx::Real, cpy::Real, x::Real, y::Real)

Append a quadratic Bézier segment with one control and an endpoint in canvas
units. The recorder must remain open.
"""
quadraticCurveTo(rctx::RecordingContext, cpx::Real, cpy::Real,
    x::Real, y::Real) = quadraticCurveTo(rctx, Vec2(cpx, cpy), Vec2(x, y))

"""
    arc(rctx::RecordingContext, x::Float32, y::Float32, r::Float32, a0::Float32, a1::Float32; ccw::Bool = false)

Append a circular arc with center and radius in canvas units. Interpret the
angle endpoints in radians and `ccw` as the counterclockwise direction flag.
The recorder must remain open.
"""
function arc(
    rctx::RecordingContext, x::Float32, y::Float32, r::Float32,
    a0::Float32, a1::Float32; ccw::Bool = false
)
    _recCheck(rctx)
    arc(rctx.path, x, y, r, a0, a1; ccw = ccw)
    return nothing
end
"""
    arc(rctx::RecordingContext, x::Real, y::Real, r::Real, a0::Real, a1::Real; ccw::Bool = false)

Append a circular arc with center and radius in canvas units. Interpret the
angle endpoints in radians and `ccw` as the counterclockwise direction flag.
The recorder must remain open.
"""
function arc(
    rctx::RecordingContext, x::Real, y::Real, r::Real, a0::Real, a1::Real;
    ccw::Bool = false
)
    _recCheck(rctx)
    arc(rctx.path, x, y, r, a0, a1; ccw = ccw)
    return nothing
end
"""
    arc(rctx::RecordingContext, pos::Vec2, r::Float32, a::Vec2; ccw::Bool = false)

Append a circular arc with center and radius in canvas units. Interpret the
angle endpoints in radians and `ccw` as the counterclockwise direction flag.
The recorder must remain open.
"""
function arc(rctx::RecordingContext, pos::Vec2, r::Float32, a::Vec2;
    ccw::Bool = false)
    _recCheck(rctx)
    arc(rctx.path, pos, r, a; ccw = ccw)
    return nothing
end

"""
    arcTo(rctx::RecordingContext, x1::Float32, y1::Float32, x2::Float32, y2::Float32, radius::Float32)

Append lines and an arc tangent to the given corner segments. The radius is in
canvas units. The recorder must remain open.
"""
function arcTo(
    rctx::RecordingContext, x1::Float32, y1::Float32, x2::Float32,
    y2::Float32, radius::Float32
)
    _recCheck(rctx)
    arcTo(rctx.path, x1, y1, x2, y2, radius)
    return nothing
end
"""
    arcTo(rctx::RecordingContext, x1::Real, y1::Real, x2::Real, y2::Real, radius::Real)

Append lines and an arc tangent to the given corner segments. The radius is in
canvas units. The recorder must remain open.
"""
function arcTo(
    rctx::RecordingContext, x1::Real, y1::Real, x2::Real, y2::Real,
    radius::Real
)
    _recCheck(rctx)
    arcTo(rctx.path, x1, y1, x2, y2, radius)
    return nothing
end
"""
    arcTo(rctx::RecordingContext, a::Vec2, b::Vec2, r::Float32)

Append lines and an arc tangent to the given corner segments. The radius is in
canvas units. The recorder must remain open.
"""
function arcTo(rctx::RecordingContext, a::Vec2, b::Vec2, r::Float32)
    _recCheck(rctx)
    arcTo(rctx.path, a, b, r)
    return nothing
end

"""
    closePath(rctx::RecordingContext)

Close the current subpath and move its cursor to its starting point. The
recorder must remain open.
"""
function closePath(rctx::RecordingContext)
    _recCheck(rctx)
    closePath(rctx.path)
    return nothing
end

"""
    rect(rctx::RecordingContext, r::Rect)

Append the rectangle as a closed subpath in canvas coordinates. The recorder
must remain open.
"""
function rect(rctx::RecordingContext, r::Rect)
    _recCheck(rctx)
    rect(rctx.path, r)
    return nothing
end
"""
    rect(rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32)

Append the rectangle as a closed subpath in canvas coordinates. The recorder
must remain open.
"""
function rect(rctx::RecordingContext, x::Float32, y::Float32, w::Float32,
    h::Float32)
    _recCheck(rctx)
    rect(rctx.path, x, y, w, h)
    return nothing
end
"""
    rect(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)

Append the rectangle as a closed subpath in canvas coordinates. The recorder
must remain open.
"""
function rect(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)
    _recCheck(rctx)
    rect(rctx.path, x, y, w, h)
    return nothing
end

"""
    ellipse(rctx::RecordingContext, c::Vec2, rx::Float32, ry::Float32)

Append a closed ellipse with its center and horizontal and vertical radii in
canvas units. The recorder must remain open.
"""
function ellipse(rctx::RecordingContext, c::Vec2, rx::Float32, ry::Float32)
    _recCheck(rctx)
    ellipse(rctx.path, c, rx, ry)
    return nothing
end
"""
    ellipse(rctx::RecordingContext, x::Float32, y::Float32, rx::Float32, ry::Float32)

Append a closed ellipse with its center and horizontal and vertical radii in
canvas units. The recorder must remain open.
"""
function ellipse(rctx::RecordingContext, x::Float32, y::Float32, rx::Float32,
    ry::Float32)
    _recCheck(rctx)
    ellipse(rctx.path, x, y, rx, ry)
    return nothing
end
"""
    ellipse(rctx::RecordingContext, x::Real, y::Real, rx::Real, ry::Real)

Append a closed ellipse with its center and horizontal and vertical radii in
canvas units. The recorder must remain open.
"""
function ellipse(rctx::RecordingContext, x::Real, y::Real, rx::Real,
    ry::Real)
    _recCheck(rctx)
    ellipse(rctx.path, x, y, rx, ry)
    return nothing
end

"""
    roundedRect(rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32, nw::Float32, ne::Float32, se::Float32, sw::Float32)

Append a closed rectangle with northwest, northeast, southeast, and southwest
corner radii in canvas units. The recorder must remain open.
"""
function roundedRect(
    rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32,
    nw::Float32, ne::Float32, se::Float32, sw::Float32
)
    _recCheck(rctx)
    roundedRect(rctx.path, x, y, w, h, nw, ne, se, sw)
    return nothing
end
"""
    roundedRect(rctx::RecordingContext, r::Rect, nw::Float32, ne::Float32, se::Float32, sw::Float32)

Append a closed rectangle with northwest, northeast, southeast, and southwest
corner radii in canvas units. The recorder must remain open.
"""
function roundedRect(
    rctx::RecordingContext, r::Rect, nw::Float32, ne::Float32, se::Float32,
    sw::Float32
)
    _recCheck(rctx)
    roundedRect(rctx.path, r, nw, ne, se, sw)
    return nothing
end
"""
    roundedRect(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real, nw::Real, ne::Real, se::Real, sw::Real)

Append a closed rectangle with northwest, northeast, southeast, and southwest
corner radii in canvas units. The recorder must remain open.
"""
function roundedRect(
    rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real, nw::Real,
    ne::Real, se::Real, sw::Real
)
    _recCheck(rctx)
    roundedRect(rctx.path, x, y, w, h, nw, ne, se, sw)
    return nothing
end

"""
    circle(rctx::RecordingContext, cx::Float32, cy::Float32, r::Float32)

Append a closed circle using the specified center and radius in canvas units.
The recorder must remain open.
"""
function circle(rctx::RecordingContext, cx::Float32, cy::Float32,
    r::Float32)
    _recCheck(rctx)
    circle(rctx.path, cx, cy, r)
    return nothing
end
"""
    circle(rctx::RecordingContext, cx::Real, cy::Real, r::Real)

Append a closed circle using the specified center and radius in canvas units.
The recorder must remain open.
"""
function circle(rctx::RecordingContext, cx::Real, cy::Real, r::Real)
    _recCheck(rctx)
    circle(rctx.path, cx, cy, r)
    return nothing
end
"""
    circle(rctx::RecordingContext, c::Circle)

Append a closed circle using the specified center and radius in canvas units.
The recorder must remain open.
"""
function circle(rctx::RecordingContext, c::Circle)
    _recCheck(rctx)
    circle(rctx.path, c)
    return nothing
end

"""
    polygon(rctx::RecordingContext, x::Float32, y::Float32, size::Float32, sides::Int)

Append a closed regular polygon with the requested center, radius, and number
of sides. The recorder must remain open.
"""
function polygon(rctx::RecordingContext, x::Float32, y::Float32,
    size::Float32, sides::Int)
    _recCheck(rctx)
    polygon(rctx.path, x, y, size, sides)
    return nothing
end
"""
    polygon(rctx::RecordingContext, x::Real, y::Real, size::Real, sides::Int)

Append a closed regular polygon with the requested center, radius, and number
of sides. The recorder must remain open.
"""
function polygon(rctx::RecordingContext, x::Real, y::Real, size::Real,
    sides::Int)
    _recCheck(rctx)
    polygon(rctx.path, x, y, size, sides)
    return nothing
end
"""
    polygon(rctx::RecordingContext, pos::Vec2, size::Float32, sides::Int)

Append a closed regular polygon with the requested center, radius, and number
of sides. The recorder must remain open.
"""
function polygon(rctx::RecordingContext, pos::Vec2, size::Float32,
    sides::Int)
    _recCheck(rctx)
    polygon(rctx.path, pos, size, sides)
    return nothing
end

# ---------- drawing ----------

"""
    fill(rctx::RecordingContext, path::Path, windingRule = NonZero)

Fill `path` with the current fillStyle (D030 §1/§5): snapshot the paint and
record a FillOp under the Context routing wrappers (implicit clip group at the
root, globalAlpha layer). TiledImagePaint fills are not recordable (bounded
vector model) and raise at the record boundary.
"""
function fill(rctx::RecordingContext, path::Path, windingRule = NonZero)
    _recCheck(rctx)
    paint = _snapPaint(rctx.fillStyle)
    if paint.kind === TiledImagePaint
        throw(ArgumentError(
            "TiledImagePaint fills are not recordable (recording)"))
    end
    tform = rctx.mat
    # (explicit function literal: this build mis-parses do-block syntax)
    _recWrap(rctx, function()
        push!(rctx.ops, FillOp(copy(path), paint, tform, windingRule))
        return nothing
    end)
    return nothing
end

"""
    fill(rctx::RecordingContext, windingRule = NonZero)

Record a fill of the current path with a snapshot of the current paint and
transform. The recorder must remain open.
"""
fill(rctx::RecordingContext, windingRule = NonZero) =
    fill(rctx, rctx.path, windingRule)

"""
    stroke(rctx::RecordingContext, path::Path)

Stroke `path` with a snapshotted paint and the current stroke settings.
"""
function stroke(rctx::RecordingContext, path::Path)
    _recCheck(rctx)
    paint = _paintForDraw(_snapPaint(rctx.strokeStyle))
    tform = rctx.mat
    _recWrap(rctx, function()
        push!(rctx.ops, StrokeOp(
            copy(path), paint, tform, rctx.lineWidth, rctx.lineCap,
            rctx.lineJoin, rctx.miterLimit, copy(rctx.lineDash)))
        return nothing
    end)
    return nothing
end

"""
    stroke(rctx::RecordingContext)

Record the current path with a snapshot of the stroke paint, width and
geometry. The recorder must remain open.
"""
stroke(rctx::RecordingContext) = stroke(rctx, rctx.path)

"""
    fillRect(rctx::RecordingContext, r::Rect)

Fill the specified rectangle using the current fill state. The recorder must
remain open.
"""
function fillRect(rctx::RecordingContext, r::Rect)
    fill(rctx, _rectPath(r))
    return nothing
end
"""
    fillRect(rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32)

Fill the specified rectangle using the current fill state. The recorder must
remain open.
"""
function fillRect(rctx::RecordingContext, x::Float32, y::Float32,
    w::Float32, h::Float32)
    fillRect(rctx, rect(x, y, w, h))
    return nothing
end
"""
    fillRect(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)

Fill the specified rectangle using the current fill state. The recorder must
remain open.
"""
function fillRect(rctx::RecordingContext, x::Real, y::Real, w::Real,
    h::Real)
    fillRect(rctx, rect(x, y, w, h))
    return nothing
end

"""
    strokeRect(rctx::RecordingContext, r::Rect)

Stroke the outline of the rectangle with the current stroke state. The recorder
must remain open.
"""
function strokeRect(rctx::RecordingContext, r::Rect)
    stroke(rctx, _rectPath(r))
    return nothing
end
"""
    strokeRect(rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32)

Stroke the outline of the rectangle with the current stroke state. The recorder
must remain open.
"""
function strokeRect(rctx::RecordingContext, x::Float32, y::Float32,
    w::Float32, h::Float32)
    strokeRect(rctx, rect(x, y, w, h))
    return nothing
end
"""
    strokeRect(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)

Stroke the outline of the rectangle with the current stroke state. The recorder
must remain open.
"""
function strokeRect(rctx::RecordingContext, x::Real, y::Real, w::Real,
    h::Real)
    strokeRect(rctx, rect(x, y, w, h))
    return nothing
end

"""
    strokeSegment(rctx::RecordingContext, seg::Segment)

Stroke the segment with the current stroke state and preserve the current path.
The recorder must remain open.
"""
function strokeSegment(rctx::RecordingContext, seg::Segment)
    p = newPath()
    moveTo(p, seg.at)
    lineTo(p, seg.to)
    stroke(rctx, p)
    return nothing
end
"""
    strokeSegment(rctx::RecordingContext, ax::Float32, ay::Float32, bx::Float32, by::Float32)

Stroke the segment with the current stroke state and preserve the current path.
The recorder must remain open.
"""
function strokeSegment(
    rctx::RecordingContext, ax::Float32, ay::Float32, bx::Float32, by::Float32
)
    strokeSegment(rctx, segment(Vec2(ax, ay), Vec2(bx, by)))
    return nothing
end
"""
    strokeSegment(rctx::RecordingContext, ax::Real, ay::Real, bx::Real, by::Real)

Stroke the segment with the current stroke state and preserve the current path.
The recorder must remain open.
"""
function strokeSegment(rctx::RecordingContext, ax::Real, ay::Real, bx::Real,
    by::Real)
    strokeSegment(rctx, segment(Vec2(ax, ay), Vec2(bx, by)))
    return nothing
end

"""
    clearRect(rctx::RecordingContext, r::Rect)

Erase the rectangle under the current transform and clip. Global alpha and
paint are ignored. The recorder must remain open.
"""
function clearRect(rctx::RecordingContext, r::Rect)
    _recCheck(rctx)
    push!(rctx.ops, ClearOp(r, rctx.mat, copy(rctx.clips)))
    return nothing
end
"""
    clearRect(rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32)

Erase the rectangle under the current transform and clip. Global alpha and
paint are ignored. The recorder must remain open.
"""
function clearRect(rctx::RecordingContext, x::Float32, y::Float32,
    w::Float32, h::Float32)
    clearRect(rctx, rect(x, y, w, h))
    return nothing
end
"""
    clearRect(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)

Erase the rectangle under the current transform and clip. Global alpha and
paint are ignored. The recorder must remain open.
"""
function clearRect(rctx::RecordingContext, x::Real, y::Real, w::Real,
    h::Real)
    clearRect(rctx, rect(x, y, w, h))
    return nothing
end

"""
    clip(rctx::RecordingContext, path::Path, windingRule = NonZero)

Intersect the cumulative clip with `path`, capturing the current transform.
"""
function clip(rctx::RecordingContext, path::Path, windingRule = NonZero)
    _recCheck(rctx)
    push!(rctx.clips, PicClip(copy(path), windingRule, rctx.mat))
    return nothing
end
"""
    clip(rctx::RecordingContext, windingRule = NonZero)

Intersect with the current path, capturing its coordinates and the active
transform. The recorder must remain open.
"""
clip(rctx::RecordingContext, windingRule = NonZero) =
    clip(rctx, rctx.path, windingRule)

"""
    drawImage(rctx::RecordingContext, image::Image, dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32)

Draw the source image into the supplied destination rectangle in canvas
coordinates, applying the current transform and opacity. Reject nonfinite or
singular placement. Capture a copy of the image pixels. The recorder must
remain open.
"""
function drawImage(
    rctx::RecordingContext, image::Image,
    dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32
)
    _recCheck(rctx)
    imageMat = rctx.mat * translate(Vec2(dx, dy)) * scale(Vec2(
        dWidth / Float32(image.width), dHeight / Float32(image.height)))
    _checkImagePaintTransform(imageMat)
    img = copy(image)
    r = Rect(dx, dy, dWidth, dHeight)
    tform = rctx.mat
    _recWrap(rctx, function()
        push!(rctx.ops, DrawImageOp(img, imageMat, tform, r))
        return nothing
    end)
    return nothing
end

"""
    drawImage(rctx::RecordingContext, image::Image, dx::Float32, dy::Float32)

Draw the source image at its intrinsic size from the specified top-left canvas
position, using the current transform and opacity. Capture a copy of the image
pixels. The recorder must remain open.
"""
function drawImage(rctx::RecordingContext, image::Image, dx::Float32,
    dy::Float32)
    drawImage(rctx, image, dx, dy, Float32(image.width), Float32(image.height))
    return nothing
end
"""
    drawImage(rctx::RecordingContext, image::Image, dx::Real, dy::Real)

Draw the source image at its intrinsic size from the specified top-left canvas
position, using the current transform and opacity. Capture a copy of the image
pixels. The recorder must remain open.
"""
drawImage(rctx::RecordingContext, image::Image, dx::Real, dy::Real) =
    drawImage(rctx, image, Float32(dx), Float32(dy))
"""
    drawImage(rctx::RecordingContext, image::Image, dx::Real, dy::Real, dWidth::Real, dHeight::Real)

Draw the source image into the supplied destination rectangle in canvas
coordinates, applying the current transform and opacity. Reject nonfinite or
singular placement. Capture a copy of the image pixels. The recorder must
remain open.
"""
drawImage(rctx::RecordingContext, image::Image, dx::Real, dy::Real,
    dWidth::Real, dHeight::Real) =
        drawImage(rctx, image, Float32(dx), Float32(dy),
            Float32(dWidth), Float32(dHeight))

"""
    drawImage(rctx::RecordingContext, image::Image, pos::Vec2)

Draw the source image at its intrinsic size from the specified top-left canvas
position, using the current transform and opacity. Capture a copy of the image
pixels. The recorder must remain open.
"""
function drawImage(rctx::RecordingContext, image::Image, pos::Vec2)
    drawImage(rctx, image, pos.x, pos.y)
    return nothing
end

"""
    drawImage(rctx::RecordingContext, image::Image, r::Rect)

Draw the source image into the supplied destination rectangle in canvas
coordinates, applying the current transform and opacity. Reject nonfinite or
singular placement. Capture a copy of the image pixels. The recorder must
remain open.
"""
function drawImage(rctx::RecordingContext, image::Image, r::Rect)
    drawImage(rctx, image, r.x, r.y, r.w, r.h)
    return nothing
end

"""
    drawImage(rctx::RecordingContext, image::Image, sx::Float32, sy::Float32, sWidth::Float32, sHeight::Float32, dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32)

Draw a source crop into the destination rectangle under the current transform.
Crop coordinates truncate to source pixels. An out-of-bounds crop or invalid
destination raises `ArgumentError`. Capture a copy of the image pixels. The
recorder must remain open.
"""
function drawImage(
    rctx::RecordingContext, image::Image,
    sx::Float32, sy::Float32, sWidth::Float32, sHeight::Float32,
    dx::Float32, dy::Float32, dWidth::Float32, dHeight::Float32
)
    _recCheck(rctx)
    sub = _cropDrawImage(image, sx, sy, sWidth, sHeight,
        dx, dy, dWidth, dHeight)
    drawImage(rctx, sub, dx, dy, dWidth, dHeight)
    return nothing
end
"""
    drawImage(rctx::RecordingContext, image::Image, sx::Real, sy::Real, sWidth::Real, sHeight::Real, dx::Real, dy::Real, dWidth::Real, dHeight::Real)

Draw a source crop into the destination rectangle under the current transform.
Crop coordinates truncate to source pixels. An out-of-bounds crop or invalid
destination raises `ArgumentError`. Capture a copy of the image pixels. The
recorder must remain open.
"""
function drawImage(
    rctx::RecordingContext, image::Image,
    sx::Real, sy::Real, sWidth::Real, sHeight::Real,
    dx::Real, dy::Real, dWidth::Real, dHeight::Real
)
    drawImage(
        rctx, image,
        Float32(sx), Float32(sy), Float32(sWidth), Float32(sHeight),
        Float32(dx), Float32(dy), Float32(dWidth), Float32(dHeight))
    return nothing
end

"""
    drawImage(rctx::RecordingContext, image::Image, src::Rect, dest::Rect)

Draw a source crop into the destination rectangle under the current transform.
Crop coordinates truncate to source pixels. An out-of-bounds crop or invalid
destination raises `ArgumentError`. Capture a copy of the image pixels. The
recorder must remain open.
"""
function drawImage(rctx::RecordingContext, image::Image, src::Rect,
    dest::Rect)
    drawImage(
        rctx, image,
        src.x, src.y, src.w, src.h, dest.x, dest.y, dest.w, dest.h)
    return nothing
end

# ---------- text (D030 §3: lowered to outline paths at record time) ----------

"""
    fillText(rctx::RecordingContext, text::String, at::Vec2)

Capture text at the supplied canvas position and fill glyphs relative to the
current text baseline. Use the active font, alignment and paint. An unset font
raises `ArgumentError`. The recorder must remain open.
"""
function fillText(rctx::RecordingContext, text::String, at::Vec2)
    _recCheck(rctx)
    font = _recFont(rctx)
    var_at = at
    if rctx.textBaseline === MiddleBaseline
        var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
            (ascent(font.typeface) - descent(font.typeface)) /
            Float32(2) * scale(font))))
    elseif rctx.textBaseline === AlphabeticBaseline
        var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
            ascent(font.typeface) * scale(font))))
    elseif rctx.textBaseline === IdeographicBaseline ||
        rctx.textBaseline === BottomBaseline
        var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
            (ascent(font.typeface) - descent(font.typeface)) *
            scale(font))))
    end
    paint = _snapPaint(rctx.fillStyle)
    tform = rctx.mat * translate(var_at)
    arr = typeset(font, text; hAlign = rctx.textAlign)
    spanPaths = computePaths(arr)
    _recWrap(rctx, function()
        for spanPath in spanPaths
            push!(rctx.ops,
                FillOp(copy(spanPath), copy(paint), tform, NonZero))
        end
        return nothing
    end)
    return nothing
end

"""
    fillText(rctx::RecordingContext, text::String, x::Float32, y::Float32)

Capture text at the supplied canvas position and fill glyphs relative to the
current text baseline. Use the active font, alignment and paint. An unset font
raises `ArgumentError`. The recorder must remain open.
"""
function fillText(rctx::RecordingContext, text::String, x::Float32,
    y::Float32)
    fillText(rctx, text, Vec2(x, y))
    return nothing
end
"""
    fillText(rctx::RecordingContext, text::String, x::Real, y::Real)

Capture text at the supplied canvas position and fill glyphs relative to the
current text baseline. Use the active font, alignment and paint. An unset font
raises `ArgumentError`. The recorder must remain open.
"""
fillText(rctx::RecordingContext, text::String, x::Real, y::Real) =
    fillText(rctx, text, Vec2(x, y))

"""
    strokeText(rctx::RecordingContext, text::String, at::Vec2)

Capture text at the supplied canvas position and stroke glyph outlines relative
to the alphabetic baseline. Use the active font, alignment and paint. An unset
font raises `ArgumentError`. The recorder must remain open.
"""
function strokeText(rctx::RecordingContext, text::String, at::Vec2)
    _recCheck(rctx)
    paint = _paintForDraw(_snapPaint(rctx.strokeStyle))
    font = _recFont(rctx)
    var_at = Vec2(at.x, at.y - Float32(roundHalfAway(
        ascent(font.typeface) * scale(font))))
    tform = rctx.mat * translate(var_at)
    arr = typeset(font, text; hAlign = rctx.textAlign)
    spanPaths = computePaths(arr)
    _recWrap(rctx, function()
        for spanPath in spanPaths
            push!(rctx.ops, StrokeOp(
                copy(spanPath), paint, tform, rctx.lineWidth,
                rctx.lineCap, rctx.lineJoin, rctx.miterLimit,
                copy(rctx.lineDash)))
        end
        return nothing
    end)
    return nothing
end

"""
    strokeText(rctx::RecordingContext, text::String, x::Float32, y::Float32)

Capture text at the supplied canvas position and stroke glyph outlines relative
to the alphabetic baseline. Use the active font, alignment and paint. An unset
font raises `ArgumentError`. The recorder must remain open.
"""
function strokeText(rctx::RecordingContext, text::String, x::Float32,
    y::Float32)
    strokeText(rctx, text, Vec2(x, y))
    return nothing
end
"""
    strokeText(rctx::RecordingContext, text::String, x::Real, y::Real)

Capture text at the supplied canvas position and stroke glyph outlines relative
to the alphabetic baseline. Use the active font, alignment and paint. An unset
font raises `ArgumentError`. The recorder must remain open.
"""
strokeText(rctx::RecordingContext, text::String, x::Real, y::Real) =
    strokeText(rctx, text, Vec2(x, y))

"""
    measureText(rctx::RecordingContext, text::String)

Measure the horizontal typeset width in pixels. A missing font raises
`ArgumentError`. The recorder must remain open.
"""
function measureText(rctx::RecordingContext, text::String)
    _recCheck(rctx)
    font = _recFont(rctx)
    bounds = layoutBounds(typeset(font, text))
    return TextMetrics(bounds.x)
end

"""
    setLineDash(rctx::RecordingContext, lineDash::Vector{Float32})

Mirror of Context.setLineDash (copy semantics — the recorder stores its own
dash vector, as Context does).
"""
function setLineDash(rctx::RecordingContext, lineDash::Vector{Float32})
    _recCheck(rctx)
    rctx.lineDash = copy(lineDash)
    return nothing
end

"""
    getLineDash(rctx::RecordingContext)

Mirror of Context.getLineDash (returns a copy of the stored vector).
"""
getLineDash(rctx::RecordingContext) = copy(rctx.lineDash)

# ---------- replay (CPU) ----------

"""
    _replayPaint(paint::Paint, canvas::Mat3)

Return a validated paint copy in replay coordinates. Preserve the projection of
a linear gradient under an affine canvas transform.
"""
function _replayPaint(paint::Paint, canvas::Mat3)
    result = _paintForDraw(paint)
    result.gradientHandlePositions = [canvas*p for p in paint.gradientHandlePositions]
    if paint.kind === LinearGradientPaint && canvas != mat3()
        # A gradient axis transforms as a covector, not as a geometric segment.
        axis=paint.gradientHandlePositions[2]-paint.gradientHandlePositions[1]
        inv=inverse(canvas)
        normal=Vec2(inv[1,1]*axis.x+inv[1,2]*axis.y,
            inv[2,1]*axis.x+inv[2,2]*axis.y)/dot(axis,axis)
        result.gradientHandlePositions[2]=result.gradientHandlePositions[1]+normal/dot(normal,normal)
    end
    result.imageMat = canvas*paint.imageMat
    result
end

"""
    _pictureMask(clips,canvas,width,height)

Rasterize the intersection of the picture’s saved clips at the replay size.
Return `nothing` for an empty clip list.
"""
function _pictureMask(clips,canvas,width,height)
    isempty(clips) && return nothing
    mask = newImage(width,height)
    for (i,c) in enumerate(clips)
        paint = Paint(rgba(255,255,255,255); blendMode=i == 1 ? OverwriteBlend : MaskBlend)
        fillPath(mask,c.path,paint;transform=canvas*c.transform,windingRule=c.windingRule)
    end
    return mask
end

"""
    drawPicture(image::Image, picture::Picture; tform::Mat3 = mat3())

Replay a picture into the existing image. The ratio of image pixels to logical
picture units sets the outer scale, and `tform` acts in picture space. Groups
left open by the author remain uncomposited.
"""
function drawPicture(image::Image, picture::Picture; tform::Mat3 = mat3())
    sx = Float32(image.width) / Float32(picture.size.x)
    sy = Float32(image.height) / Float32(picture.size.y)
    canvas = scale(Vec2(sx, sy)) * tform
    stack = Image[image]
    groupOpacity = Float32[Float32(1)]
    for op in picture.ops
        if op isa FillOp
            fillPath(stack[end], op.path, _replayPaint(op.paint,canvas),
                transform = canvas * op.tform, windingRule = op.windingRule)
        elseif op isa StrokeOp
            strokePath(stack[end], op.path, _replayPaint(op.paint,canvas),
                transform = canvas * op.tform, strokeWidth = op.width,
                lineCap = op.cap, lineJoin = op.join, miterLimit =
                op.miterLimit, dashes = op.dashes)
        elseif op isa ClearOp
            mask = _pictureMask(op.clips,canvas,image.width,image.height)
            _clearRect!(stack[end],op.r,canvas*op.tform,mask)
        elseif op isa DrawImageOp
            p = newPath()
            rect(p, op.r)
            fillPath(stack[end], p,
                Paint(op.image, imageMat = canvas * op.imageMat),
                transform = canvas * op.tform)
        elseif op isa GroupStart
            push!(stack, newImage(image.width, image.height))
            push!(groupOpacity, op.opacity)
        else # GroupEnd
            scratch = pop!(stack)
            opa = pop!(groupOpacity)
            if opa != Float32(1)
                applyOpacity(scratch, opa)
            end
            mask = _pictureMask(op.clips,canvas,image.width,image.height)
            if mask !== nothing
                draw(scratch, mask; blendMode = MaskBlend)
            end
            draw(stack[end], scratch)
        end
    end
    return nothing
end

"""
    _rectPath(r::Rect)

Allocate a closed path with the rectangle’s coordinates.
"""
_rectPath(r::Rect) = (p = newPath(); rect(p, r); p)
