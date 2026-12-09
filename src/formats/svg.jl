# ---------- SVG ----------
# XML input is parsed into a small element tree. Numbers are parsed as
# Float64 and converted at the Float32 geometry and paint boundaries.
# Supported linear gradients may appear in defs or directly in the scene.

"""
    SVG_XML_SIGNATURE

Byte prefix of an SVG file with an XML declaration.
"""
const SVG_XML_SIGNATURE = "<?xml"

"""
    SVG_SIGNATURE

Byte prefix of an SVG file beginning with its root element.
"""
const SVG_SIGNATURE = "<svg"

"""
    SvgNode

Parsed XML element with its tag, ordered attribute pairs and element children.
"""
struct SvgNode
    tag::String
    attrs::Vector{Tuple{String,String}}
    children::Vector{SvgNode}
end

"""
    SvgProperties

Resolved paint, stroke and display properties for an SVG element.
Geometry uses SVG user units and opacity values are fractions in [0, 1].
The element owns its dash vector. Its transform includes ancestor transforms.
"""
mutable struct SvgProperties
    display::Bool
    fillRule::WindingRule
    fill::String
    stroke::ColorRGBX
    strokeWidth::Float32
    strokeLineCap::LineCap
    strokeLineJoin::LineJoin
    strokeMiterLimit::Float32
    strokeDashArray::Vector{Float32}
    transform::Mat3
    opacity::Float32
    fillOpacity::Float32
    strokeOpacity::Float32
end

"""
    SvgLinearGradient

Linear gradient endpoints in user units and owned stops in document order.
Each stop has a clamped offset and a straight RGBA color.
"""
struct SvgLinearGradient
    x1::Float32
    y1::Float32
    x2::Float32
    y2::Float32
    stops::Vector{ColorStop}
end

"""
    SvgGroupBoundary

An isolated layer event before the one-based element `index`. A finite opacity
opens the layer. `nothing` closes it and composites its pixels.
"""
struct SvgGroupBoundary
    index::Int
    opacity::Union{Float32,Nothing}
end

"""
    Svg

Parsed SVG drawing with integer output dimensions in pixels, owned element
paths, isolated layer events and linear gradients keyed by resource ID.
"""
struct Svg
    width::Int
    height::Int
    elements::Vector{Tuple{Path,SvgProperties}}
    linearGradients::Dict{String,SvgLinearGradient}
    groups::Vector{SvgGroupBoundary}
end

"""
    Svg(w, h, elements, gradients)

Construct an SVG drawing from the supplied paths and gradient tables.
Keep the supplied storage and create an empty isolated layer table.
"""
Svg(w,h,elements,gradients) = Svg(w,h,elements,gradients,SvgGroupBoundary[])

"""
    _svgFail()

Raise `ArgumentError` for invalid SVG data.
"""
function _svgFail()
    throw(ArgumentError("Invalid SVG data"))
end

"""
    _svgCopyProps(p::SvgProperties)

Copy the resolved attributes for a descendant with independent dash storage.
"""
function _svgCopyProps(p::SvgProperties)
    return SvgProperties(p.display, p.fillRule, p.fill, p.stroke,
        p.strokeWidth, p.strokeLineCap, p.strokeLineJoin, p.strokeMiterLimit,
        copy(p.strokeDashArray), p.transform, p.opacity, p.fillOpacity,
        p.strokeOpacity)
end

"""
    _svgAttr(node::SvgNode, name::String, default="")

Return a nonempty attribute by name or `default`.
"""
function _svgAttr(node::SvgNode, name::String, default = "")
    for (k, v) in node.attrs
        k == name && return isempty(v) ? default : v
    end
    return default
end

"""
    _svgParseFloat(text::AbstractString)

Parse a finite Float64 SVG number. Invalid input raises `ArgumentError`.
"""
function _svgParseFloat(text::AbstractString)
    value = tryparse(Float64, text)
    (value !== nothing && isfinite(value)) || _svgFail()
    return value
end

"""
    _svgParseInt(text::AbstractString)

Parse one integer viewBox component. Invalid input raises `ArgumentError`.
"""
function _svgParseInt(text::AbstractString)
    value = tryparse(Int, text)
    value === nothing && _svgFail()
    return value
