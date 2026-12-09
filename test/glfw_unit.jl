using Libdl
include("glfw_frame_unit.jl")

"""
    FrameWindowFixture

Scripted physical extent, close flag and clock for a GLFW queue window.
Each wait consumes one event containing an extent, close flag and time.
"""
mutable struct FrameWindowFixture
    extent::NTuple{2,Int}
    closing::Bool
    now::UInt64
    events::Vector{Tuple{NTuple{2,Int},Bool,UInt64}}
    waits::Vector{Float64}
    swaps::Int
end

"""
    FrameWindowFixture(events=Tuple[])

Start with a live 20 × 12 window at time zero.
"""
FrameWindowFixture(events=Tuple[]) = FrameWindowFixture((20,12),false,0,events,Float64[],0)

"""
    Vellum.GLHost.swap_buffers(window::FrameWindowFixture)

Record a software presenter buffer commit.
"""
Vellum.GLHost.swap_buffers(window::FrameWindowFixture) = (window.swaps += 1)

"""
    Vellum.GLHost.framebuffer_size(window::FrameWindowFixture)

Read the scripted physical extent.
"""
Vellum.GLHost.framebuffer_size(window::FrameWindowFixture) = window.extent

"""
    Vellum.GLHost.should_close(window::FrameWindowFixture)

Read the close flag set by the last scripted event.
"""
Vellum.GLHost.should_close(window::FrameWindowFixture) = window.closing

"""
    Vellum.GLHost.wait_events(window::FrameWindowFixture, seconds)

Record a wait and deliver the next scripted window event.
"""
function Vellum.GLHost.wait_events(window::FrameWindowFixture,seconds)
    push!(window.waits,seconds)
    window.extent,window.closing,window.now = popfirst!(window.events)
    return nothing
end

"""
    FrameQueueFixture

Queued presentation results and the resource operations observed during a run.
Toggle `reject_open` to reject one resized surface before retrying.
"""
mutable struct FrameQueueFixture
    outcomes::Vector{Symbol}
    operations::Vector{Tuple}
    reject_open::Bool
    reject_close::Bool
end

"""
    FrameQueueFixture(outcomes)

Start a queue fixture with no observed resource activity.
"""
FrameQueueFixture(outcomes) = FrameQueueFixture(outcomes,Tuple[],false,false)
Vellum.VulkanBackend.target_extent(::FrameQueueFixture) = (4096,4096)

"""
    FrameSurfaceFixture

The queue owning a surface, its fixed extent and the last rendered frame.
"""
mutable struct FrameSurfaceFixture
    queue::FrameQueueFixture
    extent::NTuple{2,Int}
    frame::Symbol
end

"""
    FramePlanFixture

Track the queue and selected frame until the plan is closed.
"""
struct FramePlanFixture
    queue::FrameQueueFixture
    frame::Symbol
end

"""
    open_frame_fixture(frame, queue, window; size)

Open a surface that already contains the supplied frame. A requested
creation failure occurs before the surface is allocated.
"""
function open_frame_fixture(frame,queue,window;size)
    queue.reject_open && error("scripted frame open failed")
    push!(queue.operations,(:open,frame,size))
    return FrameSurfaceFixture(queue,size,frame)
end

"""
    Vellum.prepare(queue::FrameQueueFixture, frame::Symbol)

Record preparation of a frame for an existing surface.
"""
function Vellum.prepare(queue::FrameQueueFixture,frame::Symbol)
    push!(queue.operations,(:prepare,frame))
    return FramePlanFixture(queue,frame)
end

"""
    Vellum.execute!(queue::FrameQueueFixture, surface::FrameSurfaceFixture, plan::FramePlanFixture)

Publish a successful fixture frame. The failure fixture preserves the old frame.
"""
function Vellum.execute!(queue::FrameQueueFixture,surface::FrameSurfaceFixture,plan::FramePlanFixture;move=nothing)
    push!(queue.operations,(:execute,plan.frame,surface.extent))
    plan.frame === :failed_draw && error("scripted frame draw failed")
    surface.frame = plan.frame
    return nothing
end

"""
    FrameTokenFixture

A scripted asynchronous submission token the presenter waits on before showing
its frame.
"""
struct FrameTokenFixture
    queue::FrameQueueFixture
    frame::Symbol
end

"""
    Vellum.submit!(queue::FrameQueueFixture, surface::FrameSurfaceFixture, plan::FramePlanFixture)

Record an asynchronous submission. The failure fixture preserves the old frame.
"""
function Vellum.submit!(queue::FrameQueueFixture,surface::FrameSurfaceFixture,plan::FramePlanFixture;move=nothing)
    push!(queue.operations,(:submit,plan.frame,surface.extent))
    plan.frame === :failed_draw && error("scripted frame draw failed")
    surface.frame = plan.frame
    return FrameTokenFixture(queue,plan.frame)
end

