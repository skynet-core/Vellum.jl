using Test, Vellum, Base64

const fontfile = joinpath(@__DIR__, "fixtures", "LiberationSans-Regular.ttf")
include("retained_shapes.jl")
include("cpu_incremental.jl")
include("images.jl")
include("codec_failures.jl")
include("scenes.jl")
include("text.jl")
include("captured_text_cache.jl")
include("storage.jl")
include("browser.jl")
include("data_drawing.jl")
include("rendering.jl")
include("context_recordings.jl")
include("surfaces.jl")
include("fixtures/drawing_contract.jl")
include("queue_kernel.jl")
include("tiles.jl")
include("regressions.jl")
include("hosts.jl")
include("cpu_backend.jl")
include("graphics.jl")
include("pdf_documents.jl")
Sys.islinux() && include("native_bridge.jl")
include("native_interop.jl")
(Sys.islinux() || Sys.isfreebsd()) && include("glx_unit.jl")
(Sys.islinux() || Sys.isfreebsd()) && include("glfw_unit.jl")
Sys.islinux() && include("wayland.jl")
Sys.islinux() && include("wayland_unit.jl")

function _trace_section(name::AbstractString, f)
    if get(ENV, "VELLUM_TEST_TRACE", "") == "1"
        t0 = time()
        println(stderr, "[runtests] start ", name)
        flush(stderr)
        try
            return f()
        finally
            println(stderr, "[runtests] done  ", name, " (", round(time() - t0; digits=2), "s)")
            flush(stderr)
        end
    end
    return f()
end

function run_suite()
    @testset "Vellum" begin
        _trace_section("test_images", test_images)
        _trace_section("test_codec_failures", test_codec_failures)
        _trace_section("test_scenes", test_scenes)
        _trace_section("test_text", test_text)
        _trace_section("test_storage", test_storage)
        _trace_section("test_opencv", test_opencv)
        _trace_section("test_browser", test_browser)
        _trace_section("test_data_drawing", () -> @testset "Data-driven drawing" test_data_drawing())
        _trace_section("Vulkan Julia draw kernel", () -> @testset "Vulkan Julia draw kernel" begin
            QueueKernelTests.compare(drawing_contract_frame())
            QueueKernelTests.compare(queue_paints_frame())
            QueueKernelTests.compare(queue_filtered_frame())
            QueueKernelTests.compare(queue_deep_frame(8))
            QueueKernelTests.test_rectangle_packing_allocations()
            QueueKernelTests.test_edge_rows()
            @test_throws ArgumentError QueueKernelTests.render_kernel(queue_deep_frame(9),(12,12))
            @test_throws ArgumentError Vellum.OpenGLBackend.pack_frame(queue_deep_frame(3),(12,12))
            test_queue_window_geometry()
            test_queue_atlas()
        end)
        _trace_section("test_rendering", test_rendering)
        _trace_section("test_cpu_backend", test_cpu_backend)
        _trace_section("test_drawing_contract", test_drawing_contract)
        _trace_section("test_surfaces", test_surfaces)
        _trace_section("Owner-thread render request scheduling", () -> @testset "Owner-thread render request scheduling" test_owner_request_scheduler())
        _trace_section("test_tiles", test_tiles)
        _trace_section("test_regressions", test_regressions)
        _trace_section("test_hinting", test_hinting)
        _trace_section("test_hosts", test_hosts)
        Sys.islinux() && _trace_section("NativeBridgeTests", NativeBridgeTests.run)
        _trace_section("NativeInteropTests", NativeInteropTests.run)
        (Sys.islinux() || Sys.isfreebsd()) && _trace_section("test_glx_unit", test_glx_unit)
        (Sys.islinux() || Sys.isfreebsd()) && _trace_section("test_glfw_unit", test_glfw_unit)
        _trace_section("test_graphics", test_graphics)
        _trace_section("test_context_recordings", test_context_recordings)
        _trace_section("test_pdf_documents", test_pdf_documents)
        Sys.islinux() && _trace_section("WaylandUnitTests", WaylandUnitTests.run)
        Sys.islinux() && _trace_section("test_wayland", test_wayland)
    end
end

"""Measure real driver workloads on one display protocol in an isolated test process."""
function run_driver_coverage(protocol)
    @testset "Vellum $protocol driver coverage" begin
        if protocol == "x11"
            test_desktop_images()
            test_retained_backends()
            test_desktop_opengl()
            check_gl_filters(Vellum.OpenGLBackend.DesktopBackend())
            test_glfw_window()
        elseif protocol == "wayland"
            test_wayland()
        else
            throw(ArgumentError("unsupported driver coverage protocol $protocol"))
        end
        test_gdk_window()
    end
end

if !isempty(ARGS) && first(ARGS) == "--coverage-integration"
    length(ARGS) == 2 || throw(ArgumentError("expected a driver coverage protocol"))
    protocol = last(ARGS)
    if protocol in ("egl-surfaceless","egl-x11")
        include("egl_window.jl")
        run_egl_window_tests(protocol == "egl-x11" ? :x11 : :surfaceless)
    else
        run_driver_coverage(protocol)
    end
else
    run_suite()
end
if length(ARGS) == 2 && first(ARGS) == "--profile"
    include(joinpath(@__DIR__, "..", "tools", "profile", "cpu.jl"))
    cpu_profile(run_suite, abspath(last(ARGS));warmups=1)
end
