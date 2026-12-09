"""Exercise the first-party offscreen path through explicit and default backend selection."""
function test_desktop_opengl()
    backend = Vellum.OpenGLBackend.DesktopBackend()
    @test_throws ArgumentError Vellum.OpenGLBackend.DesktopBackend(device=(true,1))
    @test :clip in capabilities(backend).features
    gtk = Vellum.VulkanBackend.DesktopBackend()
    for feature in (:clear,:multiply,:effect_box_blur_v1)
        @test feature in capabilities(backend).features
        @test feature ∉ capabilities(gtk).features
    end
    get(ENV,"VELLUM_TEST_OPENGL","") == "required" || return
    frame = drawing(size=(32,24)) do edit
        rectangle!(edit,0,0,32,24;fill=Solid(0,0,1))
        with_group(edit;opacity=0.5) do child
            clip(child,rectangle_path(2,2,12,8))
            rectangle!(child,0,0,12,12;fill=Solid(1,0,0))
            rectangle!(child,6,0,20,12;fill=Solid(1,0,0))
        end
    end
    withenv("VELLUM_OPENGL_LIBRARY"=>nothing) do
        for scale in (1,2)
            extent = (32scale,24scale)
            reference = rasterize(frame;size=extent)
            gpu = rasterize(frame;target=:opengl,size=extent)
            @test size(gpu) == size(reference)
            @test maximum(abs.(Int.(gpu.data) .- Int.(reference.data))) <= 1
        end
    end
    surface = render(frame;backend)
    try
        stats = Vellum.OpenGLBackend.statistics(surface)
        @test stats.frames == 1 && !isempty(stats.vendor) && !isempty(stats.renderer)
        @test readback(surface)[24,1] == rgbx(0,0,255,255)
        fill!(readback(surface),rgba(0,0,0,0))
        @test readback(surface)[24,1] == rgbx(0,0,255,255)
        emptyframe = snapshot(Canvas(size=(32,24)))
        plan = prepare(backend,emptyframe)
        try
            execute!(backend,surface,plan)
            @test all(iszero,readback(surface).data)
            @test Vellum.OpenGLBackend.statistics(surface).frames == 2
        finally
            close(plan)
        end
    finally
        close(surface)
    end
    @test_throws ArgumentError readback(surface)
    close(surface)
end

"""
    test_desktop_opengl_move_blit()

A rigid opaque window move translates the previously rasterized pixels instead
of re-recording them: the result must equal a fresh full render exactly, with
strips both rasterized (no statics) and blitted (statics disjoint from strips).
"""
function test_desktop_opengl_move_blit()
    get(ENV,"VELLUM_TEST_OPENGL","") == "required" || return
    backend = Vellum.OpenGLBackend.DesktopBackend()
    extent = (120,90)
    canvas = Canvas(size=(120,90))
    moving = Ref{UInt64}()
    transaction!(canvas) do e
        rectangle!(e,0,0,120,90;fill=Solid(0.9,0.9,0.9))
        moving[] = rectangle!(e,20,20,30,24;fill=Solid(0.8,0.1,0.1))
    end
    frames = Tuple{Vellum.Frame,NTuple{4,Float64}}[]
    push!(frames,(snapshot(canvas),(20.0,20.0,30.0,24.0)))
    for dx in (3,6,9)
        transaction!(canvas) do e
            remove_node!(e,moving[])
            moving[] = rectangle!(e,20-dx,20,30,24;fill=Solid(0.8,0.1,0.1))
        end
        push!(frames,(snapshot(canvas),(20.0-dx,20.0,30.0,24.0)))
    end
    tol(a,b) = maximum(abs.(Int.(vec(a.data)) .- Int.(vec(b.data))))
    statics = [(110.0,80.0,8.0,8.0)]
    for use_statics in (false,true)
        surface = Vellum.make_surface(backend,extent)
        try
            (f0,b0) = frames[1]
            plan = prepare(backend,f0)
            hint0 = Vellum.FrameMove((:drag,),b0,use_statics ? statics : Vector{NTuple{4,Float64}}())
            try execute!(backend,surface,plan;move=hint0) finally close(plan) end
            for i in 2:length(frames)
                (f,b) = frames[i]
                hint = Vellum.FrameMove((:drag,),b,use_statics ? statics : Vector{NTuple{4,Float64}}())
                plan = prepare(backend,f)
                try execute!(backend,surface,plan;move=hint) finally close(plan) end
                fresh = Vellum.make_surface(backend,extent)
                try
                    plan = prepare(backend,f)
                    try execute!(backend,fresh,plan) finally close(plan) end
                    @test tol(readback(surface),readback(fresh)) == 0
                finally close(fresh) end
                @test tol(readback(surface),rasterize(f;size=extent)) <= 1
            end
            @test surface.native.move_blits >= length(frames)-1
        finally close(surface) end
    end
end