"""
    Base.wait(token::FrameTokenFixture; timeout)

Record the presenter's wait for a submitted frame.
"""
function Base.wait(token::FrameTokenFixture;timeout=1)
    push!(token.queue.operations,(:wait,token.frame))
    return token
end

"""
    Base.close(plan::FramePlanFixture)

Record that a prepared plan's lifetime ended.
"""
Base.close(plan::FramePlanFixture) = push!(plan.queue.operations,(:close_plan,plan.frame))

"""
    Base.close(surface::FrameSurfaceFixture)

Record release of the owned surface. A scripted rejection allows a retry.
"""
function Base.close(surface::FrameSurfaceFixture)
    queue = surface.queue
    if queue.reject_close
        queue.reject_close = false
        error("scripted frame close failed")
    end
    push!(queue.operations,(:close,surface.extent))
    return nothing
end

"""
    Vellum.readback(surface::FrameSurfaceFixture)

Record inspection and return the frame and surface extent in place of pixels.
"""
function Vellum.readback(surface::FrameSurfaceFixture)
    push!(surface.queue.operations,(:readback,surface.frame,surface.extent))
    return (surface.frame,surface.extent)
end

const PRESENT_WAITS = Float64[]

"""
    Vellum.present!(surface::FrameSurfaceFixture, extent::NTuple{2,Int}; wait=0)

Record the offer, and the driver wait it requested, and return the next scripted result.
"""
function Vellum.present!(surface::FrameSurfaceFixture,extent::NTuple{2,Int};wait=0)
    push!(PRESENT_WAITS,wait)
    push!(surface.queue.operations,(:present,surface.frame,extent))
    return popfirst!(surface.queue.outcomes)
end

"""
    test_glfw_queue_presenter(implementation)

Exercise queue window offer, resize, suspension, close and cleanup with
scripted native outcomes and monotonic time.
"""
function test_glfw_queue_presenter(implementation)
    events = [((20,12),false,1),((25,16),false,2),((25,16),true,3)]
    window = FrameWindowFixture(events)
    queue = FrameQueueFixture([:out_of_date,:out_of_date,:accepted,:unchanged,:out_of_date])
    inspected = Tuple[]
    with_presenter = implementation.with_queue_presenter
    result = with_presenter(window,queue;open_surface=open_frame_fixture,clock=()->window.now) do host,present
        @test host === window
        @test isnothing(present(:first;before_swap=frame->push!(inspected,frame)))
        @test inspected == [(:first,(20,12))]
        # Pipelined offers submit now and show the previous frame on the next offer.
        @test !Vellum.GLHost.queue_pending(window)
        @test isnothing(present(:second))
        @test Vellum.GLHost.queue_pending(window)
        @test isnothing(present(:third))
        window.extent = (0,0)
        @test isnothing(present(:minimized;before_swap=_ -> error("cannot inspect minimized window")))
        window.extent = (25,16)
        @test isnothing(present(:closing))
        # Idle settle shows the held frame; its scripted result closes the window
        # during the retry, and a second settle is an exact no-op.
        @test isnothing(present(nothing;settle=true))
        @test !Vellum.GLHost.queue_pending(window)
        idle = length(queue.operations)
        @test isnothing(present(nothing;settle=true))
        @test length(queue.operations) == idle
        @test isempty(queue.outcomes) && window.closing
        :done
    end
    @test result === :done
    @test window.waits == fill(implementation.QUEUE_RETRY_POLL,3)
    # Every offer blocks in the driver for a free image instead of polling for one.
    @test !isempty(PRESENT_WAITS) && all(==(implementation.QUEUE_ACQUIRE_WAIT),PRESENT_WAITS)
    @test count(==((:present,:first,(20,12))),queue.operations) == 2
    @test filter(op->op[1] in (:open,:close),queue.operations) ==
        [(:open,:first,(20,12)),(:close,(20,12)),(:open,:first,(25,16)),(:close,(25,16))]
    @test filter(op->op[1] === :close_plan,queue.operations) ==
        [(:close_plan,:second),(:close_plan,:third),(:close_plan,:closing)]
    @test filter(op->op[1] === :submit,queue.operations) ==
        [(:submit,:second,(25,16)),(:submit,:third,(25,16)),(:submit,:closing,(25,16))]
    @test filter(op->op[1] === :present,queue.operations) ==
        [(:present,:first,(20,12)),(:present,:first,(20,12)),(:present,:first,(25,16)),
         (:present,:second,(25,16)),(:present,:closing,(25,16))]
    @test filter(op->op[1] === :wait,queue.operations) ==
        [(:wait,:second),(:wait,:third),(:wait,:closing)]

    window = FrameWindowFixture()
    queue = FrameQueueFixture([:accepted,:accepted,:accepted])
    @test_throws "application failed" with_presenter(window,queue;open_surface=open_frame_fixture) do _,present
        present(:first)
        @test_throws "scripted frame draw failed" present(:failed_draw)
        @test last(queue.operations) == (:close_plan,:failed_draw)
        @test isnothing(present(:recovered))
        window.extent = (24,14)
        queue.reject_open = true
        @test_throws "scripted frame open failed" present(:resize)
        @test last(queue.operations) == (:close,(20,12))
        queue.reject_open = false
        @test isnothing(present(:reopened))
        error("application failed")
    end
    @test filter(op->op[1] === :close,queue.operations) == [(:close,(20,12)),(:close,(24,14))]

    window = FrameWindowFixture([((20,12),false,5_000_000_001)])
    queue = FrameQueueFixture([:out_of_date,:out_of_date])
    @test_throws "Vulkan window presentation timed out with out_of_date" with_presenter(window,queue;
        open_surface=open_frame_fixture,clock=()->window.now) do _,present
        present(:timeout)
    end
    @test window.waits == [implementation.QUEUE_RETRY_POLL]
    @test last(queue.operations) == (:close,(20,12))

    window = FrameWindowFixture()
    window.extent = (5120,2880)
    queue = FrameQueueFixture([:accepted,:accepted,:accepted])
    with_presenter(window,queue;open_surface=open_frame_fixture) do _,present
        present(:large)
        window.extent = (7680,4320)
        present(:larger)
        window.extent = (800,600)
        present(:normal)
    end
    @test filter(op->op[1] === :open,queue.operations) ==
        [(:open,:large,(4096,2304)),(:open,:normal,(800,600))]
    # :larger was submitted but the resize discarded it before any offer showed it.
    @test filter(op->op[1] === :present,queue.operations) ==
        [(:present,:large,(5120,2880)),(:present,:normal,(800,600))]

    # Immediate (non-pipelined / Mailbox) mode waits and presents each frame on its own offer
    # so the latest pointer frame never waits behind a pending slot or settle timer.
    window = FrameWindowFixture()
    queue = FrameQueueFixture([:accepted,:accepted,:accepted])
    with_presenter(window,queue;open_surface=open_frame_fixture,pipelined=false) do _,present
        @test isnothing(present(:first))
        @test !Vellum.GLHost.queue_pending(window)
        @test isnothing(present(:second))
        @test !Vellum.GLHost.queue_pending(window)
        @test isnothing(present(nothing;settle=true))
    end
    @test filter(op->op[1] === :submit,queue.operations) == [(:submit,:second,(20,12))]
    @test filter(op->op[1] === :wait,queue.operations) == [(:wait,:second)]
    @test filter(op->op[1] === :present,queue.operations) == [(:present,:first,(20,12)),(:present,:second,(20,12))]
