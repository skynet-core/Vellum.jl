module Vellum

import Base: *, ceil, diff, fill, copy
import Libdl
import FriBidi_jll
using Base64: base64encode

"""Load a selected provider or name the Julia package to add to the caller's environment."""
function _require_provider(id::Base.PkgId)
    isnothing(Base.locate_package(id)) && throw(ArgumentError(
        "Install $(id.name) in the active Julia environment with Pkg.add(\"$(id.name)\") to use this provider."))
    return Base.require(id)
end

import LinearAlgebra
import LinearAlgebra: dot, normalize
import LinearAlgebra.rotate!

# toolchain: round(-1.5f) == -2); Julia's default round ties to even.
# Non-negative inputs (most call sites) are unaffected by the change.
roundHalfAway(x::AbstractFloat) = Int(round(x, RoundNearestTiesAway))

include("geometry.jl")
# paths.jl and rasterizer.jl are included at the end of the module: they
# reference the core color/image types defined below.


struct ColorRGB
    r::UInt8
    g::UInt8
    b::UInt8
end

struct ColorRGBA
    r::UInt8
    g::UInt8
    b::UInt8
    a::UInt8
end

"""Premultiplied-alpha RGBA; the stored image pixel format (r, g, b <= a)."""
struct ColorRGBX
    r::UInt8
    g::UInt8
    b::UInt8
    a::UInt8
end

function _byte(v::UInt8)
    return v
end

function _byte(v::Int)
    (0 <= v <= 255) || throw(ArgumentError("byte value must be 0..255, got $(v)"))
    return UInt8(v)
end

function rgb(r, g, b)
    return ColorRGB(_byte(r), _byte(g), _byte(b))
end

function rgba(r, g, b, a)
    return ColorRGBA(_byte(r), _byte(g), _byte(b), _byte(a))
end

function rgbx(r, g, b, a)
    return ColorRGBX(_byte(r), _byte(g), _byte(b), _byte(a))
end

# ---------- alpha conversion ----------

"""
chroma `rgbx(c: ColorRGBA)`: straight alpha to premultiplied alpha.
`channel = (c * a + 127) div 255`; `a` unchanged.
"""
function rgbx(c::ColorRGBA)
    a = Int(c.a)
    return ColorRGBX(
        UInt8((Int(c.r) * a + 127) ÷ 255),
        UInt8((Int(c.g) * a + 127) ÷ 255),
        UInt8((Int(c.b) * a + 127) ÷ 255),
        c.a)
end

rgbx(c::ColorRGB) = ColorRGBX(c.r, c.g, c.b, 0xff)

"""Convert a straight-alpha color to premultiplied alpha using `rgbx`."""
toPremultipliedAlpha(c::ColorRGBA) = rgbx(c)

"""
Convert premultiplied channels to straight alpha using a Float32 reciprocal
quantized to an integer multiplier. Alpha 0 and 255 leave the channels unchanged.
"""
function rgba(c::ColorRGBX)
    a = Int(c.a)
    if a == 0 || a == 0xff
        return ColorRGBA(c.r, c.g, c.b, c.a)
    end
    mult = roundHalfAway(Float32(255) / Float32(a) * Float32(255))
    return ColorRGBA(
        UInt8((Int(c.r) * mult + 127) ÷ 255),
        UInt8((Int(c.g) * mult + 127) ÷ 255),
        UInt8((Int(c.b) * mult + 127) ÷ 255),
        c.a)
end

"""
Convert to straight alpha with `min(roundHalfAway(c * (255.0 / a)), 255)`
for each channel. Zero alpha returns transparent black.
"""
function toStraightAlpha(c::ColorRGBX)
    a = Int(c.a)
    if a == 0
        return ColorRGBA(0x00, 0x00, 0x00, 0x00)
    end
    mult = 255.0 / a
    chan(v::UInt8) = UInt8(min(roundHalfAway(Float64(v) * mult), 255))
    return ColorRGBA(chan(c.r), chan(c.g), chan(c.b), c.a)
end

# ---------- image storage ----------

"""
Checked `4 * width * height`: the range guard fires before the multiplication
— fixed-width `Int` multiplication wraps instead of throwing (standard
semantics), so an unchecked product could silently alias.
"""
function _checked_nbytes(width::Int, height::Int)
    width > typemax(Int) ÷ 4 ÷ height &&
        throw(ArgumentError(
            "Image byte count 4 * $(width) * $(height) overflows Int64"))
    return 4 * width * height
