# ---------- paths ----------
# Path coordinates are continuous, zero-based, and y-down. Commands and
# their parameters are stored as Float32. Malformed input raises ArgumentError.

"""
    PATH_EPSILON

Tolerance for near-coincident path points and near-full arc sweeps.
"""
const PATH_EPSILON = Float32(0.0001 * pi)

"""
    PI_F

π in Float32 radians for path geometry.
"""
const PI_F = Float32(pi)

"""
    TAU_F

One full turn in Float32 radians.
"""
const TAU_F = 2f0 * PI_F

"""
    WindingRule

Fill rule whose `value` is 0 for nonzero winding or 1 for odd crossing parity.
"""
struct WindingRule
    value::Int
end

"""
    NonZero

Fill a point when its signed winding count is nonzero.
"""
const NonZero = WindingRule(0)

"""
    EvenOdd

Fill a point when its crossing count is odd.
"""
const EvenOdd = WindingRule(1)

"""
    PathCommandKind

Path command tag with a stable ordinal from 0 through 18. A command buffer
stores the tag followed by its parameters, all in Float32.
"""
@enum PathCommandKind begin
    Close
    Move
    LineTo
    HLine
    VLine
    Cubic
    SCubic
    Quad
    TQuad
    Arc
    RMove
    RLine
    RHLine
    RVLine
    RCubic
    RSCubic
    RQuad
    RTQuad
    RArc
end

"""
    kindFloat(kind::PathCommandKind)

Return the Float32 tag stored in the path command buffer.
"""
kindFloat(kind::PathCommandKind) = Float32(Int(kind))

"""
    isRelative(kind::PathCommandKind)

Return whether a command takes coordinates relative to its starting point.
"""
function isRelative(kind::PathCommandKind)
    r = (RMove, RLine, RHLine, RVLine, RCubic, RSCubic, RQuad, RTQuad, RArc)
    return any(kind === k for k in r)
end

"""
    parameterCount(kind::PathCommandKind)

Return the number of Float32 parameters following the command tag.
"""
function parameterCount(kind::PathCommandKind)
    kind === Close && return 0
    (kind === Move || kind === LineTo || kind === RMove || kind === RLine ||
        kind === TQuad || kind === RTQuad) && return 2
    (kind === HLine || kind === VLine || kind === RHLine ||
        kind === RVLine) && return 1
    (kind === Cubic || kind === RCubic) && return 6
    (kind === SCubic || kind === RSCubic || kind === Quad ||
        kind === RQuad) && return 4
    (kind === Arc || kind === RArc) && return 7
    # PathCommandKind is a closed enum; every value is covered above.
    return 0
end

"""
    Path

Mutable path with an owned command buffer. Each record starts with a
Float32 tag and includes exactly the number of parameters for that tag.
The path builders use `start` as the current subpath origin and `at` as
the current point.
"""
mutable struct Path
    commands::Vector{Float32}
    start::Vec2
    at::Vec2
end

"""
    newPath()

Create a path with an empty command buffer and both cursor points at the origin.
"""
newPath() = Path(Float32[], Vec2(), Vec2())

"""
    copy(path::Path)

Return a path with independent command storage and the same cursor points.
"""
Base.copy(path::Path) = Path(copy(path.commands), path.start, path.at)

# --------------------------------------------------------------------------
# Command builders
# --------------------------------------------------------------------------

"""
    addPath(path::Path, other::Path)

Append the commands from `other` to `path` and preserve its cursor.
"""
function addPath(path::Path, other::Path)
    append!(path.commands, other.commands)
    return nothing
end

"""
    closePath(path::Path)

Append a close command and reset the cursor to the subpath origin.
"""
function closePath(path::Path)
    push!(path.commands, kindFloat(Close))
    path.at = path.start
    return nothing
end

"""
    moveTo(path::Path, x::Float32, y::Float32)

Begin a subpath at `(x, y)` and make it both the current point and subpath origin.
"""
function moveTo(path::Path, x::Float32, y::Float32)
    push!(path.commands, kindFloat(Move), x, y)
    p_ = Vec2(x, y)
    path.start = p_
    path.at = p_
    return nothing
end
"""
    moveTo(path::Path, v::Vec2)

Use `v` as the new subpath origin and current point.
"""
moveTo(path::Path, v::Vec2) = moveTo(path, v.x, v.y)

"""
    moveTo(path::Path, x::Real, y::Real)

Convert the coordinates to Float32 and start a subpath there.
"""
moveTo(path::Path, x::Real, y::Real) = moveTo(path, Float32(x), Float32(y))

"""
    lineTo(path::Path, x::Float32, y::Float32)

Append a line to `(x, y)` and advance the current point.
"""
function lineTo(path::Path, x::Float32, y::Float32)
    push!(path.commands, kindFloat(LineTo), x, y)
    path.at = Vec2(x, y)
    return nothing
end
"""
    lineTo(path::Path, v::Vec2)

Append a line to `v` and advance the current point.
"""
lineTo(path::Path, v::Vec2) = lineTo(path, v.x, v.y)

"""
    lineTo(path::Path, x::Real, y::Real)

Convert the endpoint to Float32 and append a line to it.
"""
lineTo(path::Path, x::Real, y::Real) = lineTo(path, Float32(x), Float32(y)) # T014

"""
    bezierCurveTo(path::Path, x1::Float32, y1::Float32, x2::Float32, y2::Float32, x3::Float32, y3::Float32)

Append a cubic Bézier from the current point through the two supplied
controls. Advance the current point to `(x3, y3)`.
"""
function bezierCurveTo(path::Path, x1::Float32, y1::Float32, x2::Float32, y2::Float32, x3::Float32, y3::Float32)
    push!(path.commands, kindFloat(Cubic), x1, y1, x2, y2, x3, y3)
    path.at = Vec2(x3, y3)
    return nothing
