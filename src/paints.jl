# ---------- paints ----------
# Paint colors and gradient stops store straight-alpha ColorRGBA.
# Gradient interpolation uses Float32 before quantization and premultiplication.
# Drawing clamps opacity on a copy of the paint. Non-solid fills apply
# opacity through the coverage mask.

"""
    PaintKind(value::Int)

Identify a paint operation. Drawing admits the six predefined paint kinds.
"""
struct PaintKind
    value::Int
end

"""Fill with a constant straight-alpha color."""
const SolidPaint = PaintKind(0)
"""Sample a single image through its placement transform."""
const ImagePaint = PaintKind(1)
"""Sample a periodically repeated image through its placement transform."""
const TiledImagePaint = PaintKind(2)
"""Sample stops along the axis between two handles."""
const LinearGradientPaint = PaintKind(3)
"""Sample stops by elliptical distance from a center handle."""
const RadialGradientPaint = PaintKind(4)
"""Sample stops by angle around a center handle."""
const AngularGradientPaint = PaintKind(5)

"""
    ColorStop(color::ColorRGBA, position::Float32)

Pair straight RGBA with a position in gradient coordinates. Samples outside
the stops use the nearest endpoint.
"""
struct ColorStop
    color::ColorRGBA
    position::Float32
end

"""
    Paint

Store a fill kind, straight solid color, opacity and blend operation.
Image paints retain their source and placement transform. Gradient paints
store handles in image coordinates and stops in gradient coordinates. Drawing
clamps opacity on a local copy.
"""
mutable struct Paint
    kind::PaintKind
    color::ColorRGBA
    opacity::Float32
    blendMode::BlendMode
    image::Union{Image,Nothing}
    imageMat::Mat3
    gradientHandlePositions::Vector{Vec2}
    gradientStops::Vector{ColorStop}
end

"""
    newPaint(kind::PaintKind)

Create a transparent paint with unit opacity, normal blending and identity image placement.
"""
function newPaint(kind::PaintKind)
    return Paint(
        kind,
        ColorRGBA(0x00, 0x00, 0x00, 0x00),
        Float32(1),
        NormalBlend,
        nothing,
        mat3(),
        Vector{Vec2}(),
        Vector{ColorStop}())
end

"""
    Paint(color::ColorRGBA; opacity=1f0, blendMode=NormalBlend) -> Paint

Create a solid paint from a straight-alpha color. The real opacity is
converted to Float32 at construction. Drawing clamps finite opacity using a
paint copy and rejects nonfinite stored values before painting. Conversion
errors propagate.
"""
function Paint(color::ColorRGBA; opacity::Real = Float32(1),
    blendMode = NormalBlend)
    p = newPaint(SolidPaint)
    p.color = color
    p.opacity = convert(Float32, opacity)
    p.blendMode = blendMode
    return p
end

"""
    Paint(c::ColorRGB)

Create an opaque solid paint from RGB bytes.
"""
Paint(c::ColorRGB) = Paint(ColorRGBA(c.r, c.g, c.b, 0xff))
"""
    Paint(c::ColorRGBX)

Convert premultiplied image bytes to a straight solid paint.
"""
Paint(c::ColorRGBX) = Paint(rgba(c))

"""
    Paint(s::String)

Parse a color string into a solid paint. Reject malformed or unknown colors with `ArgumentError`.
"""
function Paint(s::String)
    try
        return Paint(parseHtmlColor(s))
    catch
        throw(ArgumentError("Unable to parse color $(s)"))
    end
end

"""
    Paint(image::Image; opacity=1f0, blendMode=NormalBlend, imageMat=mat3()) -> Paint

Create an image paint with the same Float32 opacity behavior as the solid
constructor. The supplied image and mapping are kept for sampling. No image
copy is made at construction.
"""
function Paint(image::Image; opacity::Real = Float32(1),
    blendMode = NormalBlend, imageMat::Mat3 = mat3())
    p = newPaint(ImagePaint)
    p.image = image
    p.imageMat = imageMat
    p.opacity = convert(Float32, opacity)
    p.blendMode = blendMode
    return p
end

"""
    Paint(kind::PaintKind)

Construct an empty paint of the requested kind.
"""
Paint(kind::PaintKind) = newPaint(kind)

"""
    Base.copy(paint::Paint)

Copy mutable paint settings and gradient arrays. Retain the same source image.
"""
function Base.copy(paint::Paint)
    p = newPaint(paint.kind)
    p.blendMode = paint.blendMode
    p.opacity = paint.opacity
    p.color = paint.color
    p.image = paint.image
    p.imageMat = paint.imageMat
    p.gradientHandlePositions = copy(paint.gradientHandlePositions)
    p.gradientStops = copy(paint.gradientStops)
    return p
end

"""
    hexDigit(c)

Decode an ASCII hexadecimal digit. Raise `ArgumentError` on other characters.
"""
function hexDigit(c)
    (c >= '0' && c <= '9') && return Int(c) - Int('0')
    (c >= 'a' && c <= 'f') && return 10 + Int(c) - Int('a')
    (c >= 'A' && c <= 'F') && return 10 + Int(c) - Int('A')
    throw(ArgumentError("format is not hex"))
end