end

"""
Bitmap in premultiplied-alpha RGBA, row-major, rows top to bottom, 4 bytes per
pixel (R, G, B, A). 1-based pixel coordinates.

Array-style access is `img[row, column]` (row 1 = the top scanline, element
`ColorRGBX`) plus `img[i]` in row-major linear order; the legacy
`getColor`/`setColor` keep 1-based `(x, y)` order, so
`img[y, x] == getColor(img, x, y)`. `size(img)`, `size(img, d)`
(1 = height, 2 = width, `d > 2` → 1, `d <= 0` → ArgumentError), `axes`,
`ndims`, `eltype`, `length`, `img[begin]`, `img[end]`, and `eachindex`
are defined; `eachindex` yields the row-major linear indices, so
`img[i]` / `img[i] = c` are order-consistent with the storage-order
iteration. The 2-arg and 3-arg inner
constructors are the only construction path and validate the storage
contract: positive dimensions, a range-checked `4 * width * height` byte
count (fixed-width multiplication wraps rather than throwing, so the
guard fires first), and — for supplied storage — an exact data length.
"""
struct Image
    width::Int
    height::Int
    data::Vector{UInt8}
    function Image(width::Int, height::Int, data::Vector{UInt8})
        (width > 0 && height > 0) ||
            throw(ArgumentError("Image width and height must be > 0"))
        nbytes = _checked_nbytes(width, height)
        length(data) == nbytes ||
            throw(ArgumentError(
                "Image data has $(length(data)) bytes, expected $nbytes " *
                "(4 * $(width) * $(height))"))
        return new(width, height, data)
    end
    """Allocate a zero-initialized (fully transparent) image."""
    function Image(width::Int, height::Int)
        (width > 0 && height > 0) ||
            throw(ArgumentError("Image width and height must be > 0"))
        return new(width, height, zeros(UInt8, _checked_nbytes(width, height)))
    end
end

newImage(width::Int, height::Int) = Image(width, height)

"""Copy the image data into a new image."""
Base.copy(image::Image) = Image(image.width, image.height, copy(image.data))

# ---------- array-style access (M003) ----------
# Duck-typed 2-D interface on the concrete type (deliberately not
# AbstractMatrix): `img[row, column]` with row 1 = the top scanline,
# element type `ColorRGBX`, linear index in row-major pixel order,
# iteration in storage order (top-left first).

Base.size(image::Image) = (image.height, image.width)

"""
`size(img, d)`: 1 = height, 2 = width (matrix order). Standard dimension
convention: positive `d > 2` returns 1, `d <= 0` raises `ArgumentError`.
"""
function Base.size(image::Image, d::Int)
    d == 1 && return image.height
    d == 2 && return image.width
    d < 1 && throw(ArgumentError("dimension must be positive, got $d"))
    return 1
end

Base.ndims(::Image) = 2
Base.eltype(::Type{Image}) = ColorRGBX
Base.length(image::Image) = image.width * image.height
Base.axes(image::Image) = (Base.OneTo(image.height), Base.OneTo(image.width))

"""
`axes(img, d)` = `OneTo(size(img, d))` — the same dimension convention as
`size(img, d)` (d > 2 → `OneTo(1)`, d <= 0 → ArgumentError). Makes the
dimension-aware `firstindex(img, d)` / `lastindex(img, d)` (i.e.
`img[begin, begin]` / `img[end, end]`) work.
"""
Base.axes(image::Image, d::Int) = Base.OneTo(size(image, d))

"""The first linear index (`img[begin]` = the top-left pixel)."""
Base.firstindex(image::Image) = 1

"""The last linear index (`img[end]` = the bottom-right pixel)."""
Base.lastindex(image::Image) = image.width * image.height

"""`img[row, column]` — matrix order (row 1 = the top scanline)."""
Base.getindex(image::Image, row::Int, column::Int) =
    getColor(image, column, row)

"""`img[i]` — pixel i in row-major order (i = 1 is the top-left pixel)."""
function Base.getindex(image::Image, index::Int)
    (1 <= index <= image.width * image.height) ||
        throw(BoundsError(image, index))
    return getColor(image, (index - 1) % image.width + 1,
        (index - 1) ÷ image.width + 1)
end

