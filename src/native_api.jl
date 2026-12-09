# ---------- Julia-native naming layer (M003) ----------
# Idiomatic entry points over the existing kernels: snake_case aliases
# for the legacy camelCase names, and `!` for mutating operations.
# Every alias is a `const` binding to the existing generic function — no
# method is duplicated, so dispatch, inference, allocation, and behavior
# are unchanged, and the legacy names remain callable.
#
# Naming conventions
# - a `!` name covers exactly the mutating generics; a generic that mixes
#   mutating and allocating methods gets a typed adapter (ceil!, rect!,
#   translate!, scale!, rotate!, transform!, circle!) instead of a const
#   alias, so no `!` name advertises a pure or allocating overload;
# - `fill!` and `rotate!` are defined on the Base / LinearAlgebra generics
#   (identical bindings) so `using Vellum` cannot make them ambiguous for
#   stdlib users; `ceil!` is a separate Image-only generic;
# - allocating/pure entry points get snake_case names without `!`.

# --- mutating entry points (bang API) ---

# `fill` extends the Base generic; `fill!` extends Base.fill! the same way,
# forwarding to the existing Image / Context / RecordingContext methods.
"""
    fill!(image::Image, color::ColorRGBX)

Overwrite every pixel with the stored premultiplied color.
"""
Base.fill!(image::Image, color::ColorRGBX) = fill(image, color)
"""
    fill!(image::Image, color::ColorRGBA)

Overwrite every pixel with the straight-alpha color, converted to premultiplied
RGBA.
"""
Base.fill!(image::Image, color::ColorRGBA) = fill(image, color)
"""
    fill!(image::Image, color::ColorRGB)

Overwrite every pixel with the RGB color at full opacity.
"""
Base.fill!(image::Image, color::ColorRGB) = fill(image, color)
"""
    fill!(ctx::Context, image::Image, path::Path, windingRule = NonZero)

Fill `path` in `image` with the context transform and paint when global alpha
is one. Other alpha values draw through the context's composited layer.
"""
Base.fill!(ctx::Context, image::Image, path::Path, windingRule = NonZero) =
    fill(ctx, image, path, windingRule)
"""
    fill!(ctx::Context, path::Path, windingRule = NonZero)

Fill `path` with the current paint, applying the transform, clip and winding
rule.
"""
Base.fill!(ctx::Context, path::Path, windingRule = NonZero) =
    fill(ctx, path, windingRule)
"""
    fill!(ctx::Context, windingRule = NonZero)

Fill the context's current path with the current paint, applying the transform,
clip and winding rule.
"""
Base.fill!(ctx::Context, windingRule = NonZero) = fill(ctx, windingRule)
"""
    fill!(rctx::RecordingContext, path::Path, windingRule = NonZero)

Record a fill of the supplied path with the current paint, transform and
winding rule. The recording must remain open.
"""
Base.fill!(rctx::RecordingContext, path::Path, windingRule = NonZero) =
    fill(rctx, path, windingRule)
"""
    fill!(rctx::RecordingContext, windingRule = NonZero)

Record a fill of the current path with the current paint, transform and winding
rule. The recording must remain open.
"""
Base.fill!(rctx::RecordingContext, windingRule = NonZero) =
    fill(rctx, windingRule)