end

"""
    _svgSplitArgs(s::AbstractString)

Return nonempty argument strings separated by commas or whitespace.
"""
function _svgSplitArgs(s::AbstractString)
    out = String[]
    for part in split(replace(s, ',' => ' '))
        push!(out, part)
    end
    return out
end

"""
    svgDefaultProperties()

Create default SVG properties with black fill, no stroke and full opacity.
"""
function svgDefaultProperties()
    return SvgProperties(
        true, NonZero, "black",
        ColorRGBX(0x00, 0x00, 0x00, 0x00),
        Float32(1), ButtCap, MiterJoin, defaultMiterLimit,
        Vector{Float32}(), mat3(),
        Float32(1), Float32(1), Float32(1))
end

"""
    _svgStyle(node::SvgNode)

Collect inline declarations with trimmed names and values. The last
declaration for a property wins.
"""
function _svgStyle(node::SvgNode)
    style = Dict{String,String}()
    for declaration in split(_svgAttr(node, "style"), ';')
        parts = split(declaration, ':'; limit=2)
        length(parts) == 2 || continue
        key, value = strip(parts[1]), strip(parts[2])
        isempty(value) || (style[key] = value)
    end
    return style
end

"""
    _svgFraction(text::AbstractString)

Read a number or percentage as a Float32 fraction clamped to [0, 1].
"""
function _svgFraction(text::AbstractString)
    value = strip(text)
    if endswith(value, '%')
        return Float32(clamp(_svgParseFloat(chop(value))/100, 0.0, 1.0))
    end
    return Float32(clamp(_svgParseFloat(value), 0.0, 1.0))
end