Base.setindex!(image::Image, color::ColorRGBX, row::Int, column::Int) =
    set_pixel(image, column, row, color)

"""`img[i] = c` — the linear-order inverse of `img[i]`."""
function Base.setindex!(image::Image, color::ColorRGBX, index::Int)
    (1 <= index <= image.width * image.height) ||
        throw(BoundsError(image, index))
    return set_pixel(image, (index - 1) % image.width + 1,
        (index - 1) ÷ image.width + 1, color)
end

"""
The row-major linear indices `1:width*height` — the same order as `img[i]`
and the storage-order iteration.
"""
Base.eachindex(image::Image) = Base.OneTo(image.width * image.height)

"""Storage-order iteration over pixels (top-left first)."""
function Base.iterate(image::Image, state::Int = 1)
    state > image.width * image.height && return nothing
    return getColor(image, (state - 1) % image.width + 1,
        (state - 1) ÷ image.width + 1), state + 1
end

width(image::Image) = image.width
height(image::Image) = image.height

"""True if 1-based (x, y) is inside the image."""
function inside(image::Image, x::Int, y::Int)
    1 <= x <= image.width && 1 <= y <= image.height
end

function pixel_index(image::Image, x::Int, y::Int)
    inside(image, x, y) ||
        throw(BoundsError("pixel ($x, $y) outside $(image.width)×$(image.height)"))
    return 4 * ((y - 1) * image.width + (x - 1))
end

function getColor(image::Image, x::Int, y::Int)
    i = pixel_index(image, x, y)
    d = image.data
    return ColorRGBX(d[i + 1], d[i + 2], d[i + 3], d[i + 4])
end

function set_pixel(image::Image, x::Int, y::Int, c::ColorRGBX)
    i = pixel_index(image, x, y)
    d = image.data
    d[i + 1] = c.r
    d[i + 2] = c.g
    d[i + 3] = c.b
    d[i + 4] = c.a
end

setColor(image::Image, x::Int, y::Int, color::ColorRGBX) =
    set_pixel(image, x, y, color)
setColor(image::Image, x::Int, y::Int, color::ColorRGBA) =
    set_pixel(image, x, y, rgbx(color))
setColor(image::Image, x::Int, y::Int, color::ColorRGB) =
    set_pixel(image, x, y, rgbx(color))

"""Fill the whole image with a solid color."""
function fill(image::Image, color::ColorRGBX)
    d = image.data
    d[1:4:length(d)] .= color.r
    d[2:4:length(d)] .= color.g
    d[3:4:length(d)] .= color.b
    d[4:4:length(d)] .= color.a
end

function fill(image::Image, color::ColorRGBA)
    fill(image, rgbx(color))
end

fill(image::Image, color::ColorRGB) =
    fill(image, ColorRGBX(color.r, color.g, color.b, 0xff))

"""Return a new byte vector of straight RGBA8 samples in row-major pixel order."""
function _straight_rgba_bytes(image::Image)
    bytes = Vector{UInt8}(undef, length(image.data))
    for (i, pixel) in enumerate(image)
        c = toStraightAlpha(pixel)
        k = 4i - 3
        bytes[k], bytes[k+1], bytes[k+2], bytes[k+3] = c.r, c.g, c.b, c.a
    end
    return bytes
end

# ---------- compositing ----------

"""
Interpolate premultiplied channels using a byte weight `x = roundHalfAway(t * 255)`.
Each channel is `(a_c * (255 - x) + b_c * x + 127) div 255`.
"""
function mix(a::ColorRGBX, b::ColorRGBX, t::Float32)
    x = roundHalfAway(t * Float32(255))
    # `255 - x` is a constant over the four channels: hoist it so the
    # per-channel closure is a simple integer mix (bit-identical results).
    invx = 255 - x
    f(av::UInt8, bv::UInt8) = UInt8((Int(av) * invx + Int(bv) * x + 127) ÷ 255)
    return ColorRGBX(f(a.r, b.r), f(a.g, b.g), f(a.b, b.b), f(a.a, b.a))
end

"""
Scale all premultiplied channels by `roundHalfAway(opacity * 255) / 255`.
Results outside the byte range wrap.
"""
function *(color::ColorRGBX, opacity::Float32)
    if opacity == Float32(0)
        return ColorRGBX(0x00, 0x00, 0x00, 0x00)
    end
    x = roundHalfAway(opacity * Float32(255))
    # Constant closure over the four channels (bit-identical results).
    f(v::UInt8) = UInt8((Int(v) * x + 127) ÷ 255 & 0xff)
    return ColorRGBX(f(color.r), f(color.g), f(color.b), f(color.a))