"""
    stroke!

Stroke a path with the current paint, width and cap, join, and dash settings.
"""
const stroke! = stroke
"""
    save!

Push the current painter state for a matching `restore!`.
"""
const save! = save
"""
    save_layer!

Start an isolated layer. A matching `restore!` composites it into the enclosing
target.
"""
const save_layer! = saveLayer
"""
    restore!

Pop the last saved state and composite its layer if the state started one.
"""
const restore! = restore
"""
    clip!

Intersect the current clip with a filled path in the current transform.
"""
const clip! = clip
"""
    begin_path!

Clear the current path and start collecting a new series of subpaths.
"""
const begin_path! = beginPath
"""
    close_path!

Close the current subpath and move its cursor back to the subpath start.
"""
const close_path! = closePath
"""
    add_path!

Append the source path’s commands to the destination without moving its cursor.
"""
const add_path! = addPath
"""
    move_to!

Start a new subpath at the supplied canvas coordinates.
"""
const move_to! = moveTo
"""
    line_to!

Append a straight segment from the current point to the supplied endpoint.
"""
const line_to! = lineTo
"""
    bezier_curve_to!

Append a cubic Bézier segment from the current point through two control
points.
"""
const bezier_curve_to! = bezierCurveTo
"""
    quadratic_curve_to!

Append a quadratic Bézier segment from the current point using one control
point.
"""
const quadratic_curve_to! = quadraticCurveTo
"""
    elliptical_arc_to!

Append an elliptical arc to the supplied endpoint using the given radii and
sweep flags.
"""
const elliptical_arc_to! = ellipticalArcTo
"""
    arc_to!

Extend the current path with a circular arc tangent to the supplied corner
segments.
"""
const arc_to! = arcTo
"""
    arc!

Append a circular arc using a center, radius and angular interval in radians.
"""
const arc! = arc
"""
    rounded_rect!

Append a closed rectangle with four corner radii in canvas units.
"""
const rounded_rect! = roundedRect
"""
    ellipse!

Append a closed ellipse centered at the supplied point with horizontal and
vertical radii.
"""
const ellipse! = ellipse
"""
    polygon!

Append a closed regular polygon with the given center, radius and side count.
"""
const polygon! = polygon
"""
    fill_rect!

Fill a rectangle using the active paint, transform and clip.
"""
const fill_rect! = fillRect
"""
    stroke_rect!

Stroke the outline of a rectangle using the active stroke state.
"""
const stroke_rect! = strokeRect
"""
    clear_rect!

Clear the pixels in a rectangle through the active transform and clip.
"""
const clear_rect! = clearRect
"""
    stroke_segment!

Draw a segment with the current stroke state without changing the current path.
"""
const stroke_segment! = strokeSegment
"""
    set_transform!

Replace the current drawing transform with the supplied matrix.
"""
const set_transform! = setTransform
"""
    reset_transform!

Set the current drawing transform to the identity matrix.
"""
const reset_transform! = resetTransform
"""
    set_line_dash!

Replace the painter’s dash pattern with lengths in canvas units.
"""
const set_line_dash! = setLineDash
"""
    fill_path!

Rasterize a filled path into an image with the requested paint and winding rule.
"""
const fill_path! = fillPath
"""
    stroke_path!

Rasterize a stroked path into an image with the requested width, paint and
stroke geometry.
"""
const stroke_path! = strokePath
"""
    fill_shapes!

Fill the shapes using the supplied raster color, winding rule and blend mode.
"""
const fill_shapes! = fillShapes
"""
    draw!

Composite a source image into a destination image using the supplied placement
and blending options.
"""
const draw! = draw
"""
    draw_tiled!

Composite repetitions of a source image into the destination using the supplied
transform.
"""
const draw_tiled! = drawTiled
"""
    draw_image!

Draw an image into the painter. Crop overloads select a source rectangle and a
destination rectangle.
"""
const draw_image! = drawImage
"""
    draw_picture!

Replay the operations of a recorded picture into the destination image using an
optional transform.
"""
const draw_picture! = drawPicture
"""
    fill_text!

Draw filled glyphs using the active font, alignment and paint.
"""
const fill_text! = fillText
"""
    stroke_text!

Draw glyph outlines using the active font, alignment and stroke state.
"""
const stroke_text! = strokeText
"""
    fill_paragraph!

Draw the positioned glyphs of a laid-out paragraph with fill paint.
"""
const fill_paragraph! = fillParagraph
"""
    stroke_paragraph!

Draw paragraph glyph outlines with the supplied stroke settings.
"""
const stroke_paragraph! = strokeParagraph
"""
    blur!

Blur the stored image channels in place using a radius in pixels.
"""
const blur! = blur
"""
    spread!

Dilate the alpha mask for a positive pixel radius or erode it for a negative
one. The result stores just the alpha mask.
"""
const spread! = spread
"""
    invert!

Invert the stored color and alpha channels in place and restore premultiplied
alpha for the new channel values.
"""
const invert! = invert
"""
    flip_horizontal!

Reverse the ordering of the pixels in each image row in place.
"""
const flip_horizontal! = flipHorizontal
"""
    flip_vertical!

Reverse the ordering of the image rows in place.
"""
const flip_vertical! = flipVertical
"""
    apply_opacity!

Multiply the stored premultiplied channels and alpha by the supplied opacity.
"""
const apply_opacity! = applyOpacity
"""
    set_color!

Write a color into one image pixel using one-based `(x, y)` coordinates.
"""
const set_color! = setColor
"""
    write_file!

Encode an image to a file using the format selected by its filename extension.
"""
const write_file! = writeFile
"""
    write_ppm!

Write an image as a binary RGB PPM file.
"""
const write_ppm! = writePPM
"""
    write_svg!

Export a picture or retained frame to SVG at the supplied path.
"""
const write_svg! = writeSvg
"""
    write_pdf!

Export a picture or retained frame to PDF with the requested DPI.
"""
const write_pdf! = writePdf
"""
    fill_gradient!

Overwrite an image by evaluating the gradient paint at its pixels.
"""
const fill_gradient! = fillGradient
"""
    finish_recording!

Consume a picture recorder and return its recorded picture. Reusing the
recorder raises `ArgumentError`.
"""
const finish_recording! = finishRecording

# ceil! is an Image-only adapter (a distinct generic from ceil): the
# mutating image form gets the bang name, nothing else.
"""
    ceil!(image::Image)

Set every nonzero stored image channel to 255 in place, including alpha. Return
`nothing`.
"""
function ceil!(image::Image)
    return ceil(image)
end

# --- typed adapters: generics that mix mutating and allocating methods ---
# Mutating forms only; the geometry constructors translate(v) / scale(v) /
# rotate(angle) / rect(...) and the pure transform(m, v) / transform(m, r)
# stay un-banged.

"""
    translate!(ctx::Context, v::Vec2)

Post-multiply the current transform of the drawing context by a translation by
`v` in canvas units.
"""
function translate!(ctx::Context, v::Vec2)
    return translate(ctx, v)
end
"""
    translate!(ctx::Context, x::Real, y::Real)

Post-multiply the current transform of the drawing context by a translation by
`x` and `y` in canvas units.
"""
function translate!(ctx::Context, x::Real, y::Real)
    return translate(ctx, x, y)
end
"""
    translate!(rctx::RecordingContext, v::Vec2)

Post-multiply the current transform of the recording context by a translation
by `v` in canvas units. The recording must remain open.
"""
function translate!(rctx::RecordingContext, v::Vec2)
    return translate(rctx, v)
end
"""
    translate!(rctx::RecordingContext, x::Real, y::Real)

Post-multiply the current transform of the recording context by a translation
by `x` and `y` in canvas units. The recording must remain open.
"""
function translate!(rctx::RecordingContext, x::Real, y::Real)
    return translate(rctx, x, y)
end

"""
    scale!(ctx::Context, v::Vec2)

Post-multiply the current transform of the drawing context by a scale with the
factors in `v`.
"""
function scale!(ctx::Context, v::Vec2)
    return scale(ctx, v)
end
"""
    scale!(ctx::Context, x::Real, y::Real)

Post-multiply the current transform of the drawing context by the horizontal
and vertical factors `x` and `y`.
"""
function scale!(ctx::Context, x::Real, y::Real)
    return scale(ctx, x, y)