"""Named CSS RGB colors from chroma's color table."""
const _htmlColorNames = Dict{String,UInt32}(
    "aliceblue" => 0xf0f8ff,
    "antiquewhite" => 0xfaebd7,
    "aqua" => 0x00ffff,
    "aquamarine" => 0x7fffd4,
    "azure" => 0xf0ffff,
    "beige" => 0xf5f5dc,
    "bisque" => 0xffe4c4,
    "black" => 0x000000,
    "blanchedalmond" => 0xffebcd,
    "blue" => 0x0000ff,
    "blueviolet" => 0x8a2be2,
    "brown" => 0xa52a2a,
    "burlywood" => 0xdeb887,
    "cadetblue" => 0x5f9ea0,
    "chartreuse" => 0x7fff00,
    "chocolate" => 0xd2691e,
    "coral" => 0xff7f50,
    "cornflowerblue" => 0x6495ed,
    "cornsilk" => 0xfff8dc,
    "crimson" => 0xdc143c,
    "cyan" => 0x00ffff,
    "darkblue" => 0x00008b,
    "darkcyan" => 0x008b8b,
    "darkgoldenrod" => 0xb8860b,
    "darkgray" => 0xa9a9a9,
    "darkgrey" => 0xa9a9a9,
    "darkgreen" => 0x006400,
    "darkkhaki" => 0xbdb76b,
    "darkmagenta" => 0x8b008b,
    "darkolivegreen" => 0x556b2f,
    "darkorange" => 0xff8c00,
    "darkorchid" => 0x9932cc,
    "darkred" => 0x8b0000,
    "darksalmon" => 0xe9967a,
    "darkseagreen" => 0x8fbc8f,
    "darkslateblue" => 0x483d8b,
    "darkslategray" => 0x2f4f4f,
    "darkslategrey" => 0x2f4f4f,
    "darkturquoise" => 0x00ced1,
    "darkviolet" => 0x9400d3,
    "deeppink" => 0xff1493,
    "deepskyblue" => 0x00bfff,
    "dimgray" => 0x696969,
    "dimgrey" => 0x696969,
    "dodgerblue" => 0x1e90ff,
    "firebrick" => 0xb22222,
    "floralwhite" => 0xfffaf0,
    "forestgreen" => 0x228b22,
    "fuchsia" => 0xff00ff,
    "gainsboro" => 0xdcdcdc,
    "ghostwhite" => 0xf8f8ff,
    "gold" => 0xffd700,
    "goldenrod" => 0xdaa520,
    "gray" => 0x808080,
    "grey" => 0x808080,
    "green" => 0x008000,
    "greenyellow" => 0xadff2f,
    "honeydew" => 0xf0fff0,
    "hotpink" => 0xff69b4,
    "indianred" => 0xcd5c5c,
    "indigo" => 0x4b0082,
    "ivory" => 0xfffff0,
    "khaki" => 0xf0e68c,
    "lavender" => 0xe6e6fa,
    "lavenderblush" => 0xfff0f5,
    "lawngreen" => 0x7cfc00,
    "lemonchiffon" => 0xfffacd,
    "lightblue" => 0xadd8e6,
    "lightcoral" => 0xf08080,
    "lightcyan" => 0xe0ffff,
    "lightgoldenrodyellow" => 0xfafad2,
    "lightgray" => 0xd3d3d3,
    "lightgrey" => 0xd3d3d3,
    "lightgreen" => 0x90ee90,
    "lightpink" => 0xffb6c1,
    "lightsalmon" => 0xffa07a,
    "lightseagreen" => 0x20b2aa,
    "lightskyblue" => 0x87cefa,
    "lightslategray" => 0x778899,
    "lightslategrey" => 0x778899,
    "lightsteelblue" => 0xb0c4de,
    "lightyellow" => 0xffffe0,
    "lime" => 0x00ff00,
    "limegreen" => 0x32cd32,
    "linen" => 0xfaf0e6,
    "magenta" => 0xff00ff,
    "maroon" => 0x800000,
    "mediumaquamarine" => 0x66cdaa,
    "mediumblue" => 0x0000cd,
    "mediumorchid" => 0xba55d3,
    "mediumpurple" => 0x9370db,
    "mediumseagreen" => 0x3cb371,
    "mediumslateblue" => 0x7b68ee,
    "mediumspringgreen" => 0x00fa9a,
    "mediumturquoise" => 0x48d1cc,
    "mediumvioletred" => 0xc71585,
    "midnightblue" => 0x191970,
    "mintcream" => 0xf5fffa,
    "mistyrose" => 0xffe4e1,
    "moccasin" => 0xffe4b5,
    "navajowhite" => 0xffdead,
    "navy" => 0x000080,
    "oldlace" => 0xfdf5e6,
    "olive" => 0x808000,
    "olivedrab" => 0x6b8e23,
    "orange" => 0xffa500,
    "orangered" => 0xff4500,
    "orchid" => 0xda70d6,
    "palegoldenrod" => 0xeee8aa,
    "palegreen" => 0x98fb98,
    "paleturquoise" => 0xafeeee,
    "palevioletred" => 0xdb7093,
    "papayawhip" => 0xffefd5,
    "peachpuff" => 0xffdab9,
    "peru" => 0xcd853f,
    "pink" => 0xffc0cb,
    "plum" => 0xdda0dd,
    "powderblue" => 0xb0e0e6,
    "purple" => 0x800080,
    "rebeccapurple" => 0x663399,
    "red" => 0xff0000,
    "rosybrown" => 0xbc8f8f,
    "royalblue" => 0x4169e1,
    "saddlebrown" => 0x8b4513,
    "salmon" => 0xfa8072,
    "sandybrown" => 0xf4a460,
    "seagreen" => 0x2e8b57,
    "seashell" => 0xfff5ee,
    "sienna" => 0xa0522d,
    "silver" => 0xc0c0c0,
    "skyblue" => 0x87ceeb,
    "slateblue" => 0x6a5acd,
    "slategray" => 0x708090,
    "slategrey" => 0x708090,
    "snow" => 0xfffafa,
    "springgreen" => 0x00ff7f,
    "steelblue" => 0x4682b4,
    "tan" => 0xd2b48c,
    "teal" => 0x008080,
    "thistle" => 0xd8bfd8,
    "tomato" => 0xff6347,
    "turquoise" => 0x40e0d0,
    "violet" => 0xee82ee,
    "wheat" => 0xf5deb3,
    "white" => 0xffffff,
    "whitesmoke" => 0xf5f5f5,
    "yellow" => 0xffff00,
    "yellowgreen" => 0x9acd32,
)