end

"""Scale all premultiplied channels by `coverage / 255`, rounding to the nearest byte."""
function *(color::ColorRGBX, coverage::UInt8)
    if coverage == 0x00
        return ColorRGBX(0x00, 0x00, 0x00, 0x00)
    elseif coverage == 0xff
        return color
    end
    cov = Int(coverage)
    # Constant closure over the four channels (bit-identical results).
    f(v::UInt8) = UInt8((Int(v) * cov + 127) ÷ 255)
    return ColorRGBX(f(color.r), f(color.g), f(color.b), f(color.a))
end

"""Compute source-over alpha as `sa + (ba * (255 - sa)) div 255`."""
function blendAlpha(backdrop::UInt8, source::UInt8)
    return UInt8(Int(source) + (Int(backdrop) * (255 - Int(source))) ÷ 255)
end

"""Blend premultiplied `source` over `backdrop` using source-over compositing."""
function blendNormal(backdrop::ColorRGBX, source::ColorRGBX)
    if backdrop.a == 0x00 || source.a == 0xff
        return source
    end
    if source.a == 0x00
        return backdrop
    end
    k = 255 - Int(source.a)
    sR, sG, sB = Int(source.r), Int(source.g), Int(source.b)
    # RGB sums wrap on invalid premultiplied input.
    f(bv::UInt8, sv::Int) = UInt8((sv + (Int(bv) * k) ÷ 255) % 256)
    return ColorRGBX(f(backdrop.r, sR), f(backdrop.g, sG), f(backdrop.b, sB),
        blendAlpha(backdrop.a, source.a))
end

