# Lesson 06 — Interactive Wasm State Machines, Data Layers, Retained CanvasViews, and Digital Brushes
# Run: julia --project=@vellum-examples tutorials/guide/06_interactive_wasm_views_and_brushes.jl [output_dir]

using Vellum
import VellumGallery as Gallery
import VellumCanvasViews as Views
import VellumBrushes as Brushes

out_dir = mkpath(isempty(ARGS) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(ARGS))

font_path = joinpath(pkgdir(Vellum), "test", "fixtures", "LiberationSans-Regular.ttf")
face_data = FontData("Liberation Sans", read(font_path))

# 1. State-machine InteractiveDrawing + hover/press feedback & animation ticks (VellumGallery)
controls = [
    (; label="Power", kind=:switch, rect=(24, 150, 96, 40), steps=1),
    (; label="Dimmer", kind=:range, rect=(140, 150, 176, 40), steps=3),
]
# 2 power states x 3 dimmer levels = 6 states; actions: switch(1), dimmer(2..4), +feedback(+tick)
# Simple toggleable card without feedback columns first so transitions stay crystal clear:
function state_frame(on::Bool, level::Int)
    drawing(size=(340, 210)) do edit
        rectangle!(edit, 0, 0, 340, 210; fill=Solid(0.96, 0.97, 0.99))
        glow = on ? 0.35 + 0.2 * level : 0.12
        with_state(edit; fill=Solid(on ? glow : 0.3, on ? 0.85 * glow : 0.32, on ? 0.35 : 0.36)) do s
            draw(s, rounded_rect_path(24, 24, 292, 108, 16))
        end
        with_state(edit; fill=Solid(on ? 0.14 : 0.45, on ? 0.56 : 0.50, on ? 0.44 : 0.56)) do s
            draw(s, rounded_rect_path(24, 150, 96, 40, 10))
        end
        with_state(edit; fill=Solid(0.86, 0.89, 0.94)) do s
            draw(s, rounded_rect_path(140, 158, 176, 24, 8))
        end
        knob_x = 140 + 44 * (level - 1) + 22
        with_state(edit; fill=Solid(0.16, 0.42, 0.72)) do s
            draw(s, circle_path(knob_x, 170, 12))
        end
        if Base.find_package("HarfBuzz_jll") !== nothing
            f = resource!(edit, :font, face_data)
            with_state(edit; font=f, font_size=15, fill=Solid(1, 1, 1)) do s
                Vellum.capture_text!(s, on ? "Lamp ON · Step $level" : "Lamp OFF", (44, 84))
                Vellum.capture_text!(s, on ? "Turn OFF" : "Turn ON", (40, 175))
            end
        end
    end
end
states = [(on, lvl) for on in (false, true) for lvl in 1:3]
idx_of = Dict(s => i for (i, s) in pairs(states))
frames = [state_frame(s...) for s in states]
transitions = [begin
    (on, lvl) = s
    next = a == 1 ? (!on, lvl) : (on, a - 1)
    idx_of[next]
end for s in states, a in 1:4]
values = [a == 1 ? (s[1] ? 2 : 1) : s[2] for s in states, a in 1:2]
app = InteractiveDrawing("Lamp Controller", frames, controls, transitions, values)
Gallery.savehtml(joinpath(out_dir, "06_gallery_app.html"), app;
                 target=:compare, module_path=joinpath(out_dir, "06_gallery_app.wasm"))
@assert !isempty(wasm_module(app))

# 2. Live arithmetic DataDrawing layer (same layer runs on CPU & compiles to Wasm)
bars = drawing_layer(:samples) do edit, row, model
    x = 18 + (row.slot - 1) * 58
    h = max(12, row.value * model.scale)
    rectangle!(edit, x, 140 - h, 42, h; fill=row.color)
    draw_label!(edit, row.name, x + 6, 160; size=13, fill=0x223344)
