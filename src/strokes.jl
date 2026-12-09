# ---------- strokes ----------
# Stroke outlines are emitted as polygons and passed to the fill rasterizer.

"""Line cap type."""
struct LineCap
    kind::Int
end

const ButtCap = LineCap(0)
const RoundCap = LineCap(1)
const SquareCap = LineCap(2)

"""Line join type."""
struct LineJoin
    kind::Int
end

const MiterJoin = LineJoin(0)
const RoundJoin = LineJoin(1)
const BevelJoin = LineJoin(2)

"""Default miter limit for strokePath."""
const defaultMiterLimit = Float32(4)

"""Converts miter-limit-ratio to miter-limit-angle."""
miterLimitToAngle(limit::Float32) =
    asin(Float32(1) / limit) * Float32(2)

"""Converts miter-limit-angle to miter-limit-ratio."""
angleToMiterLimit(angle::Float32) =
    Float32(1) / sin(angle / Float32(2))

"""vmath `angle(GVec2)`: `atan2(a.y, a.x)` (L1852)."""
_angle(v::Vec2) = atan(v.y, v.x)

"""Normalize an angle to the Float32 interval (-π, π]."""
function fixAngle(angle::Float32)
    r = angle
    while r > PI_F
        r -= TAU_F
    end
    while r <= -PI_F
        r += TAU_F
    end
    return r
end

"""
Return whether the lines intersect and the intersection point.
Parallel lines return false and a zero vector.
"""
function _lineIntersect(a::Line, b::Line)
    s1 = a.b - a.a
    s2 = b.b - b.a
    denominator = -s2.x * s1.y + s1.x * s2.y
    if denominator == 0f0
        return (false, Vec2())
    end
    t = (s2.x * (a.a.y - b.a.y) - s2.y * (a.a.x - b.a.x)) / denominator
    at = a.a + t * s1
    return (true, at)
end

"""
Expand shapes into polygons for the stroke body, caps, and joins.
Odd-length dash patterns are repeated once. Nonpositive dash lengths
and nonfinite stroke widths raise ArgumentError. Nonpositive finite
widths produce no stroke polygons.
"""
function strokeShapes(
    shapes::Vector{Vector{Vec2}},
    strokeWidth::Real,
    lineCap::LineCap,
    lineJoin::LineJoin,
    miterLimit::Float32,
    dashes,
    pixelScale::Float32,
)
    strokeWidth = Float32(strokeWidth)
    all(isfinite,(strokeWidth,miterLimit,pixelScale)) ||
        throw(ArgumentError("Stroke parameters must be finite"))
    all(d -> isfinite(d) && d > 0,dashes) ||
        throw(ArgumentError("Invalid line dash value"))
    all(s -> all(p -> isfinite(p.x) && isfinite(p.y),s),shapes) ||
        throw(ArgumentError("Stroke points must be finite"))
    if strokeWidth <= 0f0
        return Vector{Vector{Vec2}}()
    end

    halfStroke = strokeWidth / Float32(2)
    miterAngleLimit = miterLimitToAngle(miterLimit)

    makeCircle(at::Vec2) = (
        p = newPath();
        ellipse(p, at, halfStroke, halfStroke);
        commandsToShapes(p, true, pixelScale)[1])

    function makeRect(at::Vec2, to::Vec2)
        # Keep the tangent components in Float32.
        tangent = normalize(to - at)
        nx = tangent.y
        ny = tangent.x
        out = Vector{Vec2}(undef, 5)
        out[1] = Vec2(at.x + nx * halfStroke, at.y - ny * halfStroke)
        out[2] = Vec2(to.x + nx * halfStroke, to.y - ny * halfStroke)
        out[3] = Vec2(to.x - nx * halfStroke, to.y + ny * halfStroke)
        out[4] = Vec2(at.x - nx * halfStroke, at.y + ny * halfStroke)
        out[5] = out[1]
        return out
    end

    function addJoin!(shape, prevPos::Vec2, pos::Vec2, nextPos::Vec2)
        minArea = PIXEL_ERROR_MARGIN / pixelScale

        if lineJoin === RoundJoin
            area = PI_F * halfStroke * halfStroke
            if area > minArea
                push!(shape, makeCircle(pos))
            end
            # Handled above, skipping angle calculation
            return nothing
        end

        turn = fixAngle(_angle(nextPos - pos) - _angle(prevPos - pos))
        if abs(abs(turn) - PI_F) > PATH_EPSILON
            # Collinear (or anti-collinear) corners add nothing.
            a = normalize(pos - prevPos) * halfStroke
            b = normalize(pos - nextPos) * halfStroke
            if turn >= 0f0
                a = Vec2(-a.y, a.x)
                b = Vec2(b.y, -b.x)
            else
                a = Vec2(a.y, -a.x)
                b = Vec2(-b.y, b.x)
            end

            localJoin = lineJoin
            if localJoin === MiterJoin && abs(turn) < miterAngleLimit
                localJoin = BevelJoin
            end

            if localJoin === MiterJoin
                la = line(prevPos + a, pos + a)
                lb = line(nextPos + b, pos + b)
                hit, at = _lineIntersect(la, lb)
                if hit
                    bisectorLengthSq = lengthSq(at - pos)
                    areaSq = Float32(0.25) * (
                        lengthSq(a) * bisectorLengthSq +
                        lengthSq(b) * bisectorLengthSq)
                    if areaSq > minArea * minArea
                        push!(shape, Vec2[pos + a, at, pos + b, pos, pos + a])
                    end
                end
            elseif localJoin === BevelJoin
                areaSq = Float32(0.25) * lengthSq(a) * lengthSq(b)
                if areaSq > minArea * minArea
                    push!(shape, Vec2[a + pos, b + pos, pos, a + pos])
                end
            end
            # RoundJoin: handled above
        end
        return nothing
    end

    result = Vector{Vector{Vec2}}()

    for shape in shapes
        shapeStroke = Vector{Vector{Vec2}}()

        if shape[1] != shape[end]
            # This shape does not end at the same point it starts so draw the
            # first line cap.
            if lineCap === RoundCap
                push!(shapeStroke, makeCircle(shape[1]))
            elseif lineCap === SquareCap
                tangent = normalize(shape[2] - shape[1])
                push!(shapeStroke,
                    makeRect(shape[1] - tangent * halfStroke, shape[1]))
            end
        end

        # Copy only when needed: an empty dash list is never extended.
        dashCopy = isempty(dashes) ? dashes : copy(dashes)
        if length(dashCopy) % 2 != 0
            append!(dashCopy, dashCopy)
        end
        n = length(shape)
        for i in 2:n
            pos = shape[i]
            prevPos = shape[i - 1]

            if !isempty(dashCopy)
                distance = length(pos - prevPos)
                isfinite(distance) || throw(ArgumentError("Stroke segment overflow"))
                distance == 0f0 && continue
                dir = normalize(pos - prevPos)
                currPos = prevPos
                usedUp = false
                while !usedUp
                    for (idx, d) in enumerate(dashCopy)
                        if (idx - 1) % 2 == 0 # Draw every other dash interval.
                            push!(shapeStroke,
                                makeRect(currPos, currPos + dir * min(distance, d)))
                        end
                        currPos += dir * d
                        remaining = distance-d
                        remaining < distance || throw(ArgumentError("Dash below segment precision"))
                        distance = remaining
                        if distance <= 0f0
                            usedUp = true
                            break
                        end
                    end
                end
            else
                push!(shapeStroke, makeRect(prevPos, pos))
            end

            # If we need a line join
            if i < n
                addJoin!(shapeStroke, prevPos, pos, shape[i + 1])
            end
        end

        if shape[1] == shape[end]
            addJoin!(shapeStroke, shape[n - 1], shape[n], shape[2])
        else
            if lineCap === RoundCap
                push!(shapeStroke, makeCircle(shape[n]))
            elseif lineCap === SquareCap
                tangent = normalize(shape[n] - shape[n - 1])
                push!(shapeStroke,
                    makeRect(shape[n] + tangent * halfStroke, shape[n]))
            end
        end

        append!(result, shapeStroke)
    end
    return result