"""Damage-scoped OpenGL recording must match a full redraw pixel for pixel."""
function test_desktop_opengl_damage()
    get(ENV,"VELLUM_TEST_OPENGL","") == "required" || return
    backend = Vellum.OpenGLBackend.DesktopBackend()
    extent = (96,72)
    canvas = Canvas(size=(96,72))
    transaction!(canvas) do e
        rectangle!(e,0,0,96,72;fill=Solid(0.2,0.2,0.2))
        rectangle!(e,10,10,16,16;fill=Solid(1,0,0))
    end
    first = snapshot(canvas)
    @test Vellum.CPUBackend.frame_damage(first,first,extent,1) === :unchanged
    # Two successive damage frames with disjoint rectangles: the second must not
    # inherit the first's clip, which a leaked clip would blank in the disjoint
    # region. This is the regression a single unchanged-frame repeat hides.
    transaction!(canvas) do e
        rectangle!(e,60,8,16,16;fill=Solid(0,0,1))
    end
    moved = snapshot(canvas)
    transaction!(canvas) do e
        rectangle!(e,6,50,16,16;fill=Solid(0,1,0))
    end
    added = snapshot(canvas)
    @test Vellum.CPUBackend.frame_damage(first,moved,extent,1) isa NTuple{4,Int}
    @test Vellum.CPUBackend.frame_damage(moved,added,extent,1) isa NTuple{4,Int}
    tol(a,b) = maximum(abs.(Int.(a.data) .- Int.(b.data)))
    surface = render(first;backend,size=extent)
    try
        @test tol(readback(surface),rasterize(first;size=extent)) <= 1
        for frame in (moved,added,added)
            plan = prepare(backend,frame)
            try
                execute!(backend,surface,plan)
            finally
                close(plan)
            end
            @test tol(readback(surface),rasterize(frame;size=extent)) <= 1
        end
        full = render(added;backend,size=extent)
        try
            @test tol(readback(surface),readback(full)) <= 1
        finally
            close(full)
        end
    finally
        close(surface)
    end
end

"""Image damage: ImageData resources do not force a full redraw, so an image
frame exercises the clipped ImageRegion path in scoped recording."""
function test_desktop_opengl_damage_images()
    get(ENV,"VELLUM_TEST_OPENGL","") == "required" || return
    backend = Vellum.OpenGLBackend.DesktopBackend()
    extent = (96,72)
    raster = rasterize(drawing(size=(16,16)) do e
        rectangle!(e,0,0,16,16;fill=Solid(1,0,0))
    end;size=(16,16))
    canvas = Canvas(size=(96,72))
    imgref = Ref{Any}()
    transaction!(canvas) do e
        rectangle!(e,0,0,96,72;fill=Solid(0.2,0.2,0.2))
        imgref[] = resource!(e,raster)
        draw_image!(e,imgref[],(10,10,16,16))
    end
    first = snapshot(canvas)
    @test !any(r -> r.payload isa Union{Vellum.RasterReference,Vellum.SurfaceData},first.resources)
    transaction!(canvas) do e
        draw_image!(e,imgref[],(60,50,16,16))
    end
    added = snapshot(canvas)
    @test Vellum.CPUBackend.frame_damage(first,added,extent,1) isa NTuple{4,Int}
    tol(a,b) = maximum(abs.(Int.(a.data) .- Int.(b.data)))
    surface = render(first;backend,size=extent)
    try
        @test tol(readback(surface),rasterize(first;size=extent)) <= 1
        plan = prepare(backend,added)
        try
            execute!(backend,surface,plan)
        finally
            close(plan)
        end
        @test tol(readback(surface),rasterize(added;size=extent)) <= 1
        full = render(added;backend,size=extent)
        try
            @test tol(readback(surface),readback(full)) <= 1
        finally
            close(full)
        end
    finally
        close(surface)
    end
end

