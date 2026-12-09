# Run on Linux with Xvfb, libXtst, GLFW_jll and Xorg_libX11_jll installed:
# julia --threads=1 --project=@vellum-examples packages/VellumUI/benchmark/native_panel.jl native.csv
using Vellum, VellumUI, GLFW_jll
include(joinpath(@__DIR__,"..","..","..","tools","ci_wsi.jl"))
include(joinpath(@__DIR__,"..","..","..","tools","x11_test_input.jl"))

"""Read one actual X11 window pixel after its server processes pending requests."""
function window_pixel(display,window,x,y)
    image = ccall((:XGetImage,libX11),Ptr{Cvoid},
                  (Ptr{Cvoid},Culong,Cint,Cint,Cuint,Cuint,Culong,Cint),
                  display,window,x,y,1,1,typemax(Culong),2)
    image == C_NULL && error("XGetImage failed")
    try
        return ccall((:XGetPixel,libX11),Culong,(Ptr{Cvoid},Cint,Cint),image,0,0)
    finally
        ccall((:XDestroyImage,libX11),Cint,(Ptr{Cvoid},),image)
    end
end

"""Dispatch one XTEST key edge pair and measure until the selection pixel changes on the X server."""
function sample_input(display,xid,panel,key,x,y,frame_count,expected)
    before = window_pixel(display,xid,x,y)
    oldvalue = value(panel,:view)
    haskey(expected,oldvalue) && expected[oldvalue] != before && error("visible X11 pixel differs from the rendered frame")
    code = ccall((:XKeysymToKeycode,libX11),Cuchar,(Ptr{Cvoid},Culong),display,key)
    iszero(code) && error("X key is unavailable")
    started = time_ns()
    for down in (1,0)
        ccall((:XTestFakeKeyEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,code,down,0) != 0 || error("XTEST key failed")
    end
    ccall((:XFlush,libX11),Cint,(Ptr{Cvoid},),display)
    after = before
    while after == before
        time_ns()-started < 10_000_000_000 || error("timed out waiting for X11 pixels: before=$before after=$after choice=$(value(panel,:view)) focus=$(focused(panel)) frames=$(frame_count[])")
        sleep(0.001)
        after = window_pixel(display,xid,x,y)
    end
    elapsed = (time_ns()-started)/1e6
    newvalue = value(panel,:view)
    haskey(expected,newvalue) && expected[newvalue] == after || error("visible X11 pixel differs from the rendered frame")
    return (ms=elapsed,before,after,frame=frame_count[],value=newvalue)
end

"""Measure real native input to visible pixels and report settled panel counters."""
function benchmark_native(path)
    H = Vellum.GLHost
    wakes = Ref(0)
    views = Page(:views,"Views",Choice(:view,("Plan","Front","Side")),Label(:summary,(:view,),v->string("View ",v)))
    material = Page(:material,"Material",Slider(:red,0:255;value=42),Slider(:green,0:255;value=120),Slider(:blue,0:255;value=200),ColorSwatch(:color,(:red,:green,:blue)))
    panel = mount(views,material;title="Scene inspector",size=(640,360),wake=()->(wakes[]+=1))
    focus!(panel,:view)
    frames = Ref(0)
    window = Ref{Union{Nothing,H.Window}}(nothing)
    samples = NamedTuple[]
    idle = Ref((0,0,0))
    x,y,width,height = bounds(panel,:view)
    point = (round(Int,x+width/6),round(Int,y+height-2))
    expected = Dict{String,Culong}()
    glinfo = Ref{Union{Nothing,Tuple{String,String,String}}}(nothing)
    function capture(w,_,image)
        (image.width,image.height) == (640,360) || error("unexpected physical extent")
        if isnothing(glinfo[])
            getproc = H.symbol(w.library,:glfwGetProcAddress)
            glstring = ccall(getproc,Ptr{Cvoid},(Cstring,),"glGetString")
            glstring == C_NULL && error("glGetString unavailable")
            glinfo[] = Tuple(map((0x1f00,0x1f01,0x1f02)) do tag
                value = ccall(glstring,Ptr{UInt8},(Cuint,),tag)
                value == C_NULL && error("glGetString returned no metadata for $tag")
                unsafe_string(value)
            end)
        end
        i = 4*(point[2]*image.width+point[1])+1
        expected[value(panel,:view)] = (Culong(image.data[i])<<16) | (Culong(image.data[i+1])<<8) | Culong(image.data[i+2])
        frames[] += 1
        window[] = w
    end
    try
        with_test_input() do display
            finished = Ref(false)
            driver = @async begin
                try
                    timedwait(() -> !isnothing(window[]) || finished[],30;pollint=0.01) === :ok || error("no initial frame")
                    finished[] && return
                    w = window[]
                    xid = move_test_pointer(display,w,(0.5,0.5))
                    focus_test_window(display,xid,:x11)
                    ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                    sleep(0.3)
                    move_test_pointer(display,w,((x+width/6)/640,(y+height/2)/360))
                    for down in (1,0)
                        ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,(Ptr{Cvoid},Cuint,Cint,Culong),display,1,down,0)
                    end
                    ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                    timedwait(() -> focused(panel) === :view,5;pollint=0.01) === :ok || error("choice did not receive focus")
                    sleep(0.2)
                    # Alternate the first option's visibly selected underline.
                    for i in 1:4
                        result = sample_input(display,xid,panel,isodd(i) ? 0xff57 : 0xff50,point...,frames,expected)
                        result.value == (isodd(i) ? "Side" : "Plan") || error("unexpected choice value")
                    end
                    sleep(0.2)
                    start = (frames[],wakes[],panel.view.sequence)
                    sleep(1.0)
                    idle[] = (frames[]-start[1],wakes[]-start[2],Int(panel.view.sequence-start[3]))
                    idle[] == (0,0,0) || error("panel did not settle")
                    for i in 1:40
                        result = sample_input(display,xid,panel,isodd(i) ? 0xff57 : 0xff50,point...,frames,expected)
                        result.value == (isodd(i) ? "Side" : "Plan") || error("unexpected choice value")
                        push!(samples,result)
                    end
                finally
                    w = window[]
                    isnothing(w) || w.closed || H.request_close!(w)
                end
            end
            try
                run_window(panel;platform=:x11,target=:cpu,before_swap=capture)
            finally
                finished[] = true
                wait(driver)
            end
        end
        length(samples) == 40 || error("incomplete input sample")
        times = sort!([s.ms for s in samples])
        println("Julia ",VERSION," ",Sys.ARCH," ",Sys.CPU_NAME," threads=",Threads.nthreads()," X11/Xvfb CPU 640x360")
        println("GL vendor/renderer/version=",glinfo[])
        println("input_to_x11_pixel_median_ms=",(times[20]+times[21])/2," p95_ms=",times[38]," samples=",length(times)," idle_frames_wakes_tickets=",idle[])
        open(path,"w") do io
            println(io,"sample,input_to_x11_pixel_ms,before_pixel,after_pixel,present_count,value")
            for (i,s) in pairs(samples)
                println(io,join((i,s.ms,s.before,s.after,s.frame,s.value),','))
            end
        end
    finally
        close(panel)
    end
end

length(ARGS) == 1 || error("expected output CSV path")
Threads.nthreads() == 1 || error("run with --threads=1 for the reported workload")
with_private_x11(;extent=(800,600)) do _,_,environment
    withenv(environment...,"LIBGL_ALWAYS_SOFTWARE"=>"true") do
        benchmark_native(abspath(only(ARGS)))
    end
end