end
meter_view = DataDrawing("Metrics", (260, 180), face_data, [bars])
model = (scale=1.1, samples=[
    (slot=1, value=72, color=0x2c6fb8, name="CPU"),
    (slot=2, value=48, color=0x2d9c6f, name="RAM"),
    (slot=3, value=90, color=0xd96b27, name="GPU"),
    (slot=4, value=34, color=0x7b4ea3, name="I/O"),
])
data_frame = drawing(meter_view, model)
savepng(joinpath(out_dir, "06_data_layer.png"), data_frame)

# 3. Scheduled CanvasView editor with hit-testing and selective recoloring
canvas = Canvas(; size=(160, 80))
nodes = transaction!(canvas) do edit
    p_left = rounded_rect_path(16, 16, 56, 48, 8)
    p_right = rounded_rect_path(88, 16, 56, 48, 8)
    id_l = with_state(edit; fill=Solid(0.76, 0.80, 0.86)) do s; draw(s, p_left); end
    id_r = with_state(edit; fill=Solid(0.76, 0.80, 0.86)) do s; draw(s, p_right); end
    (; id_l, p_left, id_r, p_right)
end
# Hit-test in geometry space using immediate Context + Path before scheduling a CanvasView ticket
hit_ctx = Context(new_image(160, 80))
hit_l = new_path(); rounded_rect!(hit_l, 16f0, 16f0, 56f0, 48f0, 8f0, 8f0, 8f0, 8f0)
hit_r = new_path(); rounded_rect!(hit_r, 88f0, 16f0, 56f0, 48f0, 8f0, 8f0, 8f0, 8f0)
@assert is_point_in_path(hit_ctx, hit_r, 110, 40) && !is_point_in_path(hit_ctx, hit_l, 110, 40)
view = Views.CanvasView(canvas; rate_limit=60)
try
    work = Views.request_work!(view, 0.0; animate=(edit, t) -> begin
        Vellum.update_node!(edit, nodes.id_r; fill=Solid(0.14, 0.48, 0.82))
    end)
    Views.complete!(view, work)
    ready = Views.take_ready!(view)
    @assert isnothing(Views.next_work_time(view, 0.0)) # idle -> 0 CPU timers!
    savepng(joinpath(out_dir, "06_canvas_view.png"), ready.frame)
finally
    close(view)
end

# 4. Pressure-sensitive strokes, undo/redo & tile revision publishing (VellumBrushes)
layer = Brushes.PaintLayer(120, 60; tile_size=16)
brush = Brushes.RoundBrush(; diameter=12, color=(215, 58, 72))
stroke = Brushes.begin_stroke!(layer, brush, Brushes.PointerSample(14.0, 42.0, 0.0, 1; pressure=0.25))
Brushes.append_samples!(layer, stroke, (
    Brushes.PointerSample(58.0, 22.0, 0.02, 1; pressure=0.75),
    Brushes.PointerSample(104.0, 38.0, 0.05, 1; pressure=1.0),
))
Brushes.commit_stroke!(layer, stroke)
Brushes.undo!(layer); Brushes.redo!(layer)
reg = ImageTiles.RasterRegistry(; namespace=55, source_bytes=2^20, max_assets=1, max_revisions=2, max_leases=8)
try
    src = Brushes.paint_revision(layer; preview=true)
    desc, pin = ImageTiles.publish_revision!(reg, src)
    try
        pframe = drawing(size=(120, 60)) do edit
            rectangle!(edit, 0, 0, 120, 60; fill=Solid(1, 1, 1))
            draw_image!(edit, resource!(edit, :image, desc), (0, 0, 120, 60))
        end
        cpu = CPUBackend.Renderer(; raster_registry=reg)
        try
            savepng(joinpath(out_dir, "06_brush.png"), rasterize(pframe; backend=cpu))
        finally
            close(cpu)
        end
    finally
        close(pin)
    end
finally
    close(reg)
end

println("Lesson 06 complete -> Wasm gallery, DataDrawing, CanvasView, and Brush PNG verified in ", out_dir)