"""
    parseSvgProperties(node::SvgNode, inherited::SvgProperties)

Apply inline declarations and presentation attributes to a copy of the
parent properties. An ancestor with display disabled suppresses descendants.
"""
function parseSvgProperties(node::SvgNode, inherited::SvgProperties)
    result = _svgCopyProps(inherited)
    style = _svgStyle(node)
    property(name, fallback="") = get(style, name, _svgAttr(node, name, fallback))

    fillRule = property("fill-rule")
    fill = property("fill")
    stroke = property("stroke")
    strokeWidth = property("stroke-width")
    strokeLineCap = property("stroke-linecap")
    strokeLineJoin = property("stroke-linejoin")
    strokeMiterLimit = property("stroke-miterlimit")
    strokeDashArray = property("stroke-dasharray")
    transform = _svgAttr(node, "transform")
    display = property("display")
    opacity = property("opacity")
    fillOpacity = property("fill-opacity", get(style, "fillOpacity", ""))
    strokeOpacity = property("stroke-opacity", get(style, "strokeOpacity", ""))

    result.display = inherited.display && strip(display) != "none"
    isempty(opacity) || (result.opacity = _svgFraction(opacity))

    if fillRule == ""
        # Inherit.
    elseif fillRule == "nonzero"
        result.fillRule = NonZero
    elseif fillRule == "evenodd"
        result.fillRule = EvenOdd
    else
        throw(ArgumentError("Invalid fill-rule value $fillRule"))
    end

    if fill == "" || fill == "currentColor"
        result.fill = inherited.fill
    else
        result.fill = fill
    end

    if stroke == ""
        # Inherit.
    elseif stroke == "currentColor"
        if result.stroke == ColorRGBX(0x00, 0x00, 0x00, 0x00)
            result.stroke = ColorRGBX(0x00, 0x00, 0x00, 0xff)
        end
    elseif stroke == "none"
        result.stroke = ColorRGBX(0x00, 0x00, 0x00, 0x00)
    else
        result.stroke = rgbx(parseHtmlColor(stroke))
    end

    if !isempty(fillOpacity)
        result.fillOpacity = _svgFraction(fillOpacity)
    end

    if !isempty(strokeOpacity)
        result.strokeOpacity = _svgFraction(strokeOpacity)
    end

    if strokeWidth == ""
        # Inherit.
    else
        if endswith(strokeWidth, "px")
            strokeWidth = strokeWidth[1:(length(strokeWidth) - 2)]
        end
        result.strokeWidth = Float32(_svgParseFloat(strokeWidth))
    end

    if strokeLineCap == ""
        # Inherit.
    elseif strokeLineCap == "butt"
        result.strokeLineCap = ButtCap
    elseif strokeLineCap == "round"
        result.strokeLineCap = RoundCap
    elseif strokeLineCap == "square"
        result.strokeLineCap = SquareCap
    elseif strokeLineCap == "inherit"
        # Keep inherited.
    else
        throw(ArgumentError("Invalid stroke-linecap value $strokeLineCap"))
    end

    if strokeLineJoin == ""
        # Inherit.
    elseif strokeLineJoin == "miter"
        result.strokeLineJoin = MiterJoin
    elseif strokeLineJoin == "round"
        result.strokeLineJoin = RoundJoin
    elseif strokeLineJoin == "bevel"
        result.strokeLineJoin = BevelJoin
    elseif strokeLineJoin == "inherit"
        # Keep inherited.
    else
        throw(ArgumentError("Invalid stroke-linejoin value $strokeLineJoin"))
    end

    if strokeMiterLimit != ""
        result.strokeMiterLimit = Float32(_svgParseFloat(strokeMiterLimit))
    end

    if strokeDashArray == "none"
        empty!(result.strokeDashArray)
    elseif !isempty(strokeDashArray) && strokeDashArray != "inherit"
        values = _svgSplitArgs(strokeDashArray)
        result.strokeDashArray = [Float32(_svgParseFloat(value)) for value in values]
    end

    if transform == ""
        # Inherit.
    else
        remaining = strip(transform)
        while !isempty(remaining)
            closeAt = findfirst(')', remaining)
            closeAt === nothing &&
                throw(ArgumentError("Unsupported SVG transform: $transform"))
            f = strip(remaining[1:closeAt])
            remaining = strip(remaining[closeAt + 1:end])

            if startswith(f, "matrix(")
                arr = _svgSplitArgs(f[8:end - 1])
                length(arr) != 6 &&
                    throw(ArgumentError("Unsupported SVG transform: $transform"))
                # SVG matrix(a b c d e f): x' = ax + cy + e, y' = bx + dy + f.
                # Row-major data layout: x' = d1x + d4y + d7, y' = d2x + d5y + d8.
                m = Mat3(
                    (Float32(_svgParseFloat(arr[1])),
                     Float32(_svgParseFloat(arr[2])), Float32(0),
                     Float32(_svgParseFloat(arr[3])),
                     Float32(_svgParseFloat(arr[4])), Float32(0),
                     Float32(_svgParseFloat(arr[5])),
                     Float32(_svgParseFloat(arr[6])), Float32(1)))
                result.transform = result.transform * m
            elseif startswith(f, "translate(")
                components = _svgSplitArgs(f[11:end - 1])
                length(components) in (1,2) || throw(ArgumentError("Unsupported SVG transform: $transform"))
                tx = Float32(_svgParseFloat(components[1]))
                ty = length(components) == 1 ? Float32(0) :
                    Float32(_svgParseFloat(components[2]))
                result.transform =
                    result.transform * translate(Vec2(tx, ty))
            elseif startswith(f, "rotate(")
                values = _svgSplitArgs(f[8:end - 1])
                length(values) in (1,3) || throw(ArgumentError("Unsupported SVG transform: $transform"))
                angle = Float32(_svgParseFloat(values[1]) * pi / 180)
                cx = length(values) > 1 ?
                    Float32(_svgParseFloat(values[2])) : Float32(0)
                cy = length(values) > 2 ?
                    Float32(_svgParseFloat(values[3])) : Float32(0)
                center = Vec2(cx, cy)
                result.transform = result.transform *
                    translate(center) * rotate(angle) *
                    translate(Vec2(-cx, -cy))
            elseif startswith(f, "scale(")
                values = _svgSplitArgs(f[7:end - 1])
                length(values) in (1,2) || throw(ArgumentError("Unsupported SVG transform: $transform"))
                sx = Float32(_svgParseFloat(values[1]))
                sy = length(values) > 1 ?
                    Float32(_svgParseFloat(values[2])) : sx
                result.transform = result.transform * scale(Vec2(sx, sy))
            else
                throw(ArgumentError("Unsupported SVG transform: $transform"))
            end
        end
    end

    return result
