# ---------- SVG export ----------
#
# Export follows SVG 1.1. The output is a
# standalone document (explicit size + viewBox = the logical canvas), all
# elements in op order, stable sequential identifiers (gnN / cpN / imN).
#
# Mapping from recorded operations to SVG elements
# - FillOp/StrokeOp -> `<path d ... transform="matrix(T)">` with the
#   recorded op tform T (path data stays in picture space; the raster
#   applies T to the built geometry/stroke, so the element transform
#   reproduces that order exactly, stroke brush included).
# - Solid fills/strokes: straight-RGB hex + fill-opacity / stroke-opacity
#   = clamp01(paint.opacity) * a/255 (the raster formula before its byte
#   rounding, which the renderer applies again at rasterization).
# - Linear gradient: raw canvas handles (the raster samples the gradient
#   in image space, untransformed) + gradientTransform = T^-1 — an exact
#   rep of "sample the canvas-anchored gradient through the element
#   space" for every invertible T (affine match: gradient T^+d/|d|^2).
# - Radial gradient: unit circle at the origin + gradientTransform =
#   T^-1 * M, M = translate(center) * rotate(theta) * scale(dX, dY) — the
#   raster's ellipse map; exact for every invertible T.
# - DrawImageOp -> `<image>` data-URI (PNGFiles, D014) at x=0 y=0 with the
#   recorded imageMat as the element transform (it already includes the
#   op tform, as in the immediate drawImage).
# - GroupStart/End -> nested `<g opacity>`; each captured clip has its own
#   `<clipPath>` and transform. Nested groups intersect the clips.
#   The original group itself carries no transform.
# - Text is already glyph outline paths in the recording (D030 §3), so it
#   exports as `<path>` — no `<text>`, no font availability dependence.
#
# Strict pre-scan (D030 §6): the first unexportable op raises ArgumentError
# naming the op index before any file is written; rasterFallback = true
# renders the whole picture to a single embedded `<image>` instead.
# Nothing in the output is user-controlled text (hex digits, `string` of
# Float32s, base64), so no XML escaping is required.

const _SVG_HEX = "0123456789abcdef"

"""
    _svgHex(c::ColorRGBA)

Encode straight RGB as lowercase hexadecimal. The opacity attribute carries
the alpha channel.
"""
function _svgHex(c::ColorRGBA)
    r = Int(c.r); g = Int(c.g); b = Int(c.b)
    return "#" * _SVG_HEX[(r >> 4) + 1] * _SVG_HEX[(r & 15) + 1] *
        _SVG_HEX[(g >> 4) + 1] * _SVG_HEX[(g & 15) + 1] *
        _SVG_HEX[(b >> 4) + 1] * _SVG_HEX[(b & 15) + 1]
end

"""
    _n(v::Float32)

Encode a validated SVG number. Normalize either signed zero to `0.0` and
allow exponent notation.
"""
function _n(v::Float32)
    v == Float32(0) && return "0.0"
    return string(v)
end

"""
    _svgMatrix(m::Mat3)

Write the six coefficients of an affine transform in SVG column order.
The transformed point is `(a*x+c*y+e, b*x+d*y+f)`.
"""
function _svgMatrix(m::Mat3)
    return "matrix(" * _n(m[1, 1]) * " " * _n(m[1, 2]) * " " *
        _n(m[2, 1]) * " " * _n(m[2, 2]) * " " *
        _n(m[3, 1]) * " " * _n(m[3, 2]) * ")"
end

"""
    _pt(cmds, i)

Encode the coordinate pair beginning at index `i` in a validated path buffer.
"""
_pt(cmds, i) = _n(cmds[i]) * " " * _n(cmds[i + 1])