end
"""
    bezierCurveTo(path::Path, c1::Vec2, c2::Vec2, to::Vec2)

Append a cubic with controls `c1` and `c2`, and advance to `to`.
"""
bezierCurveTo(path::Path, c1::Vec2, c2::Vec2, to::Vec2) =
    bezierCurveTo(path, c1.x, c1.y, c2.x, c2.y, to.x, to.y)

"""
    bezierCurveTo(path::Path, x1::Real, y1::Real, x2::Real, y2::Real, x3::Real, y3::Real)

Convert the cubic's controls and endpoint to Float32, then append the curve.
"""
bezierCurveTo(path::Path, x1::Real, y1::Real, x2::Real, y2::Real,
    x3::Real, y3::Real) = # T014
    bezierCurveTo(path, Float32(x1), Float32(y1), Float32(x2), Float32(y2),
        Float32(x3), Float32(y3))

"""
    quadraticCurveTo(path::Path, x1::Float32, y1::Float32, x2::Float32, y2::Float32)

Append a quadratic Bézier with control `(x1, y1)` and advance to `(x2, y2)`.
"""
function quadraticCurveTo(path::Path, x1::Float32, y1::Float32, x2::Float32, y2::Float32)
    push!(path.commands, kindFloat(Quad), x1, y1, x2, y2)
    path.at = Vec2(x2, y2)
    return nothing
end
"""
    quadraticCurveTo(path::Path, c::Vec2, to::Vec2)

Append a quadratic with control `c` and advance to `to`.
"""
quadraticCurveTo(path::Path, c::Vec2, to::Vec2) =
    quadraticCurveTo(path, c.x, c.y, to.x, to.y)

"""
    quadraticCurveTo(path::Path, x1::Real, y1::Real, x2::Real, y2::Real)

Convert the quadratic's control and endpoint to Float32, then append the curve.
"""
quadraticCurveTo(path::Path, x1::Real, y1::Real, x2::Real, y2::Real) = # T014
    quadraticCurveTo(path, Float32(x1), Float32(y1), Float32(x2), Float32(y2))

"""
    ellipticalArcTo(path::Path, rx::Float32, ry::Float32, xAxisRotation::Float32, largeArcFlag::Bool, sweepFlag::Bool, x::Float32, y::Float32)

Append an SVG elliptical arc and advance to `(x, y)`. The radii are in path
units and `xAxisRotation` is in degrees. The flags choose the longer arc
and the positive sweep direction, respectively, when set.
"""
function ellipticalArcTo(path::Path, rx::Float32, ry::Float32, xAxisRotation::Float32, largeArcFlag::Bool, sweepFlag::Bool, x::Float32, y::Float32)
    push!(path.commands, kindFloat(Arc), rx, ry, xAxisRotation,
        Float32(largeArcFlag), Float32(sweepFlag), x, y)
    path.at = Vec2(x, y)
    return nothing
end
"""
    ellipticalArcTo(path::Path, rx::Real, ry::Real, xAxisRotation::Real, largeArcFlag::Bool, sweepFlag::Bool, x::Real, y::Real)

Convert the radii, rotation in degrees and endpoint to Float32, then append
the arc using the supplied SVG flags.
"""
ellipticalArcTo(path::Path, rx::Real, ry::Real, xAxisRotation::Real,
    largeArcFlag::Bool, sweepFlag::Bool, x::Real, y::Real) = # T014
    ellipticalArcTo(path, Float32(rx), Float32(ry), Float32(xAxisRotation),
        largeArcFlag, sweepFlag, Float32(x), Float32(y))

"""
    arc(path::Path, x::Float32, y::Float32, r::Float32, a0::Float32, a1::Float32; ccw::Bool=false)

Append a circular arc centered at `(x, y)`. Angles `a0` and `a1` are in
radians. Connect the current point to the start of the arc if needed.
A negative radius raises `ArgumentError`. A zero radius leaves the path unchanged.
"""
function arc(path::Path, x::Float32, y::Float32, r::Float32, a0::Float32, a1::Float32; ccw::Bool = false)
    if r < 0f0
        throw(ArgumentError("Invalid arc, negative radius: $(r)"))
    elseif r == 0f0 # radius zero: do nothing
        return nothing
    end
    dx = r * cos(a0)
    dy = r * sin(a0)
    x0 = x + dx
    y0 = y + dy
    cw = !ccw
    if isempty(path.commands)
        moveTo(path, x0, y0)
    elseif abs(path.at.x - x0) > PATH_EPSILON || abs(path.at.y - y0) > PATH_EPSILON
        lineTo(path, x0, y0)
    end
    angle = ccw ? (a0 - a1) : (a1 - a0)
    if angle < 0f0
        # Wrap a negative sweep to the corresponding positive angle.
        angle = rem(angle, TAU_F) + TAU_F
    end
    if angle > TAU_F - PATH_EPSILON
        # Full circle: two half arcs.
        ellipticalArcTo(path, r, r, 0f0, true, cw, x - dx, y - dy)
        path.at = Vec2(x0, y0)
        ellipticalArcTo(path, r, r, 0f0, true, cw, path.at.x, path.at.y)
    elseif angle > PATH_EPSILON
        px = x + r * cos(a1)
        py = y + r * sin(a1)
        path.at = Vec2(px, py)
        ellipticalArcTo(path, r, r, 0f0, angle >= PI_F, cw, path.at.x, path.at.y)
    end
    return nothing
end
"""
    arc(path::Path, pos::Vec2, r::Float32, a::Vec2; ccw::Bool=false)

Append an arc with center `pos` and endpoint angles `a.x` and `a.y` in radians.
"""
arc(path::Path, pos::Vec2, r::Float32, a::Vec2; ccw::Bool = false) =
    arc(path, pos.x, pos.y, r, a.x, a.y; ccw = ccw)
