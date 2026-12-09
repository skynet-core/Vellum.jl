using Test, Vellum, GLFW_jll
include("ci_wsi.jl")
include("x11_test_input.jl")

"""Deliver a real expose on the private X display or remap the same Wayland surface."""
function expose_test_window(display, window, platform)
    host = Vellum.GLHost
    if platform === :x11
        xid = ccall(host.symbol(window.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),window.handle)
        ccall((:XClearArea,libX11),Cint,(Ptr{Cvoid},Culong,Cint,Cint,Cuint,Cuint,Cint),
              display,xid,0,0,0,0,1)
        ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
    else
        ccall(host.symbol(window.library,:glfwHideWindow),Cvoid,(Ptr{Cvoid},),window.handle)
        ccall(host.symbol(window.library,:glfwShowWindow),Cvoid,(Ptr{Cvoid},),window.handle)
    end
end

"""Measure an idle host and send pointer edges, refresh and a timer close to its window."""
function check_idle_window(platform, seconds; worker_wake=false)
    host = Vellum.GLHost
    frames = map((Solid(1,0,0),Solid(0,0,1),Solid(0,1,0))) do fill
        drawing(size=(80,48)) do edit
            rectangle!(edit,0,0,80,48;fill)
        end
    end
    controls = [(kind=:switch, label="Power", rect=(8,6,64,34), steps=1)]
    delay_ms = 400
    app = InteractiveDrawing("Idle workshop",collect(frames),controls,
                             reshape([2,3,1],3,1),reshape([1,2,2],3,1);
                             timers=[(0,0),(delay_ms,1),(0,0)])
    provider = host.glfw_host()
    host.with_frame_window(provider,80,48,app.title;platform,target=:cpu) do window,present
        with_test_input() do display
            polls = Ref(0)
            states = Int[]
            presented_at = UInt64[]
            extents = Tuple{Int,Int}[]
            pixels = NTuple{4,UInt8}[]
            closed_at = Ref(0.0)
            owner = Threads.threadid()
            view = worker_wake ? Vellum.CanvasView(Vellum.Canvas(size=(80,48));
                wake=() -> host.wake!(window)) : nothing
            work = worker_wake ? Vellum.request_work!(view,0) : nothing
            delivered = Ref{Union{Nothing,Vellum.ViewWork}}(nothing)
            function record_poll()
                Threads.threadid() == owner || error("GLFW dispatched events off the owner thread")
                polls[] += 1
                if worker_wake && delivered[] === nothing
                    delivered[] = Vellum.take_ready!(view)
                end
            end
            function capture(w,state,img)
                push!(states,state)
                push!(presented_at,time_ns())
                push!(extents,host.framebuffer_size(w))
                push!(pixels,Tuple(img.data[1:4]))
            end
            # An @async task stays on this window's owner thread. Running the
            # input driver in the test task also counts its assertions on Julia 1.10.
            loop = @async provider.implementation.drive_interactive_window(window,present,app;
                before_swap=capture,on_poll=record_poll)
            try
                timedwait(() -> !isempty(states) || istaskdone(loop),30) === :ok ||
                    error("The workshop did not present its first frame")
                istaskdone(loop) && fetch(loop)
                destination = move_test_pointer(display,window,(0.4,0.4))
                focus_test_window(display,destination,platform)
                ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                sleep(0.4) # Let the compositor deliver creation and focus events.
                start_polls,start_frames = polls[],length(states)
                started = time_ns()
                sleep(seconds)
                @info "Settled GLFW workshop" platform seconds=(time_ns()-started)/1e9 polls=polls[]-start_polls frames=length(states)-start_frames
                @test polls[] == start_polls
                @test length(states) == start_frames

                if worker_wake
                    @test work isa Vellum.ViewWork
                    worker = Threads.@spawn :default begin
                        (accepted=Vellum.complete!(view,work),thread=Threads.threadid())
                    end
                    result = fetch(worker)
                    @test result.thread != owner
                    @test result.accepted
                    @test timedwait(() -> delivered[] === work,3) === :ok
                    @test isnothing(Vellum.take_ready!(view))
                else
                    host.wake!(window)
                end
                @test timedwait(() -> polls[]>start_polls,3) === :ok
                count = polls[]
                move_test_pointer(display,window,(0.6,0.5))
                @test timedwait(() -> polls[]>count,3) === :ok
                @test length(states) == start_frames

                # Both button edges arrive before the owner samples the next state.
                clicked_at = time_ns()
                for down in (1,0)
                    ccall((:XTestFakeButtonEvent,"libXtst.so.6"),Cint,
                          (Ptr{Cvoid},Cuint,Cint,Culong),display,1,down,0)
                end
                ccall((:XSync,libX11),Cint,(Ptr{Cvoid},Cint),display,0)
                @test timedwait(() -> 2 in states,3) === :ok
                # The blue frame arms one real deadline. It becomes green
                # without another input event while the Julia driver waits.
                @test timedwait(() -> 3 in states,3) === :ok
                completed = findfirst(==(3),states)
                if !isnothing(completed)
                    elapsed_ms = (presented_at[completed]-clicked_at)/1e6
                    @info "GLFW workshop timer" platform delay_ms elapsed_ms
                    @test elapsed_ms >= delay_ms
                end
                count = length(states)
                expose_test_window(display,window,platform)
                @test timedwait(() -> length(states)>count,3) === :ok
                @test first(extents) == last(extents)
                @test first(pixels) == (0xff,0x00,0x00,0xff)
                @test (0x00,0x00,0xff,0xff) in pixels
                @test last(pixels) == (0x00,0xff,0x00,0xff)
            finally
                # This Julia task resumes from a timer while the window task sleeps on -t1.
                sleep(0.05)
                @test Threads.threadid() == owner
                closed_at[] = time()
                host.request_close!(window)
                wait(loop)
                worker_wake && close(view)
            end
            @test closed_at[] > 0 && time()-closed_at[] < 2
            @test host.should_close(window)
        end
    end
end

seconds = parse(Float64,get(ENV,"VELLUM_IDLE_SECONDS","3"))
isfinite(seconds) && seconds > 0 || error("VELLUM_IDLE_SECONDS must be positive and finite")
worker_wake = ARGS == ["--worker-wake"]
isempty(ARGS) || worker_wake || error("supported option: --worker-wake")
if worker_wake
    Threads.threadpool() == :interactive || error("use --threads=1,1 for the worker wake check")
else
    Threads.nthreads() == 1 && Threads.nthreads(:interactive) == 0 ||
        error("use --threads=1 to exercise same-thread Julia timers")
end
with_private_x11(;extent=(320,200)) do directory,_,environment
    withenv(environment...) do
        @testset "X11 workshop sleep and input" check_idle_window(:x11,seconds;worker_wake)
        with_nested_weston(directory,environment;extent=(320,200),input=true) do socket
            withenv("WAYLAND_DISPLAY"=>socket) do
                @testset "Wayland workshop sleep and input" check_idle_window(:wayland,seconds;worker_wake)
            end
        end
    end
end
