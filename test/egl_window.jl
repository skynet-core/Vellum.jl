using Test, Vellum
using Xorg_libX11_jll: libX11

const EGL = "libEGL.so.1"
const GL = "libGL.so.1"
const Renderer = Vellum.OpenGLBackend

"""Select a desktop GL configuration with a pbuffer and, on X11, the default window visual."""
function test_egl_config(display,xdisplay)
    x11 = xdisplay != C_NULL
    attributes = Cint[0x3033,x11 ? 5 : 1,0x3040,8,0x3024,8,0x3023,8,0x3022,8,0x3038]
    count = Ref{Cint}()
    @assert ccall((:eglChooseConfig,EGL),Cuint,(Ptr{Cvoid},Ptr{Cint},Ptr{Cvoid},Cint,Ref{Cint}),
                  display,attributes,C_NULL,0,count) != 0 && count[] > 0
    configs = Vector{Ptr{Cvoid}}(undef,count[])
    @assert ccall((:eglChooseConfig,EGL),Cuint,(Ptr{Cvoid},Ptr{Cint},Ptr{Ptr{Cvoid}},Cint,Ref{Cint}),
                  display,attributes,configs,length(configs),count) != 0
    x11 || return first(configs)
    screen = ccall((:XDefaultScreen,libX11),Cint,(Ptr{Cvoid},),xdisplay)
    visual = ccall((:XDefaultVisual,libX11),Ptr{Cvoid},(Ptr{Cvoid},Cint),xdisplay,screen)
    visual_id = ccall((:XVisualIDFromVisual,libX11),Culong,(Ptr{Cvoid},),visual)
    for config in configs
        value = Ref{Cint}()
        @assert ccall((:eglGetConfigAttrib,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),
                      display,config,0x302e,value) != 0
        value[] == visual_id && return config
    end
    error("no EGL configuration for the default X11 visual")
end

"""Allocate an EGL pbuffer with an explicit physical extent for the host fixture."""
function test_egl_pbuffer(display,config,extent)
    return ccall((:eglCreatePbufferSurface,EGL),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cint}),
                 display,config,Cint[0x3057,extent[1],0x3056,extent[2],0x3038])
end

"""Make the host desktop context current with independent draw and read surfaces."""
function bind_test_egl(host;read=host.read)
    @assert ccall((:eglMakeCurrent,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),
                  host.display,host.draw,read,host.context) != 0
end

"""Run the fixture with a Mesa surfaceless pbuffer or an actual X11 EGL window."""
function with_test_egl(f,platform,extent)
    xdisplay = C_NULL
    window = Culong(0)
    display = draw = read = context = C_NULL
    try
        if platform === :x11
            xdisplay = ccall((:XOpenDisplay,libX11),Ptr{Cvoid},(Cstring,),C_NULL)
            @assert xdisplay != C_NULL
            root = ccall((:XDefaultRootWindow,libX11),Culong,(Ptr{Cvoid},),xdisplay)
            window = ccall((:XCreateSimpleWindow,libX11),Culong,
                (Ptr{Cvoid},Culong,Cint,Cint,Cuint,Cuint,Cuint,Culong,Culong),
                xdisplay,root,0,0,extent[1],extent[2],0,0,0)
            @assert window != 0
            ccall((:XMapWindow,libX11),Cint,(Ptr{Cvoid},Culong),xdisplay,window)
            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),xdisplay,0)
        end
        platform_id = platform === :x11 ? 0x31d5 : 0x31dd
        display = ccall((:eglGetPlatformDisplay,EGL),Ptr{Cvoid},(Cuint,Ptr{Cvoid},Ptr{Cvoid}),platform_id,xdisplay,C_NULL)
        @assert display != C_NULL
        @assert ccall((:eglInitialize,EGL),Cuint,(Ptr{Cvoid},Ptr{Cint},Ptr{Cint}),display,C_NULL,C_NULL) != 0
        @assert ccall((:eglBindAPI,EGL),Cuint,(Cuint,),0x30a2) != 0
        config = test_egl_config(display,xdisplay)
        draw = if platform === :x11
            ccall((:eglCreateWindowSurface,EGL),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Culong,Ptr{Cint}),
                  display,config,window,C_NULL)
        else
            test_egl_pbuffer(display,config,extent)
        end
        read = test_egl_pbuffer(display,config,(4,4))
        context = ccall((:eglCreateContext,EGL),Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cint}),
                        display,config,C_NULL,Cint[0x3098,3,0x30fb,3,0x30fd,1,0x3038])
        @assert draw != C_NULL && read != C_NULL && context != C_NULL
        host = (;display,draw,read,context,xdisplay,window)
        bind_test_egl(host)
        return f(host)
    finally
        if display != C_NULL
            ccall((:eglMakeCurrent,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),display,C_NULL,C_NULL,C_NULL)
            context == C_NULL || ccall((:eglDestroyContext,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid}),display,context)
            for surface in (read,draw)
                surface == C_NULL || ccall((:eglDestroySurface,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid}),display,surface)
            end
            ccall((:eglTerminate,EGL),Cuint,(Ptr{Cvoid},),display)
        end
        window == 0 || ccall((:XDestroyWindow,libX11),Cint,(Ptr{Cvoid},Culong),xdisplay,window)
        xdisplay == C_NULL || ccall((:XCloseDisplay,libX11),Cint,(Ptr{Cvoid},),xdisplay)
    end