end

"""
    _svgLinearGradient!(gradients, node::SvgNode)

Read a user-space linear gradient with numeric endpoints. Collect stops in
document order and raise a descending offset to the previous offset.
"""
function _svgLinearGradient!(gradients, node::SvgNode)
    id = _svgAttr(node, "id")
    units = _svgAttr(node, "gradientUnits")
    units == "userSpaceOnUse" || throw(ArgumentError("Unsupported gradient units: $units"))
    transform = _svgAttr(node, "gradientTransform")
    isempty(transform) || throw(ArgumentError("Unsupported gradient transform: $transform"))
    coordinates = map(name -> Float32(_svgParseFloat(_svgAttr(node, name))),
                      ("x1","y1","x2","y2"))
    stops = ColorStop[]
    for child in node.children
        child.tag == "stop" || continue
        style = _svgStyle(child)
        color = parseHtmlColor(get(style, "stop-color", _svgAttr(child, "stop-color", "black")))
        opacity = _svgFraction(get(style, "stop-opacity", _svgAttr(child, "stop-opacity", "1")))
        alpha = UInt8(roundHalfAway(color.a * opacity))
        offset = _svgFraction(_svgAttr(child, "offset", "0"))
        previous = isempty(stops) ? 0f0 : last(stops).position
        push!(stops, ColorStop(ColorRGBA(color.r, color.g, color.b, alpha), max(previous, offset)))
    end
    gradients[id] = SvgLinearGradient(coordinates..., stops)
    return nothing
end

"""
    _svgDefinitions!(gradients, node::SvgNode)

Collect supported paint resources from a definition subtree without
admitting any shapes to the drawing.
"""
function _svgDefinitions!(gradients, node::SvgNode)
    for child in node.children
        if child.tag == "linearGradient"
            _svgAttr(child, "gradientUnits") == "userSpaceOnUse" || continue
            isempty(_svgAttr(child, "gradientTransform")) || continue
            _svgLinearGradient!(gradients, child)
        elseif child.tag in ("defs", "g")
            _svgDefinitions!(gradients, child)
        end
    end
    return nothing
end

