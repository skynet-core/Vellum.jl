"""
    QueueFacadeFixture

Replace the lazily loaded driver boundary for one synthetic queue surface.
Each callback implements the same argument order and result as its driver
entry point. Dispatch is limited to the fixture's native and token types.
"""
struct QueueFacadeFixture{T}
    calls::T
end

"""Dispatch a fixture-only invocation at the native queue boundary."""
function Backend.queue_call(entry,fixture::QueueFacadeFixture,args...;kwargs...)
    getproperty(fixture.calls,entry)(args...;kwargs...)
end

"""Dispatch a wait or cancellation belonging to the scripted surface."""
function Backend.queue_call(entry,token::Backend.QueueSubmission{<:QueueFacadeFixture},args...)
    Backend.queue_call(entry,token.native,token,args...)
end

"""
    check_queue_facade()

Exercise the normal Julia queue methods with an idle or busy device and
controllable completion and teardown. Verify timeout conversion, last-frame
readback and the staging record's ABI, plus pre-driver admission checks.
"""
function check_queue_facade()
    @test_throws ArgumentError Backend.QueueBackend(device=:unavailable)
    @test_throws ArgumentError Backend.QueueBackend(device=(true,0x12))
    backend = Backend.QueueBackend(device=(0x1002,0x1234))
    foreign = Backend.QueueBackend(device=:intel)
    @test backend.device === (UInt32(0x1002),UInt32(0x1234))
    @test Backend.target_extent(backend) == GL.QUEUE_MAX_EXTENT
    @test_throws ModelError make_surface(backend,(0,4))
    @test_throws "extent exceeds the Vulkan vector profile" make_surface(backend,(GL.QUEUE_MAX_EXTENT[1]+1,1))
    canvas = Canvas(size=(6,4))
    frame = snapshot(canvas)
    transaction!(canvas) do edit
        rectangle!(edit,0,0,6,4;fill=Solid(0,1,0))
    end
    updated = snapshot(canvas)
    if Sys.islinux() || Sys.isfreebsd()
        handle = Backend.X11Window(Ptr{Cvoid}(UInt(0x61)),3)
        @test_throws "extent exceeds the Vulkan vector profile" Backend.window_surface(frame,backend,handle;
            size=(1,GL.QUEUE_MAX_EXTENT[2]+1))
    end

    readback_value = Ref{Union{Nothing,Image}}(nothing)
    pending = Ref(false)
    outcome = Ref(:timeout)
    release_allowed = Ref(false)
    calls = Tuple[]
    native = nothing
    function submit_draw!(plan; move=nothing)
        @test !pending[] && plan.backend === backend
        push!(calls,(:submit,plan.frame.revision))
        pending[] = true
        Backend.QueueSubmission{typeof(native),Frame}(native,plan.frame,:pending)
    end
    function submit_request!(owner,ticket)
        @test owner === backend
        return GL.submit_queue_request!(owner,ticket,pending[]) do plan,cancelled,request
            @test !cancelled()
            token = submit_draw!(plan)
            GL.accept_queue_request!(() -> nothing,request)
            return token
        end
    end
    function advance!(token,timeout)
        push!(calls,(:wait,timeout))
        token.state === :complete && return true
        @test pending[] && token.state === :pending
        outcome[] === :timeout && return false
        outcome[] === :error && error("fixture fence error")
        readback_value[] = rasterize(token.candidate)
        token.candidate = nothing
        token.state = :complete
        pending[] = false
        return true
    end
    function cancel_draw!(token)
        @test token.state === :pending
        token.candidate = nothing
        token.state = :cancelled
        pending[] = false
        push!(calls,(:cancel,))
        return nothing
    end
    function release!()
        push!(calls,(:release,))
        release_allowed[] || error("fixture release failed")
        @test !pending[]
        return nothing
    end
    staging = (;capacity_bytes=1024,peak_bytes=512,source_batches=8)
    phases = [(stage=:draw,gpu_ns=240.0)]
    native = QueueFacadeFixture((;submit_draw!,submit_request!,advance!,cancel_draw!,release!,
        capture=()->copy(readback_value[]),queue_pass_timings=()->copy(phases),
        queue_device_limits=()->(;extent=(1024,512)),
        queue_upload_staging_statistics=Returns(staging),
        queue_transfer_statistics=()->(;transfer_waits=3)))
    surface = Backend.QueueSurface(backend,native)
    another = Backend.QueueSurface(backend,native)
    plan = prepare(backend,frame)
    wrong_plan = prepare(foreign,frame)
    try
        @test_throws "foreign Vulkan queue plan or surface" submit!(backend,surface,wrong_plan)
        @test_throws "foreign Vulkan queue plan or surface" execute!(foreign,surface,plan)
        @test Backend.target_extent(surface) == (1024,512)
        @test Backend.pass_timings(surface) == phases
        @test Backend.upload_staging_record(surface,Val(3)) === (UInt64(1024),UInt64(512),UInt64(8))
        @test Backend.upload_staging_record(surface,Val(4)) === (UInt64(1024),UInt64(512),UInt64(8),UInt64(3))
        @test_throws "unsupported Vulkan staging record size" Backend.upload_staging_record(surface,Val(2))
        @test isempty(calls)
        draw = submit!(backend,surface,plan)
        @test !completed(draw) && last(calls) == (:wait,UInt64(0))
        @test_throws "Vulkan fence timed out" wait(draw;timeout=0.125)
        @test last(calls) == (:wait,UInt64(125_000_000))
        @test_throws ArgumentError wait(draw;timeout=Inf)
        request = Backend.request_frame!(surface,updated)
        @test Backend.preparation_statistics(surface).state === :queued
        @test_throws "foreign Vulkan preparation or surface" submit!(backend,another,request)
        @test isnothing(submit!(backend,surface,request))
        outcome[] = :complete
        @test wait(draw) === draw && completed(draw)
        initial = readback(surface)
        @test initial.data == rasterize(frame).data
        next = submit!(backend,surface,request)
        @test next.state === :pending && Backend.preparation_statistics(surface).state === :submitted
        cancel!(next)
        @test_throws "Vulkan submission is cancelled" wait(next)
        @test readback(surface).data == initial.data

        outcome[] = :error
        @test_throws "fixture fence error" execute!(backend,surface,plan)
        @test calls[end-1:end] == [(:wait,typemax(UInt64)),(:cancel,)]
        @test readback(surface).data == initial.data
        outcome[] = :complete
        @test execute!(backend,surface,plan) === surface
        fresh = snapshot(Canvas(size=(6,4)))
        abandoned = Backend.request_frame!(surface,fresh)
        @test_throws "fixture release failed" close(surface)
        @test GL.preparation_status(abandoned) === :queued
        release_allowed[] = true
        @test isnothing(close(surface))
        @test GL.preparation_status(abandoned) === :closed
        @test_throws "render queue is closed" Backend.request_frame!(surface,frame)
    finally
        close(wrong_plan)
        close(plan)
    end