end
"""
    scale!(rctx::RecordingContext, v::Vec2)

Post-multiply the current transform of the recording context by a scale with
the factors in `v`. The recording must remain open.
"""
function scale!(rctx::RecordingContext, v::Vec2)
    return scale(rctx, v)
end
"""
    scale!(rctx::RecordingContext, x::Real, y::Real)

Post-multiply the current transform of the recording context by the horizontal
and vertical factors `x` and `y`. The recording must remain open.
"""
function scale!(rctx::RecordingContext, x::Real, y::Real)
    return scale(rctx, x, y)
end

# rotate! extends LinearAlgebra.rotate! (identical binding, so `using Vellum`
# together with `using LinearAlgebra` stays unambiguous); the geometry
# constructor rotate(angle) stays un-banged.
"""
    rotate!(ctx::Context, angle::Real)

Post-multiply the current transform of the drawing context by a rotation by
`angle` radians.
"""
LinearAlgebra.rotate!(ctx::Context, angle::Real) = rotate(ctx, angle)
"""
    rotate!(rctx::RecordingContext, angle::Real)

Post-multiply the current transform of the recording context by a rotation by
`angle` radians. The recording must remain open.
"""
LinearAlgebra.rotate!(rctx::RecordingContext, angle::Real) = rotate(rctx, angle)

"""
    transform!(ctx::Context, m::Mat3)

Post-multiply the current transform of the drawing context by `m`.
"""
function transform!(ctx::Context, m::Mat3)
    return transform(ctx, m)
end
"""
    transform!(rctx::RecordingContext, m::Mat3)

Post-multiply the current transform of the recording context by `m`. The
recording must remain open.
"""
function transform!(rctx::RecordingContext, m::Mat3)
    return transform(rctx, m)
end

# transform! also covers the in-place path mutator (transform(path, mat));
# the point/rect forms transform(m, v) / transform(m, r) stay un-banged.
"""
    transform!(path::Path, mat::Mat3)

Transform path commands in place. Translation affects absolute points, and
relative command deltas use the linear part of `mat`.
"""
function transform!(path::Path, mat::Mat3)
    return transform(path, mat)
end

# rect! covers the Path / Context / RecordingContext mutators; the geometry
# constructors rect(x, y, w, h) / rect(pos, size) stay un-banged. The
# `clockwise` keyword is preserved where the legacy form supports it.
"""
    rect!(path::Path, r::Rect; clockwise::Bool = true)

Append the rectangle `r` as a closed subpath to `path`. Set `clockwise=false`
to reverse the winding.
"""
function rect!(path::Path, r::Rect; clockwise::Bool = true)
    return rect(path, r; clockwise = clockwise)
end
"""
    rect!(path::Path, x::Float32, y::Float32, w::Float32, h::Float32; clockwise::Bool = true)

Append the rectangle at `(x, y)` with width `w` and height `h` as a closed
subpath to `path`. Set `clockwise=false` to reverse the winding.
"""
function rect!(path::Path, x::Float32, y::Float32, w::Float32, h::Float32;
    clockwise::Bool = true)
    return rect(path, x, y, w, h; clockwise = clockwise)
end
"""
    rect!(path::Path, x::Real, y::Real, w::Real, h::Real; clockwise::Bool = true)

Append the rectangle at `(x, y)` with width `w` and height `h` as a closed
subpath to `path`. Set `clockwise=false` to reverse the winding.
"""
function rect!(path::Path, x::Real, y::Real, w::Real, h::Real;
    clockwise::Bool = true)
    return rect(path, x, y, w, h; clockwise = clockwise)
end
"""
    rect!(ctx::Context, r::Rect)

Append the rectangle `r` as a closed subpath to the current path in the drawing
context.
"""
function rect!(ctx::Context, r::Rect)
    return rect(ctx, r)
end
"""
    rect!(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)

Append the rectangle at `(x, y)` with width `w` and height `h` as a closed
subpath to the current path in the drawing context.
"""
function rect!(ctx::Context, x::Float32, y::Float32, w::Float32, h::Float32)
    return rect(ctx, x, y, w, h)
end
"""
    rect!(ctx::Context, x::Real, y::Real, w::Real, h::Real)

Append the rectangle at `(x, y)` with width `w` and height `h` as a closed
subpath to the current path in the drawing context.
"""
function rect!(ctx::Context, x::Real, y::Real, w::Real, h::Real)
    return rect(ctx, x, y, w, h)
end
"""
    rect!(rctx::RecordingContext, r::Rect)

Append the rectangle `r` as a closed subpath to the current path in the
recording context. The recording must remain open.
"""
function rect!(rctx::RecordingContext, r::Rect)
    return rect(rctx, r)
end
"""
    rect!(rctx::RecordingContext, x::Float32, y::Float32, w::Float32, h::Float32)

Append the rectangle at `(x, y)` with width `w` and height `h` as a closed
subpath to the current path in the recording context. The recording must remain
open.
"""
function rect!(rctx::RecordingContext, x::Float32, y::Float32, w::Float32,
    h::Float32)
    return rect(rctx, x, y, w, h)
end
"""
    rect!(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)

Append the rectangle at `(x, y)` with width `w` and height `h` as a closed
subpath to the current path in the recording context. The recording must remain
open.
"""
function rect!(rctx::RecordingContext, x::Real, y::Real, w::Real, h::Real)
    return rect(rctx, x, y, w, h)
end

# circle! covers the Path / Context / RecordingContext mutators only; the
# geometry constructor circle(pos, radius) stays un-banged.
"""
    circle!(ctx::Context, cx::Float32, cy::Float32, r::Float32)

Append a circle centered at `(cx, cy)` with radius `r` as a closed subpath to
the current path in the drawing context.
"""
function circle!(ctx::Context, cx::Float32, cy::Float32, r::Float32)
    return circle(ctx, cx, cy, r)