end

"""
    test_glfw_blit_presenter(implementation)

Check the host-side blit lifecycle with scripted draws, context ownership,
surface replacement and delayed EGL drawable resizing.
"""
function test_glfw_blit_presenter(implementation)
    window = FrameWindowFixture()
    queue = FrameQueueFixture(Symbol[])
    uploads = Tuple[]
    inspections = Tuple[]
    current = Ref(true)
    open_surface(backend,extent) = open_frame_fixture(:initial,backend,window;size=extent)
    function release_context(f,w)
        @test current[]
        current[] = false
        try
            return f()
        finally
            current[] = true
        end
    end
    function upload(image,extent)
        @test current[]
        @test last(image) == extent
        push!(uploads,image)
    end
    inspect = image -> push!(inspections,image)

    result = implementation.with_blit_presenter(window,queue,upload;open_surface,release_context) do w,present
        @test w === window
        w.extent = (0,12)
        @test present(:hidden) === nothing
        @test isempty(queue.operations) && w.swaps == 0
        w.extent = (20,12)
        present(:first;before_swap=inspect)
        @test inspections == uploads == [(:first,(20,12))]
        @test w.swaps == 1
        @test_throws "scripted frame draw failed" present(:failed_draw)
        @test last(queue.operations) == (:close_plan,:failed_draw)
        @test length(uploads) == w.swaps == 1
        @test_throws "inspection failed" present(:inspection_error;before_swap=_ -> error("inspection failed"))
        @test last(uploads) == (:inspection_error,(20,12))
        @test w.swaps == 1
        w.extent = (40,24)
        queue.reject_open = true
        @test_throws "scripted frame open failed" present(:open_failure)
        queue.reject_open = false
        @test all(op -> first(op) !== :close, queue.operations)
        queue.reject_close = true
        @test_throws "scripted frame close failed" present(:close_failure)
        @test last(queue.operations) == (:close,(40,24))
        present(:resized;before_swap=inspect)
        @test last(uploads) == last(inspections) == (:resized,(40,24))
        @test w.swaps == 2
        w.closing = true
        @test present(:closed) === nothing
        @test w.swaps == 2
        return :complete
    end
    @test result === :complete && current[]
    @test [op for op in queue.operations if first(op) === :close] ==
        [(:close,(40,24)),(:close,(20,12)),(:close,(40,24))]

    resized = FrameWindowFixture([((40,24),false,50)])
    resized.extent = (40,24)
    empty!(uploads)
    empty!(inspections)
    drawable = [(20,12),(20,12),(40,24)]
    implementation.with_blit_presenter(resized,queue,upload;open_surface,release_context,
                                       backing_size=_ -> popfirst!(drawable),clock=()->resized.now) do _,present
        @test isnothing(present(:egl_resize;before_swap=inspect))
    end
    @test isempty(drawable) && resized.waits == [0.005] && resized.swaps == 3
    @test uploads == [(:egl_resize,(20,12)),(:egl_resize,(20,12)),(:egl_resize,(40,24))]
    @test inspections == [(:egl_resize,(40,24))]

    stalled = FrameWindowFixture([((20,12),false,5_000_000_001)])
    empty!(uploads)
    implementation.with_blit_presenter(stalled,queue,upload;open_surface,release_context,
                                       backing_size=_ -> (0,0),clock=()->stalled.now) do _,present
        @test_throws "GLFW EGL drawable resize timed out" present(:stalled)
    end
    @test stalled.waits == [0.005] && stalled.swaps == 1 && isempty(uploads)
