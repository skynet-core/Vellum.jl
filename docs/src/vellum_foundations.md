```@meta
EditURL = "../../tutorials/vellum_foundations.jl"
```

# Learn Vellum from first pixels to WebAssembly

Start in a Julia session activated to this checkout (`julia --project=.`) or in
Jupyter with the **Vellum examples** kernel. You will build a lighthouse and
coastal observatory scene step by step: first painting pixels directly with an
immediate `Context`, then composing scalable shapes, gradients, winding cutouts,
strokes, clips, groups, images, and typography on a retained `Canvas`, editing
nodes by ID across immutable snapshots, exporting PNG, SVG, and PDF, and
compiling an interactive two-state WebAssembly viewer for Canvas 2D, WebGL2, and
WebGPU.

````@example vellum_foundations
using Base64: base64encode
using Vellum
````

## 1. Set one design parameter

`beacon_height` places the observatory beacon beam vertically inside our
440 × 280 logical scene. Change it (for example to `104`) and re-run the file or
notebook cells to rebuild the PNG, vector exports, and WebAssembly module.

````@example vellum_foundations
beacon_height = 56
````

## 2. Paint a pixel emblem with immediate `Context`

Vellum has two complementary drawing layers:

- **Immediate mode (`Image` + `Context`)** writes directly into a rectangular
  bitmap buffer in row-major `[row, column]` order.
- **Retained mode (`Canvas` + `Frame`)** records scalable vector commands,
  images, and shaped glyphs so any backend (CPU, OpenGL, Vulkan, SVG, PDF, or
  WebAssembly) can replay the same drawing cleanly.

Below we create a 24 × 24 emblem bitmap, inspect a premultiplied pixel byte by
byte, and paint a rotated four-point star with `Context`.

````@example vellum_foundations
straight_coral = rgba(242, 118, 73, 180)
premultiplied = to_premultiplied_alpha(straight_coral)
@assert premultiplied.r <= premultiplied.a

emblem = new_image(24, 24)
ctx = Context(emblem)
save!(ctx)
translate!(ctx, 12, 12)
ctx.fillStyle = rgba(24, 52, 84, 255)
circle!(ctx, 0, 0, 11)
fill!(ctx)
ctx.fillStyle = rgba(252, 212, 98, 255)
begin_path!(ctx)
move_to!(ctx, 0, -9); line_to!(ctx, 2.6, -2.6); line_to!(ctx, 9, 0)
line_to!(ctx, 2.6, 2.6); line_to!(ctx, 0, 9); line_to!(ctx, -2.6, 2.6)
line_to!(ctx, -9, 0); line_to!(ctx, -2.6, -2.6); close_path!(ctx)
fill!(ctx)
restore!(ctx)
@assert emblem[12, 12] == rgbx(252, 212, 98, 255)
````

## 3. Build a retained scene with `Canvas`, gradients, curves, clips, and groups

Inside `transaction!(canvas) do edit ... end`, every drawn primitive captures
the active `with_state` / `configure!` state and returns a stable node ID (`UInt64`).
Notice three key portable graphics concepts in the code below:

1. **Even-odd cutout (`winding=:evenodd`)**: Putting an outer circle and inner
   circle in one `PathData` punches a crisp hollow window ring.
2. **Isolated translucent groups (`with_group`)**: Overlapping shapes drawn inside
   a group composite onto one scratch layer first, then blend once at `opacity=0.45`,
   preventing dark seams where clouds overlap.
3. **Captured typography (`FontData` + `capture_text!`)**: Bundled glyph positions
   ensure CPU, SVG, PDF, and browser canvases render identical letter shapes.

````@example vellum_foundations
function mount_observatory(height)
    canvas = Canvas(; size=(440, 280))
    has_shaper = Base.find_package("HarfBuzz_jll") !== nothing
    font_path = joinpath(pkgdir(Vellum), "test", "fixtures", "LiberationSans-Regular.ttf")

    ids = transaction!(canvas) do edit
````

Sky gradient in logical coordinates (0, 0) top-left -> (0, 200).

````@example vellum_foundations
        sky = LinearGradient((0, 0), (0, 200), (
            GradientStop(0.0, Color(0.11, 0.24, 0.44)),
            GradientStop(0.65, Color(0.35, 0.62, 0.78)),
            GradientStop(1.0, Color(0.95, 0.80, 0.58)),
        ))
        sky_id = rectangle!(edit, 0, 0, 440, 210; fill=sky)
````

Clipped sea band with curved wave highlight inside an isolated clip.

