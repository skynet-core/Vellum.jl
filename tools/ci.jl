include("consumer.jl")

"""
    freebsd_wasmtime()

Configure Wasmtime for FreeBSD ARM. Reuse an explicitly supplied C library
and CLI, or build the pinned release in a temporary checkout.
"""
function freebsd_wasmtime()
    library = get(ENV,"LIBWASMTIME_LOCATION","")
    cli = get(ENV,"VELLUM_WASMTIME_CLI","")
    if !isempty(library) || !isempty(cli)
        isfile(library) && isfile(cli) ||
            throw(ArgumentError("set LIBWASMTIME_LOCATION and VELLUM_WASMTIME_CLI to existing files"))
        ENV["LIBWASMTIME_LOCATION"] = abspath(library)
        ENV["VELLUM_WASMTIME_CLI"] = abspath(cli)
        return nothing
    end
    commit = "823d1b8f251494a06288194d0df746191f535ff7"
    dir = mktempdir()
    run(`git -C $dir init -q`)
    run(`git -C $dir fetch --depth=1 https://github.com/bytecodealliance/wasmtime.git $commit`)
    run(`git -C $dir checkout -q --detach FETCH_HEAD`)
    run(`git -C $dir submodule update --init --recursive --depth=1`)
    target = joinpath(dir,"target")
    cd(dir) do
        withenv("CARGO_TARGET_DIR"=>target) do
            run(`cargo build --release --locked --no-default-features -p wasmtime-c-api --features wat,cranelift,gc,gc-drc`)
            run(`cargo build --release --locked --no-default-features -p wasmtime-cli --features wast,cranelift,gc,gc-drc`)
        end
    end
    library = joinpath(target,"release","libwasmtime.so")
    cli = joinpath(target,"release","wasmtime")
    isfile(library) || error("Wasmtime C API build produced no shared library at $library")
    isfile(cli) || error("Wasmtime CLI build produced no executable at $cli")
    ENV["LIBWASMTIME_LOCATION"] = library
    ENV["VELLUM_WASMTIME_CLI"] = cli
    return nothing
end

"""Build, precompile and run the package tests on the OS and processor named by the CI matrix."""
function build_test(kernel,arch)
    @info "Build and test" julia=VERSION kernel=Sys.KERNEL arch=Sys.ARCH
    (string(Sys.KERNEL),string(Sys.ARCH))==(kernel,arch) || error("Julia is running on the wrong matrix target")
    Sys.isfreebsd() && Sys.ARCH === :aarch64 && freebsd_wasmtime()
    Pkg.instantiate()
    Pkg.build()
    Pkg.precompile(;strict=true)
    Pkg.test()
    headless_test()
end

"""
    headless_test()

Install the core and its artifacts in a fresh consumer project, then launch
the offline CPU rasterization, PNG and WebAssembly export checks.
"""
function headless_test()
    with_consumer() do cmd,root
        Pkg.instantiate(;update_registry=false,allow_autoprecomp=false)
        test = joinpath(root,"test","headless.jl")
        run(`$(headless_command(cmd)) $test`)
    end
end

"""
    opencv_test()

Exercise the default and explicit OpenCV provider APIs in a fresh consumer.
Use the host's OpenCV 4 ports installation on FreeBSD aarch64.
"""
function opencv_test()
    with_consumer() do cmd,root
        if !(Sys.isfreebsd() && Sys.ARCH === :aarch64)
            Pkg.add("OpenCV_jll")
        end
        test = joinpath(root,"test","storage.jl")
        entrypoint = "using Test, Vellum; include(only(ARGS)); test_opencv()"
        run(`$(headless_command(cmd)) -e $entrypoint $test`)
    end
end

"""
    opencv_bridge_test(path)

Check a caller-supplied OpenCV bridge in a fresh offline consumer. Preserve
the explicit path for the legacy default API and leave package selection
unchanged for the separate packaged-provider check.
"""
function opencv_bridge_test(path)
    bridge_path = realpath(path)
    with_consumer() do cmd,root
        test = joinpath(root,"test","opencv_bridge.jl")
        consumer = addenv(headless_command(cmd),"VELLUM_INTEROP_LIBRARY"=>bridge_path)
        run(`$consumer $test $bridge_path`)
    end
end

"""
    brushes_test()

Exercise the packaged paint example and the compatibility API in a fresh
offline consumer with the optional VellumBrushes package installed.
"""
function brushes_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumBrushes")
        Pkg.develop(path=package)
        test = joinpath(package,"test","runtests.jl")
        run(`$(headless_command(cmd)) $test`)
    end
end