"""
    parseSvgElement(node::SvgNode, gradients::Dict{String,SvgLinearGradient}, propertiesStack::Vector{SvgProperties}, groups=nothing, offset=0)

Return the `(Path, SvgProperties)`
elements for `node` and, for groups, its descendants. Unsupported tags are
skipped; `linearGradient` fills the gradient table.
"""
function parseSvgElement(
    node::SvgNode,
    gradients::Dict{String,SvgLinearGradient},
    propertiesStack::Vector{SvgProperties}, groups=nothing, offset=0
)
    out = Vector{Tuple{Path,SvgProperties}}()

    if node.tag in ("title", "desc")
        return out
    end

    if node.tag == "defs"
        _svgDefinitions!(gradients, node)
        return out
    end

    if node.tag == "g"
        props = parseSvgProperties(node, propertiesStack[end])
        return _svgChildren(node,props,gradients,propertiesStack,groups,offset)
    end

    if node.tag == "path"
        d = _svgAttr(node, "d")
        props = parseSvgProperties(node, propertiesStack[end])
        path = nothing # pre-declare: this build loses try-assigned locals
        try
            path = parsePath(d)
        catch
            _svgFail()
        end
        push!(out, (path, props))
        return out
    end

    if node.tag == "line"
        props = parseSvgProperties(node, propertiesStack[end])
        x1 = Float32(_svgParseFloat(_svgAttr(node, "x1", "0")))
        y1 = Float32(_svgParseFloat(_svgAttr(node, "y1", "0")))
        x2 = Float32(_svgParseFloat(_svgAttr(node, "x2", "0")))
        y2 = Float32(_svgParseFloat(_svgAttr(node, "y2", "0")))
        path = newPath()
        moveTo(path, x1, y1)
        lineTo(path, x2, y2)
        push!(out, (path, props))
        return out
    end

    if node.tag in ("polyline", "polygon")
        props = parseSvgProperties(node, propertiesStack[end])
        points = _svgAttr(node, "points")
        vecs = Vector{Vec2}()
        if occursin(",", points)
            for pair in split(points, ' ')
                parts = split(pair, ',')
                length(parts) != 2 && _svgFail()
                push!(vecs, Vec2(
                    Float32(_svgParseFloat(parts[1])),
                    Float32(_svgParseFloat(parts[2]))))
            end
        else
            parts = split(points, ' ')
            length(parts) % 2 != 0 && _svgFail()
            for i in 1:(length(parts) ÷ 2)
                push!(vecs, Vec2(
                    Float32(_svgParseFloat(parts[2 * i - 1])),
                    Float32(_svgParseFloat(parts[2 * i]))))
            end
        end
        isempty(vecs) && _svgFail()

        path = newPath()
        moveTo(path, vecs[1].x, vecs[1].y)
        for i in 2:length(vecs)
            lineTo(path, vecs[i].x, vecs[i].y)
        end
        if node.tag == "polygon"
            closePath(path)
        end
        push!(out, (path, props))
        return out
    end

    if node.tag == "rect"
        props = parseSvgProperties(node, propertiesStack[end])
        x = Float32(_svgParseFloat(_svgAttr(node, "x", "0")))
        y = Float32(_svgParseFloat(_svgAttr(node, "y", "0")))
        w = Float32(_svgParseFloat(_svgAttr(node, "width", "0")))
        h = Float32(_svgParseFloat(_svgAttr(node, "height", "0")))

        if w == 0 || h == 0
            return out
        end

        rx = max(Float32(_svgParseFloat(_svgAttr(node, "rx", "0"))),
            Float32(0))
        ry = max(Float32(_svgParseFloat(_svgAttr(node, "ry", "0"))),
            Float32(0))

        path = newPath()
        if rx > 0 || ry > 0
            if rx == 0
                rx = ry
            elseif ry == 0
                ry = rx
            end
            rx = min(rx, w / Float32(2))
            ry = min(ry, h / Float32(2))

            moveTo(path, x + rx, y)
            lineTo(path, x + w - rx, y)
            ellipticalArcTo(path, rx, ry, Float32(0), false, true,
                x + w, y + ry)
            lineTo(path, x + w, y + h - ry)
            ellipticalArcTo(path, rx, ry, Float32(0), false, true,
                x + w - rx, y + h)
            lineTo(path, x + rx, y + h)
            ellipticalArcTo(path, rx, ry, Float32(0), false, true,
                x, y + h - ry)
            lineTo(path, x, y + ry)
            ellipticalArcTo(path, rx, ry, Float32(0), false, true,
                x + rx, y)
        else
            rect(path, x, y, w, h)
        end
        push!(out, (path, props))
        return out
    end

    if node.tag in ("circle", "ellipse")
        props = parseSvgProperties(node, propertiesStack[end])
        cx = Float32(_svgParseFloat(_svgAttr(node, "cx", "0")))
        cy = Float32(_svgParseFloat(_svgAttr(node, "cy", "0")))
        rx = Float32(0)
        ry = Float32(0)
        if node.tag == "circle"
            rx = Float32(_svgParseFloat(_svgAttr(node, "r")))
            ry = rx
        else
            rx = Float32(_svgParseFloat(_svgAttr(node, "rx", "0")))
            ry = Float32(_svgParseFloat(_svgAttr(node, "ry", "0")))
        end
        path = newPath()
        ellipse(path, cx, cy, rx, ry)
        push!(out, (path, props))
        return out
    end

    if node.tag == "radialGradient"
        return out
    end

    if node.tag == "linearGradient"
        _svgLinearGradient!(gradients, node)
        return out
    end

    # Skip unsupported tags (mask, filter, text, ...) and continue.
    return out
end

