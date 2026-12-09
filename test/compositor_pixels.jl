using Test, Vellum
include("gdk_window.jl")
include("../tools/report_html.jl")

"""
    capture_compositor(display,xid)

Read the compositor's complete test output from its private X server into an owned RGBA image.
"""
capture_compositor(display,xid) = capture_x11(display,xid,0,0,(320,200))

"""
    fullscreen_glfw!(window, logical)

Put the test-owned GLFW window on the compositor's only output.
"""
function fullscreen_glfw!(window,logical)
    glfw(name) = Vellum.GLHost.symbol(window.library,name)
    monitor = ccall(glfw(:glfwGetPrimaryMonitor),Ptr{Cvoid},())
    monitor != C_NULL || error("the compositor did not advertise a monitor")
    width,height = logical
    ccall(glfw(:glfwSetWindowMonitor),Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Cint,Cint,Cint,Cint,Cint),
          window.handle,monitor,0,0,width,height,-1)
end

"""
    glfw_content_scale(window)

Read the per-axis content scale reported by GLFW's active window provider.
"""
function glfw_content_scale(window)
    x,y = Ref{Cfloat}(),Ref{Cfloat}()
    query = Vellum.GLHost.symbol(window.library,:glfwGetWindowContentScale)
    ccall(query,Cvoid,(Ptr{Cvoid},Ref{Cfloat},Ref{Cfloat}),window.handle,x,y)
    return x[],y[]
end

"""
    window_reference(frame)

Render the 2:1 fixture on CPU at its fitted physical size and center it in the output.
"""
function window_reference(frame)
    pixels = rasterize(frame;size=(320,160))
    expected = Image(320,200)
    for y in 0:199, x in 0:319
        expected[y+1,x+1] = 20 <= y < 180 ? pixels[y-19,x+1] : rgbx(0,0,0,255)
    end
    return expected
end

"""Return the largest channel error across the entire captured physical output."""
function window_error(actual,expected)
    size(actual) == size(expected) || throw(DimensionMismatch("compositor capture extent differs from the CPU reference"))
    return maximum(abs(Int(a)-Int(b)) for (a,b) in zip(actual.data,expected.data))
end

"""
    compositor_frames(; width=160)

Return two opaque frames with an asymmetric foreground marker to expose flips and fit errors.
"""
function compositor_frames(;width=160)
    map((Solid(0.8,0.2,0.4),Solid(0.1,0.8,0.6))) do fill
        drawing(size=(width,width÷2)) do e
            rectangle!(e,0,0,width,width÷2;fill)
            rectangle!(e,0,0,45width/160,34width/160;fill=Solid(1,1,0))
        end
    end
end

"""
    window_report(frames, stats; directory, output, logical, scale)

Write the independent compositor captures, CPU references, measured channel errors and device identity.
"""
function window_report(frames,stats;directory="vulkan-windows",output="Weston on a private X server",
                       logical=(320,200),scale=1.0)
    dir = joinpath(pkgdir(Vellum),"reports",directory)
    mkpath(dir)
    open(joinpath(dir,"index.html"),"w") do io
        report_header(io,"Wayland compositor pixels")
        println(io,"<p>",html_escape(stats.renderer)," · Julia ",VERSION," · ",html_escape(profile_revision()),
            " · Vulkan driver ",stats.driver_version," · 320 × 200 output from ",html_escape(output),
            " · ",scale,"× scale · ",join(logical," × ")," logical pixels</p>",
            "<table><tr><th>Frame</th><th>CPU reference</th><th>Wayland output</th><th>Maximum channel error (0–255)</th></tr>")
        for (i,row) in pairs(frames)
            for (source,image) in (("cpu",row.expected),("wayland",row.actual))
                savepng(joinpath(dir,"frame-$i-$source.png"),image)
            end
            println(io,"<tr><th>",i,"</th><td><img alt='CPU frame ",i,"' src='frame-",i,"-cpu.png'></td>",
                "<td><img alt='Wayland compositor frame ",i,"' src='frame-",i,"-wayland.png'></td><td>",row.error,"</td></tr>")
        end
        println(io,"</table><p>Both captures include the black letterbox bars. Cancelling the second frame was checked before its successful resubmission.</p></html>")
    end
    open(joinpath(dir,"measurements.tsv"),"w") do io
        println(io,"frame\tpixels\tmax_channel_error\tgpu_transfer_ns\trenderer\trevision\tdriver_version\tjulia\tlogical_width\tlogical_height\tscale")
        for (i,row) in pairs(frames)
            println(io,join((i,320*200,row.error,something(row.gpu_ns,"unavailable"),stats.renderer,profile_revision(),
                stats.driver_version,VERSION,logical...,scale),'\t'))
        end
    end
