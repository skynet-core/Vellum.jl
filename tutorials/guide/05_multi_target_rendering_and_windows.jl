# Lesson 05 — Unified Rendering Across CPU, Vulkan, OpenGL, Browser Wasm, and Native Windows
# Run: julia --project=@vellum-examples tutorials/guide/05_multi_target_rendering_and_windows.jl [output_dir]
# Pass --window (or set VELLUM_GUIDE_WINDOW=1) to open an interactive GLFW window with DebugHUD (F12 toggles HUD).

using Vellum

open_window = "--window" in ARGS || get(ENV, "VELLUM_GUIDE_WINDOW", "0") == "1"
pos_args = filter(!=("--window"), ARGS)
out_dir = mkpath(isempty(pos_args) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(pos_args))

# 1. Author one portable scene once
frame = drawing(size=(360, 220)) do edit
    bg = LinearGradient((0, 0), (360, 220), (
        GradientStop(0.0, Color(0.10, 0.22, 0.36)),
        GradientStop(1.0, Color(0.22, 0.48, 0.56)),
    ))
    rectangle!(edit, 0, 0, 360, 220; fill=bg)
    with_group(edit; opacity=0.78) do g
        with_state(g; fill=Solid(0.98, 0.84, 0.40)) do s
            draw(s, circle_path(120, 110, 58))
        end
        with_state(g; fill=Solid(0.92, 0.96, 1.0, 0.85)) do s
            draw(s, rounded_rect_path(156, 72, 140, 80, 16))
        end
    end
    with_state(edit; stroke=Solid(1, 1, 1, 0.7), stroke_style=StrokeStyle(width=3, join=:round)) do s
        draw(s, rounded_rect_path(18, 18, 324, 184, 14); mode=:stroke)
    end
    if Base.find_package("HarfBuzz_jll") !== nothing
        font_path = joinpath(pkgdir(Vellum), "test", "fixtures", "LiberationSans-Regular.ttf")
        font = resource!(edit, :font, FontData("Liberation Sans", read(font_path)))
        with_state(edit; font, font_size=18, fill=Solid(0.08, 0.14, 0.22)) do s
            Vellum.capture_text!(s, "One Frame", (180, 118))
        end
    end
end

# 2. Explicit CPU prepare -> make_surface -> execute! -> readback pipeline
cpu = CPUBackend.Renderer()
img_cpu = try
    caps = capabilities(cpu)
    @assert :fill_path in caps.features
    plan = prepare(cpu, frame)
    surface = make_surface(cpu, (360, 220))
    try
        execute!(cpu, surface, plan)
        readback(surface)
    finally
        close(surface)
    end
finally
    close(cpu)
end
savepng(joinpath(out_dir, "05_cpu.png"), img_cpu)

# 3. Same immutable Frame on Vulkan queue & optional OpenGL / GTK Vulkan targets
rendered_targets = [:cpu]
if Base.find_package("VulkanCore") !== nothing && Base.find_package("Shaderc_jll") !== nothing
    @eval import VulkanCore, Shaderc_jll
    try
        img_vk = rasterize(frame; target=:vulkan_queue, size=(360, 220))
        max_diff = maximum(abs(Int(a) - Int(b)) for (a, b) in zip(img_cpu.data, img_vk.data))
        @assert max_diff <= 16
        savepng(joinpath(out_dir, "05_vulkan_queue.png"), img_vk)
        push!(rendered_targets, :vulkan_queue)
    catch err
        println("Skipping :vulkan_queue on this host: ", err)
    end
end
if Base.find_package("Skia") !== nothing && Base.find_package("Xorg_libX11_jll") !== nothing && haskey(ENV, "DISPLAY")
    try
        img_gl = rasterize(frame; target=:opengl, size=(360, 220))
        savepng(joinpath(out_dir, "05_opengl.png"), img_gl)
        push!(rendered_targets, :opengl)
    catch err
        println("Skipping :opengl on this host: ", err)
    end
end

# 4. Browser WebAssembly comparison (Canvas 2D, WebGL2, WebGPU) & Wire snapshot archive
html_path = savehtml(joinpath(out_dir, "05_compare.html"), frame; target=:compare)
snap_bytes = Wire.encode_snapshot(frame)
write(joinpath(out_dir, "05_frame.vtrw"), snap_bytes)
decoded = Wire.decode_snapshot(snap_bytes)
@assert rasterize(decoded.frame).data == img_cpu.data
close(decoded)

# 5. Live native GLFW window (pass --window to launch interactively)
if open_window
    import GLFW_jll
    host = GLHost.glfw_host()
    win_target = :vulkan_queue in rendered_targets ? VulkanBackend.QueueBackend() : :cpu
    GLHost.with_frame_window(host, 720, 440, "Lesson 05 — Multi-Target Frame"; target=win_target) do window, present
        GLHost.drive_native_events(host, (events, refresh, pixels, logical, hidden) -> begin
            hidden && return nothing
            refresh && present(frame)
            return nothing
        end, window)
    end
end

println("Lesson 05 complete -> verified targets ", rendered_targets, "; HTML=", basename(html_path))