"""
    arc(path::Path, x::Real, y::Real, r::Real, a0::Real, a1::Real; ccw::Bool=false)

Convert the center, radius and angles to Float32 before appending a circular arc.
"""
arc(path::Path, x::Real, y::Real, r::Real, a0::Real, a1::Real; ccw::Bool = false) = # T014
    arc(path, Float32(x), Float32(y), Float32(r), Float32(a0), Float32(a1); ccw = ccw)

"""
    arcTo(path::Path, x1::Float32, y1::Float32, x2::Float32, y2::Float32, r::Float32)

Append a circular arc tangent to the lines from the current point to
`(x1, y1)` and from there to `(x2, y2)`. Advance to the second tangent point.
A negative radius raises `ArgumentError`.
"""
function arcTo(path::Path, x1::Float32, y1::Float32, x2::Float32, y2::Float32, r::Float32)
    if r < 0f0
        throw(ArgumentError("Invalid arc, negative radius: $(r)"))
    end
    x0 = path.at.x
    y0 = path.at.y
    x21 = x2 - x1
    y21 = y2 - y1
    x01 = x0 - x1
    y01 = y0 - y1
    l01_2 = x01 * x01 + y01 * y01
    if isempty(path.commands)
        moveTo(path, x0, y0)
    elseif !(l01_2 > PATH_EPSILON)
        # (x1, y1) coincides with (x0, y0): do nothing.
        return nothing
    elseif !(abs(y01 * x21 - y21 * x01) > PATH_EPSILON) || r == 0f0
        lineTo(path, x1, y1)
        return nothing
    end
    x20 = x2 - x0
    y20 = y2 - y0
    l21_2 = x21 * x21 + y21 * y21
    l20_2 = x20 * x20 + y20 * y20
    l21 = sqrt(l21_2)
    l01 = sqrt(l01_2)
    l = r * tan((PI_F - acos((l21_2 + l01_2 - l20_2) / (2 * l21 * l01))) / 2)
    t01 = l / l01
    t21 = l / l21
    if abs(t01 - 1f0) > PATH_EPSILON
        lineTo(path, x1 + t01 * x01, y1 + t01 * y01)
    end
    px = x1 + t21 * x21
    py = y1 + t21 * y21
    path.at = Vec2(px, py)
    ellipticalArcTo(path, r, r, 0f0, false, y01 * x20 > x01 * y20, path.at.x, path.at.y)
    return nothing
end
"""
    arcTo(path::Path, a::Vec2, b::Vec2, r::Float32)

Use `a` as the corner and `b` to set the outgoing direction of a tangent arc.
"""
arcTo(path::Path, a::Vec2, b::Vec2, r::Float32) = arcTo(path, a.x, a.y, b.x, b.y, r)

"""
    arcTo(path::Path, x1::Real, y1::Real, x2::Real, y2::Real, r::Real)

Convert the corner, next point and radius to Float32, then append a tangent arc.
"""
arcTo(path::Path, x1::Real, y1::Real, x2::Real, y2::Real, r::Real) = # T014
    arcTo(path, Float32(x1), Float32(y1), Float32(x2), Float32(y2), Float32(r))

"""
    rect(path::Path, x::Float32, y::Float32, w::Float32, h::Float32; clockwise::Bool=true)

Append a closed rectangle with corner `(x, y)` and size `(w, h)`. Set
`clockwise=false` to reverse its contribution to the signed winding count.
"""
function rect(path::Path, x::Float32, y::Float32, w::Float32, h::Float32; clockwise::Bool = true)
    if clockwise
        moveTo(path, x, y)
        lineTo(path, x + w, y)
        lineTo(path, x + w, y + h)
        lineTo(path, x, y + h)
    else
        moveTo(path, x, y)
        lineTo(path, x, y + h)
        lineTo(path, x + w, y + h)
        lineTo(path, x + w, y)
    end
    closePath(path)
    return nothing
end
rect(path::Path, r::Rect; clockwise::Bool = true) =
    rect(path, r.x, r.y, r.w, r.h; clockwise = clockwise)
rect(path::Path, x::Real, y::Real, w::Real, h::Real; clockwise::Bool = true) = # T014
    rect(path, Float32(x), Float32(y), Float32(w), Float32(h); clockwise = clockwise)

"""
    SPLINE_CIRCLE_K

Control-point offset per unit radius for a cubic approximation of a quarter circle.
"""
const SPLINE_CIRCLE_K = 4.0 * (-1.0 + sqrt(2.0)) / 3