````@example vellum_foundations
        with_state(edit) do sea
            clip(sea, rectangle_path(0, 198, 440, 82))
            configure!(sea; fill=LinearGradient((0, 198), (0, 280), (
                GradientStop(0.0, Color(0.09, 0.34, 0.50)),
                GradientStop(1.0, Color(0.04, 0.16, 0.28)),
            )))
            draw(sea, rectangle_path(0, 198, 440, 82))
            configure!(sea; stroke=Solid(0.70, 0.90, 0.96, 0.65),
                       stroke_style=StrokeStyle(width=2.5, cap=:round, join=:round))
            wave = PathData(((:move, -10, 224),
                             (:quad, 110, 214, 220, 224),
                             (:quad, 330, 234, 450, 222)))
            draw(sea, wave; mode=:stroke)
        end
````

Coastal cliff using quadratic and cubic Bézier curves.

````@example vellum_foundations
        headland = PathData((
            (:move, 0, 208),
            (:line, 0, 178),
            (:cubic, 55, 168, 92, 134, 152, 154),
            (:cubic, 195, 168, 224, 196, 268, 208),
            (:close,),
        ))
        with_state(edit; fill=Solid(0.13, 0.20, 0.25)) do rocky
            draw(rocky, headland; mode=:fill)
        end
````

Isolated translucent cloud cluster: overlaps stay uniform!

````@example vellum_foundations
        with_group(edit; opacity=0.45) do cloud
            for (cx, cy, r) in ((306, 62, 20), (330, 56, 24), (356, 64, 18))
                with_state(cloud; fill=Solid(1.0, 0.98, 0.94)) do s
                    draw(s, circle_path(cx, cy, r))
                end
            end
        end
````

Lighthouse tower + hollow even-odd window ring.

````@example vellum_foundations
        tower = PathData(((:move, 94, 160), (:line, 102, 74),
                          (:line, 122, 74), (:line, 130, 160), (:close,)))
        with_state(edit; fill=Solid(0.95, 0.94, 0.90)) do masonry
            draw(masonry, tower; mode=:fill)
        end
        draw_porthole(s) = draw(s, PathData((
            (:move, 118, 114),
            (:cubic, 118, 117.3, 115.3, 120, 112, 120),
            (:cubic, 108.7, 120, 106, 117.3, 106, 114),
            (:cubic, 106, 110.7, 108.7, 108, 112, 108),
            (:cubic, 115.3, 108, 118, 110.7, 118, 114),
            (:close,),
            (:move, 115, 114),
            (:cubic, 115, 115.65, 113.65, 117, 112, 117),
            (:cubic, 110.35, 117, 109, 115.65, 109, 114),
            (:cubic, 109, 112.35, 110.35, 111, 112, 111),
            (:cubic, 113.65, 111, 115, 112.35, 115, 114),
            (:close,),
        )); mode=:fill, winding=:evenodd)
        with_state(edit; fill=Solid(0.16, 0.25, 0.36)) do ring
            draw_porthole(ring)
        end
````

Beacon cone — we keep its node ID so we can swap it in the next revision.

````@example vellum_foundations
        beam_path = PathData(((:move, 122, 68),
                              (:line, 405, height),
                              (:line, 405, height + 54),
                              (:line, 122, 76), (:close,)))
        beam_id = with_state(edit; fill=Solid(1.0, 0.92, 0.54, 0.36)) do glow
            draw(glow, beam_path; mode=:fill)
        end
        lamp_id = with_state(edit; fill=Solid(1.0, 0.88, 0.32)) do bulb
            draw(bulb, circle_path(112, 71, 7))
        end
````

Embed the immediate-mode emblem image as an immutable canvas resource.

````@example vellum_foundations
        emblem_ref = resource!(edit, emblem)
        with_state(edit; sampling=:linear) do icon
            draw_image!(icon, emblem_ref, (20, 20, 28, 28))
        end
````

Action pill button drawn in the bottom-right corner.

````@example vellum_foundations
        with_state(edit; fill=Solid(0.96, 0.97, 0.99)) do pill
            draw(pill, rounded_rect_path(286, 224, 134, 40, 10))
        end
        with_state(edit; stroke=Solid(0.22, 0.36, 0.56),
                   stroke_style=StrokeStyle(width=2, join=:round)) do rim
            draw(rim, rounded_rect_path(286, 224, 134, 40, 10); mode=:stroke)
        end
````

Portable captured text caption (rendered identically across CPU, SVG, PDF, Wasm).

````@example vellum_foundations
        if has_shaper && isfile(font_path)
            font = resource!(edit, :font, FontData("Liberation Sans", read(font_path)))
            with_state(edit; font, font_size=16, fill=Solid(1.0, 1.0, 1.0)) do title
                Vellum.capture_text!(title, "Vellum Observatory", (56, 39))
            end
            with_state(edit; font, font_size=13, fill=Solid(0.11, 0.22, 0.38)) do btn_label
                Vellum.capture_text!(btn_label, "Toggle Daylight / Dusk", (295, 249))
            end
        end

        (; sky_id, beam_id, lamp_id)
    end

    return (; canvas, ids, day_frame=snapshot(canvas))
end

observatory = mount_observatory(beacon_height)
````

## 4. Revise nodes surgically without mutating the first snapshot

