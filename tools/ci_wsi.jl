using Random

"""
    with_display_process(f,cmd,log,ready)

Run a test-owned display process until its socket is ready, execute the test and
reap the display on success, failure or interruption. Surface its log on failure.
"""
function with_display_process(f,cmd,log,ready;output=devnull)
    open(log,"w") do err
        process = run(pipeline(cmd;stdout=output,stderr=err);wait=false)
        try
            status = timedwait(() -> !process_running(process) || ready(),30;pollint=0.05)
            status === :ok && process_running(process) || error("display did not start")
            return f()
        catch
            flush(err)
            println(stderr,read(log,String))
            rethrow()
        finally
            process_running(process) && kill(process)
            timedwait(() -> !process_running(process),5) === :ok || kill(process,Base.SIGKILL)
            wait(process)
        end
    end
end

"""
    with_private_x11(f; extent=(320,200))

Run display tests against a private X server using a fresh MIT cookie.
"""
function with_private_x11(f;extent=(320,200))
    mktempdir() do dir
        auth = joinpath(dir,"authority")
        open(auth,"w";lock=false) do io
            # Xauthority FamilyWild matches the fresh display number announced by Xvfb.
            write(io,hton(typemax(UInt16)))
            for field in (UInt8[],UInt8[],codeunits("MIT-MAGIC-COOKIE-1"),rand(RandomDevice(),UInt8,16))
                write(io,hton(UInt16(length(field))),field)
            end
        end
        chmod(auth,0o600)
        number = joinpath(dir,"display")
        open(number,"w") do out
            screen = join((extent...,24),"x")
            xvfb = `Xvfb -displayfd 1 -noreset -nolisten tcp -auth $auth -screen 0 $screen`
            with_display_process(xvfb,joinpath(dir,"xvfb.log"),() -> occursin('\n',read(number,String));output=out) do
                display = ":"*string(parse(Int,strip(read(number,String))))
                private = ("DISPLAY"=>display,"XAUTHORITY"=>auth,"XDG_RUNTIME_DIR"=>dir,
                           "WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing)
                return f(dir,display,private)
            end
        end
    end
end

"""
    with_nested_weston(f, dir, private; extent=(320,200), input=false, shell="kiosk-shell.so")

Run Weston on the test X server and supply the private Wayland socket. Use
the desktop shell for freely resizable toplevels and the kiosk shell for
whole-output capture. Enable the virtual output's pointer with `input=true`.
"""
function with_nested_weston(f,dir,private;extent=(320,200),input=false,shell="kiosk-shell.so")
    socket = "wayland-vellum"
    width,height = extent
    input_flags = input ? String[] : ["--no-input"]
    weston = addenv(`weston --backend=x11-backend.so --use-pixman --shell=$shell --width=$width --height=$height $input_flags --idle-time=0 --no-config --socket=$socket`,
        private...)
    return with_display_process(weston,joinpath(dir,"weston.log"),() -> ispath(joinpath(dir,socket))) do
        f(socket)
    end
end

"""
    with_nested_sway(f, dir, private)

Run a private Sway X11 output at 320 × 200 with 125% scale and supply its socket.
"""
function with_nested_sway(f,dir,private)
    config = joinpath(dir,"sway.conf")
    write(config,"output * mode --custom 320x200\noutput * scale 1.25\nxwayland disable\ndefault_border none\n")
    sway = addenv(`sway --config $config`,private...,"SWAYSOCK"=>nothing,
        "WLR_BACKENDS"=>"x11","WLR_RENDERER"=>"pixman","WLR_X11_OUTPUTS"=>"1")
    sockets() = filter(name->occursin(r"^wayland-[0-9]+$",name),readdir(dir))
    return with_display_process(sway,joinpath(dir,"sway.log"),() -> !isempty(sockets())) do
        f(only(sockets()))
    end
end

"""
    virtual_window_tests(cmd, root)

Check Vulkan window lifecycle on X11 and Wayland, then compare Weston's kiosk
output with CPU pixels.
"""
function virtual_window_tests(cmd,root)
    function lifecycle(child,host)
        child = addenv(child,"GDK_BACKEND"=>host,"VELLUM_TEST_VULKAN_WINDOW"=>"required",
                       "VELLUM_VULKAN_LIBRARY"=>nothing)
        run(`$child $(joinpath(root,"test","gdk_window.jl"))`)
        run(`$child $(joinpath(root,"test","vulkan_window.jl")) $host`)
    end
    with_private_x11(;extent=(640,480)) do dir,_,private
        lifecycle(addenv(cmd,private...),"x11")
        with_nested_weston(dir,private;extent=(640,480),shell="desktop-shell.so") do socket
            lifecycle(addenv(cmd,private...,"WAYLAND_DISPLAY"=>socket),"wayland")
        end
    end
    with_private_x11() do dir,display,private
        with_nested_weston(dir,private) do socket
            child = addenv(cmd,private...,"WAYLAND_DISPLAY"=>socket,"VELLUM_VULKAN_LIBRARY"=>nothing)
            run(`$child $(joinpath(root,"test","compositor_pixels.jl")) $display`)
        end
    end
end

"""
    with_headless_weston(f)

Run a private GPU-backed Weston output and supply its display environment.
"""
function with_headless_weston(f)
    mktempdir() do dir
        socket = "wayland-vellum-headless"
        private = ("DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing,
                   "XDG_RUNTIME_DIR"=>dir)
        compositor = addenv(`weston --backend=headless --renderer=vulkan --shell=kiosk --width=320 --height=200 --idle-time=0 --no-config --debug --socket=$socket`,
            private...)
        with_display_process(compositor,joinpath(dir,"weston.log"),() -> ispath(joinpath(dir,socket))) do
            f((private...,"WAYLAND_DISPLAY"=>socket))
        end
    end
end

"""
    headless_vulkan_window_test(cmd, root)

Compare the private headless Vulkan compositor's output using Weston's capture client.
"""
function headless_vulkan_window_test(cmd,root)
    with_headless_weston() do private
        child = addenv(cmd,private...,"VELLUM_VULKAN_LIBRARY"=>nothing)
        run(`$child $(joinpath(root,"test","compositor_pixels.jl")) --headless`)
    end
end

"""
    fractional_vulkan_window_test(cmd, root)

Compare the full Vulkan output on a private Sway compositor at 125% scale.
"""
function fractional_vulkan_window_test(cmd,root)
    fixture = joinpath(root,"test","compositor_pixels.jl")
    with_private_x11() do dir,display,private
        with_nested_sway(dir,private) do socket
            child = addenv(cmd,private...,"WAYLAND_DISPLAY"=>socket,"VELLUM_VULKAN_LIBRARY"=>nothing)
            run(`$child $fixture $display --fractional`)
        end
    end
end

"""
    virtual_shared_memory_test(cmd, root)

Compare displayed pixels for two shared-memory commits on a private Weston output.
"""
function virtual_shared_memory_test(cmd,root)
    fixture = joinpath(root,"test","wayland_compositor.jl")
    with_private_x11() do dir,display,private
        with_nested_weston(dir,private) do socket
            child = addenv(cmd,private...,"WAYLAND_DISPLAY"=>socket)
            run(`$child $fixture $display`)
        end
    end
end

"""
    virtual_opengl_window_tests(cmd, root, mode="")

Compare borrowed OpenGL display pixels with the CPU reference. Exercise the
selected Wayland compositor or the fractional X11 content scale.
"""
function virtual_opengl_window_tests(cmd,root,mode="")
    fixture = joinpath(root,"test","opengl_compositor.jl")
    if mode == "--headless"
        return with_headless_weston() do private
            child = addenv(cmd,private...)
            run(`$child $fixture --headless`)
        end
    end
    compositor = mode == "--fractional" ? with_nested_sway : with_nested_weston
    label,scale = mode == "--fractional" ? ("sway-125",1.25) : ("weston",1.0)
    with_private_x11() do dir,display,private
        if mode == "--x11-fractional"
            child = addenv(cmd,private...)
            run(`$child $fixture --x11-fractional $display`)
        else
            compositor(dir,private) do socket
                child = addenv(cmd,private...,"WAYLAND_DISPLAY"=>socket)
                run(`$child $fixture $display $label $scale`)
            end
        end
    end
end