end
"""
    circle!(ctx::Context, cx::Real, cy::Real, r::Real)

Append a circle centered at `(cx, cy)` with radius `r` as a closed subpath to
the current path in the drawing context.
"""
function circle!(ctx::Context, cx::Real, cy::Real, r::Real)
    return circle(ctx, cx, cy, r)
end
"""
    circle!(ctx::Context, c::Circle)

Append circle `c` as a closed subpath to the current path in the drawing
context.
"""
function circle!(ctx::Context, c::Circle)
    return circle(ctx, c)
end
"""
    circle!(path::Path, cx::Float32, cy::Float32, r::Float32)

Append a circle centered at `(cx, cy)` with radius `r` as a closed subpath to
`path`.
"""
function circle!(path::Path, cx::Float32, cy::Float32, r::Float32)
    return circle(path, cx, cy, r)
end
"""
    circle!(path::Path, c::Circle)

Append circle `c` as a closed subpath to `path`.
"""
function circle!(path::Path, c::Circle)
    return circle(path, c)
end
"""
    circle!(path::Path, cx::Real, cy::Real, r::Real)

Append a circle centered at `(cx, cy)` with radius `r` as a closed subpath to
`path`.
"""
function circle!(path::Path, cx::Real, cy::Real, r::Real)
    return circle(path, cx, cy, r)
end
"""
    circle!(rctx::RecordingContext, cx::Float32, cy::Float32, r::Float32)

Append a circle centered at `(cx, cy)` with radius `r` as a closed subpath to
the current path in the recording context. The recording must remain open.
"""
function circle!(rctx::RecordingContext, cx::Float32, cy::Float32, r::Float32)
    return circle(rctx, cx, cy, r)
end
"""
    circle!(rctx::RecordingContext, cx::Real, cy::Real, r::Real)

Append a circle centered at `(cx, cy)` with radius `r` as a closed subpath to
the current path in the recording context. The recording must remain open.
"""
function circle!(rctx::RecordingContext, cx::Real, cy::Real, r::Real)
    return circle(rctx, cx, cy, r)
end
"""
    circle!(rctx::RecordingContext, c::Circle)

Append circle `c` as a closed subpath to the current path in the recording
context. The recording must remain open.
"""
function circle!(rctx::RecordingContext, c::Circle)
    return circle(rctx, c)
end

# --- allocating / pure entry points (snake_case, no bang) ---