end

"""Read a host GL integer or viewport without perturbing any of its bindings."""
function test_gl_values(key,count=1)
    values = zeros(Cint,count)
    ccall((:glGetIntegerv,GL),Cvoid,(Cuint,Ptr{Cint}),key,values)
    return Tuple(values)
end

"""Capture the host's EGL bindings and representative OpenGL state."""
function test_host_state()
    return (ccall((:eglGetCurrentDisplay,EGL),Ptr{Cvoid},()),
            ccall((:eglGetCurrentContext,EGL),Ptr{Cvoid},()),
            ccall((:eglGetCurrentSurface,EGL),Ptr{Cvoid},(Cint,),0x3059),
            ccall((:eglGetCurrentSurface,EGL),Ptr{Cvoid},(Cint,),0x305a),
            test_gl_values(0x0ba2,4),test_gl_values(0x0c10,4),test_gl_values(0x84e0),
            test_gl_values(0x8069),test_gl_values(0x8ca6),test_gl_values(0x8caa),
            ccall((:glIsEnabled,GL),UInt8,(Cuint,),0x0c11))
end

"""Read actual EGL framebuffer colors from the caller's context, restoring its read binding afterward."""
function test_window_pixels(host,extent)
    pixels = zeros(UInt8,4,extent...)
    bind_test_egl(host;read=host.draw)
    try
        ccall((:glReadPixels,GL),Cvoid,(Cint,Cint,Cint,Cint,Cuint,Cuint,Ptr{UInt8}),
              0,0,extent[1],extent[2],0x1908,0x1401,pixels)
        @test ccall((:glGetError,GL),Cuint,()) == 0
    finally
        bind_test_egl(host)
    end
    return pixels
end

"""Use two solid bands so a flipped image, skewed fit or missing black bars fails the pixel check."""
function test_egl_frame(first,second)
    return drawing(;size=(16,8)) do edit
        rectangle!(edit,0,0,16,4;fill=first)
        rectangle!(edit,0,4,16,4;fill=second)
    end
end