end

"""
    InteractiveWindowFixture

Read one scripted event per native poll, recording presentation-loop waits.
"""
mutable struct InteractiveWindowFixture
    events::Vector{NamedTuple}
    next::Int
    waits::Vector{Union{Nothing,Float64}}
end

"""
    InteractiveWindowFixture(events)

Start before the first event poll.
"""
InteractiveWindowFixture(events) = InteractiveWindowFixture(collect(NamedTuple,events),0,Union{Nothing,Float64}[])

"""
    current_event(w::InteractiveWindowFixture)

Return the most recent scripted window inputs.
"""
current_event(w::InteractiveWindowFixture) = w.events[max(1,w.next)]

"""
    Vellum.GLHost.poll_events(w::InteractiveWindowFixture)

Deliver a pending event when the loop polls GLFW.
"""
Vellum.GLHost.poll_events(w::InteractiveWindowFixture) = (w.next += 1; nothing)
"""
    Vellum.GLHost.should_close(w::InteractiveWindowFixture)

Return the close flag only after receiving the first event.
"""
Vellum.GLHost.should_close(w::InteractiveWindowFixture) = w.next > 0 && current_event(w).closing
"""
    Vellum.GLHost.wait_events(w::InteractiveWindowFixture, seconds)

Record the idle delay without blocking the test.
"""
Vellum.GLHost.wait_events(w::InteractiveWindowFixture,seconds) = (push!(w.waits,seconds); nothing)
"""
    Vellum.GLHost.framebuffer_size(w::InteractiveWindowFixture)

Get the scripted framebuffer size in physical pixels.
"""
Vellum.GLHost.framebuffer_size(w::InteractiveWindowFixture) = current_event(w).extent
"""
    Vellum.GLHost.window_size(w::InteractiveWindowFixture)

Get the scripted window width and height in logical coordinates.
"""
Vellum.GLHost.window_size(w::InteractiveWindowFixture) = current_event(w).size
"""
    Vellum.GLHost.cursor_position(w::InteractiveWindowFixture)

Get the pointer position in window coordinates.
"""
Vellum.GLHost.cursor_position(w::InteractiveWindowFixture) = current_event(w).position
"""
    Vellum.GLHost.key_state(w::InteractiveWindowFixture, key)

Report whether the scripted event includes a pressed GLFW key.
"""
Vellum.GLHost.key_state(w::InteractiveWindowFixture,key) = key in current_event(w).keys
"""
    Vellum.GLHost.mouse_button_state(w::InteractiveWindowFixture, key)

Report the scripted primary mouse button state.
"""
Vellum.GLHost.mouse_button_state(w::InteractiveWindowFixture,key) = current_event(w).pressed
"""
    Vellum.GLHost.window_focused(w::InteractiveWindowFixture)

Get the keyboard focus recorded in the scripted event.
"""
Vellum.GLHost.window_focused(w::InteractiveWindowFixture) = current_event(w).focused

"""
    interactive_event(ms; extent, size, position, keys, pressed, focused, closing)

Build one GLFW event with nanosecond time and independent logical and physical extents.
"""
function interactive_event(ms;extent=(40,24),size=(30,18),position=(25,0),keys=(),pressed=false,
                           focused=true,closing=false,refresh=false,burst=())
    return (;now=1_000_000*UInt64(ms),extent,size,position,keys,pressed,focused,closing,refresh,burst)
end