"""
    roundedRect(path::Path, x::Float32, y::Float32, w::Float32, h::Float32, nw::Float32, ne::Float32, se::Float32, sw::Float32; clockwise::Bool=true)

Append a closed rounded rectangle with its four corner radii in path units.
Clamp each radius between zero and half the shorter side. All-zero radii
produce a rectangular contour.
"""
function roundedRect(path::Path, x::Float32, y::Float32, w::Float32, h::Float32, nw::Float32, ne::Float32, se::Float32, sw::Float32; clockwise::Bool = true)
    maxRadius = min(w / 2f0, h / 2f0)
    nw = max(0f0, min(nw, maxRadius))
    ne = max(0f0, min(ne, maxRadius))
    se = max(0f0, min(se, maxRadius))
    sw = max(0f0, min(sw, maxRadius))
    if nw == 0f0 && ne == 0f0 && se == 0f0 && sw == 0f0
        rect(path, x, y, w, h; clockwise = clockwise)
        return nothing
    end
    s = SPLINE_CIRCLE_K # Float64
    t1 = Vec2(x + nw, y)
    t2 = Vec2(x + w - ne, y)
    r1 = Vec2(x + w, y + ne)
    r2 = Vec2(x + w, y + h - se)
    b1 = Vec2(x + w - se, y + h)
    b2 = Vec2(x + sw, y + h)
    l1 = Vec2(x, y + h - sw)
    l2 = Vec2(x, y + nw)
    t1h = t1 + Vec2(Float32(-Float64(nw) * s), 0f0)
    t2h = t2 + Vec2(Float32(Float64(ne) * s), 0f0)
    r1h = r1 + Vec2(0f0, Float32(-Float64(ne) * s))
    r2h = r2 + Vec2(0f0, Float32(Float64(se) * s))
    b1h = b1 + Vec2(Float32(Float64(se) * s), 0f0)
    b2h = b2 + Vec2(Float32(-Float64(sw) * s), 0f0)
    l1h = l1 + Vec2(0f0, Float32(Float64(sw) * s))
    l2h = l2 + Vec2(0f0, Float32(-Float64(nw) * s))
    if clockwise
        moveTo(path, t1)
        lineTo(path, t2)
        bezierCurveTo(path, t2h, r1h, r1)
        lineTo(path, r2)
        bezierCurveTo(path, r2h, b1h, b1)
        lineTo(path, b2)
        bezierCurveTo(path, b2h, l1h, l1)
        lineTo(path, l2)
        bezierCurveTo(path, l2h, t1h, t1)
    else
        moveTo(path, t1)
        bezierCurveTo(path, t1h, l2h, l2)
        lineTo(path, l1)
        bezierCurveTo(path, l1h, b2h, b2)
        lineTo(path, b1)
        bezierCurveTo(path, b1h, r2h, r2)
        lineTo(path, r1)
        bezierCurveTo(path, r1h, t2h, t2)
        lineTo(path, t1)
    end
    closePath(path)
    return nothing
end
roundedRect(path::Path, r::Rect, nw::Float32, ne::Float32, se::Float32, sw::Float32; clockwise::Bool = true) =
    roundedRect(path, r.x, r.y, r.w, r.h, nw, ne, se, sw; clockwise = clockwise)
roundedRect(path::Path, x::Real, y::Real, w::Real, h::Real, nw::Real, ne::Real,
    se::Real, sw::Real; clockwise::Bool = true) = # T014
    roundedRect(path, Float32(x), Float32(y), Float32(w), Float32(h),
        Float32(nw), Float32(ne), Float32(se), Float32(sw); clockwise = clockwise)

"""
    ellipse(path::Path, cx::Float32, cy::Float32, rx::Float32, ry::Float32)

Append a closed ellipse with center `(cx, cy)` and radii `(rx, ry)`,
approximated by four cubic Bézier segments.
"""
function ellipse(path::Path, cx::Float32, cy::Float32, rx::Float32, ry::Float32)
    magicX = SPLINE_CIRCLE_K * Float64(rx)
    magicY = SPLINE_CIRCLE_K * Float64(ry)
    cx6 = Float64(cx); cy6 = Float64(cy)
    moveTo(path, cx + rx, cy)
    bezierCurveTo(path, cx + rx, Float32(cy6 + magicY), Float32(cx6 + magicX),
        cy + ry, cx, cy + ry)
    bezierCurveTo(path, Float32(cx6 - magicX), cy + ry, cx - rx,
        Float32(cy6 + magicY), cx - rx, cy)
    bezierCurveTo(path, cx - rx, Float32(cy6 - magicY), Float32(cx6 - magicX),
        cy - ry, cx, cy - ry)
    bezierCurveTo(path, Float32(cx6 + magicX), cy - ry, cx + rx,
        Float32(cy6 - magicY), cx + rx, cy)
    closePath(path)
    return nothing
end
ellipse(path::Path, c::Vec2, rx::Float32, ry::Float32) = ellipse(path, c.x, c.y, rx, ry)
ellipse(path::Path, cx::Real, cy::Real, rx::Real, ry::Real) = # T014
    ellipse(path, Float32(cx), Float32(cy), Float32(rx), Float32(ry))

"""Add a circle as an ellipse with equal radii."""
circle(path::Path, cx::Float32, cy::Float32, r::Float32) = ellipse(path, cx, cy, r, r)
circle(path::Path, c::Circle) = ellipse(path, c.pos.x, c.pos.y, c.radius, c.radius)
circle(path::Path, cx::Real, cy::Real, r::Real) = # T014
    ellipse(path, Float32(cx), Float32(cy), Float32(r), Float32(r))

"""
    polygon(path::Path, x::Float32, y::Float32, size::Float32, sides::Int)

Append a closed regular polygon of circumradius `size` centered at `(x, y)`.
The first vertex points up. Fewer than three sides raises `ArgumentError`.
"""
function polygon(path::Path, x::Float32, y::Float32, size::Float32, sides::Int)
    if sides <= 2
        throw(ArgumentError("Invalid polygon sides value"))
    end
    moveTo(path, x + size * sin(0f0), y - size * cos(0f0))
    for side in 1:(sides - 1)
        lineTo(path,
            x + size * sin(Float32(side) * 2f0 * PI_F / Float32(sides)),
            y - size * cos(Float32(side) * 2f0 * PI_F / Float32(sides)))
    end
    closePath(path)
    return nothing
end
polygon(path::Path, pos::Vec2, size::Float32, sides::Int) =
    polygon(path, pos.x, pos.y, size, sides)
polygon(path::Path, x::Real, y::Real, size::Real, sides::Int) = # T014
    polygon(path, Float32(x), Float32(y), Float32(size), sides)

# --------------------------------------------------------------------------
# SVG path parsing
# --------------------------------------------------------------------------

"""
    PATH_COMMAND_LETTERS

ASCII command letters in `PathCommandKind` ordinal order, with `Z` also
representing the equivalent lowercase close command.
"""
const PATH_COMMAND_LETTERS = "ZMLHVCSQTAmlhvcsqta"