"""
    _htmlChannelByte(v::Float64)

Clamp a CSS RGB component to the byte range and round ties away from zero.
"""
function _htmlChannelByte(v::Float64)
    return UInt8(clamp(roundHalfAway(min(1.0, v / 255) * 255), 0, 255))
end

"""
    _htmlAlphaByte(v::Float64)

Clamp unit CSS alpha and round it to the nearest byte with ties away from zero.
"""
function _htmlAlphaByte(v::Float64)
    return UInt8(clamp(roundHalfAway(min(1.0, v) * 255), 0, 255))
end

"""
    _htmlFloat(text::AbstractString)

Parse a numeric CSS component and express malformed values as `ArgumentError`.
"""
function _htmlFloat(text::AbstractString)
    try
        return parse(Float64, text)
    catch
        throw(ArgumentError("Invalid SVG data"))
    end
end

"""
    _parseHtmlRgb(t::AbstractString)

Parse CSS `rgb(r, g, b)` with byte-valued components and opaque alpha.
"""
function _parseHtmlRgb(t::AbstractString)
    startswith(t,"rgb(") || throw(ArgumentError("Expected 'rgb('"))
    endswith(t,')') || throw(ArgumentError("Expected ')'"))
    inner = replace(chop(t;head=4,tail=1), ' ' => "")
    arr = split(inner, ",")
    length(arr) != 3 && throw(ArgumentError("Expected 3 numbers in rgb()"))
    return ColorRGBA(_htmlChannelByte(_htmlFloat(arr[1])),
        _htmlChannelByte(_htmlFloat(arr[2])),
        _htmlChannelByte(_htmlFloat(arr[3])), 0xff)
end

"""
    _parseHtmlRgba(t::AbstractString)

Parse CSS `rgba(r, g, b, a)` with byte-valued RGB and normalized alpha.
"""
function _parseHtmlRgba(t::AbstractString)
    startswith(t,"rgba(") || throw(ArgumentError("Expected 'rgba('"))
    endswith(t,')') || throw(ArgumentError("Expected ')'"))
    inner = replace(chop(t;head=5,tail=1), ' ' => "")
    arr = split(inner, ",")
    length(arr) != 4 && throw(ArgumentError("Expected 4 numbers in rgba()"))
    return ColorRGBA(_htmlChannelByte(_htmlFloat(arr[1])),
        _htmlChannelByte(_htmlFloat(arr[2])),
        _htmlChannelByte(_htmlFloat(arr[3])),
        _htmlAlphaByte(_htmlFloat(arr[4])))
end

"""
    parseHtmlColor(text::String)

Parse a CSS color into straight `ColorRGBA`. Accept short and long hex RGB,
`rgb()`, `rgba()`, and case-insensitive named colors.
"""
function parseHtmlColor(text::String)
    t = strip(text)
    isempty(t) && throw(ArgumentError("HTML color invalid: $(text)"))
    if t[1] == '#'
        if length(t) == 4
            # chroma `parseHtmlHexTiny`: channel = d / 15 (float), a = 1.
            f(d) = UInt8(roundHalfAway(Float32(d) / Float32(15) * Float32(255)))
            return ColorRGBA(f(hexDigit(t[2])), f(hexDigit(t[3])),
                f(hexDigit(t[4])), 0xff)
        elseif length(t) == 7
            pair(i) = UInt8(hexDigit(t[i]) * 16 + hexDigit(t[i + 1]))
            return ColorRGBA(pair(2), pair(4), pair(6), 0xff)
        end
        throw(ArgumentError("HTML color invalid: $(text)"))
    end
    # chroma checks `rgba` before `rgb` (both are prefixes of each other).
    if length(t) > 4 && startswith(t,"rgba")
        return _parseHtmlRgba(t)
    end
    if length(t) > 3 && startswith(t,"rgb")
        return _parseHtmlRgb(t)
    end
    # chroma `parseHtmlName`: toLowerAscii, then the colorNames table.
    v = get(_htmlColorNames, lowercase(t), nothing)
    v === nothing &&
        throw(ArgumentError("Not a valid color name: $(text)"))
    return ColorRGBA(UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff),
        UInt8(v & 0xff), 0xff)