# Public API (Julia 1.10-compatible exports).
export ColorRGB, ColorRGBA, ColorRGBX, Image,
    rgb, rgba, rgbx, toStraightAlpha, toPremultipliedAlpha,
    newImage, width, height, inside, fill, copy,
    getColor, setColor, mix, blendAlpha, blendNormal,
    Vec2, Rect, Circle, Segment, Line, Polygon, Mat3,
    rect, xy, wh, left, top, right, bottom, circle, segment, line,
    dot, length, lengthSq, normalize, perpendicular,
    mat3, translate, scale, rotate, determinant, transpose, inverse,
    transform, snapToPixels,
    Path, PathCommandKind, WindingRule, NonZero, EvenOdd,
    BlendMode, NormalBlend, DarkenBlend, MultiplyBlend, ColorBurnBlend,
    LightenBlend, ScreenBlend, ColorDodgeBlend, OverlayBlend, SoftLightBlend,
    HardLightBlend, DifferenceBlend, ExclusionBlend, HueBlend,
    SaturationBlend, ColorBlend, LuminosityBlend, MaskBlend, OverwriteBlend,
    SubtractMaskBlend, ExcludeMaskBlend,
    newPath, addPath, closePath, moveTo, lineTo, bezierCurveTo,
    quadraticCurveTo, ellipticalArcTo, arc, arcTo, roundedRect,
    ellipse, polygon,
    parsePath, computeBounds, fillShapes, fillPath,
    Paint, PaintKind, SolidPaint, ImagePaint, TiledImagePaint,
    LinearGradientPaint, RadialGradientPaint, AngularGradientPaint,
    ColorStop, newPaint, colorStop, parseHtmlColor,
    fillGradient,
    blendDarken, blendMultiply, blendColorBurn, blendLighten, blendScreen,
    blendColorDodge, blendOverlay, blendSoftLight, blendHardLight,
    blendDifference, blendExclusion, blendHue, blendSaturation,
    blendColor, blendLuminosity,
    blendMask, blendSubtractMask, blendExcludeMask, blender,
    getRgbaSmooth, minifyBy2, magnifyBy2, applyOpacity, subImage,
    draw, drawTiled, drawImage,
    gaussianKernel, flipHorizontal, flipVertical, rotate90, diff,
    invert, ceil, blur, resize, spread, shadow, superImage, opaqueBounds,
    LineCap, LineJoin, ButtCap, RoundCap, SquareCap,
    MiterJoin, RoundJoin, BevelJoin,
    defaultMiterLimit, miterLimitToAngle, angleToMiterLimit,
    strokeShapes, strokePath,
    Context, save, saveLayer, restore, clip,
    getTransform, setTransform, resetTransform, isPointInPath,
    beginPath, stroke, fillRect, strokeRect, clearRect, strokeSegment,
    encodePPM, writePPM,
    decodePPM, decodePPMDimensions,
    parseSvg, SvgNode, SvgProperties, SvgLinearGradient, Svg,
    decodePNG, encodePNG, decodePNGDimensions,
    decodeBMP, decodeDIB, encodeBMP, decodeBMPDimensions,
    decodeQOI, encodeQOI, decodeQOIDimensions, Qoi, QoiColorspace,
    sRBG, Linear, srgbToLinear, qoiHash,
    decodeGIF, decodeGIFDimensions, Gif,
    decodeJPEG, decodeJPEGDimensions, encodeJPEG,
    decodeWebP, decodeWebPDimensions, encodeWebP,
    FileFormat, PngFormat, BmpFormat, JpegFormat, GifFormat, QoiFormat,
    PpmFormat, WebpFormat,
    decodeImage, decodeImageDimensions, readImage, readImageDimensions,
    encodeImage, writeFile, encodeBase64, decodeBase64,
    Typeface, Font, Span, Arrangement, TextMetrics,
    HorizontalAlignment, LeftAlign, CenterAlign, RightAlign,
    VerticalAlignment, TopAlign, MiddleAlign, BottomAlign,
    TextCase, NormalCase, UpperCase, LowerCase, TitleCase,
    BaselineAlignment, TopBaseline, HangingBaseline, MiddleBaseline,
    AlphabeticBaseline, IdeographicBaseline, BottomBaseline,
    autoLineHeight, newFont, newSpan, readFont, readTypeface,
    parseTtf, parseOtf, parseOpenType,
    typeset, layoutBounds, measureText, fillText, strokeText,
    setLineDash, getLineDash,
    computePaths, defaultLineHeight,
    ascent, descent, lineGap, lineHeight, capHeight,
    hasGlyph, fallbackTypeface, getGlyphPath, getAdvance,
    glyphPathByGid,
    getKerningAdjustment, getLeftSideBearing, isCCW, name,
    withFallback,
    Paragraph, Cluster, ParagraphLine, ParagraphMetrics, ParagraphLayout,
    OverflowPolicy, ClipOverflow, EllipsisOverflow,
    TextDirection, LeftToRight, RightToLeft,
    newParagraph, layoutParagraph, paragraphMetrics,
    fillParagraph, strokeParagraph,
    ShapedGlyph, shapeText,
    toColors, fromColors,
    Picture, PictureRecorder, RecordingContext, finishRecording, drawPicture,
    writeSvg, writePdf

# M003: Julia-native naming layer (snake_case, `!` on mutating entry
# points). Defined in native_api.jl; the legacy names above remain
# callable.
export new_image, minify_by2, magnify_by2, rotate_90, sub_image,
    super_image, opaque_bounds, stroke_shapes, parse_path,
    compute_bounds, compute_paths, layout_bounds, measure_text,
    length_sq, with_fallback, shape_text, layout_paragraph,
    paragraph_metrics,
    new_font, new_span, new_paragraph, new_paint, new_path,
    color_stop, parse_html_color, parse_svg, parse_ttf, parse_otf,
    parse_open_type, read_image, read_image_dimensions, read_font,
    read_typeface, decode_ppm, decode_ppm_dimensions, decode_png,
    decode_png_dimensions, decode_bmp, decode_bmp_dimensions, decode_dib,
    decode_qoi, decode_qoi_dimensions, decode_gif, decode_gif_dimensions,
    decode_jpeg, decode_jpeg_dimensions, decode_webp,
    decode_webp_dimensions, decode_image, decode_image_dimensions,
    encode_ppm, encode_png, encode_bmp, encode_qoi, encode_jpeg,
    encode_webp, encode_image, encode_base64, decode_base64,
    to_colors, from_colors, get_color, get_transform, get_line_dash,
    get_rgba_smooth, get_advance, get_glyph_path,
    get_kerning_adjustment, get_left_side_bearing, is_point_in_path,
    is_ccw, has_glyph, fallback_typeface, glyph_path_by_gid,
    auto_line_height, default_line_height, line_gap, line_height,
    cap_height, blend_alpha, blend_normal, blend_darken,
    blend_multiply, blend_color_burn, blend_lighten, blend_screen,
    blend_color_dodge, blend_overlay, blend_soft_light,
    blend_hard_light, blend_difference, blend_exclusion, blend_hue,
    blend_saturation, blend_color, blend_luminosity, blend_mask,
    blend_subtract_mask, blend_exclude_mask, gaussian_kernel,
    srgb_to_linear, qoi_hash, to_straight_alpha,
    to_premultiplied_alpha, miter_limit_to_angle, angle_to_miter_limit,
    default_miter_limit, snap_to_pixels, srgb,
    fill!, stroke!, save!, save_layer!, restore!, clip!, begin_path!,
    close_path!, add_path!, move_to!, line_to!, bezier_curve_to!,
    quadratic_curve_to!, elliptical_arc_to!, arc_to!, arc!,
    rounded_rect!, ellipse!, polygon!, circle!, fill_rect!,
    stroke_rect!, clear_rect!, stroke_segment!, set_transform!,
    reset_transform!, set_line_dash!, fill_path!, stroke_path!,
    fill_shapes!, draw!, draw_tiled!, draw_image!, draw_picture!,
    fill_text!, stroke_text!, fill_paragraph!, stroke_paragraph!,
    blur!, spread!, invert!, flip_horizontal!, flip_vertical!,
    apply_opacity!, ceil!, set_color!, write_file!, write_ppm!,
    write_svg!, write_pdf!, fill_gradient!, finish_recording!,
    rect!, translate!, scale!, rotate!, transform!