"""
    _svgPathD(p::Path)

Encode the path command buffer as SVG `d` data, preserving relative commands
and endpoint-arc rotation in degrees.
"""
function _svgPathD(p::Path)
    cmds = p.commands
    out = Vector{String}()
    i = 1
    while i <= length(cmds)
        kind = PathCommandKind(Int(cmds[i]))
        i += 1
        c0 = kind === Close ? "" : _n(cmds[i])
        if kind === Close
            push!(out, "Z")
        elseif kind === Move
            push!(out, "M " * c0 * " " * _n(cmds[i + 1]))
        elseif kind === RMove
            push!(out, "m " * c0 * " " * _n(cmds[i + 1]))
        elseif kind === LineTo
            push!(out, "L " * c0 * " " * _n(cmds[i + 1]))
        elseif kind === RLine
            push!(out, "l " * c0 * " " * _n(cmds[i + 1]))
        elseif kind === HLine
            push!(out, "H " * c0)
        elseif kind === RHLine
            push!(out, "h " * c0)
        elseif kind === VLine
            push!(out, "V " * c0)
        elseif kind === RVLine
            push!(out, "v " * c0)
        elseif kind === Cubic
            push!(out, "C " * _pt(cmds, i) * " " * _pt(cmds, i + 2) * " " *
                _pt(cmds, i + 4))
        elseif kind === RCubic
            push!(out, "c " * _pt(cmds, i) * " " * _pt(cmds, i + 2) * " " *
                _pt(cmds, i + 4))
        elseif kind === SCubic
            push!(out, "S " * _pt(cmds, i) * " " * _pt(cmds, i + 2))
        elseif kind === RSCubic
            push!(out, "s " * _pt(cmds, i) * " " * _pt(cmds, i + 2))
        elseif kind === Quad
            push!(out, "Q " * _pt(cmds, i) * " " * _pt(cmds, i + 2))
        elseif kind === RQuad
            push!(out, "q " * _pt(cmds, i) * " " * _pt(cmds, i + 2))
        elseif kind === TQuad
            push!(out, "T " * c0 * " " * _n(cmds[i + 1]))
        elseif kind === RTQuad
            push!(out, "t " * c0 * " " * _n(cmds[i + 1]))
        else # Arc || RArc
            # The buffer stores x-axis rotation in degrees (the SVG unit),
            # so it emits verbatim.
            rot = _n(cmds[i + 2])
            large = Int(cmds[i + 3]) == 1 ? "1" : "0"
            sweep = Int(cmds[i + 4]) == 1 ? "1" : "0"
            push!(out, (kind === Arc ? "A " : "a ") * c0 * " " *
                _n(cmds[i + 1]) * " " * rot * " " * large * " " *
                sweep * " " * _pt(cmds, i + 5))
        end
        i += parameterCount(kind)
    end
    return join(out, " ")
end

"""
    _svgSolidOpacity(paint::Paint)

Return the clamped paint opacity multiplied by the normalized alpha byte.
"""
_svgSolidOpacity(paint::Paint) =
    clamp(paint.opacity, Float32(0), Float32(1)) *
    Float32(paint.color.a) / Float32(255)

"""
    _svgFiniteMat(m::Mat3, opidx::Int, what::String)

Validate a finite affine transform before serializing its six SVG coefficients.
An invalid matrix raises `ArgumentError` with the recording operation index.
"""
function _svgFiniteMat(m::Mat3, opidx::Int, what::String)
    all(isfinite,m.data) || throw(ArgumentError(
        "SVG op $opidx ($what): non-finite transform coordinate"))
    m[1,3] == 0 && m[2,3] == 0 && m[3,3] == 1 || throw(ArgumentError(
        "SVG op $opidx ($what): transform must be affine"))
    return nothing
end

"""
    _svgFinitePath(p::Path, opidx::Int, what::String)

Validate finite path coordinates. A non-finite command value raises
`ArgumentError` with the recording operation index.
"""
function _svgFinitePath(p::Path, opidx::Int, what::String)
    for v in p.commands
        isfinite(v) || throw(ArgumentError(
            "SVG op $opidx ($what): non-finite path coordinate"))
    end
    return nothing
end

