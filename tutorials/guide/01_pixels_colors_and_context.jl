# Lesson 01 — Pixels, Colors, Immediate Context, Blends, and Image Codecs
# Run: julia --project=@vellum-examples tutorials/guide/01_pixels_colors_and_context.jl [output_dir]

using Vellum

out_dir = mkpath(isempty(ARGS) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(ARGS))

# 1. Color representations: straight vs premultiplied alpha
straight = rgba(220, 80, 40, 128)
premul = rgbx(straight)
restored = to_straight_alpha(premul)
@assert Int(premul.r) == (220 * 128 + 127) ÷ 255
@assert restored.a == 128
html_ink = parse_html_color("rgba(46, 111, 168, 0.8)")
@assert html_ink == rgba(46, 111, 168, 204) && parse_html_color("#2e6fa8") == rgba(0x2e, 0x6f, 0xa8, 255)

# 2. Immediate Image + Context drawing (row-major [row, column], top-left origin)
img = new_image(360, 220)
fill!(img, rgba(248, 246, 240, 255))
ctx = Context(img)

# Gradient backdrop rect using Paint(LinearGradientPaint)
sky_paint = new_paint(LinearGradientPaint)
push!(sky_paint.gradientHandlePositions, Vec2(0f0, 0f0), Vec2(360f0, 0f0))
push!(sky_paint.gradientStops,
      ColorStop(rgba(232, 241, 250, 255), 0f0),
      ColorStop(rgba(208, 225, 244, 255), 1f0))
ctx.fillStyle = sky_paint
fill_rect!(ctx, 0f0, 0f0, 360f0, 110f0)

# Ellipses, rounded boxes, polygons, and SVG paths (parse_path)
ctx.fillStyle = Paint(rgba(38, 102, 168, 255))
begin_path!(ctx)
rounded_rect!(ctx, 18f0, 18f0, 92f0, 74f0, 14f0, 14f0, 14f0, 14f0)
fill!(ctx)

ctx.fillStyle = Paint(rgba(226, 98, 56, 255))
begin_path!(ctx)
polygon!(ctx, 170f0, 56f0, 34f0, 6)
fill!(ctx)

# Even-odd cutout star parsed from an SVG path string inside save!/restore!
save!(ctx)
translate!(ctx, 255f0, 22f0)
ctx.fillStyle = Paint(rgba(34, 140, 106, 255))
begin_path!(ctx)
add_path!(ctx.path, parse_path("M 36 0 L 72 68 L 0 68 Z M 36 22 L 52 54 L 20 54 Z"))
fill!(ctx, EvenOdd)
restore!(ctx)

# Dashes, line caps, and line joins via stroke!
ctx.strokeStyle = Paint(rgba(28, 36, 48, 255))
ctx.lineWidth = 4f0
ctx.lineCap = RoundCap
ctx.lineJoin = RoundJoin
set_line_dash!(ctx, Float32[12, 7])
begin_path!(ctx)
move_to!(ctx, 20f0, 136f0)
quadratic_curve_to!(ctx, 120f0, 96f0, 210f0, 142f0)
bezier_curve_to!(ctx, 260f0, 168f0, 300f0, 112f0, 340f0, 140f0)
stroke!(ctx)
set_line_dash!(ctx, Float32[])

# 3. Blend modes & isolated layer composition (save_layer! / restore!)
save_layer!(ctx)
ctx.globalAlpha = 0.72f0
ctx.fillStyle = Paint(rgba(235, 168, 42, 255); blendMode=MultiplyBlend)
begin_path!(ctx); circle!(ctx, 130f0, 178f0, 26f0); fill!(ctx)
ctx.fillStyle = Paint(rgba(62, 172, 222, 255); blendMode=ScreenBlend)
begin_path!(ctx); circle!(ctx, 158f0, 178f0, 26f0); fill!(ctx)
restore!(ctx)

# Direct pixel blend functions + image filter pass on a stamp
stamp = new_image(48, 48)
sctx = Context(stamp)
sctx.fillStyle = Paint(rgba(210, 65, 95, 255))
begin_path!(sctx); circle!(sctx, 24f0, 24f0, 14f0); fill!(sctx)
blur!(stamp, 2f0)
blurred_copy = copy(stamp)
invert!(blurred_copy)
draw_image!(ctx, stamp, 218f0, 154f0, 44f0, 44f0)
draw_image!(ctx, blurred_copy, 276f0, 154f0, 44f0, 44f0)

# Verify blend helpers match W3C premultiplied math
m = blend_multiply(rgbx(rgba(200, 150, 100, 255)), rgbx(rgba(128, 255, 128, 255)))
@assert m.r < 120 && m.a == 255

# 4. Save across multiple raster codecs
png_path = savepng(joinpath(out_dir, "01_context.png"), img)
write_file!(img, joinpath(out_dir, "01_context.qoi"))
write_file!(img, joinpath(out_dir, "01_context.ppm"))
write_file!(img, joinpath(out_dir, "01_context.bmp"))
write_file!(img, joinpath(out_dir, "01_context.jpg"))
reopened = read_image(joinpath(out_dir, "01_context.qoi"))
@assert reopened.data == img.data

println("Lesson 01 complete -> ", png_path, " (", size(img, 2), "x", size(img, 1), ")")