end

"""
    Base.convert(::Type{Paint}, v::Paint)

Return the supplied paint without copying its settings.
"""
Base.convert(::Type{Paint}, v::Paint) = v
"""
    Base.convert(::Type{Paint}, v)

Convert a supported color or CSS color string to solid paint. Reject other input types.
"""
function Base.convert(::Type{Paint}, v)
    (v isa ColorRGB || v isa ColorRGBA || v isa ColorRGBX || v isa String) ||
        throw(ArgumentError("Paint cannot be converted from $(typeof(v))"))
    return Paint(v)
end

"""
    colorStop(color, position::Float32)

Convert a supported color or CSS color string to a straight-alpha gradient stop.
"""
function colorStop(color, position::Float32)
    c = color isa ColorRGB ? ColorRGBA(color.r, color.g, color.b, 0xff) :
        color isa ColorRGBA ? color :
        color isa ColorRGBX ? rgba(color) :
        color isa String ? parseHtmlColor(color) :
        throw(ArgumentError("colorStop color must be a ColorRGB, ColorRGBA, ColorRGBX or hex string"))
    return ColorStop(c, position)
end

"""
    solidColorRGBX(paint::Paint)

Scale straight color alpha by the admitted paint opacity and premultiply the channels.
"""
function solidColorRGBX(paint::Paint)
    c = paint.color
    a = UInt8(roundHalfAway(Float32(c.a) / Float32(255) * paint.opacity * Float32(255)))
    return rgbx(ColorRGBA(c.r, c.g, c.b, a))
end

"""
    _checkImagePaintTransform(matrix::Mat3)

Validate that an image placement and its inverse contain only finite values.
Raise `ArgumentError` if the image cannot be sampled through the transform.
"""
function _checkImagePaintTransform(matrix::Mat3)
    all(isfinite,matrix.data) && all(isfinite,inverse(matrix).data) ||
        throw(ArgumentError("Image paint transform must be finite and invertible"))
    return nothing
end

"""
    _paintForDraw(paint::Paint)

Validate the paint for the raster kernels and return a copy with its opacity
clamped to `[0, 1]`. Paint, color stops and source placement stay caller-owned.
"""
function _paintForDraw(paint::Paint)
    isfinite(paint.opacity) || throw(ArgumentError("Paint opacity must be finite"))
    blender(paint.blendMode)
    if paint.kind in (LinearGradientPaint,RadialGradientPaint,AngularGradientPaint)
        count = paint.kind === LinearGradientPaint ? 2 : 3
        length(paint.gradientHandlePositions) == count ||
            throw(ArgumentError("Invalid gradient handle count"))
        !isempty(paint.gradientStops) && all(s -> isfinite(s.position),paint.gradientStops) &&
            issorted(map(s -> s.position,paint.gradientStops)) ||
            throw(ArgumentError("Gradient stops must be nonempty, finite and ordered"))
        all(p -> isfinite(p.x) && isfinite(p.y),paint.gradientHandlePositions) ||
            throw(ArgumentError("Gradient handles must be finite"))
        a,b = paint.gradientHandlePositions[1:2]
        axis = b-a
        isfinite(dot(axis,axis)) && dot(axis,axis)>0 ||
            throw(ArgumentError("Gradient axis must be finite and nonzero"))
        if count == 3
            c=paint.gradientHandlePositions[3]-a
            area=axis.x*c.y-axis.y*c.x
            isfinite(area) && area!=0 || throw(ArgumentError("Gradient handles must be independent"))
        end
    elseif paint.kind in (ImagePaint,TiledImagePaint)
        paint.image !== nothing || throw(ArgumentError("Image paint requires paint.image"))
        _checkImagePaintTransform(paint.imageMat)
    elseif paint.kind !== SolidPaint
        throw(ArgumentError("Unsupported paint kind"))
    end
    result=copy(paint)
    result.opacity=clamp(result.opacity,0f0,1f0)
    result
end

function _paintShapes!(image::Image,shapes,paint::Paint,windingRule)
    paint.opacity == 0f0 && return nothing
    if paint.kind === SolidPaint
        paint.color.a == 0x00 && paint.blendMode !== OverwriteBlend && paint.blendMode !== MaskBlend && return nothing
        fillShapes(image,shapes,solidColorRGBX(paint),windingRule;blendMode=paint.blendMode)
        return nothing
    end
    mask=newImage(image.width,image.height)
    fillShapes(mask,shapes,ColorRGBX(0xff,0xff,0xff,0xff),windingRule)
    opacity=paint.opacity
    paint.opacity=1f0 # Call-owned paint, never the caller's mutable state.
    if paint.kind in (LinearGradientPaint,RadialGradientPaint,AngularGradientPaint)
        _fillGradientMasked(image,mask,paint,blender(paint.blendMode),roundHalfAway(255f0*opacity))
    else
        pixels=newImage(image.width,image.height)
        if paint.kind === ImagePaint
            draw(pixels,paint.image,paint.imageMat)
        else
            drawTiled(pixels,paint.image,paint.imageMat)
        end
        opacity==1f0 || applyOpacity(mask,opacity)
        draw(pixels,mask;blendMode=MaskBlend)
        draw(image,pixels;blendMode=paint.blendMode)
    end
    nothing