"""
    _svgStopsCheck(stops, opidx::Int)

Require a nonempty list of finite, non-decreasing stop offsets in `[0, 1]`.
Invalid stops raise an indexed `ArgumentError`.
"""
function _svgStopsCheck(stops, opidx::Int)
    isempty(stops) && throw(ArgumentError("SVG op $opidx: gradient requires at least one color stop"))
    prev = -Inf
    for stop in stops
        pos = stop.position
        isfinite(pos) || throw(ArgumentError(
            "SVG op $opidx: non-finite gradient stop position"))
        (pos < Float32(0) || pos > Float32(1)) && throw(ArgumentError(
            "SVG op $opidx: gradient stop position $(pos) outside [0, 1] (SVG)"))
        pos < prev && throw(ArgumentError(
            "SVG op $opidx: gradient stops must be non-decreasing in position (SVG)"))
        prev = pos
    end
    return nothing
end

"""
    _svgGradientInverse(T::Mat3, opidx::Int)

Invert the fill transform for a canvas-anchored gradient. Reject singular or
non-finite results with an indexed `ArgumentError`.
"""
function _svgGradientInverse(T::Mat3, opidx::Int)
    det = determinant(T)
    det == 0f0 && throw(ArgumentError(
        "SVG op $opidx (FillOp): gradient fill under a singular transform"))
    result = inverse(T)
    isfinite(det) && all(isfinite,result.data) || throw(ArgumentError(
        "SVG op $opidx (FillOp): non-finite gradient transform"))
    return result
end

"""
    _svgLinearCheck(paint::Paint, T::Mat3, opidx::Int)

Validate the linear axis, affine inverse and SVG stop offsets before export.
Invalid geometry or stops raise an indexed `ArgumentError`.
"""
function _svgLinearCheck(paint::Paint, T::Mat3, opidx::Int)
    h = paint.gradientHandlePositions
    length(h) == 2 || throw(ArgumentError("SVG op $opidx (FillOp): Linear gradient requires 2 handles"))
    extent = lengthSq(h[2] - h[1])
    extent == 0f0 && throw(ArgumentError(
        "SVG op $opidx (FillOp): degenerate linear gradient (coincident handles)"))
    isfinite(extent) || throw(ArgumentError("SVG op $opidx (FillOp): non-finite linear gradient axis"))
    _svgGradientInverse(T, opidx)
    _svgStopsCheck(paint.gradientStops, opidx)
    return nothing
end

"""
    _svgRadialTransform(handles, inverse_fill::Mat3)

Map the unit gradient circle to the canvas ellipse and then to the fill
path's local coordinates using the inverse draw transform.
"""
function _svgRadialTransform(handles, inverse_fill::Mat3)
    center,edge,skew = handles
    axis = center - edge
    dims = Vec2(length(axis),length(center - skew))
    theta = fixAngle(angle(normalize(axis)))
    return inverse_fill * (translate(center) * rotate(theta) * scale(dims))
end

"""
    _svgRadialCheck(paint::Paint, T::Mat3, opidx::Int)

Validate the radial ellipse handles, composed SVG transform and stop offsets.
Invalid geometry or stops raise an indexed `ArgumentError`.
"""
function _svgRadialCheck(paint::Paint, T::Mat3, opidx::Int)
    h = paint.gradientHandlePositions
    length(h) == 3 || throw(ArgumentError("SVG op $opidx (FillOp): Radial gradient requires 3 handles"))
    center,edge,skew = h
    axis,side = edge - center, skew - center
    lengthSq(axis) == 0f0 && throw(ArgumentError(
        "SVG op $opidx (FillOp): degenerate radial gradient (center == edge)"))
    lengthSq(side) == 0f0 && throw(ArgumentError(
        "SVG op $opidx (FillOp): degenerate radial gradient (center == skew)"))
    area = axis.x*side.y-axis.y*side.x
    isfinite(area) && area != 0f0 || throw(ArgumentError(
        "SVG op $opidx (FillOp): radial gradient handles must be independent"))
    transform = _svgRadialTransform(h,_svgGradientInverse(T,opidx))
    all(isfinite,transform.data) || throw(ArgumentError(
        "SVG op $opidx (FillOp): non-finite gradient transform"))
    _svgStopsCheck(paint.gradientStops, opidx)
    return nothing
