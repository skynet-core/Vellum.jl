include("compositor_pixels.jl")
include("egl_window.jl")

"""
    egl_capture_report(compositor, captures, state; protocol=:wayland)

Write the compositor and CPU images with observed geometry, driver identity and host draw durations.
"""
function egl_capture_report(compositor,captures,state;protocol=:wayland)
    name = protocol === :wayland ? "Wayland" : "X11"
    dir = joinpath(pkgdir(Vellum),"reports","opengl-windows",compositor)
    mkpath(dir)
    open(joinpath(dir,"index.html"),"w") do io
        report_header(io,"$name OpenGL display pixels")
        println(io,"<p>",html_escape(compositor)," · ",html_escape(state.renderer)," · ",
            html_escape(state.gl_version)," · Julia ",VERSION," · ",html_escape(profile_revision()),
            " · ",state.scale,"× scale · ",join(state.logical," × ")," logical · ",
            join(state.physical," × ")," physical pixels</p>",
            "<table><tr><th>Frame</th><th>CPU reference</th><th>$name output</th>",
            "<th>Maximum channel error (0–255)</th><th>Host draw (ns)</th></tr>")
        for (i,row) in pairs(captures)
            savepng(joinpath(dir,"frame-$i-cpu.png"),row.expected)
            savepng(joinpath(dir,"frame-$i-$protocol.png"),row.actual)
            println(io,"<tr><th>",i,"</th><td><img alt='CPU frame ",i,"' src='frame-",i,"-cpu.png'></td>",
                "<td><img alt='",name," frame ",i,"' src='frame-",i,"-",protocol,".png'></td>",
                "<td>",row.error,"</td><td>",row.host_draw_ns,"</td></tr>")
        end
        println(io,"</table><p>The host measurement includes synchronization and the EGL back-buffer draw.</p></html>")
    end
    open(joinpath(dir,"measurements.tsv"),"w") do io
        println(io,"frame\tlogical_width\tlogical_height\tphysical_width\tphysical_height\tscale\tmax_channel_error\thost_draw_ns\tvendor\trenderer\tgl_version\tjulia\trevision")
        for (i,row) in pairs(captures)
            println(io,join((i,state.logical...,state.physical...,state.scale,row.error,
                row.host_draw_ns,state.vendor,state.renderer,state.gl_version,VERSION,profile_revision()),'\t'))
        end
    end
end

"""
    check_egl_captures(swap, capture, output, logical, scale; protocol=:wayland)

Verify device rejection, publication and cancellation on a borrowed EGL drawable.
Capture the physical output independently and compare it with the fitted CPU frame.
"""
function check_egl_captures(swap,capture,output,logical,scale;protocol=:wayland)
    extent = (320,200)
    backing = (320,160)
    frames = compositor_frames(width=logical[1])
    backend = Renderer.DesktopBackend()
    binding = test_host_state()
    unavailable = Renderer.DesktopBackend(device=(0xffff,0xffff))
    @test_throws "PCI" Renderer.window_surface(first(frames),unavailable;size=backing)
    @test test_host_state() == binding
    surface = Renderer.window_surface(first(frames),backend;size=backing)
    try
        if logical != extent
            @test Renderer.draw_window!(surface,logical) === :transition
        end
        captures = NamedTuple[]
        for (i,frame) in pairs(frames)
            if i == 2
                abandoned = submit!(backend,surface,frame)
                @test Renderer.draw_window!(surface,extent) === :busy
                cancel!(abandoned)
                @test Renderer.draw_window!(surface,extent) === :unchanged
                @test window_error(capture(),first(captures).expected) <= 1
                wait(submit!(backend,surface,frame))
            end
            @test Renderer.draw_window!(surface,extent) === :drawn
            @test test_host_state() == binding
            swap()
            expected = window_reference(frame)
            actual = capture()
            @test timedwait(5;pollint=0.02) do
                actual = capture()
                window_error(actual,expected) <= 1
            end === :ok
            host_draw_ns = Renderer.window_statistics(surface).enqueue_ns
            @test host_draw_ns > 0
            push!(captures,(;expected,actual,error=window_error(actual,expected),host_draw_ns))
        end
        stats = Renderer.statistics(surface)
        version = ccall((:glGetString,GL),Cstring,(Cuint,),0x1f02)
        version != C_NULL || error("the host OpenGL context did not report its version")
        @test Renderer.window_statistics(surface).draws == 2
        egl_capture_report(output,captures,(;stats.vendor,stats.renderer,gl_version=unsafe_string(version),
            logical,physical=extent,scale);protocol)
        println("Compared both 320 × 200 OpenGL captures at ",scale,"× on ",output," with ",stats.renderer)
    finally
        close(surface)
    end
    @test test_host_state() == binding