include("paths.jl")
include("blends.jl")
include("rasterizer.jl")
include("image_ops.jl")
include("paints.jl")
include("strokes.jl")
include("fontformats/opentype.jl")
include("fontformats/unicase.jl")
include("formats/fonts.jl")
include("context.jl")
include("formats/paragraph.jl")
include("formats/shaping.jl")
include("recordings.jl")
include("formats/ppm.jl")
include("formats/svg.jl")
include("formats/png.jl")
include("formats/svg_write.jl")
include("formats/pdf_write.jl")
include("formats/bmp.jl")
include("formats/qoi.jl")
include("formats/gif.jl")
include("formats/jpeg.jl")
include("formats/webp.jl")
include("formats/io.jl")
include("colormatrices.jl")
include("native_api.jl")
include("portable_model.jl")
include("wire/Wire.jl")
export Wire
include("portable_geometry.jl")
include("text/portable.jl")
include("text/hinting.jl")
using .GridFitting: TextHinting, hinted_frame, rasterize_lcd
include("formats/frame_documents.jl")
include("image_storage.jl")
include("opencv.jl")
export with_opencv, opencv_invert!, opencv_gray, opencv_version, opencv_provider
include("tiles/ImageTiles.jl")
export ImageTiles
include("retained/brushes.jl")
export Brushes
Base.include(Wire, joinpath(@__DIR__, "wire", "RasterAssets.jl"))
include("cpu_backend.jl")
include("x11_locale.jl")
export CPUBackend
include("opengl/OpenGLBackend.jl")
export OpenGLBackend
include("glfw/GLFWHost.jl")
export GLHost
include("opengl/VulkanBackend.jl")
export VulkanBackend
include("gdk_presenter.jl")
export GdkPresenter, presentation_statistics
include("scene3d/Scene3D.jl")
export Scene3D
include("wayland/WaylandSHM.jl")
export WaylandSHM
export PortableGeometry
include("formats/codecs.jl")
export ImageCodecs
include("drawing.jl")
include("wasm_pack.jl")
include("data_drawing.jl")

export Canvas, CanvasEdit, Frame, ResourcePayload, RasterPayload, ResourceRef, ResourceRecord,
    FrozenBytes, ImageData, ImageMetadata, image_metadata, raster_requirement, RasterReference,
    FontData, SurfaceData, PathData, Transform2D, Color,
    Solid, GradientStop, LinearGradient, StrokeStyle, DrawingState, CapturedClip,
    FillPath, StrokePath, ImageRegion, TextRun, ClearRegion, SurfaceRegion,
    CompositeGroup, BoxBlur, SemanticNode, ModelError, CapabilityError,
    transaction!, snapshot, configure!, with_state, with_group, rectangle_path,
    resource!, resource, revise_resource!, release_resource!, remove_node!, replace_node!, lower!,
    draw_text!, clear_region!, compose_surface!, map_point, portable_descriptor,
    Backend, Surface, Submission, Presenter, Capabilities, RenderPolicy,
    PlanDiagnostic, PreparedFrame, PreparedNode, capabilities, prepare,
    make_surface, execute!, render, readback, submit!, cancel!, completed, present!