"""
    image_previews_test()

Compare the legacy and packaged image preview APIs in a fresh offline
consumer, including work submitted before the package loads.
"""
function image_previews_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumImagePreviews")
        Pkg.develop(path=package)
        test = joinpath(package,"test","runtests.jl")
        run(`$(headless_command(cmd)) $test`)
    end
end

"""
    paragraphs_test()

Exercise shaped and unshaped bounded text through both APIs in an offline
consumer with HarfBuzz. Check that portable text leaves the engine unloaded.
"""
function paragraphs_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumParagraphs")
        Pkg.develop(path=package)
        Pkg.add("HarfBuzz_jll")
        test = joinpath(package,"test","runtests.jl")
        run(`$(headless_command(cmd)) $test`)
    end
end

"""
    gallery_test()

Compare standalone, named-scene and interactive browser exports in a fresh
offline consumer with the optional gallery package installed.
"""
function gallery_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumGallery")
        Pkg.develop(path=package)
        run(`$(headless_command(cmd)) $(joinpath(package,"test","runtests.jl"))`)
    end
end

"""
    asset_sync_test(flags)

Verify asset transfer and scene revision replay in a fresh offline consumer.
Pass `--loopback` to use a TCP connection bound to localhost.
"""
function asset_sync_test(flags)
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumAssetSync")
        Pkg.develop(path=package)
        test = joinpath(package,"test","runtests.jl")
        run(`$(headless_command(cmd)) $test $flags`)
    end
end

"""
    canvas_views_test()

Run a retained editor consumer through both view schedulers in a fresh
offline project, including completion of a pre-migration ticket.
"""
function canvas_views_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumCanvasViews")
        Pkg.develop(path=package)
        run(`$(headless_command(cmd)) $(joinpath(package,"test","runtests.jl"))`)
    end
end

"""
    mesh_io_test()

Check the core-only installation, standalone interchange, scene insertion and
retained editor in fresh consumers. Set `VELLUM_TEST_VULKAN=required` for queue
parity and `VELLUM_TEST_MESH_WINDOW=required` for native X11/Wayland input.
"""
function mesh_io_test()
    meshio = joinpath(dirname(@__DIR__),"packages","VellumMeshIO")
    with_consumer(;root=meshio) do cmd,package
        test = joinpath(package,"test","runtests.jl")
        stream_tests = """
            using Pkg
            @assert all(p -> p.name ∉ ("Vellum","VellumScene3D","VellumUI","GLFW_jll","VulkanCore","Shaderc_jll"), values(Pkg.dependencies()))
            include(only(ARGS))
            """
        run(`$(headless_command(cmd)) -e $stream_tests $test`)
    end
    with_consumer() do cmd,root
        offline = headless_command(cmd)
        core = """
            using Pkg, Vellum
            @assert all(p -> p.name ∉ ("VellumMeshIO","VellumScene3D"), values(Pkg.dependencies()))
            @assert isnothing(Vellum.Scene3D.ENGINE[])
            """
        run(`$offline -e $core`)
        scene = joinpath(root,"packages","VellumScene3D")
        Pkg.develop([Pkg.PackageSpec(path=meshio),Pkg.PackageSpec(path=scene)])
        if get(ENV,"VELLUM_TEST_VULKAN","") == "required"
            Pkg.add(["VulkanCore","Shaderc_jll"])
        end
        run(`$offline --threads=2 $(joinpath(meshio,"test","scene.jl"))`)
        Pkg.develop([Pkg.PackageSpec(path=joinpath(root,"packages",p)) for p in ("VellumCanvasViews","VellumUI")])
        run(`$offline $(joinpath(meshio,"test","editor.jl"))`)
        Pkg.add(["EzXML","ZipArchives"])
        run(`$offline $(joinpath(meshio,"test","3mf.jl"))`)
        run(`$offline $(joinpath(meshio,"test","editor_3mf.jl"))`)
        if get(ENV,"VELLUM_TEST_MESH_WINDOW","") == "required"
            Pkg.add(["GLFW_jll","Xorg_libX11_jll"])
            run(`$offline --threads=1 $(joinpath(meshio,"test","editor_window.jl"))`)
        end
    end
end