end

"""
    _svgStrokePaintCheck(picture::Picture)

Require solid recorded stroke paint for both SVG modes. Unsupported paint
kinds raise an indexed `ArgumentError`.
"""
function _svgStrokePaintCheck(picture::Picture)
    for (i, op) in enumerate(picture.ops)
        if op isa StrokeOp && op.paint.kind !== SolidPaint
            kind = op.paint.kind.value
            names = ("SolidPaint", "ImagePaint", "TiledImagePaint",
                     "LinearGradientPaint", "RadialGradientPaint", "AngularGradientPaint")
            name = 0 <= kind < length(names) ? names[kind + 1] : "PaintKind($kind)"
            throw(ArgumentError("SVG op $i (StrokeOp): unsupported paint kind $name"))
        end
    end
    return nothing
end

"""
    _svgClipTransformsCheck(picture::Picture)

Validate every recorded clip transform before replay or vector export.
"""
function _svgClipTransformsCheck(picture::Picture)
    for (i, op) in enumerate(picture.ops)
        op isa GroupEnd || continue
        for clip in op.clips
            _svgFiniteMat(clip.transform, i, "GroupEnd clip")
        end
    end
    return nothing
end

"""
    _svgPreScan(picture::Picture)

Validate SVG-compatible operations before opening the output file.
Unsupported operations or invalid values raise an indexed `ArgumentError`.
"""
function _svgPreScan(picture::Picture)
    for (i, op) in enumerate(picture.ops)
        if op isa ClearOp
            throw(ArgumentError(
                "SVG op $i (ClearOp): clearRect has no static-SVG equivalent; " *
                "use rasterFallback = true"))
        elseif op isa FillOp
            _svgFiniteMat(op.tform, i, "FillOp")
            _svgFinitePath(op.path, i, "FillOp")
            paint = op.paint
            isfinite(paint.opacity) || throw(ArgumentError(
                "SVG op $i (FillOp): non-finite paint opacity"))
            if paint.kind === AngularGradientPaint
                throw(ArgumentError(
                    "SVG op $i (FillOp): angular gradients are not SVG-exportable (v1)"))
            end
            if paint.kind in (ImagePaint, TiledImagePaint)
                name = paint.kind === ImagePaint ? "ImagePaint" : "TiledImagePaint"
                throw(ArgumentError(
                    "SVG op $i (FillOp): $name fills are not SVG-exportable (v1)"))
            end
            if paint.blendMode !== NormalBlend
                throw(ArgumentError(
                    "SVG op $i (FillOp): non-Normal blend mode is not " *
                    "SVG-exportable (v1)"))
            end
            if paint.kind in (LinearGradientPaint, RadialGradientPaint)
                all(h -> isfinite(h.x) && isfinite(h.y), paint.gradientHandlePositions) ||
                    throw(ArgumentError("SVG op $i (FillOp): non-finite gradient handle coordinate"))
                if paint.kind === LinearGradientPaint
                    _svgLinearCheck(paint, op.tform, i)
                else
                    _svgRadialCheck(paint, op.tform, i)
                end
            elseif paint.kind !== SolidPaint
                throw(ArgumentError("SVG op $i (FillOp): unsupported paint kind PaintKind($(paint.kind.value))"))
            end
        elseif op isa StrokeOp
            _svgFiniteMat(op.tform, i, "StrokeOp")
            _svgFinitePath(op.path, i, "StrokeOp")
            isfinite(op.paint.opacity) || throw(ArgumentError(
                "SVG op $i (StrokeOp): non-finite paint opacity"))
            isfinite(op.width) || throw(ArgumentError(
                "SVG op $i (StrokeOp): non-finite stroke width"))
            isfinite(op.miterLimit) || throw(ArgumentError(
                "SVG op $i (StrokeOp): non-finite miter limit"))
            for d in op.dashes
                isfinite(d) || throw(ArgumentError(
                    "SVG op $i (StrokeOp): non-finite dash value"))
            end
            if op.paint.blendMode !== NormalBlend
                throw(ArgumentError(
                    "SVG op $i (StrokeOp): non-Normal blend mode is not " *
                    "SVG-exportable (v1)"))
            end
        elseif op isa Union{DrawImageOp,DocumentImageOp}
            _svgFiniteMat(op.imageMat, i, "DrawImageOp")
        elseif op isa GroupStart
            isfinite(op.opacity) || throw(ArgumentError(
                "SVG op $i (GroupStart): non-finite group opacity"))
        else # GroupEnd
            for c in op.clips
                _svgFinitePath(c.path, i, "GroupEnd")
            end
        end
    end
    return nothing