"""
    PATH_NUMBER

Match a signed SVG decimal or exponent at the supplied byte offset.
"""
const PATH_NUMBER = r"\G[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?"a

"""
    _path_command(byte::UInt8)

Return the command kind for an ASCII letter or `nothing` for another byte.
"""
function _path_command(byte::UInt8)
    byte == UInt8('z') && return Close
    index = findfirst(==(byte), codeunits(PATH_COMMAND_LETTERS))
    return isnothing(index) ? nothing : PathCommandKind(index - 1)
end

"""
    _path_skip_space(bytes, i::Int)

Return the first byte index at or after `i` beyond SVG whitespace.
"""
function _path_skip_space(bytes, i::Int)
    while i <= length(bytes) && bytes[i] in (0x09, 0x0a, 0x0c, 0x0d, 0x20)
        i += 1
    end
    return i
end

"""
    _path_skip_separator(bytes, i::Int)

Skip SVG whitespace and at most one comma between path parameters.
"""
function _path_skip_separator(bytes, i::Int)
    i = _path_skip_space(bytes, i)
    if i <= length(bytes) && bytes[i] == UInt8(',')
        i = _path_skip_space(bytes, i + 1)
    end
    return i
end

"""
    parsePath(path::String)

Parse absolute and relative SVG path commands into the path's Float32
command buffer. Repeated parameter groups and compact arc flags are
accepted. Invalid commands, incomplete groups and nonfinite coordinates
raise `ArgumentError`.
"""
function parsePath(path::String)
    result = newPath()
    bytes = codeunits(path)
    i = _path_skip_space(bytes, 1)
    while i <= length(bytes)
        command = _path_command(bytes[i])
        isnothing(command) && throw(ArgumentError("Invalid path command at byte $i"))
        if isempty(result.commands) && command !== Move && command !== RMove
            throw(ArgumentError("Invalid path, expected a move command"))
        end
        i = _path_skip_space(bytes, i + 1)
        if command === Close
            push!(result.commands, kindFloat(command))
            continue
        end

        count = parameterCount(command)
        arc = command === Arc || command === RArc
        while true
            push!(result.commands, kindFloat(command))
            for parameter in 1:count
                previous = i
                parameter > 1 && (i = _path_skip_separator(bytes, i))
                i <= length(bytes) || throw(ArgumentError("Invalid path, incomplete parameter group"))
                if arc && parameter in (4, 5)
                    parameter == 4 && i == previous &&
                        throw(ArgumentError("Invalid path, expected a separator before the arc flags"))
                    flag = bytes[i]
                    flag in (UInt8('0'), UInt8('1')) ||
                        throw(ArgumentError("Invalid path arc flag at byte $i"))
                    push!(result.commands, flag == UInt8('1') ? 1f0 : 0f0)
                    i += 1
                else
                    token = match(PATH_NUMBER, path, i)
                    isnothing(token) && throw(ArgumentError("Invalid path number at byte $i"))
                    value = tryparse(Float32, token.match)
                    (isnothing(value) || !isfinite(value)) &&
                        throw(ArgumentError("Invalid path, expected a finite Float32 at byte $i"))
                    push!(result.commands, value)
                    i += ncodeunits(token.match)
                end
            end
            i = _path_skip_space(bytes, i)
            (i > length(bytes) || !isnothing(_path_command(bytes[i]))) && break
            i = _path_skip_separator(bytes, i)
            command = command === Move ? LineTo : command === RMove ? RLine : command
        end
    end
    return result
end

"""
    transform(path::Path, mat::Mat3)

Transform the command buffer in place. A leading relative move becomes
absolute. Subsequent relative coordinates use the matrix's linear part,
and arc radii use its diagonal scale entries. The builder cursor is preserved.
"""
function transform(path::Path, mat::Mat3)
    if mat == mat3()
        return nothing
    end
    if !isempty(path.commands) && path.commands[1] == kindFloat(RMove)
        path.commands[1] = kindFloat(Move)
    end
    i = 1
    # Relative commands use the linear part of the transform.
    lin = Mat3((mat.data[1:6]..., Float32(0), Float32(0), mat.data[9]))
    while i <= length(path.commands)
        command = PathCommandKind(Int(path.commands[i]))
        i += 1
        m = isRelative(command) ? lin : mat
        if command === Close
            # nothing to transform
        elseif command === Move || command === LineTo || command === RMove ||
            command === RLine || command === TQuad || command === RTQuad
            v = m * Vec2(path.commands[i], path.commands[i + 1])
            path.commands[i] = v.x
            path.commands[i + 1] = v.y
        elseif command === HLine || command === RHLine
            path.commands[i] = (m * Vec2(path.commands[i], 0f0)).x
        elseif command === VLine || command === RVLine
            path.commands[i] = (m * Vec2(0f0, path.commands[i])).y
        elseif command === Cubic || command === RCubic
            c1 = m * Vec2(path.commands[i], path.commands[i + 1])
            c2 = m * Vec2(path.commands[i + 2], path.commands[i + 3])
            to = m * Vec2(path.commands[i + 4], path.commands[i + 5])
            path.commands[i:i + 5] =
                [c1.x, c1.y, c2.x, c2.y, to.x, to.y]
        elseif command === SCubic || command === RSCubic ||
            command === Quad || command === RQuad
            c = m * Vec2(path.commands[i], path.commands[i + 1])
            to = m * Vec2(path.commands[i + 2], path.commands[i + 3])
            path.commands[i:i + 3] = [c.x, c.y, to.x, to.y]
        elseif command === Arc || command === RArc
            # Only the scales apply to the radii; the endpoint transforms
            # like a point (with the translation zeroed for relative arcs).
            r2 = scale(Vec2(mat.data[1], mat.data[5])) *
                Vec2(path.commands[i], path.commands[i + 1])
            to = m * Vec2(path.commands[i + 5], path.commands[i + 6])
            path.commands[i] = r2.x
            path.commands[i + 1] = r2.y
            path.commands[i + 5] = to.x
            path.commands[i + 6] = to.y
        end
        i += parameterCount(command)
    end
    return nothing