end

"""
Interpolate neighboring stops in Float32, clamping to the endpoint colors
outside the stop range. Apply paint opacity and premultiply the result.
"""
function gradientColor(paint::Paint, t::Float32)
    stops = paint.gradientStops
    index = -1
    for (k, stop) in enumerate(stops)
        if stop.position < t
            index = k
        end
        if stop.position > t
            break
        end
    end
    if index == -1
        c = _toF(stops[1].color)
    elseif index + 1 > length(stops)
        c = _toF(stops[index].color)
    else
        gs1 = stops[index]
        gs2 = stops[index + 1]
        v = (t - gs1.position) / (gs2.position - gs1.position)
        c1 = _toF(gs1.color)
        c2 = _toF(gs2.color)
        c = _FColor(
            c1.r * (Float32(1) - v) + c2.r * v,
            c1.g * (Float32(1) - v) + c2.g * v,
            c1.b * (Float32(1) - v) + c2.b * v,
            c1.a * (Float32(1) - v) + c2.a * v)
    end
    c = _FColor(c.r, c.g, c.b, c.a * paint.opacity)
    cc = ColorRGBA(
        UInt8(roundHalfAway(c.r * 255f0) % 256),
        UInt8(roundHalfAway(c.g * 255f0) % 256),
        UInt8(roundHalfAway(c.b * 255f0) % 256),
        UInt8(roundHalfAway(c.a * 255f0) % 256))
    return rgbx(cc)
end

"""
Fill with a linear gradient. Two handles define the projection line and
at least one stop supplies color.
"""
function fillGradientLinear(image::Image, paint::Paint)
    paint = _paintForDraw(paint)
    if length(paint.gradientHandlePositions) != 2
        throw(ArgumentError("Linear gradient requires 2 handles"))
    end
    if length(paint.gradientStops) == 0
        throw(ArgumentError("Gradient must have at least 1 color stop"))
    end
    paint.opacity = clamp(paint.opacity, Float32(0), Float32(1))
    if paint.opacity == Float32(0)
        return nothing
    end
    toLineSpace(at, to, point::Vec2) = begin
        d = to - at
        det = d.x * d.x + d.y * d.y
        (d.y * (point.y - at.y) + d.x * (point.x - at.x)) / det
    end
    at = paint.gradientHandlePositions[1]
    to = paint.gradientHandlePositions[2]
    if at.y == to.y # horizontal
        for x in 0:(image.width - 1)
            t = toLineSpace(at, to, Vec2(Float32(x), 0f0))
            rgbx = gradientColor(paint, t)
            for y in 0:(image.height - 1)
                set_pixel(image, x + 1, y + 1, rgbx)
            end
        end
    elseif at.x == to.x # vertical
        for y in 0:(image.height - 1)
            t = toLineSpace(at, to, Vec2(0f0, Float32(y)))
            rgbx = gradientColor(paint, t)
            for x in 0:(image.width - 1)
                set_pixel(image, x + 1, y + 1, rgbx)
            end
        end
    else
        for y in 0:(image.height - 1)
            for x in 0:(image.width - 1)
                t = toLineSpace(at, to, Vec2(Float32(x), Float32(y)))
                set_pixel(image, x + 1, y + 1, gradientColor(paint, t))
            end
        end
    end
    return nothing
end

"""
Fill `image` with a radial gradient: 3 handles (center, edge, skew) map the unit circle into
`translate(center) * rotate(angle) * scale(distanceX, distanceY)`; the
distance from center in that space is `t`.
"""
function fillGradientRadial(image::Image, paint::Paint)
    paint = _paintForDraw(paint)
    if length(paint.gradientHandlePositions) != 3
        throw(ArgumentError("Radial gradient requires 3 handles"))
    end
    if length(paint.gradientStops) == 0
        throw(ArgumentError("Gradient must have at least 1 color stop"))
    end
    paint.opacity = clamp(paint.opacity, Float32(0), Float32(1))
    if paint.opacity == Float32(0)
        return nothing
    end
    center = paint.gradientHandlePositions[1]
    edge = paint.gradientHandlePositions[2]
    skew = paint.gradientHandlePositions[3]
    distanceX = length(center - edge)
    distanceY = length(center - skew)
    gradientAngle = fixAngle(angle(normalize(center - edge)))
    mat = inverse(
        translate(center) * rotate(gradientAngle) *
        scale(Vec2(distanceX, distanceY)))
    for y in 0:(image.height - 1)
        for x in 0:(image.width - 1)
            xy = Vec2(Float32(x), Float32(y))
            t = length(mat * xy)
            set_pixel(image, x + 1, y + 1, gradientColor(paint, t))
        end
    end
    return nothing
end