end

"""
    check_compositor_pixels(private_display)

Verify the compositor's output after an edit and a cancelled candidate on a real Wayland swapchain.
"""
function check_compositor_pixels(private_display;report_options...)
    with_x11_capture(private_display) do capture,_,_
        check_compositor_capture(capture;report_options...)
    end
end

"""
    with_x11_capture(f, private_display)

Open the test display and supply a capture callback, display connection and root window.
"""
function with_x11_capture(f,private_display)
    display = ccall((:XOpenDisplay,"libX11.so.6"),Ptr{Cvoid},(Cstring,),private_display)
    display != C_NULL || error("the test X display is unavailable")
    try
        xid = ccall((:XDefaultRootWindow,"libX11.so.6"),Culong,(Ptr{Cvoid},),display)
        return f(() -> capture_compositor(display,xid),display,xid)
    finally
        ccall((:XCloseDisplay,"libX11.so.6"),Cint,(Ptr{Cvoid},),display)
    end
end

"""
    check_compositor_capture(capture; scale, report_options...)

Compare the compositor's pixels after a draw, a cancelled submission and a committed replacement.
"""
function check_compositor_capture(capture;scale=1.0,report_options...)
    host,VK = Vellum.GLHost,Vellum.VulkanBackend
    frames = compositor_frames()
    b = VK.QueueBackend()
    extent = (320,200)
    logical = round.(Int,extent./scale)
    fractional = scale != 1.0
    host.with_window(logical...,"Vellum isolated output";platform=:wayland,client_api=:none,libdecor=false,decorated=false) do window
        @test host.backend(window) === :wayland
        fractional && fullscreen_glfw!(window,logical)
        initial = fractional ? snapshot(Canvas(size=first(frames).size)) : first(frames)
        s = VK.window_surface(initial,b,window)
        try
            if fractional
                # The first buffer maps the surface so it receives the output scale.
                @test timedwait(5;pollint=0.02) do
                    host.poll_events(window)
                    present!(s,extent) === :accepted
                end === :ok
                status = timedwait(5;pollint=0.02) do
                    host.poll_events(window)
                    host.window_size(window) == logical && host.framebuffer_size(window) == extent &&
                        glfw_content_scale(window) == (scale,scale)
                end
                @test (status,host.window_size(window),host.framebuffer_size(window),glfw_content_scale(window)) ==
                    (:ok,logical,extent,(scale,scale))
                status === :ok || error("the compositor did not configure the expected Vulkan output")
                wait(submit!(b,s,first(frames));timeout=120)
            end
            captures = NamedTuple[]
            for (i,frame) in pairs(frames)
                if i == 2
                    abandoned = submit!(b,s,frame)
                    cancel!(abandoned)
                    @test present!(s,extent) === :unchanged
                    @test window_error(capture(),first(captures).expected) <= 1
                    wait(submit!(b,s,frame);timeout=120)
                end
                @test timedwait(5;pollint=0.02) do
                    host.poll_events(window)
                    present!(s,extent) === :accepted
                end === :ok
                expected = window_reference(frame)
                actual = capture()
                @test timedwait(5;pollint=0.02) do
                    host.poll_events(window)
                    actual = capture()
                    window_error(actual,expected) <= 1
                end === :ok
                push!(captures,(;expected,actual,error=window_error(actual,expected),VK.window_statistics(s).gpu_ns))
            end
            @test VK.window_statistics(s).accepted == 2+fractional
            stats = VK.statistics(s)
            window_report(captures,stats;logical,scale,report_options...)
            println("Compared both 320 × 200 Wayland compositor outputs with CPU pixels on ",stats.renderer)
        finally
            close(s)
        end
    end
end

"""
    capture_weston()

Read the test-owned headless output through Weston's framebuffer capture protocol.
"""
function capture_weston()
    mktempdir() do dir
        run(Cmd(`weston-screenshooter`;dir))
        return read_image(only(filter(name->endswith(name,".png"),readdir(dir;join=true))))
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    @testset "Wayland compositor pixels" begin
        if ARGS == ["--headless"]
            check_compositor_capture(capture_weston;directory="vulkan-windows-headless",output="headless Vulkan Weston")
        elseif length(ARGS) == 2 && last(ARGS) == "--fractional"
            check_compositor_pixels(first(ARGS);scale=1.25,directory="vulkan-windows-sway",output="Sway on a private X server")
        else
            check_compositor_pixels(only(ARGS))
        end
    end
end