"""
    test_glfw_interactive_loop(implementation)

Exercise the production event loop with scripted native events. Verify frame
selection, coalescing, timer deadlines, reduced motion, minimize and restore,
physical resize and close-before-draw.
"""
function test_glfw_interactive_loop(implementation)
    frames = [drawing(size=(20,12)) do edit
        rectangle!(edit,0,0,20,12;fill=Solid(i/3,0,0))
    end for i in 1:3]
    controls = [(label="Toggle",kind=:button,rect=(2,2,6,6),steps=1)]
    function drive(app,events;reduced_motion=false,close_on_present=false)
        window = InteractiveWindowFixture(events)
        draws = Tuple{Int,NTuple{2,Int}}[]
        inspected = Tuple{Int,Frame}[]
        function present(frame;before_swap=nothing,settle=false)
            settle && return nothing
            state = findfirst(f -> f === frame,app.frames)
            push!(draws,(state,Vellum.GLHost.framebuffer_size(window)))
            isnothing(before_swap) || before_swap(frame)
        end
        inspect(w,state,image) = begin
            @test w === window
            push!(inspected,(state,image))
            if close_on_present
                w.events[w.next] = merge(current_event(w),(closing=true,))
            end
        end
        function scripted_source(f,w)
            function pending()
                Vellum.GLHost.poll_events(w)
                event = current_event(w)
                sample = implementation.workshop_sample(w)
                batch = [merge(sample,fields) for fields in event.burst]
                return isempty(batch) ? [sample] : batch,event.refresh
            end
            return f(pending,(seconds,suspended)->Vellum.GLHost.wait_events(w,seconds))
        end
        polled = Ref(0)
        @test implementation.drive_interactive_window(window,present,app;reduced_motion,before_swap=inspect,
                                                      clock=()->current_event(window).now,event_source=scripted_source,
                                                      on_poll=()->(polled[] += 1)) === nothing
        @test polled[] == window.next
        @test inspected == [(state,app.frames[state]) for (state,_) in draws]
        return draws,window.waits,window.next
    end

    app = InteractiveDrawing("Button",frames[1:2],controls,reshape([2,1],2,1),ones(Int,2,1))
    events = [interactive_event(0),interactive_event(1),
              interactive_event(2;position=(6,6),pressed=true),interactive_event(3;position=(6,6)),
              interactive_event(4;extent=(0,0)),interactive_event(5;size=(0,0)),interactive_event(6),
              interactive_event(7;extent=(80,48)),interactive_event(8;extent=(96,64),keys=(256,))]
    draws,waits,polls = drive(app,events)
    @test draws == [(1,(40,24)),(2,(40,24)),(2,(40,24)),(2,(80,48))]
    @test waits == fill(nothing,8)
    @test polls == length(events)

    events = [interactive_event(0),interactive_event(1;position=(6,6),pressed=true),
              interactive_event(2;position=(6,6),extent=(0,0),pressed=true),
              interactive_event(3;position=(6,6)),interactive_event(4;closing=true)]
    @test first(drive(app,events)) == [(1,(40,24)),(1,(40,24))]

    burst = ((position=(6.0,6.0),mouse=true),(position=(6.0,6.0),mouse=false))
    events = [interactive_event(0),interactive_event(1;burst),interactive_event(2;position=(7,7)),
              interactive_event(3;refresh=true),interactive_event(4;closing=true)]
    @test first(drive(app,events)) == [(1,(40,24)),(2,(40,24)),(2,(40,24))]
    @test drive(app,events;close_on_present=true) == ([(1,(40,24))],[],1)

    tick = feedback_action(controls,0,:tick)
    transitions = repeat(collect(1:3),1,tick)
    transitions[:,tick] = [2,3,3]
    transitions[3,1] = 1
    delays = [(5,tick),(5,tick),(0,0)]
    animated = InteractiveDrawing("Animation",frames,controls,transitions,ones(Int,3,1);timers=delays,feedback=true)
    events = [interactive_event(0),interactive_event(4),interactive_event(5),interactive_event(9),
              interactive_event(10),interactive_event(11;closing=true,extent=(80,48))]
    draws,waits,_ = drive(animated,events)
    @test draws == [(1,(40,24)),(2,(40,24)),(3,(40,24))]
    @test waits[1:4] ≈ [0.005,0.001,0.005,0.001]
    @test isnothing(waits[5])
    draws,waits,_ = drive(animated,events;reduced_motion=true)
    @test draws == [(3,(40,24))]
    @test all(isnothing,waits)
    events = [interactive_event(0),interactive_event(1;position=(6,6),pressed=true),
              interactive_event(2;position=(6,6)),interactive_event(3;closing=true)]
    @test first(drive(animated,events;reduced_motion=true)) == [(3,(40,24))]

    transitions[2,tick] = 1
    cyclic = InteractiveDrawing("Cycle",frames,controls,transitions,ones(Int,3,1);timers=delays,feedback=true)
    events = [interactive_event(0),interactive_event(20),interactive_event(30;closing=true)]
    @test first(drive(cyclic,events;reduced_motion=true)) == [(1,(40,24))]

    functional = InteractiveDrawing("Refresh",frames,controls,reshape([2,3,3],3,1),ones(Int,3,1);
                                    timers=[(3,1),(3,1),(0,0)])
    @test first(drive(functional,events;reduced_motion=true)) == [(1,(40,24)),(2,(40,24))]
end

"""Count chained refresh events in a real GLFW window callback."""
const WORKSHOP_TEST_REFRESHES = Ref(0)