end

# --------------------------------------------------------------------------
# Commands -> shapes (polygonal approximation)
# --------------------------------------------------------------------------

"""
    pixelScale(m::Mat3)

Return the larger length of the two transformed basis vectors.
"""
function pixelScale(m::Mat3)
    return max(length(Vec2(m[1, 1], m[1, 2])),
        length(Vec2(m[2, 1], m[2, 2])))
end

"""
    PIXEL_ERROR_MARGIN

Target geometric error in output pixels when flattening a path.
"""
const PIXEL_ERROR_MARGIN = Float32(0.2)

"""
    addSegment!(shape::Vector{Vec2}, at::Vec2, to::Vec2)

Append a segment to the contour. Skip zero-length segments and reuse an
adjacent vertex when it equals the new segment's start.
"""
function addSegment!(shape::Vector{Vec2}, at::Vec2, to::Vec2)
    if at - to != Vec2(0f0, 0f0)
        if isempty(shape) || shape[end] != at
            push!(shape, at)
        end
        push!(shape, to)
    end
    return nothing
end

"""
    addCubic!(shape::Vector{Vec2}, at::Vec2, c1::Vec2, c2::Vec2, to::Vec2, errorMarginSq::Float32)

Append a cubic Bézier as line segments using the squared error tolerance
in path units. Raise `ArgumentError` if subdivision exhausts Float32 precision.
"""
function addCubic!(shape::Vector{Vec2}, at::Vec2, c1::Vec2, c2::Vec2, to::Vec2, errorMarginSq::Float32)
    function compute(t::Float32)
        t2 = t * t
        t3 = t2 * t
        return at * (-t3 + 3t2 - 3t + 1f0) + c1 * (3t3 - 6t2 + 3t) +
            c2 * (-3t3 + 3t2) + to * t3
    end
    function computeDeriv(t::Float32)
        t2 = t * t
        return at * (-3t2 + 6t - 3f0) + c1 * (9t2 - 12t + 3f0) +
            c2 * (-9t2 + 6t) + to * (3 * t2)
    end
    step = 1f0
    t = 0f0
    prev = at
    next = compute(t + step)
    halfway = compute(t + step / 2f0)
    while true
        step <= eps(Float32) && throw(ArgumentError("Unable to discretize cubic"))
        midpoint = (prev + next) / 2f0
        lineTangent = midpoint - prev
        curveTangent = computeDeriv(t + step / 2f0)
        curveTangentScaled = normalize(curveTangent) * length(lineTangent)
        error = lengthSq(midpoint - halfway)
        errorTangent = lengthSq(lineTangent - curveTangentScaled)
        if error + errorTangent > errorMarginSq
            next = halfway
            halfway = compute(t + step / 4f0)
            step = step / 2f0
        else
            addSegment!(shape, prev, next)
            t += step
            t == 1f0 && break
            prev = next
            step = min(step * 2f0, 1f0 - t) # try larger steps optimistically
            next = compute(t + step)
            halfway = compute(t + step / 2f0)
        end
    end
    return nothing
end

"""
    addQuadratic!(shape::Vector{Vec2}, at::Vec2, c::Vec2, to::Vec2, errorMarginSq::Float32)

Append a quadratic Bézier as line segments using the squared error tolerance
in path units. Raise `ArgumentError` if subdivision exhausts Float32 precision.
"""
function addQuadratic!(shape::Vector{Vec2}, at::Vec2, c::Vec2, to::Vec2, errorMarginSq::Float32)
    function compute(t::Float32)
        t2 = t * t
        return at * (t2 - 2t + 1f0) + c * (-2t2 + 2t) + to * t2
    end
    step = 1f0
    t = 0f0
    prev = at
    next = compute(t + step)
    halfway = compute(t + step / 2f0)
    halfStepping = false
    while true
        step <= eps(Float32) && throw(ArgumentError("Unable to discretize quadratic"))
        midpoint = (prev + next) / 2f0
        error = lengthSq(midpoint - halfway)
        if error > errorMarginSq
            next = halfway
            halfway = compute(t + step / 4f0)
            halfStepping = true
            step = step / 2f0
        else
            addSegment!(shape, prev, next)
            t += step
            t == 1f0 && break
            prev = next
            if halfStepping
                step = min(step, 1f0 - t)
            else
                step = min(step * 2f0, 1f0 - t)
            end
            next = compute(t + step)
            halfway = compute(t + step / 2f0)
        end
    end
    return nothing
end

"""
    ArcParams

Ellipse radii, axis rotation matrix and center in path coordinates, plus
the starting angle `theta` and signed sweep `delta` in radians.
"""
struct ArcParams
    radii::Vec2
    rotMat::Mat3
    center::Vec2
    theta::Float32
    delta::Float32
end

"""
    svgAngle(u::Vec2, v::Vec2)

Return the signed angle from `u` to `v` in radians. Both vectors must be nonzero.
"""
function svgAngle(u::Vec2, v::Vec2)
    a = acos(clamp(dot(u, v) / (length(u) * length(v)), -1f0, 1f0))
    if (u.x * v.y - u.y * v.x) < 0f0
        a = -a
    end
    return a
end