"""
    scene_test()

Run the orbiting surface workshop with Vellum and text shaping installed,
then install the optional scene package and compare exported frames and Wasm.
"""
function scene_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumScene3D")
        workshop = joinpath(package,"test","workshop.jl")
        Pkg.add(Pkg.PackageSpec(name="HarfBuzz_jll",version="100.15001"))
        offline = headless_command(cmd)
        mktempdir() do output
            legacy = mkpath(joinpath(output,"legacy"))
            extracted = mkpath(joinpath(output,"extracted"))
            run(`$offline $workshop $legacy legacy`)
            Pkg.develop(path=package)
            run(`$offline $(joinpath(package,"test","runtests.jl"))`)
            run(`$offline $workshop $extracted extracted`)
            files = readdir(legacy)
            files == readdir(extracted) && all(file -> read(joinpath(legacy,file)) == read(joinpath(extracted,file)),files) ||
                error("the compatibility and packaged scene workshops produced different files")
            println("Compared $(length(files)) byte-identical workshop files across the two scene APIs.")
        end
    end
end

"""
    scene_vulkan_test()

Install the optional scene package and Vulkan dependencies in a fresh
consumer. Compare native scene planes and the workshop mesh against CPU.
"""
function scene_vulkan_test()
    with_consumer() do cmd,root
        package = joinpath(root,"packages","VellumScene3D")
        Pkg.develop(path=package)
        Pkg.add(["VulkanCore","Shaderc_jll","HarfBuzz_jll"])
        # The extension-startup assertion requires a fresh process, and the
        # ownership check must run with at least two Julia threads.
        run(`$(headless_command(cmd)) --threads=2 --depwarn=error $(joinpath(package,"test","owned_effect_dispatch.jl"))`)
        run(`$(headless_command(cmd)) $(joinpath(package,"test","vulkan.jl"))`)
    end
end

"""Install the browser test dependencies in a fresh project and run the offline pixel check."""
function browser_test(flags)
    with_consumer() do cmd,root
        local_packages = ["VellumGallery"]
        if any(in(flags), ("--retained-ui","--desktop-ui","--tutorial-proof"))
            append!(local_packages,["VellumCanvasViews","VellumUI"])
        end
        Pkg.develop([Pkg.PackageSpec(path=joinpath(root,"packages",name)) for name in local_packages])
        Pkg.add([Pkg.PackageSpec(name="HTTP",version="1"),
                 Pkg.PackageSpec(name="HarfBuzz_jll",version="100.15001"),
                 Pkg.PackageSpec(name="JSON",version="0.21.4")])
        if "--tutorial-proof" in flags
            Pkg.add(["Skia","Xorg_libX11_jll","VulkanCore","Shaderc_jll"])
        end
        firefox = "--firefox" in flags
        entry = firefox ? "firefox.jl" : "check.jl"
        args = filter(!=("--firefox"),flags)
        run(`$cmd $(joinpath(root,"tools","browser",entry)) $args`)
    end
end

"""Install the native providers and verify a caller-owned GPU window on both Linux display systems."""
function desktop_test()
    Sys.islinux() || error("the desktop acceptance run requires Linux, X11 and Wayland")
    with_consumer() do cmd,root
        Pkg.add(["HarfBuzz_jll","Skia","Xorg_libX11_jll"])
        for host in ("x11","wayland")
            for suite in ("gdk_window.jl","desktop_images.jl")
                file = joinpath(root,"test",suite)
                run(addenv(`$cmd $file`,"GDK_BACKEND"=>host,"VELLUM_TEST_OPENGL"=>"required",
                           "VELLUM_TEST_VULKAN"=>"required","VELLUM_OPENGL_LIBRARY"=>nothing,"VELLUM_VULKAN_LIBRARY"=>nothing))
            end
        end
    end
end