Calling `transaction!(canvas)` again updates selected nodes while `day_frame`
keeps its original geometry and fills intact.

````@example vellum_foundations
transaction!(observatory.canvas) do edit
    ids = observatory.ids
    dusk_sky = LinearGradient((0, 0), (0, 200), (
        GradientStop(0.0, Color(0.07, 0.09, 0.22)),
        GradientStop(0.65, Color(0.25, 0.20, 0.45)),
        GradientStop(1.0, Color(0.84, 0.43, 0.32)),
    ))
    replace_node!(edit, ids.sky_id, rectangle_path(0, 0, 440, 210); mode=:fill)
    Vellum.update_node!(edit, ids.sky_id; fill=dusk_sky)
    aimed = PathData(((:move, 122, 68),
                      (:line, 405, clamp(beacon_height - 28, 12, 160)),
                      (:line, 405, clamp(beacon_height + 36, 40, 196)),
                      (:line, 122, 76), (:close,)))
    replace_node!(edit, ids.beam_id, aimed; mode=:fill)
    Vellum.update_node!(edit, ids.beam_id; fill=Solid(1.0, 0.95, 0.62, 0.58))
    Vellum.update_node!(edit, ids.lamp_id; fill=Solid(1.0, 0.97, 0.72))
end

scene = (; observatory.day_frame, dusk_frame=snapshot(observatory.canvas))
@assert rasterize(scene.day_frame)[40, 220] != rasterize(scene.dusk_frame)[40, 220]
````

## 5. Render on CPU surfaces and export PNG, SVG, PDF, and QOI

The same immutable `Frame` can render through the explicit `prepare`/`make_surface`/
`render`/`readback` pipeline, dump lossless QOI bytes, or emit resolution-independent
vector SVG and PDF files. If a frame uses a non-vector effect such as `BoxBlur`, strict
`RenderPolicy()` raises `CapabilityError`, whereas `RenderPolicy(:allow_rasterization; ...)`
rasterizes only that effect group into the SVG/PDF output.

````@example vellum_foundations
directory = mkpath(get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")))

renderer = CPUBackend.Renderer()
cpu_image = try
    caps = capabilities(renderer)
    @assert :fill_path in caps.features
    surface = render(scene.day_frame; backend=renderer, size=(880, 560))
    try
        readback(surface)
    finally
        close(surface)
    end
finally
    close(renderer)
end
@assert size(cpu_image) == (560, 880)

savepng(joinpath(directory, "vellum-foundations.png"), cpu_image)
svg_text = writeSvg(joinpath(directory, "vellum-foundations.svg"), scene.day_frame)
pdf_text = writePdf(joinpath(directory, "vellum-foundations.pdf"), scene.dusk_frame; dpi=96)
@assert occursin("<svg", svg_text)
@assert startswith(pdf_text, "%PDF-")
qoi_bytes = ImageCodecs.encode_image(cpu_image; format=:qoi).bytes
@assert decode_qoi_dimensions(qoi_bytes) == (880, 560)
````

Strict policy rejects an isolated `BoxBlur` node in vector export unless raster fallback is allowed.

````@example vellum_foundations
blur_card = drawing(size=(120, 60)) do edit
    with_group(edit; effect=BoxBlur(3)) do g
        rectangle!(g, 16, 12, 88, 36; fill=Solid(0.25, 0.55, 0.85))
    end
end
caught = try
    writeSvg(joinpath(directory, "unused.svg"), blur_card)
    false
catch err
    err isa CapabilityError
end
@assert caught
blur_cpu = rasterize(blur_card)
@assert size(blur_cpu) == (60, 120)
````

## 6. Package both frames as an interactive WebAssembly viewer

`InteractiveDrawing` compiles state transitions and both scene command streams into
a single WebAssembly module. Click the **Toggle Daylight / Dusk** rectangle in the
exported HTML (on Canvas 2D, WebGL2, or WebGPU) to switch frames without Julia running.

````@example vellum_foundations
controls = [(; label="Toggle Daylight / Dusk", kind=:button, rect=(286, 224, 134, 40), steps=1)]
transitions = reshape([2, 1], 2, 1)
values = ones(Int, 2, 1)
app = InteractiveDrawing("Vellum Foundations", [scene.day_frame, scene.dusk_frame], controls, transitions, values)

target = Symbol(get(ENV, "VELLUM_TUTORIAL_RENDERER", "webgl2"))
html_path = savehtml(joinpath(directory, "vellum-foundations.html"), app;
                     target, module_path=joinpath(directory, "vellum-foundations.wasm"))

if isdefined(Main, :IJulia) && Main.IJulia.inited
    source = "data:text/html;base64," * base64encode(read(html_path))
    display(MIME"text/html"(), """<iframe title="Vellum Foundations" width="480" height="360" style="border:0;max-width:100%" src="$source"></iframe>""")
end

app
````