"""
    endpointToCenterArcParams(at::Vec2, radii::Vec2, rotation::Float32, large::Bool, sweep::Bool, to::Vec2)

Convert distinct SVG arc endpoints and nonzero radii to center coordinates
and angles. `rotation` is in degrees. Increase undersized radii to span
the endpoints.
"""
function endpointToCenterArcParams(at::Vec2, radii::Vec2, rotation::Float32, large::Bool, sweep::Bool, to::Vec2)
    radii = Vec2(abs(radii.x), abs(radii.y))
    radiiSq = Vec2(radii.x * radii.x, radii.y * radii.y)
    radians = rotation / Float32(180) * PI_F
    d = Vec2((at.x - to.x) / 2f0, (at.y - to.y) / 2f0)
    p = Vec2(
        cos(radians) * d.x + sin(radians) * d.y,
        -sin(radians) * d.x + cos(radians) * d.y)
    pSq = Vec2(p.x * p.x, p.y * p.y)
    cr = pSq.x / radiiSq.x + pSq.y / radiiSq.y
    if cr > 1f0
        radii = radii * sqrt(cr)
        radiiSq = Vec2(radii.x * radii.x, radii.y * radii.y)
    end
    dq = radiiSq.x * pSq.y + radiiSq.y * pSq.x
    pq = (radiiSq.x * radiiSq.y - dq) / dq
    q = sqrt(max(0f0, pq))
    large == sweep && (q = -q)
    cp = Vec2(q * radii.x * p.y / radii.y, -q * radii.y * p.x / radii.x)
    center = Vec2(
        cos(radians) * cp.x - sin(radians) * cp.y + (at.x + to.x) / 2f0,
        sin(radians) * cp.x + cos(radians) * cp.y + (at.y + to.y) / 2f0)
    theta = svgAngle(Vec2(1f0, 0f0), Vec2((p.x - cp.x) / radii.x, (p.y - cp.y) / radii.y))
    delta = svgAngle(
        Vec2((p.x - cp.x) / radii.x, (p.y - cp.y) / radii.y),
        Vec2((-p.x - cp.x) / radii.x, (-p.y - cp.y) / radii.y))
    delta = delta % TAU_F
    if sweep && delta < 0f0
        delta += TAU_F
    elseif !sweep && delta > 0f0
        delta -= TAU_F
    end
    # Normalize delta into (-2PI, 2PI]
    while delta > TAU_F
        delta -= TAU_F
    end
    while delta < -TAU_F
        delta += TAU_F
    end
    return ArcParams(radii, rotate(radians), center, theta, delta)
end

"""
    arcPoint(arc::ArcParams, a::Float32)

Evaluate the rotated and translated ellipse at angle `a` in radians.
"""
function arcPoint(arc::ArcParams, a::Float32)
    v = Vec2(cos(a) * arc.radii.x, sin(a) * arc.radii.y)
    return arc.rotMat * v + arc.center
end

"""
    addArc!(shape::Vector{Vec2}, at::Vec2, radii::Vec2, rotation::Float32, large::Bool, sweep::Bool, to::Vec2, errorMarginSq::Float32)

Append an SVG arc as line segments using the squared error tolerance in path
units. Skip coincident endpoints and append a line when a radius is zero.
Raise `ArgumentError` if subdivision exhausts Float32 precision.
"""
function addArc!(shape::Vector{Vec2}, at::Vec2, radii::Vec2, rotation::Float32, large::Bool, sweep::Bool, to::Vec2, errorMarginSq::Float32)
    at == to && return nothing
    if iszero(radii.x) || iszero(radii.y)
        addSegment!(shape,at,to)
        return nothing
    end
    arc = endpointToCenterArcParams(at, radii, rotation, large, sweep, to)
    step = 1f0
    t = 0f0
    prev = at
    while t != 1f0
        step <= eps(Float32) && throw(ArgumentError("Unable to discretize arc"))
        aPrev = arc.theta + arc.delta * t
        a = arc.theta + arc.delta * (t + step)
        next = arcPoint(arc, a)
        halfway = arcPoint(arc, aPrev + (a - aPrev) / 2f0)
        midpoint = (prev + next) / 2f0
        error = lengthSq(midpoint - halfway)
        if error > errorMarginSq
            quarterway = arcPoint(arc, aPrev + (a - aPrev) / 4f0)
            halfMid = (prev + halfway) / 2f0
            halfwayError = lengthSq(halfMid - quarterway)
            if halfwayError < errorMarginSq
                addSegment!(shape, prev, halfway)
                prev = halfway
                t += step / 2f0
                step = min(step / 2f0, 1f0 - t) # next step likely similar
            else
                step = step / 4f0 # half step was too big
            end
        else
            addSegment!(shape, prev, next)
            prev = next
            t += step
            step = min(step * 2f0, 1f0 - t)
        end
    end
    return nothing
end