"""Record a native call to the window owner's previous refresh handler."""
function workshop_test_refresh(window)
    WORKSHOP_TEST_REFRESHES[] += 1
    return nothing
end

"""Record chained vertical wheel events from the native GLFW callback."""
const WORKSHOP_TEST_SCROLLS = Ref(Tuple{Float64,Float64}[])
function workshop_test_scroll(window,x,y)
    push!(WORKSHOP_TEST_SCROLLS[],(x,y))
    return nothing
end

"""Check callback chaining, input ordering and restoration after scoped attachment fails."""
function test_glfw_workshop_callbacks(implementation,window)
    H = Vellum.GLHost
    refresh = :glfwSetWindowRefreshCallback
    mouse = :glfwSetMouseButtonCallback
    setter = H.symbol(window.library,refresh)
    previous = @cfunction(workshop_test_refresh,Cvoid,(Ptr{Cvoid},))
    original = ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,previous)
    try
        WORKSHOP_TEST_REFRESHES[] = 0
        @test_throws "after callbacks" implementation.with_workshop_callbacks(window) do events
            @test_throws "already has an interactive event loop" implementation.with_workshop_callbacks(identity,window)
            ccall(implementation.workshop_pointer(Val(refresh)),Cvoid,(Ptr{Cvoid},),window.handle)
            for edge in (1,0)
                ccall(implementation.workshop_pointer(Val(mouse)),Cvoid,(Ptr{Cvoid},Cint,Cint,Cint),window.handle,0,edge,0)
            end
            batch,dirty = implementation.collect_workshop_input(events)
            @test dirty && WORKSHOP_TEST_REFRESHES[] == 1
            @test [sample.mouse for sample in batch] == [false,true,false]
            empty_batch,dirty = implementation.collect_workshop_input(events)
            @test isempty(empty_batch) && !dirty
            error("after callbacks")
        end
        @test ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,previous) == previous
        implementation.with_workshop_callbacks(window) do events
            # A host may intentionally replace its handler while the workshop is open.
            ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,C_NULL)
        end
        @test ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,previous) == C_NULL
    finally
        ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,original)
    end
    scroll = :glfwSetScrollCallback
    scroll_setter = H.symbol(window.library,scroll)
    prior = @cfunction(workshop_test_scroll,Cvoid,(Ptr{Cvoid},Cdouble,Cdouble))
    original_scroll = ccall(scroll_setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,prior)
    try
        empty!(WORKSHOP_TEST_SCROLLS[])
        implementation.with_workshop_callbacks(window;native=true) do events
            ccall(implementation.workshop_pointer(Val(scroll)),Cvoid,(Ptr{Cvoid},Cdouble,Cdouble),window.handle,0.25,-0.5)
            batch,_ = implementation.collect_workshop_input(events)
            @test batch == [scroll => (0.25,-0.5)]
            @test WORKSHOP_TEST_SCROLLS[] == [(0.25,-0.5)]
        end
        @test ccall(scroll_setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,prior) == prior
    finally
        ccall(scroll_setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),window.handle,original_scroll)
    end
end

function composed_acute_e()
    context = ccall((:xkb_context_new,"libxkbcommon.so.0"),Ptr{Cvoid},(Cint,),0)
    context == C_NULL && return false
    table = state = C_NULL
    try
        table = ccall((:xkb_compose_table_new_from_locale,"libxkbcommon.so.0"),Ptr{Cvoid},
                      (Ptr{Cvoid},Cstring,Cint),context,"en_US.UTF-8",0)
        table == C_NULL && return false
        state = ccall((:xkb_compose_state_new,"libxkbcommon.so.0"),Ptr{Cvoid},(Ptr{Cvoid},Cint),table,0)
        state == C_NULL && return false
        for keysym in (0xfe51, UInt32('e')) # XKB_KEY_dead_acute, XKB_KEY_e
            ccall((:xkb_compose_state_feed,"libxkbcommon.so.0"),Cint,(Ptr{Cvoid},UInt32),state,keysym)
        end
        return ccall((:xkb_compose_state_get_one_sym,"libxkbcommon.so.0"),UInt32,(Ptr{Cvoid},),state) == UInt32('é')
    finally
        state == C_NULL || ccall((:xkb_compose_state_unref,"libxkbcommon.so.0"),Cvoid,(Ptr{Cvoid},),state)
        table == C_NULL || ccall((:xkb_compose_table_unref,"libxkbcommon.so.0"),Cvoid,(Ptr{Cvoid},),table)
        ccall((:xkb_context_unref,"libxkbcommon.so.0"),Cvoid,(Ptr{Cvoid},),context)
    end
end