"""
    parseSvg(root::SvgNode, width::Int=0, height::Int=0)

Read an SVG element tree using its integer viewBox extent by default.
Supply positive output width and height in pixels to scale the viewBox.
Invalid roots and extents raise `ArgumentError`.
"""
function parseSvg(root::SvgNode, width::Int = 0, height::Int = 0)
    if root.tag != "svg"
        _svgFail()
    end

    viewBox = _svgAttr(root, "viewBox")
    box = _svgSplitArgs(viewBox)
    length(box) == 4 || _svgFail()
    viewBoxMinX = _svgParseInt(box[1])
    viewBoxMinY = _svgParseInt(box[2])
    viewBoxWidth = _svgParseInt(box[3])
    viewBoxHeight = _svgParseInt(box[4])
    viewBoxWidth > 0 && viewBoxHeight > 0 || _svgFail()
    (width == 0 && height == 0 || width > 0 && height > 0) || _svgFail()

    rootProps = svgDefaultProperties()
    rootProps = parseSvgProperties(root, rootProps)

    w = 0
    h = 0
    if width == 0 && height == 0
        # Default to the view box size.
        w, h = viewBoxWidth, viewBoxHeight
    else
        w, h = width, height
        scaleX = Float32(width) / Float32(viewBoxWidth)
        scaleY = Float32(height) / Float32(viewBoxHeight)
        rootProps.transform = rootProps.transform *
            scale(Vec2(scaleX, scaleY))
    end
    if viewBoxMinX != 0 || viewBoxMinY != 0
        rootProps.transform = rootProps.transform * translate(Vec2(-viewBoxMinX,-viewBoxMinY))
    end

    gradients = Dict{String,SvgLinearGradient}()
    groups = SvgGroupBoundary[]
    elements = _svgChildren(root,rootProps,gradients,SvgProperties[],groups,0)
    return Svg(w, h, elements, gradients,groups)
end

"""
    _svgChildren(node, props, gradients, stack, groups, offset)

Traverse children in document order while temporarily pushing their inherited
properties. Collect gradient definitions and optional isolated group events.
`offset` counts the preceding drawable elements. Unwind the stack on error.
"""
function _svgChildren(node,props,gradients,stack,groups,offset)
    elements = Tuple{Path,SvgProperties}[]
    isolated = groups !== nothing && props.opacity != 1f0
    if isolated
        push!(groups,SvgGroupBoundary(offset+1,props.opacity))
        props.opacity = 1f0
    end
    push!(stack,props)
    try
        for child in node.children
            append!(elements,parseSvgElement(child,gradients,stack,groups,offset+length(elements)))
        end
    finally
        pop!(stack)
    end
    isolated && push!(groups,SvgGroupBoundary(offset+length(elements)+1,nothing))
    return elements
end

"""
    newImage(svg::Svg)

Render SVG fills and strokes to an owned premultiplied raster. Composite
isolated groups at their opacity and resolve supported local gradient URLs.
Malformed and missing resource references raise `ArgumentError`.
"""
function newImage(svg::Svg)
    result = newImage(svg.width, svg.height)

    layers = Union{Image,Nothing}[result]
    opacities = Float32[]
    boundary = 1
    blendMode = OverwriteBlend
    for i in 1:length(svg.elements)+1
        while boundary <= length(svg.groups) && svg.groups[boundary].index == i
            opacity = svg.groups[boundary].opacity
            if isnothing(opacity)
                child,alpha = pop!(layers),pop!(opacities)
                if child !== nothing
                    applyOpacity(child,alpha)
                    draw(layers[end],child)
                end
            else
                push!(opacities,opacity)
                push!(layers,opacity == 0 || layers[end] === nothing ? nothing : newImage(svg.width,svg.height))
            end
            boundary += 1
        end
        i > length(svg.elements) && break
        layers[end] === nothing && continue
        path,props = svg.elements[i]
        target = layers[end]
        if props.display && props.opacity > Float32(0)
            has_stroke = props.stroke.a != 0 && props.strokeWidth > 0f0
            isolate_element = props.opacity != 1f0 && props.fill != "none" && has_stroke
            dest = isolate_element ? newImage(svg.width,svg.height) : target
            opacity = isolate_element ? 1f0 : props.opacity
            if props.fill != "none"
                paint = if startswith(props.fill, "url(")
                    url = match(r"^url\(\s*#([^\s()]+)\s*\)", props.fill)
                    url === nothing && throw(ArgumentError("Malformed fill: $(props.fill)"))
                    id = only(url.captures)
                    gradient = get(svg.linearGradients, id, nothing)
                    gradient === nothing && throw(ArgumentError("Missing SVG resource $id"))
                    p = newPaint(LinearGradientPaint)
                    p.gradientHandlePositions = [
                        props.transform * Vec2(gradient.x1, gradient.y1),
                        props.transform * Vec2(gradient.x2, gradient.y2)]
                    p.gradientStops = gradient.stops
                    p
                else
                    Paint(rgbx(parseHtmlColor(props.fill)))
                end

                paint.opacity = props.fillOpacity * opacity
                paint.blendMode = blendMode

                fillPath(
                    dest, path, paint;
                    transform = props.transform,
                    windingRule = props.fillRule)
            end

            # Switch to normal when compositing multiple paths.
            blendMode = NormalBlend

            if has_stroke
                p = Paint(props.stroke)
                sa = Float32(p.color.a) / Float32(255)
                sa = sa * (opacity * props.strokeOpacity)
                p.color = ColorRGBA(
                    p.color.r, p.color.g, p.color.b,
                    UInt8(roundHalfAway(sa * Float32(255))))
                strokePath(
                    dest, path, p;
                    transform = props.transform,
                    strokeWidth = props.strokeWidth,
                    lineCap = props.strokeLineCap,
                    lineJoin = props.strokeLineJoin,
                    miterLimit = props.strokeMiterLimit,
                    dashes = props.strokeDashArray)
            end
            if isolate_element
                applyOpacity(dest,props.opacity)
                draw(target,dest)
            end
        end
    end

    return result