"""
Fill `image` with an angular (conic) gradient: 3 handles (center, edge); `t` is the normalized absolute angle
from `edge` around `center` (0 at the edge direction, 1 at the wrap).
"""
function fillGradientAngular(image::Image, paint::Paint)
    paint = _paintForDraw(paint)
    if length(paint.gradientHandlePositions) != 3
        throw(ArgumentError("Angular gradient requires 2 handles"))
    end
    if length(paint.gradientStops) == 0
        throw(ArgumentError("Gradient must have at least 1 color stop"))
    end
    paint.opacity = clamp(paint.opacity, Float32(0), Float32(1))
    if paint.opacity == Float32(0)
        return nothing
    end
    center = paint.gradientHandlePositions[1]
    edge = paint.gradientHandlePositions[2]
    f32PI = Float32(pi)
    gradientAngle = fixAngle(angle(normalize(edge - center)))
    for y in 0:(image.height - 1)
        for x in 0:(image.width - 1)
            xy = Vec2(Float32(x), Float32(y))
            a = angle(normalize(xy - center))
            t = fixAngle(a + gradientAngle + f32PI / Float32(2)) /
                Float32(2) / f32PI + Float32(0.5)
            set_pixel(image, x + 1, y + 1, gradientColor(paint, t))
        end
    end
    return nothing
end

"""
Fill `image` with the paint's gradient by kind; non-gradient paints raise.
"""
function fillGradient(image::Image, paint::Paint)
    if paint.kind === LinearGradientPaint
        return fillGradientLinear(image, paint)
    elseif paint.kind === RadialGradientPaint
        return fillGradientRadial(image, paint)
    elseif paint.kind === AngularGradientPaint
        return fillGradientAngular(image, paint)
    end
    throw(ArgumentError("Paint must be a gradient"))
end

# ---------- T022 single-buffer gradient fill ----------
#
# For a non-solid gradient paint the former pipeline needed two full-canvas
# buffers: the coverage `mask` plus a `fillImg` canvas that the gradient was
# drawn into before `applyOpacity(mask, ·)` + `draw(fillImg, mask;
# MaskBlend)` + `draw(image, fillImg; paint.blendMode)` cut it out. These
# variants instead sample the gradient and perform that exact arithmetic
# (applyOpacity's `o = roundHalfAway(Float32(255) * opacity)` scaling, then
# blendMask's `UInt8(Int(ch) * k ÷ 255)`, then the paint's blend) without
# the fill canvas, so only the coverage mask is a full-canvas allocation
# (the row scratch below is 4*width bytes). `paint.opacity` must be 1
# when called (the caller restores it after); `o` carries the saved
# opacity; stop positions must be finite (validated in the dispatch, so
# errors leave the image untouched).
#
# Loop shape (measured at 1080p): a single merged sample+cut+blend loop
# ran ~5 ms slower than the separate passes, so every geometry runs three
# simple passes over one reused row scratch buffer (4*width bytes, owned
# by this call): the geometry loop samples the gradient into the row
# (horizontal keeps the per-column samples in a second row buffer, since
# the cut-out mutates the row in place), `_cutRowOut!` applies the mask
# cut-out (applyOpacity + MaskBlend arithmetic), and `_blendRowInto!`
# composites the row with blendRect's exact per-pixel branches.

# Mask cut-out pass over one row (T022): `row` holds the raw gradient
# sample (opacity 1); scale each channel in place by the coverage at
# `dm[i + 4]` — applyOpacity's `o` scaling, then blendMask's
# `UInt8(Int(ch) * k ÷ 255)`.
function _cutRowOut!(row::Vector{UInt8}, dm::Vector{UInt8}, i::Int, w::Int,
                     o::Int)
    j = 0
    @inbounds for x in 0:(w - 1)
        k = Int(dm[i + 4])
        if o != 255
            k = o == 0 ? 0 : k * o ÷ 255
        end
        row[j + 1] = UInt8(Int(row[j + 1]) * k ÷ 255)
        row[j + 2] = UInt8(Int(row[j + 2]) * k ÷ 255)
        row[j + 3] = UInt8(Int(row[j + 3]) * k ÷ 255)
        row[j + 4] = UInt8(Int(row[j + 4]) * k ÷ 255)
        i += 4
        j += 4
    end
    return nothing
end

# Composite pass over one row (T022): `row` holds the mask-cut gradient
# bytes; blend them into the image row at `da[i+1..]` with blendRect's
# exact per-pixel branches for `mode` (the mode branch is hoisted out of
# the pixel loop, as in blendRect's NormalBlend/OverwriteBlend/generic
# branches).
function _blendRowInto!(
    da::Vector{UInt8}, row::Vector{UInt8}, i::Int, w::Int,
    blend, mode::BlendMode
)
    j = 0
    if mode === NormalBlend
        @inbounds for x in 0:(w - 1)
            if row[j + 4] == 0xff
                da[i + 1] = row[j + 1]
                da[i + 2] = row[j + 2]
                da[i + 3] = row[j + 3]
                da[i + 4] = row[j + 4]
            else
                src = ColorRGBX(row[j + 1], row[j + 2], row[j + 3], row[j + 4])
                dst = ColorRGBX(da[i + 1], da[i + 2], da[i + 3], da[i + 4])
                out = blendNormal(dst, src)
                da[i + 1] = out.r
                da[i + 2] = out.g
                da[i + 3] = out.b
                da[i + 4] = out.a
            end
            i += 4
            j += 4
        end
    elseif mode === OverwriteBlend
        @inbounds for x in 0:(w - 1)
            da[i + 1] = row[j + 1]
            da[i + 2] = row[j + 2]
            da[i + 3] = row[j + 3]
            da[i + 4] = row[j + 4]
            i += 4
            j += 4
        end
    else
        @inbounds for x in 0:(w - 1)
            src = ColorRGBX(row[j + 1], row[j + 2], row[j + 3], row[j + 4])
            dst = ColorRGBX(da[i + 1], da[i + 2], da[i + 3], da[i + 4])
            out = blend(dst, src)
            da[i + 1] = out.r
            da[i + 2] = out.g
            da[i + 3] = out.b
            da[i + 4] = out.a
            i += 4
            j += 4
        end
    end
    return nothing
