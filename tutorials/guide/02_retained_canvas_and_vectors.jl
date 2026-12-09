# Lesson 02 — Retained Canvas, Geometry, Groups, Effects, and Vector Exports (SVG/PDF)
# Run: julia --project=@vellum-examples tutorials/guide/02_retained_canvas_and_vectors.jl [output_dir]

using Vellum

out_dir = mkpath(isempty(ARGS) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(ARGS))

# 1. Mutable retained Canvas vs immutable Frame snapshots
canvas = Canvas(; size=(420, 240))
ids = transaction!(canvas) do edit
    backdrop = rectangle!(edit, 0, 0, 420, 240; fill=Solid(0.97, 0.96, 0.92))

    # Scoped state with affine Transform2D composition (right operand runs first)
    xform = Transform2D(1, 0, 0, 1, 220, 118) * Transform2D(cos(0.22), sin(0.22), -sin(0.22), cos(0.22), 0, 0)
    card_path = rounded_rect_path(-90, -52, 180, 104, 14)
    # Transform2D point check
    @assert map_point(Transform2D(1, 0, 0, 1, 10, 5), (2, 3)) == (12.0, 8.0)

    badge = with_state(edit; transform=xform, fill=LinearGradient((-90, -52), (90, 52), (
        GradientStop(0.0, Color(0.14, 0.38, 0.64)),
        GradientStop(1.0, Color(0.20, 0.66, 0.62)),
    ))) do s
        draw(s, card_path; mode=:fill)
    end

    # Clipped + isolated translucent group (shared opacity across multiple rings)
    with_group(edit; opacity=0.6) do g
        clip(g, circle_path(96, 120, 62))
        with_state(g; fill=Solid(0.88, 0.36, 0.24)) do s
            draw(s, circle_path(76, 104, 48))
        end
        with_state(g; fill=Solid(0.18, 0.45, 0.80)) do s
            draw(s, circle_path(116, 134, 48))
        end
    end

    # Clean stroke corners & bounds helper query on an immediate Path
    ring = circle_path(96, 120, 62)
    measure_p = new_path(); circle!(measure_p, 96f0, 120f0, 62f0)
    b = compute_bounds(measure_p)
    @assert b.w > 0 && b.h > 0
    with_state(edit; stroke=Solid(0.15, 0.22, 0.30),
               stroke_style=StrokeStyle(width=3, cap=:round, join=:round)) do s
        draw(s, ring; mode=:stroke)
    end

    (; backdrop, badge)
end

rev1 = snapshot(canvas)

# 2. Mutate retained nodes in a second transaction while rev1 remains unchanged
transaction!(canvas) do edit
    replace_node!(edit, ids.badge, rounded_rect_path(245, 58, 145, 124, 18); mode=:fill)
    Vellum.update_node!(edit, ids.badge; fill=Solid(0.86, 0.42, 0.18))
end
rev2 = snapshot(canvas)
@assert rasterize(rev1)[120, 340] != rasterize(rev2)[120, 340]

# 3. Reusable vector PictureRecorder (immediate recording -> PNG/SVG/PDF)
recorder = PictureRecorder(180, 120)
rc = recorder.ctx
rc.fillStyle = Paint(rgba(26, 78, 122, 255))
begin_path!(rc); rounded_rect!(rc, 12f0, 12f0, 156f0, 96f0, 16f0, 16f0, 16f0, 16f0); fill!(rc)
rc.strokeStyle = Paint(rgba(248, 210, 94, 255))
rc.lineWidth = 5f0
begin_path!(rc); circle!(rc, 90f0, 60f0, 28f0); stroke!(rc)
picture = finish_recording!(recorder)
@assert occursin("<svg", write_svg!(joinpath(out_dir, "02_picture.svg"), picture))
@assert startswith(write_pdf!(joinpath(out_dir, "02_picture.pdf"), picture), "%PDF-")

# 4. Strict vector export vs RenderPolicy(:allow_rasterization) for BoxBlur
svg_strict = writeSvg(joinpath(out_dir, "02_strict.svg"), rev2)
pdf_strict = writePdf(joinpath(out_dir, "02_strict.pdf"), rev2; dpi=144)
@assert occursin("<linearGradient", writeSvg(joinpath(out_dir, "02_rev1.svg"), rev1))
@assert startswith(pdf_strict, "%PDF-")

blur_frame = drawing(size=(200, 100)) do edit
    rectangle!(edit, 0, 0, 200, 100; fill=Solid(0.95, 0.97, 0.99))
    with_group(edit; effect=BoxBlur(6)) do g
        rectangle!(g, 40, 22, 120, 56; fill=Solid(0.18, 0.42, 0.72))
    end
end
policy = RenderPolicy(:allow_rasterization; raster_size=(200, 100), byte_budget=4 * 1024 * 1024)
fallback_svg = writeSvg(joinpath(out_dir, "02_blur_fallback.svg"), blur_frame, policy)
fallback_pdf = writePdf(joinpath(out_dir, "02_blur_fallback.pdf"), blur_frame, policy; dpi=96)
@assert length(fallback_svg.report) == 1
@assert occursin("<image", fallback_svg.document)
@assert startswith(fallback_pdf.document, "%PDF-")
savepng(joinpath(out_dir, "02_rev1.png"), rev1)
savepng(joinpath(out_dir, "02_rev2.png"), rev2)

println("Lesson 02 complete -> strict SVG/PDF + BoxBlur fallback SVG/PDF verified in ", out_dir)