end

"""
    _svgGradientStops(io, stops, depth::Int)

Write validated gradient stops, including their independent opacity values,
indented one level inside the gradient element.
"""
function _svgGradientStops(io, stops, depth::Int)
    ind = "  " ^ (depth + 1)
    for stop in stops
        attrs = "offset=\"" * _n(stop.position) *
            "\" stop-color=\"" * _svgHex(stop.color) * "\""
        so = Float32(stop.color.a) / Float32(255)
        so != Float32(1) &&
            (attrs *= " stop-opacity=\"" * _n(so) * "\"")
        println(io, ind * "<stop " * attrs * "/>")
    end
    return nothing
end

"""
    _svgGradient(io, paint::Paint, T::Mat3, depth::Int, gn::Int)

Write a validated canvas-anchored gradient as a direct child of the current
group or root. The fill transform `T` determines the local gradient map.
Use the sequential gradient ID `gn` to reference it from the fill path.
"""
function _svgGradient(io, paint::Paint, T::Mat3, depth::Int, gn::Int)
    ind = "  " ^ depth
    if paint.kind === LinearGradientPaint
        h1 = paint.gradientHandlePositions[1]
        h2 = paint.gradientHandlePositions[2]
        attrs = "id=\"gn$gn\" gradientUnits=\"userSpaceOnUse\" " *
            "x1=\"" * _n(h1.x) * "\" y1=\"" * _n(h1.y) *
            "\" x2=\"" * _n(h2.x) * "\" y2=\"" * _n(h2.y) * "\""
        T != mat3() &&
            (attrs *= " gradientTransform=\"" * _svgMatrix(inverse(T)) * "\"")
        println(io, ind * "<linearGradient " * attrs * ">")
        _svgGradientStops(io, paint.gradientStops, depth)
        println(io, ind * "</linearGradient>")
    else # RadialGradientPaint (checked in the pre-scan)
        GT = _svgRadialTransform(paint.gradientHandlePositions,inverse(T))
        attrs = "id=\"gn$gn\" gradientUnits=\"userSpaceOnUse\" " *
            "cx=\"0\" cy=\"0\" r=\"1\" gradientTransform=\"" *
            _svgMatrix(GT) * "\""
        println(io, ind * "<radialGradient " * attrs * ">")
        _svgGradientStops(io, paint.gradientStops, depth)
        println(io, ind * "</radialGradient>")
    end
    return nothing
end