end

"""Fill with a linear gradient through the coverage mask using the paint blend mode."""
function _fillGradientLinearMasked(
    image::Image, mask::Image, paint::Paint, blend, o::Int
)
    if length(paint.gradientHandlePositions) != 2
        throw(ArgumentError("Linear gradient requires 2 handles"))
    end
    if length(paint.gradientStops) == 0
        throw(ArgumentError("Gradient must have at least 1 color stop"))
    end
    at = paint.gradientHandlePositions[1]
    to = paint.gradientHandlePositions[2]
    d = to - at
    det = d.x * d.x + d.y * d.y
    da = image.data
    dm = mask.data
    w = image.width
    h = image.height
    mode = paint.blendMode
    row = Vector{UInt8}(undef, 4 * w)
    if at.y == to.y # horizontal: one sample per column, constant across rows
        # `row` is mutated in place by the cut-out, so keep the raw samples
        # in `raw` and cut non-destructively into `row` per row.
        raw = Vector{UInt8}(undef, 4 * w)
        j = 0
        for x in 0:(w - 1)
            t = (d.y * (0f0 - at.y) + d.x * (Float32(x) - at.x)) / det
            g = gradientColor(paint, t)
            raw[j + 1] = g.r
            raw[j + 2] = g.g
            raw[j + 3] = g.b
            raw[j + 4] = g.a
            j += 4
        end
        @inbounds for y in 0:(h - 1)
            i = 4 * y * w
            j = 0
            for x in 0:(w - 1)
                k = Int(dm[i + 4])
                if o != 255
                    k = o == 0 ? 0 : k * o ÷ 255
                end
                row[j + 1] = UInt8(Int(raw[j + 1]) * k ÷ 255)
                row[j + 2] = UInt8(Int(raw[j + 2]) * k ÷ 255)
                row[j + 3] = UInt8(Int(raw[j + 3]) * k ÷ 255)
                row[j + 4] = UInt8(Int(raw[j + 4]) * k ÷ 255)
                i += 4
                j += 4
            end
            _blendRowInto!(da, row, 4 * y * w, w, blend, mode)
        end
    elseif at.x == to.x # vertical: one sample per row
        @inbounds for y in 0:(h - 1)
            t = (d.y * (Float32(y) - at.y) + d.x * (0f0 - at.x)) / det
            g = gradientColor(paint, t)
            j = 0
            for x in 0:(w - 1)
                row[j + 1] = g.r
                row[j + 2] = g.g
                row[j + 3] = g.b
                row[j + 4] = g.a
                j += 4
            end
            _cutRowOut!(row, dm, 4 * y * w, w, o)
            _blendRowInto!(da, row, 4 * y * w, w, blend, mode)
        end
    else
        # General: per-pixel t — sample the row, then cut out + composite.
        @inbounds for y in 0:(h - 1)
            # y-dependent half of `t` is constant over the row.
            ty = d.y * (Float32(y) - at.y)
            j = 0
            for x in 0:(w - 1)
                t = (ty + d.x * (Float32(x) - at.x)) / det
                g = gradientColor(paint, t)
                row[j + 1] = g.r
                row[j + 2] = g.g
                row[j + 3] = g.b
                row[j + 4] = g.a
                j += 4
            end
            _cutRowOut!(row, dm, 4 * y * w, w, o)
            _blendRowInto!(da, row, 4 * y * w, w, blend, mode)
        end
    end
    return nothing
end

"""Fill with a radial gradient through the coverage mask using `blend`."""
function _fillGradientRadialMasked(
    image::Image, mask::Image, paint::Paint, blend, o::Int
)
    if length(paint.gradientHandlePositions) != 3
        throw(ArgumentError("Radial gradient requires 3 handles"))
    end
    if length(paint.gradientStops) == 0
        throw(ArgumentError("Gradient must have at least 1 color stop"))
    end
    center = paint.gradientHandlePositions[1]
    edge = paint.gradientHandlePositions[2]
    skew = paint.gradientHandlePositions[3]
    distanceX = length(center - edge)
    distanceY = length(center - skew)
    gradientAngle = fixAngle(angle(normalize(center - edge)))
    mat = inverse(
        translate(center) * rotate(gradientAngle) *
        scale(Vec2(distanceX, distanceY)))
    da = image.data
    dm = mask.data
    w = image.width
    h = image.height
    # Per-pixel t: sample the row, then cut out + composite it (T022
    # note).
    row = Vector{UInt8}(undef, 4 * w)
    @inbounds for y in 0:(h - 1)
        j = 0
        for x in 0:(w - 1)
            xy = Vec2(Float32(x), Float32(y))
            t = length(mat * xy)
            g = gradientColor(paint, t)
            row[j + 1] = g.r
            row[j + 2] = g.g
            row[j + 3] = g.b
            row[j + 4] = g.a
            j += 4
        end
        _cutRowOut!(row, dm, 4 * y * w, w, o)
        _blendRowInto!(da, row, 4 * y * w, w, blend, paint.blendMode)
    end
    return nothing