"""Exercise caller-owned EGL bindings and pixels in a fresh desktop OpenGL consumer."""
function egl_window_test(platform=:surfaceless)
    (Sys.islinux() || Sys.isfreebsd()) && platform in (:surfaceless,:x11) ||
        error("expected a Linux or FreeBSD surfaceless or X11 EGL platform")
    with_consumer() do cmd,root
        Pkg.add(["Skia","Xorg_libX11_jll"])
        cmd = addenv(cmd,"VELLUM_OPENGL_LIBRARY"=>nothing,"VELLUM_VULKAN_LIBRARY"=>nothing)
        file = joinpath(root,"test","egl_window.jl")
        run(addenv(`$cmd --threads=2 $file`,"DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing))
        platform === :x11 && run(`$cmd --threads=2 $file x11`)
    end
end

"""Exercise the first-party GLX and Vulkan queue providers in one fresh X11 consumer project."""
function native_provider_test()
    (Sys.islinux() || Sys.isfreebsd()) || error("native provider qualification requires an X11 display")
    with_consumer() do cmd,root
        Pkg.add(["Skia","Xorg_libX11_jll","VulkanCore","Shaderc_jll","HarfBuzz_jll"])
        cmd = addenv(cmd,"VELLUM_OPENGL_LIBRARY"=>nothing,"VELLUM_VULKAN_LIBRARY"=>nothing,
                     "VELLUM_TEST_VULKAN"=>nothing)
        glx = joinpath(root,"test","desktop_images.jl")
        vulkan = joinpath(root,"test","vulkan_queue.jl")
        run(addenv(`$cmd --threads=2,1 $glx`,"VELLUM_TEST_OPENGL"=>"required","VELLUM_TEST_VULKAN_QUEUE"=>nothing))
        run(addenv(`$cmd $vulkan`,"VELLUM_TEST_OPENGL"=>nothing,
                   "DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing))
    end
end

"""Run the owned Vulkan queue tests in a fresh consumer project without window-system access."""
function vulkan_queue_test()
    with_consumer() do cmd,root
        Pkg.add(["VulkanCore","Shaderc_jll","HarfBuzz_jll"])
        file = joinpath(root,"test","vulkan_queue.jl")
        run(addenv(`$cmd $file`,"DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing,
                   "VELLUM_VULKAN_LIBRARY"=>nothing,"VELLUM_TEST_OPENGL"=>nothing,"VELLUM_TEST_VULKAN"=>nothing))
    end
end

"""
    vulkan_window_test(host)

Install the raw Vulkan provider in a fresh project and exercise GLFW windows
on Linux or FreeBSD with legacy bridge overrides unset. On Linux, also test GDK windows.
"""
function vulkan_window_test(host)
    (Sys.islinux() || Sys.isfreebsd()) && host in ("x11","wayland") ||
        error("expected x11 or wayland on Linux or FreeBSD")
    with_consumer() do cmd,root
        Pkg.add(["VulkanCore","Shaderc_jll","GLFW_jll","Wayland_jll"])
        window = addenv(cmd,"GDK_BACKEND"=>host,"VELLUM_VULKAN_LIBRARY"=>nothing,"VELLUM_OPENGL_LIBRARY"=>nothing,
                        "VELLUM_TEST_VULKAN_WINDOW"=>"required","VELLUM_TEST_VULKAN"=>nothing,"VELLUM_TEST_OPENGL"=>nothing)
        Sys.islinux() && run(`$window $(joinpath(root,"test","gdk_window.jl"))`)
        run(`$window $(joinpath(root,"test","vulkan_window.jl")) $host`)
    end
end

"""
    glfw_test(platform)

Install GLFW in a fresh workshop project and verify native presentation
through the default and explicit provider paths on the selected display.
"""
function glfw_test(platform)
    Sys.islinux() && platform in ("x11","wayland") || error("expected x11 or wayland on Linux")
    with_consumer() do cmd,root
        Pkg.add("GLFW_jll")
        window = addenv(cmd,"VELLUM_GLFW_LIBRARY"=>nothing,"JULIA_PKG_OFFLINE"=>"true")
        run(`$window $(joinpath(root,"test","glfw_provider.jl")) $platform`)
    end
end

if ARGS == ["--virtual-wayland-shm"]
    Sys.islinux() || error("the Wayland shared-memory presenter requires Linux")
    include("ci_wsi.jl")
    with_consumer() do cmd,root
        Pkg.add(["GLFW_jll","Wayland_jll"])
        virtual_shared_memory_test(cmd,root)
    end
elseif ARGS in (["--virtual-vulkan-windows"],["--virtual-vulkan-windows","--headless"],
           ["--virtual-vulkan-windows","--fractional"])
    include("ci_wsi.jl")
    with_consumer() do cmd,root
        Pkg.add(["VulkanCore","Shaderc_jll","GLFW_jll","Wayland_jll"])
        mode = get(ARGS,2,"")
        if mode == "--fractional"
            fractional_vulkan_window_test(cmd,root)
        elseif mode == "--headless"
            headless_vulkan_window_test(cmd,root)
        else
            virtual_window_tests(cmd,root)
        end
    end
elseif ARGS in (["--virtual-opengl-windows"],["--virtual-opengl-windows","--fractional"],
                ["--virtual-opengl-windows","--headless"],["--virtual-opengl-windows","--x11-fractional"])
    include("ci_wsi.jl")
    with_consumer() do cmd,root
        Pkg.add(["GLFW_jll","Skia","Xorg_libX11_jll"])
        virtual_opengl_window_tests(cmd,root,get(ARGS,2,""))
    end
elseif length(ARGS)==2 && first(ARGS)=="--vulkan-window"
    vulkan_window_test(last(ARGS))
elseif ARGS == ["--vulkan-queue"]
    vulkan_queue_test()
elseif ARGS == ["--vulkan-unit"]
    vulkan_unit_test(dirname(@__DIR__))
elseif ARGS == ["--gsk-unit"]
    gsk_unit_test(dirname(@__DIR__))
elseif ARGS == ["--native-providers"]
    native_provider_test()
elseif !isempty(ARGS) && first(ARGS) == "--egl-window"
    egl_window_test(Symbol.(ARGS[2:end])...)
elseif ARGS == ["--headless"]
    headless_test()
elseif ARGS == ["--opencv"]
    opencv_test()
elseif length(ARGS)==2 && first(ARGS)=="--opencv-bridge"
    opencv_bridge_test(last(ARGS))
elseif ARGS == ["--brushes"]
    brushes_test()
elseif ARGS == ["--image-previews"]
    image_previews_test()
elseif ARGS == ["--paragraphs"]
    paragraphs_test()
elseif ARGS == ["--gallery"]
    gallery_test()
elseif !isempty(ARGS) && first(ARGS)=="--asset-sync"
    asset_sync_test(ARGS[2:end])
elseif ARGS == ["--canvas-views"]
    canvas_views_test()
elseif ARGS in (["--ui"],["--ui","--vulkan"],["--ui","--vulkan","--x11"],
                ["--ui","--vulkan","--wayland"],["--ui","--vulkan","--test"],["--ui","--window"],
                ["--ui","--window","--x11"],["--ui","--window","--wayland"],
                ["--ui","--window","--smoke"],["--ui","--benchmark"])
    with_consumer() do cmd,root
        ui = joinpath(root,"packages","VellumUI")
        Pkg.develop([Pkg.PackageSpec(path=path) for path in
                     (joinpath(root,"packages","VellumCanvasViews"),ui)])
        if last(ARGS) == "--benchmark"
            directory = mkpath(joinpath(root,"reports","ui-performance"))
            samples = joinpath(directory,"panel.csv")
            benchmark = joinpath(ui,"benchmark","panel.jl")
            run(pipeline(`$(headless_command(cmd)) --threads=1 $benchmark --profile $samples`;
                         stdout=joinpath(directory,"profile.txt")))
        elseif length(ARGS) >= 2 && (ARGS[2] == "--window" ||
                                    (ARGS[2] == "--vulkan" && last(ARGS) != "--test"))
            smoke = ARGS == ["--ui","--window","--smoke"]
            smoke && !Sys.islinux() && error("the private Xvfb and Weston UI test requires Linux")
            target = ARGS[2] == "--vulkan" ? "vulkan_queue" : get(ENV,"VELLUM_UI_RENDERER","cpu")
            if smoke
                Pkg.add(["GLFW_jll","Xorg_libX11_jll"])
            elseif !(Sys.islinux() || Sys.isfreebsd()) || target == "opengl"
                Pkg.add("GLFW_jll")
            end
            if target == "vulkan_queue"
                Pkg.add(["VulkanCore","Shaderc_jll"])
            elseif target == "opengl"
                Pkg.add(["Skia","Xorg_libX11_jll"])
            end
            if smoke
                run(`$(headless_command(cmd)) --threads=1 $(joinpath(root,"tools","check_ui_window.jl"))`)
            else
                platform = length(ARGS) == 3 ? ARGS[3][3:end] : "wayland"
                run(`$cmd --threads=1 $(joinpath(root,"tools","ui_window.jl")) $platform $target`)
            end
        else
            run(`$(headless_command(cmd)) $(joinpath(ui,"test","runtests.jl"))`)
            if ARGS == ["--ui","--vulkan","--test"]
                Pkg.add(["VulkanCore","Shaderc_jll"])
                run(`$(headless_command(cmd)) $(joinpath(ui,"test","vulkan.jl"))`)
            end
        end
    end
elseif ARGS == ["--mesh-io"]
    mesh_io_test()
elseif ARGS == ["--scene3d"]
    scene_test()
elseif ARGS == ["--scene3d-vulkan"]
    scene_vulkan_test()
elseif ARGS == ["--workshop-idle"]
    Sys.islinux() || error("the private Xvfb and Weston workshop test requires Linux")
    with_consumer() do cmd,root
        Pkg.add(["GLFW_jll","Xorg_libX11_jll"])
        test = joinpath(root,"tools","check_idle_windows.jl")
        run(`$(headless_command(cmd)) --threads=1 $test`)
        run(`$(headless_command(cmd)) --threads=1,1 $test --worker-wake`)
    end
elseif length(ARGS)==2 && first(ARGS)=="--glfw"
    glfw_test(last(ARGS))
elseif !isempty(ARGS) && first(ARGS) == "--browser"
    browser_test(ARGS[2:end])
elseif ARGS == ["--desktop"]
    desktop_test()
else
    build_test(ARGS...)
end