end

"""
    check_opengl_compositor(capture, compositor, scale)

Verify a Wayland window's negotiated logical size, content scale and physical backing.
"""
function check_opengl_compositor(capture,compositor,scale)
    host = Vellum.GLHost
    extent = (320,200)
    logical = round.(Int,extent./scale)
    provider = host.glfw_host()
    host.with_window(provider,logical...,"Vellum isolated output";platform=:wayland,libdecor=false,decorated=false) do window
        @test host.backend(window) === :wayland
        fullscreen_glfw!(window,logical)
        backing_size() = Base.invokelatest(() -> provider.implementation.egl_backing_size(window))
        status = timedwait(5;pollint=0.02) do
            host.poll_events(window)
            if backing_size() != extent
                host.swap_buffers(window)
            end
            return host.framebuffer_size(window) == extent && host.window_size(window) == logical &&
                   backing_size() == extent && glfw_content_scale(window) == (scale,scale)
        end
        @test (status,host.window_size(window),host.framebuffer_size(window),glfw_content_scale(window)) ==
              (:ok,logical,extent,(scale,scale))
        status === :ok || error("the compositor did not configure the expected output")
        read_output() = (host.poll_events(window); capture())
        check_egl_captures(() -> host.swap_buffers(window),read_output,compositor,logical,scale)
    end
end

"""
    check_fractional_x11(private_display)

Read 120 DPI through GLFW, convert logical content coordinates to X11
window pixels and compare the presented EGL window with a CPU reference.
"""
function check_fractional_x11(private_display)
    H = Vellum.GLHost
    with_x11_capture(private_display) do capture,display,root
        resource = ccall((:XInternAtom,"libX11.so.6"),Culong,(Ptr{Cvoid},Cstring,Cint),display,"RESOURCE_MANAGER",0)
        type = ccall((:XInternAtom,"libX11.so.6"),Culong,(Ptr{Cvoid},Cstring,Cint),display,"STRING",0)
        value = "Xft.dpi:\t120\n"
        ccall((:XChangeProperty,"libX11.so.6"),Cint,
            (Ptr{Cvoid},Culong,Culong,Culong,Cint,Cint,Ptr{UInt8},Cint),
            display,root,resource,type,8,0,value,ncodeunits(value))
        ccall((:XSync,"libX11.so.6"),Cint,(Ptr{Cvoid},Cint),display,0)

        logical = (256,160)
        scale = H.with_window(logical...,"Vellum DPI probe";platform=:x11,client_api=:none,visible=false) do window
            @test H.backend(window) === :x11
            @test H.framebuffer_size(window) == H.window_size(window) == logical
            glfw_content_scale(window)
        end
        @test scale == (1.25,1.25)
        extent = round.(Int,logical.*scale)
        extent == (320,200) || error("the X11 DPI resource did not configure 125% content scaling")
        with_test_egl(:x11,extent) do egl
            function swap()
                ccall((:eglSwapBuffers,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid}),egl.display,egl.draw) != 0 ||
                    error("could not swap the test EGL drawable")
                ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),egl.xdisplay,0)
            end
            check_egl_captures(swap,capture,"x11-125",logical,first(scale);protocol=:x11)
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    if first(ARGS) == "--x11-fractional"
        @testset "X11 fractional OpenGL pixels" check_fractional_x11(ARGS[2])
    elseif ARGS == ["--headless"]
        @testset "Wayland OpenGL compositor pixels" check_opengl_compositor(capture_weston,"weston-headless",1.0)
    else
        display,compositor,scale = ARGS
        @testset "Wayland OpenGL compositor pixels" begin
            with_x11_capture(display) do capture,_,_
                check_opengl_compositor(capture,compositor,parse(Float64,scale))
            end
        end
    end
end