end

"""Fill with an angular gradient through the coverage mask using `blend`."""
function _fillGradientAngularMasked(
    image::Image, mask::Image, paint::Paint, blend, o::Int
)
    if length(paint.gradientHandlePositions) != 3
        throw(ArgumentError("Angular gradient requires 2 handles"))
    end
    if length(paint.gradientStops) == 0
        throw(ArgumentError("Gradient must have at least 1 color stop"))
    end
    center = paint.gradientHandlePositions[1]
    edge = paint.gradientHandlePositions[2]
    f32PI = Float32(pi)
    gradientAngle = fixAngle(angle(normalize(edge - center)))
    da = image.data
    dm = mask.data
    w = image.width
    h = image.height
    # Per-pixel t: sample the row, then cut out + composite it (T022
    # note).
    row = Vector{UInt8}(undef, 4 * w)
    @inbounds for y in 0:(h - 1)
        j = 0
        for x in 0:(w - 1)
            xy = Vec2(Float32(x), Float32(y))
            a = angle(normalize(xy - center))
            t = fixAngle(a + gradientAngle + f32PI / Float32(2)) /
                Float32(2) / f32PI + Float32(0.5)
            g = gradientColor(paint, t)
            row[j + 1] = g.r
            row[j + 2] = g.g
            row[j + 3] = g.b
            row[j + 4] = g.a
            j += 4
        end
        _cutRowOut!(row, dm, 4 * y * w, w, o)
        _blendRowInto!(da, row, 4 * y * w, w, blend, paint.blendMode)
    end
    return nothing
end

"""T022 fused gradient dispatch: validates finite stop positions, mirrors
`fillGradient`'s kind handling and error, then fills `image` in place
from the coverage `mask`."""
function _fillGradientMasked(
    image::Image, mask::Image, paint::Paint, blend, o::Int
)
    # Non-finite stop positions make gradientColor throw (InexactError)
    # mid-canvas; in the fused path that would leave `image` partially
    # mutated. Validate before any destination write, so errors leave
    # the image untouched exactly as the old 2-buffer pipeline did.
    if any(s -> !isfinite(s.position), paint.gradientStops)
        throw(ArgumentError("Gradient stop positions must be finite"))
    end
    if paint.kind === LinearGradientPaint
        return _fillGradientLinearMasked(image, mask, paint, blend, o)
    elseif paint.kind === RadialGradientPaint
        return _fillGradientRadialMasked(image, mask, paint, blend, o)
    elseif paint.kind === AngularGradientPaint
        return _fillGradientAngularMasked(image, mask, paint, blend, o)
    end
    throw(ArgumentError("Paint must be a gradient"))
end

"""
Fill `path` (a `Path` or an SVG path string) with a `Paint`.
Opacity is clamped to [0, 1] on a copy. Zero opacity leaves the image unchanged.
A transparent solid color clears the filled shape under `OverwriteBlend` and
the destination under `MaskBlend`. Non-solid
paints: the path rasterized white becomes the mask. Image and tiled paints
draw opaque into a fill canvas, the paint's opacity scales the mask,
`fill.draw(mask, MaskBlend)` composites the cut-out, and
`image.draw(fill, paint.blendMode)` writes it to `image` (both identity
transforms). For gradients, `_fillGradientMasked` samples the gradient, applies the same
`applyOpacity` + `MaskBlend` cut-out arithmetic per pixel, and blends into
`image` in row-wise passes over a call-owned row scratch, so only the
coverage mask is a full-canvas allocation.
"""
function fillPath(
    image::Image, path, paint::Paint;
    transform::Mat3 = mat3(), windingRule = NonZero
)
    (windingRule === NonZero || windingRule === EvenOdd) ||
        throw(ArgumentError("windingRule must be NonZero or EvenOdd"))
    working = _paintForDraw(paint)
    all(isfinite,transform.data) || throw(ArgumentError("Path transform must be finite"))
    src = path isa Path ? path : path isa String ? parsePath(path) :
        throw(ArgumentError("path must be a Path or an SVG path string"))
    all(isfinite,src.commands) || throw(ArgumentError("Path commands must be finite"))
    shapes = commandsToShapes(src,true,pixelScale(transform))
    for shape in shapes, k in eachindex(shape)
        point = transform*shape[k]
        isfinite(point.x) && isfinite(point.y) || throw(ArgumentError("Transformed path overflow"))
        shape[k]=point
    end
    _paintShapes!(image,shapes,working,windingRule)
end