end

"""
    check_request_move()

A [`FrameMove`](@ref) hint requested with a frame reaches the owner with exactly that frame. A newer
request without a hint, a withdrawn request and a consumed request all read `nothing`.
"""
function check_request_move()
    OB = Vellum.OpenGLBackend
    canvas = Canvas(size=(8,8))
    transaction!(canvas) do e
        rectangle!(e,0,0,4,4;fill=Solid(1,0,0))
    end
    first_frame = snapshot(canvas)
    transaction!(canvas) do e
        rectangle!(e,2,2,4,4;fill=Solid(0,1,0))
    end
    second_frame = snapshot(canvas)
    hint = Vellum.FrameMove((:drag,),(0.0,0.0,4.0,4.0),NTuple{4,Float64}[])
    requests = OB.QueueRequests()
    ticket = OB.request_frame!(requests,first_frame;move=hint)
    @test OB.request_move(ticket) === hint
    newer = OB.request_frame!(requests,second_frame)
    @test OB.request_move(newer) === nothing
    @test OB.request_move(ticket) === nothing  # superseded
    again = OB.request_frame!(requests,snapshot(canvas);move=hint)
    @test again === newer  # the same revision keeps its ticket and its original (absent) hint
    Vellum.cancel!(newer)
    @test OB.request_move(newer) === nothing
end