"""
    _svgHeader(io, W::Int, H::Int)

Write the UTF-8 declaration and root element with the logical canvas width
and height and a matching view box.
"""
function _svgHeader(io, W::Int, H::Int)
    println(io, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
    println(io,
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"$W\" " *
        "height=\"$H\" viewBox=\"0 0 $W $H\">")
    return nothing
end

"""
    writeSvg(file::String, picture::Picture; rasterFallback::Bool=false) -> String

Write a standalone SVG at the picture's logical size and return the document
text. Strict export raises `ArgumentError` before replacing the destination
for operations such as erasure, image or angular-gradient fills, non-normal
blends, projective transforms and non-finite paint or geometry coordinates.
`rasterFallback=true` replays the picture into one embedded PNG.
Both modes validate clip transforms and require solid stroke paints.
"""
function writeSvg(file::String, picture::Picture; rasterFallback::Bool = false)
    _svgStrokePaintCheck(picture)
    _svgClipTransformsCheck(picture)
    W = Int(picture.size.x)
    H = Int(picture.size.y)
    if rasterFallback
        img = newImage(W, H)
        drawPicture(img, picture)
        b64 = _base64Encode(encodePNG(img))
        buf = IOBuffer()
        _svgHeader(buf, W, H)
        println(buf, "<!-- Vellum rasterFallback: whole-picture raster (D030) -->")
        println(buf, "<image x=\"0\" y=\"0\" width=\"$W\" height=\"$H\" " *
            "href=\"data:image/png;base64,$b64\"/>")
        println(buf, "</svg>")
        doc = String(buf.data[1:buf.size])
        _svgWriteFile(file, doc)
        return doc
    end
    _svgPreScan(picture)
    # Data URIs up front (the pre-scan guarantees PNGFiles availability).
    uris = Dict{Int,String}()
    retained_ids = IdDict{Image,Int}()
    retained_images = Tuple{Image,String}[]
    for (i, op) in enumerate(picture.ops)
        if op isa DrawImageOp
            uris[i] = "data:image/png;base64," * _base64Encode(encodePNG(op.image))
        elseif op isa DocumentImageOp
            get!(retained_ids, op.image) do
                uri = "data:image/png;base64," * _base64Encode(encodePNG(op.image))
                push!(retained_images, (op.image, uri))
                return length(retained_images)
            end
        end
    end
    # Group clips are captured at GroupEnd, so assign IDs before drawing.
    groupClips = Dict{Int,UnitRange{Int}}()
    clipDefs = PicClip[]
    gstack = Int[]
    nxt = 0
    for op in picture.ops
        if op isa GroupStart
            nxt += 1
            push!(gstack, nxt)
        elseif op isa GroupEnd
            g = pop!(gstack)
            first = length(clipDefs) + 1
            append!(clipDefs, op.clips)
            groupClips[g] = first:length(clipDefs)
        end
    end
    buf = IOBuffer()
    _svgHeader(buf, W, H)
    if !isempty(clipDefs) || !isempty(retained_images)
        println(buf, "<defs>")
        for (id, c) in enumerate(clipDefs)
            rule = c.windingRule === EvenOdd ? " clip-rule=\"evenodd\"" : ""
            println(buf, "  <clipPath id=\"cp$id\" clipPathUnits=\"userSpaceOnUse\">")
            println(buf, "    <path d=\"" * _svgPathD(c.path) *
                "\" transform=\"" * _svgMatrix(c.transform) * "\"" * rule * "/>")
            println(buf, "  </clipPath>")
        end
        for (id, (image, uri)) in enumerate(retained_images)
            println(buf, "  <image id=\"ri$id\" width=\"$(image.width)\" height=\"$(image.height)\" " *
                "preserveAspectRatio=\"none\" href=\"$uri\"/>")
        end
        println(buf, "</defs>")
    end
    depth = 0
    gn = 0
    gstack = Int[]
    nxt = 0
    for (i, op) in enumerate(picture.ops)
        ind = "  " ^ depth
        if op isa GroupStart
            depth += 1
            nxt += 1
            push!(gstack, nxt)
            attrs = String[]
            o = clamp(op.opacity, Float32(0), Float32(1))
            o != Float32(1) && push!(attrs, "opacity=\"" * _n(o) * "\"")
            ids = groupClips[nxt]
            !isempty(ids) && push!(attrs, "clip-path=\"url(#cp$(ids[1]))\"")
            tag = isempty(attrs) ? "<g>" : "<g " * join(attrs, " ") * ">"
            group_indent = ind * "  "
            println(buf, group_indent * tag)
            for id in ids[2:end]
                println(buf, group_indent * "<g clip-path=\"url(#cp$id)\">")
            end
        elseif op isa GroupEnd
            g = pop!(gstack)
            for id in groupClips[g][2:end]
                println(buf, ind * "</g>")
            end
            println(buf, ind * "</g>")
            depth -= 1
        elseif op isa FillOp
            paint = op.paint
            fillAttr = ""
            fo = Float32(1)
            if paint.kind === SolidPaint
                fillAttr = "fill=\"" * _svgHex(paint.color) * "\""
                fo = _svgSolidOpacity(paint)
            else # LinearGradientPaint || RadialGradientPaint (pre-scanned)
                gn += 1
                _svgGradient(buf, paint, op.tform, depth, gn)
                fillAttr = "fill=\"url(#gn$gn)\""
                fo = clamp(paint.opacity, Float32(0), Float32(1))
            end
            attrs = "d=\"" * _svgPathD(op.path) * "\""
            op.tform != mat3() &&
                (attrs *= " transform=\"" * _svgMatrix(op.tform) * "\"")
            attrs *= " " * fillAttr
            fo != Float32(1) &&
                (attrs *= " fill-opacity=\"" * _n(fo) * "\"")
            op.windingRule === EvenOdd && (attrs *= " fill-rule=\"evenodd\"")
            println(buf, ind * "<path " * attrs * "/>")
        elseif op isa StrokeOp
            paint = op.paint
            attrs = "d=\"" * _svgPathD(op.path) * "\""
            op.tform != mat3() &&
                (attrs *= " transform=\"" * _svgMatrix(op.tform) * "\"")
            attrs *= " fill=\"none\" stroke=\"" * _svgHex(paint.color) * "\""
            so = _svgSolidOpacity(paint)
            so != Float32(1) &&
                (attrs *= " stroke-opacity=\"" * _n(so) * "\"")
            attrs *= " stroke-width=\"" * _n(op.width) * "\""
            cap = op.cap === RoundCap ? "round" : op.cap === SquareCap ?
                "square" : "butt"
            jn = op.join === RoundJoin ? "round" : op.join === BevelJoin ?
                "bevel" : "miter"
            attrs *= " stroke-linecap=\"$cap\" stroke-linejoin=\"$jn\""
            attrs *= " stroke-miterlimit=\"" * _n(op.miterLimit) * "\""
            if !isempty(op.dashes)
                attrs *= " stroke-dasharray=\"" *
                    join(string.(op.dashes), " ") * "\""
            end
            println(buf, ind * "<path " * attrs * "/>")
        elseif op isa DocumentImageOp
            id = retained_ids[op.image]
            rendering = op.sampling === :nearest ? "pixelated" : "optimizeQuality"
            println(buf, ind * "<use href=\"#ri$id\" image-rendering=\"$rendering\" " *
                "transform=\"$(_svgMatrix(op.imageMat))\"/>")
        else # DrawImageOp
            attrs = "x=\"0\" y=\"0\" width=\"" * string(op.image.width) *
                "\" height=\"" * string(op.image.height) *
                "\" preserveAspectRatio=\"none\" href=\"" * uris[i] * "\""
            op.imageMat != mat3() &&
                (attrs *= " transform=\"" * _svgMatrix(op.imageMat) * "\"")
            println(buf, ind * "<image " * attrs * "/>")
        end
    end
    println(buf, "</svg>")
    doc = String(buf.data[1:buf.size])
    _svgWriteFile(file, doc)
    return doc
end

"""
    _svgWriteFile(file::String, doc::String)

Replace the file with the complete serialized document and close the stream
on success or failure. Filesystem errors propagate.
"""
function _svgWriteFile(file::String, doc::String)
    io = open(file, "w")
    try
        write(io, doc)
    finally
        close(io)
    end
    return nothing
end