end

"""
Stroke `path` (a `Path` or an SVG path string) with a validated call-owned `Paint`.
Opacity is clamped to 0..1 without mutating the caller, zero opacity is a no-op,
and zero-alpha solid paints are skipped
unless `OverwriteBlend` (which can clear). The path stays open
(closeSubpaths = false), strokes are expanded in untransformed space using
`transform`'s pixel scale, then transformed; rasterization uses NonZero
winding and the paint's blend mode. Non-solid paints use the same
coverage-mask dispatch as path filling.
Stroke width accepts real numbers and the geometry is computed at Float32 precision. A nonfinite converted width throws ArgumentError before the destination is modified.
"""
function strokePath(
    image::Image, path, paint::Paint;
    transform::Mat3 = mat3(),
    strokeWidth::Real = Float32(1),
    lineCap::LineCap = ButtCap,
    lineJoin::LineJoin = MiterJoin,
    miterLimit::Float32 = defaultMiterLimit,
    dashes = Vector{Float32}(),
)
    paint = _paintForDraw(paint)
    all(isfinite,transform.data) || throw(ArgumentError("Path transform must be finite"))
    src = path isa Path ? path :
        path isa String ? parsePath(path) :
        throw(ArgumentError("path must be a Path or an SVG path string"))
    all(isfinite,src.commands) || throw(ArgumentError("Path commands must be finite"))
    ps = pixelScale(transform)
    strokes = strokeShapes(
        commandsToShapes(src, false, ps),
        strokeWidth, lineCap, lineJoin, miterLimit, dashes, ps)
    if transform != mat3()
        for s in strokes
            for k in eachindex(s)
                point = transform * s[k]
                isfinite(point.x) && isfinite(point.y) || throw(ArgumentError("Transformed stroke overflow"))
                s[k] = point
            end
        end
    end
    _paintShapes!(image, strokes, paint, NonZero)
    return nothing
end
