using Test, Vellum, Libdl

"""
    check_glfw_platform_reset(provider)

Switch between both test-owned display systems and recover after explicitly
requesting initialization on a display disconnected for that call.
"""
function check_glfw_platform_reset(provider)
    H = Vellum.GLHost
    library = Libdl.dlopen(provider.library_path)
    try
        supported(platform) = ccall(H.symbol(library,:glfwPlatformSupported),Cint,(Cint,),platform) != 0
        all(supported,(H.GLFW_PLATFORM_WAYLAND,H.GLFW_PLATFORM_X11)) || return nothing
        H.with_window(provider,32,24,"Explicit Wayland";platform=:wayland,client_api=:none,visible=false) do w
            @test H.backend(w) === :wayland
        end
        withenv("WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing,"XDG_RUNTIME_DIR"=>nothing) do
            H.with_window(provider,32,24,"Automatic X11";client_api=:none,visible=false) do w
                @test H.backend(w) === :x11
            end
        end
        withenv("DISPLAY"=>nothing) do
            @test_throws "glfwInit failed" H.open_window(provider,32,24,"Unavailable X11";
                                                         platform=:x11,client_api=:none,visible=false)
            H.with_window(provider,32,24,"Automatic Wayland";client_api=:none,visible=false) do w
                @test H.backend(w) === :wayland
            end
        end
    finally
        Libdl.dlclose(library)
    end
    return nothing
end

"""
    capture_workshop(f, app, platform)

Compare the first presented pixel buffer to the workshop state's CPU image,
request window closure, and check that the host released the window.
"""
function capture_workshop(f,app,platform)
    H = Vellum.GLHost
    window = Ref{Union{Nothing,H.Window}}(nothing)
    function capture(w,state,image)
        window[] = w
        @test H.backend(w) === platform
        extent = H.framebuffer_size(w)
        @test (image.width,image.height) == extent
        @test image.data == rasterize(app.frames[state];size=extent).data
        actual = similar(image.data)
        ccall(H.proc_address(w,"glReadPixels"),Cvoid,(Cint,Cint,Cint,Cint,Cuint,Cuint,Ptr{UInt8}),
              0,0,extent[1],extent[2],0x1908,0x1401,actual)
        @test ccall(H.proc_address(w,"glGetError"),Cuint,()) == 0
        pitch = 4extent[1]
        worst = maximum(1:extent[2]) do row
            source = ((row-1)*pitch+1):(row*pitch)
            destination = ((extent[2]-row)*pitch+1):((extent[2]-row+1)*pitch)
            maximum(abs(Int(actual[i])-Int(image.data[j])) for (i,j) in zip(destination,source))
        end
        if worst != 0
            @info "GLFW back buffer differs" platform extent worst actual_corner=actual[end-pitch+1:end-pitch+4] expected_corner=image.data[1:4]
        end
        @test worst == 0
        H.request_close!(w)
    end
    f(capture)
    @test window[] !== nothing && window[].closed
end

"""
    check_glfw_frame_recovery(provider, platform)

Reject an incomplete upload framebuffer, verify that drawing still reaches
the window when the callback has bound another draw framebuffer, then
exercise retry after an inspection failure and resize.
"""
function check_glfw_frame_recovery(provider,platform)
    H = Vellum.GLHost
    frame = drawing(size=(32,24)) do edit
        rectangle!(edit,0,0,32,24;fill=Solid(0.1,0.2,0.8))
        rectangle!(edit,2,8,13,8;fill=Solid(0.8,0.1,0.1))
    end
    H.with_frame_window(provider,32,24,"GLFW frame recovery";platform) do window,present
        proc(name) = H.proc_address(window,name)
        texture,fbo = Ref{Cuint}(0),Ref{Cuint}(0)
        try
            ccall(proc("glGenTextures"),Cvoid,(Cint,Ref{Cuint}),1,texture)
            ccall(proc("glGenFramebuffers"),Cvoid,(Cint,Ref{Cuint}),1,fbo)
            blank = (width=0,height=0,data=UInt8[])
            @test_throws "incomplete read framebuffer" Base.invokelatest(provider.implementation.present_image,
                window,blank,texture[],fbo[],H.framebuffer_size(window))
            binding = Ref{Cint}(-1)
            ccall(proc("glGetIntegerv"),Cvoid,(Cuint,Ref{Cint}),0x8caa,binding)
            @test binding[] == 0
            @test ccall(proc("glGetError"),Cuint,()) == 0

            ccall(proc("glBindFramebuffer"),Cvoid,(Cuint,Cuint),0x8ca9,fbo[])
            seen = Ref(false)
            present(frame;before_swap=image -> begin
                ccall(proc("glGetIntegerv"),Cvoid,(Cuint,Ref{Cint}),0x8ca6,binding)
                @test UInt32(binding[]) == fbo[]
                ccall(proc("glGetIntegerv"),Cvoid,(Cuint,Ref{Cint}),0x8caa,binding)
                @test binding[] == 0
                pixels = similar(image.data)
                ccall(proc("glReadPixels"),Cvoid,(Cint,Cint,Cint,Cint,Cuint,Cuint,Ptr{UInt8}),
                      0,0,image.width,image.height,0x1908,0x1401,pixels)
                @test ccall(proc("glGetError"),Cuint,()) == 0
                pitch = 4image.width
                @test all(0:image.height-1) do row
                    actual = @view pixels[1+row*pitch:(row+1)*pitch]
                    expected = @view image.data[1+(image.height-row-1)*pitch:(image.height-row)*pitch]
                    actual == expected
                end
                seen[] = true
            end)
            @test seen[]
        finally
            ccall(proc("glDeleteFramebuffers"),Cvoid,(Cint,Ref{Cuint}),1,fbo)
            ccall(proc("glDeleteTextures"),Cvoid,(Cint,Ref{Cuint}),1,texture)
        end

        first_extent = H.framebuffer_size(window)
        @test_throws "inspection failed" present(frame;before_swap=_ -> error("inspection failed"))
        @test isnothing(present(frame))
        resize = H.symbol(window.library,:glfwSetWindowSize)
        ccall(resize,Cvoid,(Ptr{Cvoid},Cint,Cint),window.handle,48,36)
        @test timedwait(5;pollint=0.02) do
            H.poll_events(window)
            H.window_size(window) == (48,36) && H.framebuffer_size(window) != first_extent
        end === :ok
        seen = Ref(false)
        present(frame;before_swap=image -> begin
            extent = H.framebuffer_size(window)
            @test (image.width,image.height) == extent
            @test image.data == rasterize(frame;size=extent).data
            actual = zeros(UInt8,4)
            ccall(proc("glReadPixels"),Cvoid,(Cint,Cint,Cint,Cint,Cuint,Cuint,Ptr{UInt8}),
                1,1,1,1,0x1908,0x1401,actual)
            pitch = 4image.width
            offset = (image.height-2)*pitch+4
            @test actual == image.data[offset+1:offset+4]
            @test ccall(proc("glGetError"),Cuint,()) == 0
            seen[] = true
        end)
        @test seen[]
    end
end

"""
    test_glfw_provider(platform::Symbol)

Open the reading-light workshop through the compatibility and explicit APIs.
Also exercise a caller-provided library and the borrowed Vulkan window handles.
"""
function test_glfw_provider(platform::Symbol)
    H = Vellum.GLHost
    lesson = Module(gensym(:GLFWWorkshop))
    Core.eval(lesson,:(include(path) = Base.include($lesson,path)))
    mktempdir() do output
        withenv("VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>"webgl2",
                "VELLUM_TUTORIAL_OUTPUT"=>output,"VELLUM_REDUCED_MOTION"=>"0") do
            Base.include(lesson,joinpath(pkgdir(Vellum),"tutorials","touch_controls.jl"))
        end
    end
    app,show_window = Base.invokelatest(() -> (lesson.panel,lesson.Workshop.show_window))
    @test isnothing(Base.get_extension(Vellum,:VellumGLFWExt))
    capture_workshop(app,platform) do capture
        H.run_interactive(app;platform,before_swap=capture)
    end
    provider = H.glfw_host()
    @test provider.implementation === Base.get_extension(Vellum,:VellumGLFWExt)
    capture_workshop(app,platform) do capture
        Base.invokelatest(show_window,app,platform;before_swap=capture)
    end

    @test !H.SYSTEM_HOST_LOADED[]
    explicit = H.glfw_host(;library=provider.library_path)
    @test explicit.implementation === H.SystemGLFW
    @test H.glfw_host(;library=provider.library_path).implementation === explicit.implementation
    H.with_window(explicit,32,24,"Borrow GLFW window";platform,client_api=:none,
                  visible=false,libdecor=platform !== :wayland) do w
        @test H.window_size(w) == (32,24)
        native = H.vulkan_window(w)
        @test native === VulkanBackend.glfw_native_window(w)
        @test native isa (platform === :x11 ? VulkanBackend.X11Window : VulkanBackend.WaylandWindow)
    end
    withenv("VELLUM_GLFW_LIBRARY"=>provider.library_path) do
        @test H.glfw_host().implementation === explicit.implementation
    end
    check_glfw_frame_recovery(provider,platform)
    platform === :wayland && !isempty(get(ENV,"DISPLAY","")) && check_glfw_platform_reset(provider)
end

if abspath(PROGRAM_FILE) == @__FILE__
    platform = Symbol(only(ARGS))
    @testset "GLFW provider and workshop on $platform" test_glfw_provider(platform)
end