"""
    new_image

Allocate owned image storage. For explicit dimensions, pass width and height in pixels.
"""
const new_image = newImage
"""
    minify_by2

Return an image reduced by a power of two using box averaging over premultiplied pixels.
"""
const minify_by2 = minifyBy2
"""
    magnify_by2

Return a larger copy with each pixel replicated along both axes by a power of two.
"""
const magnify_by2 = magnifyBy2
"""
    rotate_90

Return an independent image rotated 90 degrees clockwise.
"""
const rotate_90 = rotate90
"""
    sub_image

Copy the selected in-bounds rectangle. Its origin uses zero-based pixel coordinates.
"""
const sub_image = subImage
"""
    super_image

Copy a zero-based source rectangle into a new image, padding areas outside the source with transparency.
"""
const super_image = superImage
"""
    opaque_bounds

Return the tight pixel bounds of nonzero alpha, or a zero rectangle for a fully transparent image.
"""
const opaque_bounds = opaqueBounds
"""
    stroke_shapes

Expand contours into stroke polygons with the requested width, cap, join and dash pattern. Invalid stroke geometry raises `ArgumentError`.
"""
const stroke_shapes = strokeShapes
"""
    parse_path

Parse SVG path commands into a mutable path. Invalid command syntax raises `ArgumentError`.
"""
const parse_path = parsePath
const compute_bounds = computeBounds
"""
    compute_paths

Build glyph and decoration outlines for each span of a typeset arrangement.
"""
const compute_paths = computePaths
"""
    layout_bounds

Report the layout width and height of a typeset arrangement in pixels.
"""
const layout_bounds = layoutBounds
"""
    measure_text

Return the drawing context's measured text width in pixels. An unset font raises `ArgumentError`.
"""
const measure_text = measureText
"""
    length_sq

Return the squared Euclidean length of a vector.
"""
const length_sq = lengthSq
"""
    with_fallback

Create a typeface with the specified typefaces available for missing characters.
"""
const with_fallback = withFallback
"""
    shape_text

Shape Unicode codepoints into clusters in logical order. Glyph advances and offsets are in font units.
"""
const shape_text = shapeText
"""
    layout_paragraph

Return the positioned text using the paragraph's width in pixels and its layout settings.
"""
const layout_paragraph = layoutParagraph
const paragraph_metrics = paragraphMetrics
"""
    new_font

Create mutable font settings over the supplied typeface.
"""
const new_font = newFont
"""
    new_span

Create a text span using the supplied font.
"""
const new_span = newSpan
"""
    new_paragraph

Create a paragraph from text and a font, or from an ordered collection of spans.
"""
const new_paragraph = newParagraph
const new_paint = newPaint
"""
    new_path

Create an empty mutable drawing path.
"""
const new_path = newPath
const color_stop = colorStop
"""
    parse_html_color

Parse a color string and return its RGBA value.
"""
const parse_html_color = parseHtmlColor
"""
    parse_svg

Parse SVG markup into a vector image that can be replayed or rasterized.
"""
const parse_svg = parseSvg
const parse_ttf = parseTtf
const parse_otf = parseOtf
const parse_open_type = parseOpenType
"""
    read_image

Load an image from a file and dispatch to a decoder using its bytes.
"""
const read_image = readImage
"""
    read_image_dimensions

Read a supported raster file's dimensions as `(width, height)` in pixels.
"""
const read_image_dimensions = readImageDimensions
"""
    read_font

Read a typeface file and create mutable font settings for it.
"""
const read_font = readFont
"""
    read_typeface

Load the native outline and metrics data from a supported font file.
"""
const read_typeface = readTypeface
"""
    decode_ppm

Decode a binary P6 PPM image with max sample 255 into owned opaque pixels.
"""
const decode_ppm = decodePPM
"""
    decode_ppm_dimensions

Return the validated width and height in pixels from a binary P6 PPM header.
"""
const decode_ppm_dimensions = decodePPMDimensions
"""
    decode_png

Decode PNG bytes to an image with premultiplied color channels.
"""
const decode_png = decodePNG
"""
    decode_png_dimensions

Read the PNG width and height in pixels.
"""
const decode_png_dimensions = decodePNGDimensions
"""
    decode_bmp

Decode a supported 24-bit or 32-bit BMP to owned pixels in top-left row order.
"""
const decode_bmp = decodeBMP
"""
    decode_bmp_dimensions

Read BMP dimensions as positive pixel counts, including for top-down images.
"""
const decode_bmp_dimensions = decodeBMPDimensions
const decode_dib = decodeDIB
"""
    decode_qoi

Decode QOI bytes into the format's raw pixel data and image information.
"""
const decode_qoi = decodeQOI
"""
    decode_qoi_dimensions

Read the QOI width and height in pixels without decoding the pixels.
"""
const decode_qoi_dimensions = decodeQOIDimensions
"""
    decode_gif

Decode and composite the frames of a GIF sequence, subject to the supplied resource limits.
"""
const decode_gif = decodeGIF
"""
    decode_gif_dimensions

Read the logical screen's width and height in pixels from a GIF header.
"""
const decode_gif_dimensions = decodeGIFDimensions
"""
    decode_jpeg

Decode JPEG bytes into an image and apply a supported Exif orientation.
"""
const decode_jpeg = decodeJPEG
"""
    decode_jpeg_dimensions

Read orientation-adjusted JPEG dimensions in pixels.
"""
const decode_jpeg_dimensions = decodeJPEGDimensions
"""
    decode_webp

Decode the first composited WebP frame into an owned premultiplied image, subject to the codec limits.
"""
const decode_webp = decodeWebP
"""
    decode_webp_dimensions

Read the orientation-adjusted WebP width and height in pixels within the codec limits.
"""
const decode_webp_dimensions = decodeWebPDimensions
"""
    decode_image

Identify image bytes by their signature and decode them into an image. GIF dispatch returns the first composed frame.
"""
const decode_image = decodeImage
"""
    decode_image_dimensions

Identify the raster format by its signature and return its dimensions in pixels.
"""
const decode_image_dimensions = decodeImageDimensions
"""
    encode_ppm

Return a string containing the binary P6 PPM header and RGB payload.
"""
const encode_ppm = encodePPM
"""
    encode_png

Encode the image as PNG bytes, converting premultiplied channels to straight alpha.
"""
const encode_png = encodePNG
"""
    encode_bmp

Encode a 32-bit BMP file with channel masks and bottom-up pixel rows.
"""
const encode_bmp = encodeBMP
"""
    encode_qoi

Encode an image as QOI bytes with straight color channels.
"""
const encode_qoi = encodeQOI
"""
    encode_jpeg

Encode JPEG bytes at the requested quality, compositing transparency over the background color.
"""
const encode_jpeg = encodeJPEG
"""
    encode_webp

Encode WebP bytes. The default is lossless and a numeric quality selects lossy encoding.
"""
const encode_webp = encodeWebP
"""
    encode_image

Encode the image in the requested writable format. GIF encoding raises `ArgumentError`.
"""
const encode_image = encodeImage
const encode_base64 = encodeBase64
const decode_base64 = decodeBase64
"""
    to_colors

Copy the image into a top-down matrix of straight-alpha `RGBA{N0f8}` values.
"""
const to_colors = toColors
"""
    from_colors

Create an image from a one-based matrix of straight RGB or RGBA colors, premultiplying alpha on import.
"""
const from_colors = fromColors
const get_color = getColor
const get_transform = getTransform
"""
    get_line_dash

Return a copy of the current line dash lengths in canvas units.
"""
const get_line_dash = getLineDash
"""
    get_rgba_smooth

Sample premultiplied pixels bilinearly at zero-based coordinates. Outside pixels are transparent unless wrapping is enabled.
"""
const get_rgba_smooth = getRgbaSmooth
const get_advance = getAdvance
const get_glyph_path = getGlyphPath
const get_kerning_adjustment = getKerningAdjustment
const get_left_side_bearing = getLeftSideBearing
"""
    is_point_in_path

Test a point against the transformed current or supplied path under the selected winding rule.
"""
const is_point_in_path = isPointInPath
const is_ccw = isCCW
const has_glyph = hasGlyph
const fallback_typeface = fallbackTypeface
"""
    glyph_path_by_gid

Return a fresh outline by glyph ID in unscaled font units with Y down. Out-of-range IDs select the missing glyph.
"""
const glyph_path_by_gid = glyphPathByGid
"""
    auto_line_height

Sentinel for using a font's default line height.
"""
const auto_line_height = autoLineHeight
"""
    default_line_height

Return the font's default line height in pixels at its current size.
"""
const default_line_height = defaultLineHeight
const line_gap = lineGap
const line_height = lineHeight
"""
    cap_height

Return the typeface's capital-letter height in font units.
"""
const cap_height = capHeight
const blend_alpha = blendAlpha
const blend_normal = blendNormal
const blend_darken = blendDarken
const blend_multiply = blendMultiply
const blend_color_burn = blendColorBurn
const blend_lighten = blendLighten
const blend_screen = blendScreen
const blend_color_dodge = blendColorDodge
const blend_overlay = blendOverlay
const blend_soft_light = blendSoftLight
const blend_hard_light = blendHardLight
const blend_difference = blendDifference
const blend_exclusion = blendExclusion
const blend_hue = blendHue
const blend_saturation = blendSaturation
const blend_color = blendColor
const blend_luminosity = blendLuminosity
const blend_mask = blendMask
const blend_subtract_mask = blendSubtractMask
const blend_exclude_mask = blendExcludeMask
const gaussian_kernel = gaussianKernel
const srgb_to_linear = srgbToLinear
const qoi_hash = qoiHash
"""
    to_straight_alpha

Convert a premultiplied byte color to straight-alpha RGBA.
"""
const to_straight_alpha = toStraightAlpha
"""
    to_premultiplied_alpha

Multiply the straight color channels by alpha to produce a premultiplied byte color.
"""
const to_premultiplied_alpha = toPremultipliedAlpha
"""
    miter_limit_to_angle

Convert a miter ratio to its minimum join angle in radians.
"""
const miter_limit_to_angle = miterLimitToAngle
"""
    angle_to_miter_limit

Convert the minimum join angle in radians to a miter ratio.
"""
const angle_to_miter_limit = angleToMiterLimit
"""
    default_miter_limit

Default miter-to-stroke ratio for a miter join.
"""
const default_miter_limit = defaultMiterLimit
const snap_to_pixels = snapToPixels
const srgb = sRBG