end

# ---------- XML backend ----------

"""
    _XML_PKGID

Package identifier for the lazy SVG XML parser.
"""
const _XML_PKGID = Base.PkgId(
    Base.UUID("72c71f33-b9b6-44de-8c94-c961784809e2"), "XML")

"""
    _requireXml()

Load and return the packaged XML parser on first use.
"""
_requireXml() = Base.require(_XML_PKGID)

"""
    _isXmlElement(el)

Return whether the XML node carries an element tag.
"""
function _isXmlElement(el)
    return el.tag !== nothing
end

"""
    _svgCollapseWs(s::String)

Replace runs of XML whitespace in an attribute with one ASCII space.
"""
function _svgCollapseWs(s::String)
    if isempty(s)
        return s
    end
    out = String[]
    prevWs = false
    for c in s
        if c == ' ' || c == '\t' || c == '\n' || c == '\r'
            if !prevWs
                push!(out, " ")
            end
            prevWs = true
        else
            push!(out, string(c))
            prevWs = false
        end
    end
    return join(out)
end

"""
    _svgNodeFrom(el)

Recursively copy an XML element, its normalized attributes and its element children.
"""
function _svgNodeFrom(el)
    attrs = el.attributes
    attrList = if attrs === nothing
        Tuple{String,String}[]
    else
        [(String(k), _svgCollapseWs(String(v))) for (k, v) in attrs]
    end
    children = el.children
    kids = if children === nothing
        SvgNode[]
    else
        [_svgNodeFrom(c) for c in children if _isXmlElement(c)]
    end
    return SvgNode(String(el.tag), attrList, kids)
end

"""
    parseSvg(data::String, width::Int=0, height::Int=0)

Parse SVG XML and return its drawing at the viewBox size or the supplied
positive pixel dimensions. Invalid XML or SVG data raises `ArgumentError`.
"""
function parseSvg(data::String, width::Int = 0, height::Int = 0)
    xml = _requireXml()
    # Pre-declare `doc`: this build loses locals first assigned inside a
    # try block (verified; see T008 notes).
    doc = nothing
    try
        # invokelatest: XML may be required (lazy discovery, D028) by this
        # very call, so `parse` can be newer than this method instance.
        doc = Base.invokelatest(xml.parse, data, xml.Node)
    catch
        _svgFail()
    end
    root = nothing
    for c in doc.children
        if _isXmlElement(c)
            root = c
            break
        end
    end
    root === nothing && _svgFail()
    return parseSvg(_svgNodeFrom(root), width, height)
end