"""
    commandsToShapes(path::Path, closeSubpaths::Bool, pixelScale::Float32)

Flatten the path into owned contours at the given output pixels per path
unit. With `closeSubpaths=true`, close each open contour for filling.
"""
function commandsToShapes(path::Path, closeSubpaths::Bool, pixelScale::Float32)
    start = Vec2(0f0, 0f0)
    at = Vec2(0f0, 0f0)
    shape = Vector{Vec2}()
    result = Vector{Vector{Vec2}}()

    prevCommandKind = Move
    prevCtrl = Vec2(0f0, 0f0)
    prevCtrl2 = Vec2(0f0, 0f0)

    errorMarginSq = (PIXEL_ERROR_MARGIN / pixelScale) ^ 2 # Float32 pow(., 2)

    i = 1
    while i <= length(path.commands)
        command = PathCommandKind(Int(path.commands[i]))
        i += 1
        if command === Move
            if !isempty(shape)
                closeSubpaths && addSegment!(shape, at, start)
                push!(result, shape)
                shape = Vector{Vec2}()
            end
            at = Vec2(path.commands[i], path.commands[i + 1])
            start = at
        elseif command === LineTo
            to = Vec2(path.commands[i], path.commands[i + 1])
            addSegment!(shape, at, to)
            at = to
        elseif command === HLine
            to = Vec2(path.commands[i], at.y)
            addSegment!(shape, at, to)
            at = to
        elseif command === VLine
            to = Vec2(at.x, path.commands[i])
            addSegment!(shape, at, to)
            at = to
        elseif command === Cubic
            c1 = Vec2(path.commands[i], path.commands[i + 1])
            c2 = Vec2(path.commands[i + 2], path.commands[i + 3])
            to = Vec2(path.commands[i + 4], path.commands[i + 5])
            addCubic!(shape, at, c1, c2, to, errorMarginSq)
            at = to
            prevCtrl2 = c2
        elseif command === SCubic
            c2 = Vec2(path.commands[i], path.commands[i + 1])
            to = Vec2(path.commands[i + 2], path.commands[i + 3])
            c1 = if prevCommandKind in (Cubic, SCubic, RCubic, RSCubic)
                at * 2f0 - prevCtrl2
            else
                at
            end
            addCubic!(shape, at, c1, c2, to, errorMarginSq)
            at = to
            prevCtrl2 = c2
        elseif command === Quad
            c = Vec2(path.commands[i], path.commands[i + 1])
            to = Vec2(path.commands[i + 2], path.commands[i + 3])
            addQuadratic!(shape, at, c, to, errorMarginSq)
            at = to
            prevCtrl = c
        elseif command === TQuad
            to = Vec2(path.commands[i], path.commands[i + 1])
            c = if prevCommandKind in (Quad, TQuad, RQuad, RTQuad)
                at * 2f0 - prevCtrl
            else
                at
            end
            addQuadratic!(shape, at, c, to, errorMarginSq)
            at = to
            prevCtrl = c
        elseif command === Arc
            radii = Vec2(path.commands[i], path.commands[i + 1])
            rotation = path.commands[i + 2]
            large = path.commands[i + 3] == 1f0
            sweep = path.commands[i + 4] == 1f0
            to = Vec2(path.commands[i + 5], path.commands[i + 6])
            addArc!(shape, at, radii, rotation, large, sweep, to, errorMarginSq)
            at = to
        elseif command === RMove
            if !isempty(shape)
                closeSubpaths && addSegment!(shape, at, start)
                push!(result, shape)
                shape = Vector{Vec2}()
            end
            at = Vec2(at.x + path.commands[i], at.y + path.commands[i + 1])
            start = at
        elseif command === RLine
            to = Vec2(at.x + path.commands[i], at.y + path.commands[i + 1])
            addSegment!(shape, at, to)
            at = to
        elseif command === RHLine
            to = Vec2(at.x + path.commands[i], at.y)
            addSegment!(shape, at, to)
            at = to
        elseif command === RVLine
            to = Vec2(at.x, at.y + path.commands[i])
            addSegment!(shape, at, to)
            at = to
        elseif command === RCubic
            c1 = Vec2(at.x + path.commands[i], at.y + path.commands[i + 1])
            c2 = Vec2(at.x + path.commands[i + 2], at.y + path.commands[i + 3])
            to = Vec2(at.x + path.commands[i + 4], at.y + path.commands[i + 5])
            addCubic!(shape, at, c1, c2, to, errorMarginSq)
            at = to
            prevCtrl2 = c2
        elseif command === RSCubic
            c2 = Vec2(at.x + path.commands[i], at.y + path.commands[i + 1])
            to = Vec2(at.x + path.commands[i + 2], at.y + path.commands[i + 3])
            c1 = if prevCommandKind in (Cubic, SCubic, RCubic, RSCubic)
                at * 2f0 - prevCtrl2
            else
                at
            end
            addCubic!(shape, at, c1, c2, to, errorMarginSq)
            at = to
            prevCtrl2 = c2
        elseif command === RQuad
            c = Vec2(at.x + path.commands[i], at.y + path.commands[i + 1])
            to = Vec2(at.x + path.commands[i + 2], at.y + path.commands[i + 3])
            addQuadratic!(shape, at, c, to, errorMarginSq)
            at = to
            prevCtrl = c
        elseif command === RTQuad
            to = Vec2(at.x + path.commands[i], at.y + path.commands[i + 1])
            c = if prevCommandKind in (Quad, TQuad, RQuad, RTQuad)
                at * 2f0 - prevCtrl
            else
                at
            end
            addQuadratic!(shape, at, c, to, errorMarginSq)
            at = to
            prevCtrl = c
        elseif command === RArc
            radii = Vec2(path.commands[i], path.commands[i + 1])
            rotation = path.commands[i + 2]
            large = path.commands[i + 3] == 1f0
            sweep = path.commands[i + 4] == 1f0
            to = Vec2(at.x + path.commands[i + 5], at.y + path.commands[i + 6])
            addArc!(shape, at, radii, rotation, large, sweep, to, errorMarginSq)
            at = to
        elseif command === Close
            if at != start
                addSegment!(shape, at, start)
                at = start
            end
            if !isempty(shape)
                push!(result, shape)
                shape = Vector{Vec2}()
            end
        end
        i += parameterCount(command)
        prevCommandKind = command
    end
    if !isempty(shape)
        closeSubpaths && addSegment!(shape, at, start)
        push!(result, shape)
    end
    return result
end

"""
    computeBounds(path::Path, mat::Mat3=mat3())

Return the bounds of the non-horizontal segments after flattening and
transforming the contours. An empty path yields the zero rectangle.
"""
function computeBounds(path::Path, mat::Mat3 = mat3())
    shapes = commandsToShapes(path, true, pixelScale(mat))
    if mat != mat3()
        for s in shapes
            for k in eachindex(s)
                s[k] = mat * s[k]
            end
        end
    end
    segments = shapesToSegments(shapes, false)
    return computeBoundsOfSegments(segments)
end