"""
    NativeInterop

Image operations through an optional C adapter. Loading this module leaves
the provider unopened until a caller supplies a library path.
"""
module NativeInterop
using Libdl

export NativeLibrary, NativeError, with_native, invert!, rgb_to_bgr, opencv_gray,
       submit_invert!, cancel!, NativeJob, descriptor, opencv_version

import ..Vellum

"""
    storage() -> Module

Return the parent package's storage module after package initialization,
using the Julia module binding directly. Calling this function before
`ImageStorage` is defined raises `UndefVarError`.
"""
storage() = Vellum.ImageStorage

"""
    NativeError

A failed native image operation. `operation` names the entry point or work
requested, `status` is its nonzero ABI result, and `message` is the provider's
diagnostic text.
"""
struct NativeError <: Exception
    operation::Symbol
    status::Int32
    message::String
end
"""
    showerror(io::IO, e::NativeError)

Write the operation name, ABI status and provider diagnostic to `io`.
"""
Base.showerror(io::IO, e::NativeError) =
    print(io, "native ", e.operation, " failed (", e.status, "): ", e.message)

"""
    NativeLibrary

A resident adapter handle with ABI version 1. An optional table supplies
in-process entry point addresses and must remain valid for every caller.
"""
struct NativeLibrary
    handle::Ptr{Cvoid}
    entry::Union{Nothing,Dict{Symbol,Ptr{Cvoid}}}

    """
        NativeLibrary(path::AbstractString)

    Open the adapter at `path` and check its ABI version and pixel descriptor
    size. Close incompatible libraries and propagate loader errors. A successful
    library remains loaded because returned images and jobs can outlive the caller.
    """
    function NativeLibrary(path::AbstractString)
        handle = Libdl.dlopen(path)
        try
            return verify_abi(new(handle,nothing))
        catch
            Libdl.dlclose(handle)
            rethrow()
        end
    end

    """
        NativeLibrary(handle::Ptr{Cvoid}, entry::Dict{Symbol,Ptr{Cvoid}})

    Validate a caller-supplied table of in-process ABI entry points using the
    given library identity. Keep the code behind every pointer resident.
    """
    function NativeLibrary(handle::Ptr{Cvoid}, entry::Dict{Symbol,Ptr{Cvoid}})
        return verify_abi(new(handle,copy(entry)))
    end
end

"""
    symbol(lib::NativeLibrary, name::Symbol)

Return a native entry point address. A missing symbol raises a loader or
lookup error before the caller enters native code.
"""
symbol(lib::NativeLibrary, name::Symbol) =
    lib.entry === nothing ? Libdl.dlsym(lib.handle,name) : lib.entry[name]

"""
    verify_abi(lib)

Return `lib` if the descriptor size and version match this Julia process.
An incompatible adapter raises `ArgumentError`.
"""
function verify_abi(lib)
    version = ccall(symbol(lib,:vtr_abi_version), UInt32, ())
    size = ccall(symbol(lib,:vtr_descriptor_size), UInt32, ())
    version == 1 && size == sizeof(CPixels) || throw(ArgumentError("incompatible Vellum native ABI"))
    return lib
end

"""
    opencv_version(lib::NativeLibrary)

Copy the adapter's OpenCV version to a Julia string. A null native string
raises `ArgumentError`.
"""
function opencv_version(lib::NativeLibrary)
    version = ccall(symbol(lib,:vtr_opencv_version), Cstring, ())
    version == C_NULL && throw(ArgumentError("native bridge returned a null OpenCV version"))
    return unsafe_string(version)
end

"""
    CPixels

ABI version 1 image descriptor. `data` starts at the selected region,
`byte_length` bounds the accessible storage, and the dimensions count pixels.
Row and pixel strides count bytes. Format, alpha and color space use the
adapter's numeric codes. Access is `1` for read and `2` for write.
"""
struct CPixels
    struct_size::UInt32
    abi_version::UInt32
    data::Ptr{UInt8}
    byte_length::UInt64
    width::UInt64
    height::UInt64
    row_stride::UInt64
    pixel_stride::UInt64
    format::UInt32
    alpha::UInt32
    color_space::UInt32
    access::UInt32