"""Check graphics device selection, native rendering and window ownership."""
function test_hosts()
    @testset "Resident desktop images" test_desktop_images()
    if get(ENV,"VELLUM_TEST_VULKAN_QUEUE","") == "required"
        @testset "Owned Vulkan queue" check_queue_vectors()
    end
    @testset "Retained native revisions" begin
        test_retained_backends()
    end
    @testset "Caller-owned GDK window" test_gdk_window()
    @testset "First-party desktop OpenGL" begin
        test_desktop_opengl()
    end
    @testset "Damage-scoped desktop OpenGL" begin
        test_desktop_opengl_damage()
        test_desktop_opengl_damage_images()
        test_desktop_opengl_move_blit()
    end
    @testset "Graphics device selection" begin
        mktempdir() do dir
            sysfs,devdir = joinpath(dir,"sys"),joinpath(dir,"dev")
            mkpath(devdir)
            @test_throws ArgumentError OpenGLBackend.bridge_device(:auto;sysfs,devdir)
            function node(n,vendor,product)
                path = joinpath(sysfs,n,"device")
                mkpath(path)
                write(joinpath(devdir,n),"")
                write(joinpath(path,"vendor"),vendor)
                write(joinpath(path,"device"),product)
            end
            node("renderD128","0x1002","0x1234")
            node("renderD129","0x10de","0x4321")
            node("renderD130","broken","0x5555")
            @test OpenGLBackend.bridge_device(:amd;sysfs,devdir) == (0x1002,0x1234)
            @test OpenGLBackend.bridge_device(:nvidia;sysfs,devdir) == (0x10de,0x4321)
            @test_throws ArgumentError OpenGLBackend.bridge_device(:intel;sysfs,devdir)
            @test_throws ArgumentError OpenGLBackend.bridge_device(:auto;sysfs,devdir)
            for option in (true,(true,1),(0,1),:unknown)
                @test_throws ArgumentError OpenGLBackend.bridge_device(option;sysfs,devdir)
            end
        end
        frame = snapshot(Canvas(size=(4,4)))
        @test_throws ArgumentError rasterize(frame;target=:cpu,device=:auto)
        @test_throws ArgumentError rasterize(frame;target=:webgl2)
        @test_throws ArgumentError rasterize(frame;backend=:none)
        @test_throws ArgumentError rasterize(frame;backend=:none,device=:auto)
        @test_throws ArgumentError OpenGLBackend.default_backend((1,2);linux=false,freebsd=false)
        @test VulkanBackend.default_backend((1,2);linux=false,freebsd=true) isa VulkanBackend.QueueBackend
        @test VulkanBackend.default_backend((1,2);linux=false,freebsd=false,windows=true) isa VulkanBackend.QueueBackend
        @test_throws ArgumentError VulkanBackend.default_backend((1,2);linux=false,freebsd=false,windows=false)
        if Sys.islinux()
            for api in (:opengl,:vulkan)
                var = "VELLUM_$(uppercase(String(api)))_LIBRARY"
                withenv(var=>joinpath(tempdir(),"vellum-missing-bridge.so")) do
                    @test_throws ArgumentError rasterize(frame;target=api,device=(1,2))
                end
            end
        end
    end
    test_glfw_window()
end

"""Check GLFW window lifetime with a native X11 session when requested."""
function test_glfw_window()
    @testset "GLFW window lifetime" begin
        host = Vellum.GLHost
        @test_throws ArgumentError host.open_window(0,1,"test")
        @test_throws ArgumentError host.open_window(1,1,"test";client_api=:unknown)
        @test_throws ArgumentError host.open_window(1,1,"test";platform=:unknown)
        if get(ENV,"VELLUM_TEST_GLFW","") == "true"
            platform = Sys.islinux() ? :x11 : nothing
            win = host.with_window(32,24,"Vellum test";platform,visible=false) do window
                @test host.glfw_version(window) >= (3,3,0)
                @test host.window_size(window) == (32,24)
                @test all(>(0),host.framebuffer_size(window))
                @test all(isfinite,host.cursor_position(window))
                @test host.key_state(window,65) == 0 && host.mouse_button_state(window,0) == 0
                @test host.proc_address(window,"glGetString") != C_NULL
                @test_throws ArgumentError host.proc_address(window,"invalid\0name")
                if platform !== nothing
                    @test host.backend(window) == platform
                end
                host.swap_interval!(window,0)
                host.poll_events(window)
                host.swap_buffers(window)
                @test !host.should_close(window)
                host.request_close!(window)
                @test host.should_close(window)
                window
            end
            @test_throws ArgumentError host.window_size(win)
            host.close!(win)
        end
    end
end

include("fixtures/retained_panel.jl")
include("gdk_window.jl")
include("desktop_images.jl")
include("vulkan_queue.jl")

"""Require actual native renderers and compare retained revision pixels on the same owned surface."""
function test_retained_backends()
    frames = retained_panel()
    @test frames[1].nodes[2] === frames[3].nodes[2]
    @test frames[1].nodes[3].id == frames[2].nodes[3].id
    @test frames[1].nodes[3].revision < frames[2].nodes[3].revision
    @test_throws ArgumentError Vellum.VulkanBackend.DesktopBackend(device=:nvidia)
    for (flag,provider) in (("VULKAN",Vellum.VulkanBackend),("OPENGL",Vellum.OpenGLBackend))
        get(ENV,"VELLUM_TEST_"*flag,"") == "required" || continue
        backend = provider.DesktopBackend()
        surface = make_surface(backend,first(frames).size)
        try
            for (index,frame) in pairs(frames)
                plan = prepare(backend,frame)
                try
                    execute!(backend,surface,plan)
                finally
                    close(plan)
                end
                actual = readback(surface)
                if index == 1
                    @test actual[16,12].r > 200 && actual[16,116].g > 200
                else
                    @test actual[16,12] == (index==2 ? rgbx(0,0,255,255) : rgbx(30,36,56,255))
                end
                @test actual[90,170] == rgbx(30,36,56,255)
                @test count(>(200),[actual[y,x].r for y in 45:79,x in 16:146]) > 250
                stats = provider.statistics(surface)
                @test stats.frames == index
                if flag=="VULKAN"
                    @test stats.renderer == "GskVulkanRenderer"
                    @test stats.reused == (index==1 ? 0 : 2)
                else
                    @test !isempty(stats.renderer) && !isempty(stats.vendor)
                end
            end
            println(flag," retained revisions: ",provider.statistics(surface))
        finally
            close(surface)
        end
        @test_throws ArgumentError readback(surface)
    end
end