function test_x11_compose_locale()
    mktempdir() do dir
        share = joinpath(dir,"share")
        root = joinpath(share,"X11","locale")
        mkpath(joinpath(root,"en_US.UTF-8"))
        write(joinpath(root,"compose.dir"),"en_US.UTF-8/Compose en_US.UTF-8\n")
        write(joinpath(root,"locale.alias"),"")
        write(joinpath(root,"en_US.UTF-8","Compose"),"<dead_acute> <e> : \"é\" eacute\n")
        custom = joinpath(dir,"user-compose")
        write(custom,"include \"%L\"\n")
        withenv("XDG_DATA_DIRS"=>share, "XLOCALEDIR"=>nothing, "XCOMPOSEFILE"=>custom) do
            Vellum._configure_x11_locale!()
            @test get(ENV,"XLOCALEDIR",nothing) == root
            @test ENV["XCOMPOSEFILE"] == custom
            # Linux GLFW loads xkbcommon_jll as part of its packaged host.
            Sys.islinux() && @test composed_acute_e()
        end
        withenv("XDG_DATA_DIRS"=>share, "XLOCALEDIR"=>dir) do
            Vellum._configure_x11_locale!()
            @test ENV["XLOCALEDIR"] == dir
        end
    end
end

"""
    test_gc_deferral(implementation)

Collection is off while frames are submitted, runs once the window is quiet or past the
allocation budget, and never overrides a collector the application disabled.
"""
function test_gc_deferral(implementation)
    enabled() = (previous = GC.enable(true); previous || GC.enable(false); previous)
    wakes = Ref(0)
    GC.enable(true)
    try
        # A zero budget leaves the collector alone.
        off = implementation.GCDeferral(0)
        implementation.gc_frame!(off,1)
        @test !off.active && enabled()

        g = implementation.GCDeferral(8 * 2^20)
        implementation.gc_frame!(g,1_000)
        @test g.active && !enabled()
        # Garbage past the budget is collected in place and the collector goes back off.
        for _ in 1:3
            Base.donotdelete(zeros(UInt8,4 * 2^20))
        end
        before = g.start_bytes
        implementation.gc_frame!(g,2_000)
        @test g.active && !enabled() && g.start_bytes > before
        # Dirty past the idle floor and too soon after the last frame: a wake-up is scheduled.
        Base.donotdelete(zeros(UInt8,2 * 2^20))
        implementation.gc_idle!(g,2_000 + implementation.QUEUE_GC_IDLE_NS ÷ 2,() -> (wakes[] += 1))
        @test g.active && !enabled() && !isnothing(g.timer)
        # Quiet long enough: garbage is collected, the timer is cancelled, and automatic GC stays
        # deferred until gc_release! so the next gesture's first frame cannot be interrupted.
        implementation.gc_idle!(g,2_000 + implementation.QUEUE_GC_IDLE_NS,() -> (wakes[] += 1))
        @test g.active && !enabled() && isnothing(g.timer)
        # Tight vsync frames defer young collection past the soft budget up to 2x budget.
        for _ in 1:3
            Base.donotdelete(zeros(UInt8,3 * 2^20))
        end
        tight_start = g.start_bytes
        implementation.gc_frame!(g,2_200,implementation.QUEUE_GC_SLACK_NS + 1_000_000)
        @test g.start_bytes == tight_start
        # Once a fast frame with slack arrives, the deferred young collection runs.
        implementation.gc_frame!(g,2_300,1_000_000)
        @test g.start_bytes > tight_start
        # An oversized allocation past 2x budget still collects unconditionally.
        for _ in 1:5
            Base.donotdelete(zeros(UInt8,4 * 2^20))
        end
        hard_start = g.start_bytes
        implementation.gc_frame!(g,2_400,implementation.QUEUE_GC_SLACK_NS + 1_000_000)
        @test g.start_bytes > hard_start
        for _ in 1:2
            Base.donotdelete(zeros(UInt8,4 * 2^20))
        end
        pre_startup = g.start_bytes
        implementation.gc_settle_startup!(g,2_500)
        @test g.active && !enabled() && g.start_bytes > pre_startup
        implementation.gc_frame!(g,3_000)
        implementation.gc_release!(g)
        @test !g.active && enabled()

        # An application that disabled collection keeps that choice.
        GC.enable(false)
        owned = implementation.GCDeferral(8 * 2^20)
        implementation.gc_frame!(owned,1)
        implementation.gc_idle!(owned,10 * implementation.QUEUE_GC_IDLE_NS,() -> nothing)
        implementation.gc_release!(owned)
        @test !owned.active && !enabled()
    finally
        GC.enable(true)
    end
end