"""Exercise a first-party EGL target through current bindings, presentation, resize and teardown."""
function test_egl_window(host,extent)
    texture = Ref{Cuint}(0)
    framebuffer = Ref{Cuint}(0)
    ccall((:glGenTextures,GL),Cvoid,(Cint,Ref{Cuint}),1,texture)
    ccall((:glGenFramebuffers,GL),Cvoid,(Cint,Ref{Cuint}),1,framebuffer)
    ccall((:glActiveTexture,GL),Cvoid,(Cuint,),0x84c3)
    ccall((:glBindTexture,GL),Cvoid,(Cuint,Cuint),0x0de1,texture[])
    ccall((:glBindFramebuffer,GL),Cvoid,(Cuint,Cuint),0x8ca9,framebuffer[])
    ccall((:glViewport,GL),Cvoid,(Cint,Cint,Cint,Cint),1,2,7,9)
    ccall((:glScissor,GL),Cvoid,(Cint,Cint,Cint,Cint),2,1,3,5)
    ccall((:glEnable,GL),Cvoid,(Cuint,),0x0c11)
    state = test_host_state()
    backend = Renderer.DesktopBackend()
    frame = test_egl_frame(Solid(1,0,0),Solid(0,0,1))
    @test_throws ArgumentError Renderer.window_surface(frame,Renderer.DesktopBackend(device=(0xffff,0xffff)))
    @test test_host_state() == state
    if host.window != 0
        glx = render(frame;backend)
        try
            @test readback(glx)[1,1] == rgbx(255,0,0,255)
            @test test_host_state() == state
        finally
            close(glx)
        end
        @test test_host_state() == state
    end
    surface = Renderer.window_surface(frame,backend)
    private = surface.native.context
    try
        @test private != host.context
        @test test_host_state() == state
        @test readback(surface)[1,1] == rgbx(255,0,0,255)
        @test test_host_state() == state
        @test Renderer.draw_window!(surface,(0,extent[2])) === :suspended
        @test Renderer.draw_window!(surface,(extent[1]+1,extent[2])) === :transition
        @test Renderer.window_statistics(surface).draws == 0
        ccall((:glEnable,GL),Cvoid,(Cuint,),0xdead) # Leave a host GL error pending while Vellum presents.
        @test Renderer.draw_window!(surface,extent) === :drawn
        @test ccall((:glGetError,GL),Cuint,()) == 0x0500
        @test test_host_state() == state
        pixels = test_window_pixels(host,extent)
        @test pixels[1:3,16,2] == [0,0,0]
        @test pixels[1:3,16,7] == [0,0,255]
        @test pixels[1:3,16,18] == [255,0,0]
        @test pixels[1:3,16,23] == [0,0,0]
        drawn = Renderer.window_statistics(surface)
        @test drawn.draws == 1 && drawn.revision == frame.revision
        @test (drawn.width,drawn.height) == extent && drawn.transfer_bytes == 4*32*16
        @test drawn.enqueue_ns > 0 && !drawn.fence_tracked
        @test Renderer.draw_window!(surface,extent) === :unchanged
        @test Renderer.window_statistics(surface) == drawn

        bind_test_egl(host;read=host.draw)
        wrong = test_host_state()
        try
            @test_throws ArgumentError Renderer.draw_window!(surface,extent)
            @test_throws ArgumentError close(surface)
            @test test_host_state() == wrong
        finally
            bind_test_egl(host)
        end

        @test Threads.nthreads() >= 2
        foreign = Vector{Any}(undef,Threads.nthreads())
        Threads.@threads :static for worker in eachindex(foreign)
            foreign[worker] = if Threads.threadid() == surface.native.owner
                nothing
            else
                try
                    Renderer.draw_window!(surface,extent)
                catch err
                    err
                end
            end
        end
        @test all(err -> err === nothing || err isa ArgumentError && occursin("another thread",err.msg),foreign)
        @test any(err -> err isa ArgumentError,foreign)

        replacement = test_egl_frame(Solid(0,1,0),Solid(1,1,0))
        @test replacement.revision == frame.revision
        plan = prepare(backend,replacement)
        try
            candidate = submit!(backend,surface,plan)
            @test Renderer.draw_window!(surface,extent) === :busy
            cancel!(candidate)
            @test Renderer.draw_window!(surface,extent) === :unchanged
            execute!(backend,surface,plan)
        finally
            close(plan)
        end
        @test test_host_state() == state
        @test Renderer.draw_window!(surface,extent) === :drawn
        @test test_window_pixels(host,extent)[1:3,16,18] == [0,255,0]

        before_failure = Renderer.window_statistics(surface)
        checked_extent = host.window != 0 ? (40,22) : extent
        if host.window != 0
            @test Renderer.draw_window!(surface,checked_extent) === :transition
            ccall((:XResizeWindow,libX11),Cint,(Ptr{Cvoid},Culong,Cuint,Cuint),
                  host.xdisplay,host.window,checked_extent[1],checked_extent[2])
            ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),host.xdisplay,0)
            @test ccall((:eglSwapBuffers,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid}),host.display,host.draw) != 0
        end
        # Abort after wrapping the native framebuffer, before publishing a draw.
        entered = Ref(false)
        failed_draw = function (target,framebuffer,rect)
            entered[] = framebuffer != C_NULL
            error("injected EGL presentation failure")
        end
        @test_throws ErrorException Renderer.glx_call(:draw_egl_window!,surface.native,checked_extent,true;
                                                      present=failed_draw)
        @test entered[]
        @test Renderer.window_statistics(surface) == before_failure
        @test test_host_state() == state
        @test Renderer.draw_window!(surface,checked_extent) === :drawn
        @test test_window_pixels(host,checked_extent)[1:3,16,18] == [0,255,0]
        @test ccall((:eglSwapBuffers,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid}),host.display,host.draw) != 0
    finally
        close(surface)
        close(surface)
    end
    @test test_host_state() == state
    config = Ref{Cint}()
    @test ccall((:eglQueryContext,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),
                host.display,private,0x3028,config) == 0
    @test ccall((:eglGetError,EGL),Cint,()) == 0x3006 # EGL_BAD_CONTEXT
    @test ccall((:eglQueryContext,EGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),
                host.display,host.context,0x3028,config) != 0
    ccall((:glDeleteFramebuffers,GL),Cvoid,(Cint,Ref{Cuint}),1,framebuffer)
    ccall((:glDeleteTextures,GL),Cvoid,(Cint,Ref{Cuint}),1,texture)
end

"""
    run_egl_window_tests(platform::Symbol)

Open the selected surfaceless or X11 host and test rendering, presentation,
context restoration and teardown using the platform EGL driver.
"""
function run_egl_window_tests(platform::Symbol)
    @testset "Borrowed first-party EGL drawable" begin
        @assert platform in (:x11,:surfaceless)
        extent = (32,24)
        with_test_egl(platform,extent) do host
            test_egl_window(host,extent)
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    run_egl_window_tests(isempty(ARGS) ? :surfaceless : Symbol(only(ARGS)))
end