end
"""
    CPixels()

Initialize an empty descriptor with the size and version needed by `vtr_describe`.
"""
CPixels() = CPixels(sizeof(CPixels),1,C_NULL,0,0,0,0,0,0,0,0,0)
"""
    FORMATS

Pixel format symbols in one-based ABI order.
"""
const FORMATS = (:gray8,:rgb8,:bgr8,:rgba8,:bgra8)
"""
    ALPHAS

Alpha representation symbols in zero-based ABI order.
"""
const ALPHAS = (:none,:straight,:premultiplied)
"""
    COLORS

Color space symbols in one-based ABI order.
"""
const COLORS = (:srgb,:linear_srgb)

"""
    descriptor(lease)

Describe a live Julia pixel lease for the C adapter. The descriptor borrows
its pointer from `lease`, which must survive all native use of the pixels.
"""
function descriptor(lease)
    s = storage()
    d, m = lease.buffer.descriptor, s.image_metadata(lease.buffer)
    ptr = s.lease_pointer(lease)
    CPixels(sizeof(CPixels),1,ptr,lease.buffer.owner.byte_length-d.offset,
            m.width,m.height,d.row_stride,d.pixel_stride,
            findfirst(==(m.format),FORMATS),findfirst(==(m.alpha),ALPHAS)-1,
            findfirst(==(m.color_space),COLORS),lease.record.write ? 2 : 1)
end

"""
    check(status, operation, error)

Return on zero status. For nonzero status, throw `NativeError` with the
diagnostic up to the first zero byte or the end of the supplied buffer.
"""
function check(status, operation, error)
    if status != 0
        terminator = findfirst(iszero,error)
        last_byte = terminator === nothing ? length(error) : terminator-1
        text = String(error[1:last_byte])
        throw(NativeError(operation,status,text))
    end
    nothing
end

"""
    NativeHandle

An adapter image handle with its resident library. A null pointer denotes
an already closed handle. Borrowed handles rely on the surrounding pixel lease.
"""
mutable struct NativeHandle
    library::NativeLibrary
    pointer::Ptr{Cvoid}
end
"""
    close(h::NativeHandle)

Release the adapter handle once. Closing a closed handle returns `nothing`.
"""
function Base.close(h::NativeHandle)
    if h.pointer != C_NULL
        ptr, h.pointer = h.pointer, C_NULL
        ccall(symbol(h.library,:vtr_release), Cvoid, (Ptr{Cvoid},),ptr)
    end
    nothing
end
"""
    borrowed(lib, lease)

Ask the adapter to borrow a live pixel lease. The caller owns the lease and
closes the returned handle before releasing the lease.
"""
function borrowed(lib, lease)
    symbol(lib,:vtr_release)
    out, error = Ref{Ptr{Cvoid}}(C_NULL), zeros(UInt8,512)
    d = Ref(descriptor(lease))
    status = ccall(symbol(lib,:vtr_borrow),Int32,
        (Ref{CPixels},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ref{Ptr{Cvoid}},Ptr{UInt8},UInt64),
        d,C_NULL,C_NULL,C_NULL,out,error,length(error))
    check(status,:borrow,error)
    out[] != C_NULL || throw(ArgumentError("native bridge returned a null borrowed handle"))
    NativeHandle(lib,out[])
end

"""
    with_native(f::Function, lib::NativeLibrary, source, args...; access=:read)

Borrow a zero-copy pixel lease from `source` and call `f` with its temporary
adapter handle. Forward region arguments to `borrow_pixels`. Close the handle
and lease even if acquisition or callback execution fails.
"""
function with_native(f::Function, lib::NativeLibrary, source, args...; access=:read)
    lease = storage().borrow_pixels(source,args...;access,copy_policy=:forbid)
    try
        handle = borrowed(lib,lease)
        try
            f(handle)
        finally
            close(handle)
        end
    finally
        close(lease)
    end
end

"""
    invert!(handle::NativeHandle; opencv::Bool=true)

Invert writable BGR8 pixels in place. Use the OpenCV implementation when
`opencv` is true and the adapter's scalar implementation otherwise. Closed
handles raise `ArgumentError`. Native processing errors raise `NativeError`.
"""
function invert!(handle::NativeHandle; opencv::Bool=true)
    handle.pointer != C_NULL || throw(ArgumentError("native handle is closed"))
    error = zeros(UInt8,512)
    status = ccall(symbol(handle.library,:vtr_invert),Int32,
        (Ptr{Cvoid},UInt32,Ptr{UInt8},UInt64),
        handle.pointer,opencv ? 2 : 1,error,length(error))
    check(status,:invert_bgr8,error)
end

"""
    allocated_output(handle::NativeHandle, operation)

Wrap the adapter's owned output from `operation` as a Julia pixel buffer.
Release the native output if its descriptor cannot be read or wrapped.
"""
function allocated_output(handle::NativeHandle, operation)
    handle.pointer != C_NULL || throw(ArgumentError("native handle is closed"))
    out, error = Ref{Ptr{Cvoid}}(C_NULL), zeros(UInt8,512)
    status = ccall(symbol(handle.library,operation),Int32,
        (Ptr{Cvoid},Ref{Ptr{Cvoid}},Ptr{UInt8},UInt64),
        handle.pointer,out,error,length(error))
    check(status,operation,error)
    out[] != C_NULL || throw(ArgumentError("native bridge returned a null output handle"))
    owner = NativeHandle(handle.library,out[])
    finalizer(close,owner)
    try
        d = Ref(CPixels())
        status = ccall(symbol(owner.library,:vtr_describe),Int32,
            (Ptr{Cvoid},Ref{CPixels},Ptr{UInt8},UInt64),owner.pointer,d,error,length(error))
        check(status,:describe,error)
        p = d[]
        p.struct_size == sizeof(CPixels) && p.abi_version == 1 ||
            throw(ArgumentError("incompatible native output descriptor"))
        sd = storage().PixelDescriptor(Int(p.width),Int(p.height);
            row_stride=Int(p.row_stride),pixel_stride=Int(p.pixel_stride),
            format=FORMATS[p.format],alpha=ALPHAS[p.alpha+1],color_space=COLORS[p.color_space])
        buffer = storage().wrap_pointer(p.data,Int(p.byte_length),sd;owner,release=close)
        (buffer=buffer,report=storage().CopyReport(Int(p.width*p.height*p.pixel_stride),
             (operation == :vtr_rgb_to_bgr ? :format : :opencv_gray,)))
    catch
        close(owner)
        rethrow()
    end