"""
    test_glfw_unit()

Use GLFW's Null platform to exercise window ownership, event validation and
cleanup with the real library in a headless process.
"""
function test_glfw_unit()
    H = Vellum.GLHost
    @testset "Headless GLFW window ownership and recovery" begin
        @test_throws ArgumentError H.glfw_host(library="")
        @test_throws ArgumentError H.open_window(0,30,"invalid extent")
        @test_throws ArgumentError H.open_window(30,0,"invalid extent")
        @test_throws ArgumentError H.open_window(30,30,"invalid\0title")
        @test_throws ArgumentError H.open_window(30,30,"invalid platform";platform=:unknown)
        @test_throws ArgumentError H.open_window(30,30,"invalid client";client_api=:missing)
        @test_throws ArgumentError H.open_window(30,30,"invalid decoration";libdecor=false)
        @test_throws ArgumentError H.open_window(30,30,"invalid version";context_version=(0,0))
        @test_throws ArgumentError H.with_frame_window(identity,30,30,"invalid renderer";platform=nothing,target=:missing)
        packaged = withenv("VELLUM_GLFW_LIBRARY"=>nothing) do
            provider = H.glfw_host()
            @test H.library_path() == provider.library_path
            provider
        end
        @testset "Native keyboard Compose data" test_x11_compose_locale()
        manual = H.glfw_host(library=packaged.library_path)
        @testset "Queue frame presentation lifecycle" Base.invokelatest(test_glfw_queue_presenter,packaged.implementation)
        @testset "Garbage collection deferral" Base.invokelatest(test_gc_deferral,packaged.implementation)
        @testset "Blit frame presentation lifecycle" Base.invokelatest(test_glfw_blit_presenter,packaged.implementation)
        @testset "Native framebuffer and EGL commands" Base.invokelatest(GLFWFrameCommandTests.run,packaged.implementation)
        @testset "Interactive event loop" Base.invokelatest(test_glfw_interactive_loop,packaged.implementation)
        @test manual.implementation === H.SystemGLFW
        withenv("VELLUM_GLFW_LIBRARY"=>packaged.library_path) do
            @test H.glfw_host().implementation === H.SystemGLFW
            @test H.library_path() == packaged.library_path
        end

        resident = Libdl.dlopen(packaged.library_path)
        hint = H.symbol(resident,:glfwInitHint)
        ccall(hint,Cvoid,(Cint,Cint),H.GLFW_PLATFORM,0x00060005) # GLFW_PLATFORM_NULL
        previous_sticky = current_task().sticky
        saved = Ref{Union{Nothing,H.Window}}(nothing)
        try
            @test H.glfw_version(resident) >= (3,4,0)
            @test_throws "GLFW symbol not found" H.symbol(resident,:vellum_missing_glfw_function)
            @test_throws "glfwCreateWindow failed" H.with_window(identity,manual,32,24,"Rejected OpenGL";
                                                                context_version=(99,0))
            @test current_task().sticky == previous_sticky
            result = H.with_window(manual,32,24,"Null window";client_api=:none,visible=false) do w
                saved[] = w
                @test current_task().sticky && w.owner == Threads.threadid()
                yield()
                @test H.window_size(w) == H.framebuffer_size(w) == (32,24)
                @test H.backend(w) === :other
                @test !H.should_close(w)
                @test all(isfinite,H.cursor_position(w))
                @test H.key_state(w,65) == H.mouse_button_state(w,0) == 0
                @test H.poll_events(w) === nothing
                for timeout in (0,-1,Inf,NaN,big"1e1000",big"1e-1000")
                    @test_throws ArgumentError H.wait_events(w,timeout)
                end
                @test H.wait_events(w,0.001) === nothing
                @test_throws ArgumentError H.swap_interval!(w,-1)
                @test_throws ArgumentError H.swap_interval!(w,0)
                @test_throws ArgumentError H.proc_address(w,"gl\0invalid")
                @test_throws "OpenGL procedure not available" H.proc_address(w,"glGetError")
                @test_throws "requires GLFW 3.4 on Win32, X11 or Wayland" H.vulkan_window(w)
                @test H.window_focused(w) isa Bool
                @test H.without_context(Returns(:borrowed),w) === :borrowed
                @test_throws "callback rejected" H.without_context(() -> error("callback rejected"),w)

                @testset "Scoped workshop callbacks" Base.invokelatest(test_glfw_workshop_callbacks,manual.implementation,w)
                wrong_owner = H.Window(w.library,w.handle,false,0)
                @test H.wake!(wrong_owner) === nothing
                @test_throws "owning thread" H.window_size(wrong_owner)
                @test_throws "owning thread" H.window_focused(wrong_owner)
                @test_throws "owning thread" H.close!(wrong_owner)
                @test H.window_size(w) == (32,24)
                @test H.request_close!(w) === nothing
                @test H.should_close(w)
                return :finished
            end
            @test result === :finished && current_task().sticky == previous_sticky
            @test saved[].closed && saved[].handle == C_NULL
            @test H.close!(saved[]) === nothing
            @test_throws ArgumentError H.glfw_version(saved[])
            @test_throws ArgumentError H.framebuffer_size(saved[])
            @test_throws ArgumentError H.wait_events(saved[],0.01)
            @test_throws "application failed" H.with_window(packaged,28,20,"Reopen";client_api=:none) do w
                saved[] = w
                error("application failed")
            end
            @test saved[].closed && current_task().sticky == previous_sticky
        finally
            isnothing(saved[]) || H.close!(saved[])
            ccall(hint,Cvoid,(Cint,Cint),H.GLFW_PLATFORM,H.GLFW_ANY_PLATFORM)
            Libdl.dlclose(resident)
        end
    end
end