export drawing, rectangle!, line!, circle_path, line_path, rounded_rect_path, rasterize, rasterize_lcd, savepng, savehtml, TextHinting, hinted_frame
export InteractiveDrawing, feedback_action, wasm_module
export DataDrawing, drawing_layer, draw_label!

# --- precompile common entry points (T021) ---
# Measured in fresh processes: the first fillRect/stroke/fillText call
# compiles the whole draw pipeline (mask, rasterizer, text layout) for ~2.5 s
# on first use. Compiling these instances at precompile time moves that cost
# to the install/precompile stage (reported separately; no sysimage needed).
precompile(Context, (Image,))
precompile(newImage, (Int, Int))
precompile(fillRect, (Context, Float32, Float32, Float32, Float32))
precompile(fillRect, (Context, Rect))
precompile(fill, (Context, Path))
precompile(stroke, (Context, Path))
precompile(strokeSegment, (Context, Float32, Float32, Float32, Float32))
precompile(fillText, (Context, String, Float32, Float32))
precompile(measureText, (Context, String))
precompile(drawImage, (Context, Image, Float32, Float32, Float32, Float32))
precompile(save, (Context,))
precompile(restore, (Context,))
precompile(saveLayer, (Context,))
precompile(clip, (Context, Path))
precompile(getColor, (Image, Int, Int))
precompile(encodeImage, (Image, FileFormat))

# Precompile the retained Canvas / CPUBackend / Wire / browser-scene pipeline
# without triggering native provider dlopen handles or filesystem writes.
if ccall(:jl_generating_output, Cint, ()) == 1
    let
        doc_frame = drawing(size=(16, 16)) do edit
            rectangle!(edit, 1, 1, 6, 6; fill=Solid(0.2, 0.4, 0.8))
            grad = LinearGradient((0, 0), (12, 12),
                (GradientStop(0.0, Color(1, 0, 0, 1)), GradientStop(1.0, Color(0, 0, 1, 0.5))))
            rectangle!(edit, 2, 2, 10, 10; fill=grad)
            with_state(edit; fill=Solid(0.9, 0.9, 0.9, 0.8),
                       stroke=Solid(0.1, 0.1, 0.1), stroke_style=StrokeStyle(; width=1.5)) do s
                lower!(s, rounded_rect_path(2, 2, 10, 8, 2); mode=:fill)
                clip(s, circle_path(8, 8, 6))
                rectangle!(s, 2, 2, 12, 12; fill=Solid(1, 0.5, 0))
            end
            img_ref = resource!(edit, newImage(2, 2))
            draw_image!(edit, img_ref, (1.0, 1.0, 4.0, 4.0))
            line!(edit, 1, 1, 14, 14; stroke=Solid(0, 1, 0), width=1.5)
        end
        blur_frame = drawing(size=(16, 16)) do edit
            with_group(edit; opacity=0.8, effect=BoxBlur(1.0)) do g
                rectangle!(g, 2, 2, 10, 10; fill=Solid(1, 0.5, 0))
            end
        end
        img = rasterize(doc_frame)
        img2 = rasterize(blur_frame)
        encoded = Wire.encode_snapshot(doc_frame)
        _browser_scene(doc_frame)
        precompile(Wire.decode_snapshot, (Vector{UInt8},))
        precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:target,), Tuple{Symbol}}, typeof(rasterize), Frame})
        precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:target,), Tuple{Symbol}}, typeof(savepng), String, Frame})
        precompile(savepng, (String, Frame))
        precompile(savepng, (String, Image))
        precompile(savehtml, (String, Frame))
        precompile(Tuple{typeof(Core.kwcall), NamedTuple{(:target,), Tuple{Symbol}}, typeof(savehtml), String, Frame})
        precompile(wasm_module, (InteractiveDrawing,))
        precompile(_browser_wasm, (Vector{Any},))
        (isempty(img.data) || isempty(img2.data) || isempty(encoded)) && error("unexpected empty precompile output")
    end
end

end # module Vellum