end
"""
    rgb_to_bgr(handle::NativeHandle)

Convert RGB8 to BGR8 and return an independently owned pixel buffer with its
copy report. The output remains usable after the input lease ends.
"""
rgb_to_bgr(handle::NativeHandle) = allocated_output(handle,:vtr_rgb_to_bgr)
"""
    opencv_gray(handle::NativeHandle)

Convert BGR8 to grayscale using the adapter and return an independently
owned pixel buffer with its copy report.
"""
opencv_gray(handle::NativeHandle) = allocated_output(handle,:vtr_opencv_gray)

"""
    PENDING

Root active write leases by native job address through job and storage finalization.
"""
const PENDING = Dict{UInt,Any}()
"""
    PENDING_LOCK

Serialize insertion and retirement of entries in `PENDING`.
"""
const PENDING_LOCK = ReentrantLock()
"""
    NativeJob

An asynchronous adapter operation. Its lock serializes cancellation and join.
A null pointer denotes a finished job with its lease retired.
"""
mutable struct NativeJob
    library::NativeLibrary
    pointer::Ptr{Cvoid}
    guard::ReentrantLock
end
"""
    submit_invert!(lib::NativeLibrary, source, args...; opencv::Bool=true) -> NativeJob

Submit an in-place native inversion through a bridge with the job ABI.
Borrow the selected pixels under a write lease without copying. A region
argument uses zero-based `(x, y, width, height)` coordinates. The job retains
the storage until `wait(job)` or `close(job)` joins and releases it.
Storage and native submission errors propagate.
"""
function submit_invert!(lib::NativeLibrary, source, args...; opencv::Bool=true)
    submit = symbol(lib,:vtr_submit)
    symbol(lib,:vtr_wait)
    release = symbol(lib,:vtr_job_release)
    lease = storage().borrow_pixels(source,args...;access=:write,copy_policy=:forbid)
    handle = nothing
    submitted = C_NULL
    try
        handle = borrowed(lib,lease)
        out, error = Ref{Ptr{Cvoid}}(C_NULL), zeros(UInt8,512)
        status = ccall(submit,Int32,
            (Ptr{Cvoid},UInt32,Ref{Ptr{Cvoid}},Ptr{UInt8},UInt64),
            handle.pointer,opencv ? 2 : 1,out,error,length(error))
        check(status,:submit_bgr8,error)
        out[] != C_NULL || throw(ArgumentError("native bridge returned a null job handle"))
        submitted = out[]
        job = NativeJob(lib,out[],ReentrantLock())
        lock(PENDING_LOCK) do
            PENDING[UInt(job.pointer)] = lease
        end
        finalizer(close,job)
        job
    catch
        if submitted != C_NULL
            # Join before dropping the lease even if rooting/finalizer setup failed.
            lock(PENDING_LOCK) do
                pop!(PENDING,UInt(submitted),nothing)
            end
            GC.@preserve lease ccall(release,Cvoid,(Ptr{Cvoid},),submitted)
        end
        close(lease)
        rethrow()
    finally
        handle === nothing || close(handle)
    end
end
"""
    finish!(job::NativeJob, report_error::Bool)

Join once, free the native job and release the rooted write lease. If
`report_error` is true, surface a native processing error after cleanup.
"""
function finish!(job::NativeJob, report_error::Bool)
    lock(job.guard) do
        job.pointer == C_NULL && return nothing
        ptr = job.pointer
        error = zeros(UInt8,512)
        status = ccall(symbol(job.library,:vtr_wait),Int32,
            (Ptr{Cvoid},Ptr{UInt8},UInt64),ptr,error,length(error))
        # Remove the old identity before its native address can be reused.
        lease = lock(PENDING_LOCK) do
            pop!(PENDING,UInt(ptr))
        end
        GC.@preserve lease ccall(symbol(job.library,:vtr_job_release),Cvoid,(Ptr{Cvoid},),ptr)
        job.pointer = C_NULL
        close(lease)
        report_error && check(status,:async_invert_bgr8,error)
    end
    nothing
end
"""
    wait(job::NativeJob)

Join the job and release its write lease. Throw a `NativeError` if the
native provider reports a processing error. Waiting again returns `nothing`.
"""
Base.wait(job::NativeJob) = finish!(job,true)
"""
    close(job::NativeJob)

Join the job and release its write lease, ignoring native processing status.
Closing a finished job returns `nothing`.
"""
Base.close(job::NativeJob) = finish!(job,false)
"""
    cancel!(job::NativeJob)

Request cancellation through the native provider. The job retains its lease
until waited on or closed. Cancelling a finished job returns `nothing`.
"""
function cancel!(job::NativeJob)
    lock(job.guard) do
        job.pointer == C_NULL || ccall(symbol(job.library,:vtr_cancel),Cvoid,
            (Ptr{Cvoid},),job.pointer)
    end
    nothing
end
end
