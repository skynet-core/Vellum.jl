"""
    SurfaceTestBackend

Record surface, plan and submission ownership. `failure` selects the next
fault injected by the test, and `retain` enables a temporary plan pin.
"""
mutable struct SurfaceTestBackend <: Backend
    events::Vector{Symbol}
    failure::Symbol
    caps::Capabilities
    retain::Bool
end

"""
    SurfaceTestBackend(events, failure; caps, retain=false)

Create a scripted provider. The default renderer accepts solid path fills.
"""
SurfaceTestBackend(events,failure;caps=Capabilities(features=(:fill_path,:path_precision_1_256px)),retain=false) =
    SurfaceTestBackend(events,failure,caps,retain)

"""
    SurfaceTestTarget

An owned scripted surface with a pending token and last published revision.
"""
mutable struct SurfaceTestTarget <: Surface
    backend::SurfaceTestBackend
    size::Tuple{Int,Int}
    pending::Union{Nothing,Submission}
    revision::UInt64
end

"""
    Vellum.capabilities(backend::SurfaceTestBackend)

Read the capabilities declared by this test provider.
"""
Vellum.capabilities(backend::SurfaceTestBackend) = backend.caps

"""Record a surface allocation of the requested physical extent."""
function Vellum.make_surface(backend::SurfaceTestBackend, size)
    push!(backend.events, :allocate)
    return SurfaceTestTarget(backend,size,nothing,0)
end

"""Record execution and optionally raise a test driver error."""
function Vellum.execute!(backend::SurfaceTestBackend, surface::SurfaceTestTarget, ::PreparedFrame)
    push!(backend.events, :execute)
    backend.failure === :execute && error("execution failed")
    return surface
end

"""Return a fresh test image unless the driver failed during transfer."""
function Vellum.readback(surface::SurfaceTestTarget)
    push!(surface.backend.events, :readback)
    surface.backend.failure === :readback && error("readback failed")
    return new_image(surface.size...)
end

"""Record release of the caller's render target."""
Base.close(surface::SurfaceTestTarget) = (push!(surface.backend.events, :close); nothing)

"""
    SurfaceTestPin

A temporary plan pin used to inject a release fault after a submission.
"""
struct SurfaceTestPin
    backend::SurfaceTestBackend
end

"""
    Vellum.prepare_retention(backend::SurfaceTestBackend, ::Frame)

Record acquisition if the fixture enables temporary plan pins.
"""
function Vellum.prepare_retention(backend::SurfaceTestBackend,::Frame)
    backend.retain || return nothing
    push!(backend.events,:retain)
    return SurfaceTestPin(backend)
end

"""
    Base.close(pin::SurfaceTestPin)

Record release and optionally raise a failure from the provider's cleanup.
"""
function Base.close(pin::SurfaceTestPin)
    push!(pin.backend.events,:release)
    pin.backend.failure in (:release,:release_and_cancel) && error("plan release failed")
    return nothing
end

"""
    SurfaceTestSubmission

A pending frame revision for a scripted surface.
"""
struct SurfaceTestSubmission <: Submission
    surface::SurfaceTestTarget
    revision::UInt64
end

"""
    Vellum.submit!(backend::SurfaceTestBackend, surface::SurfaceTestTarget, plan::PreparedFrame)

Stage one revision or inject either submission failure or a busy surface.
"""
function Vellum.submit!(backend::SurfaceTestBackend,surface::SurfaceTestTarget,plan::PreparedFrame)
    push!(backend.events,:submit)
    backend.failure === :submit && error("submission failed")
    surface.pending === nothing || return nothing
    item = SurfaceTestSubmission(surface,plan.frame.revision)
    surface.pending = item
    return item
end

"""
    Vellum.cancel!(item::SurfaceTestSubmission)

Withdraw a pending revision and preserve the published revision. The test
may inject a cancellation failure after observing the request.
"""
function Vellum.cancel!(item::SurfaceTestSubmission)
    surface = item.surface
    push!(surface.backend.events,:cancel)
    surface.backend.failure === :release_and_cancel && error("cancellation failed")
    surface.pending = nothing
    return nothing
end

"""
    Base.wait(item::SurfaceTestSubmission)

Publish the scripted revision and retire the pending token.
"""
function Base.wait(item::SurfaceTestSubmission)
    surface = item.surface
    surface.revision = item.revision
    surface.pending = nothing
    return item
end

"""
    test_frame_submission_cleanup()

Verify that the one-shot submission releases its plan pin, and cancels a
staged token when that release fails.
"""
function test_frame_submission_cleanup()
    backend = SurfaceTestBackend(Symbol[],:none;retain=true)
    target = make_surface(backend,(8,8))
    canvas = Canvas(size=(8,8))
    transaction!(edit -> rectangle!(edit,1,1,4,4;fill=Solid(1,0,0)),canvas)
    first = snapshot(canvas)
    transaction!(edit -> rectangle!(edit,2,2,4,4;fill=Solid(0,0,1)),canvas)
    second = snapshot(canvas)
    initial = submit!(backend,target,first)
    @test target.pending === initial && target.revision == 0
    @test backend.events == [:allocate,:retain,:submit,:release]
    empty!(backend.events)
    @test submit!(backend,target,second) === nothing
    @test target.pending === initial && backend.events == [:retain,:submit,:release]
    wait(initial)
    @test target.revision == first.revision

    empty!(backend.events)
    backend.failure = :submit
    @test_throws "submission failed" submit!(backend,target,second)
    @test backend.events == [:retain,:submit,:release] && target.pending === nothing

    empty!(backend.events)
    backend.failure = :release
    @test_throws "plan release failed" submit!(backend,target,second)
    @test backend.events == [:retain,:submit,:release,:cancel]
    @test target.pending === nothing && target.revision == first.revision

    backend.failure = :none
    wait(submit!(backend,target,second))
    @test target.revision == second.revision && target.pending === nothing

    empty!(backend.events)
    backend.failure = :release_and_cancel
    @test_throws CompositeException submit!(backend,target,second)
    @test backend.events == [:retain,:submit,:release,:cancel]
    @test target.pending !== nothing && target.revision == second.revision
    backend.failure = :none
    cancel!(target.pending)
    close(target)
end

"""
    test_fallback_admission()

Check declared fallback requirements and exact cumulative budget accounting
before the adapter acquires any plan pins.
"""
function test_fallback_admission()
    paint = LinearGradient((0,0),(12,0),(GradientStop(0,Color(1,0,0)),GradientStop(1,Color(0,0,1))))
    frame = drawing(size=(24,16)) do edit
        rectangle!(edit,0,0,24,16;fill=Solid(1,1,1))
        rectangle!(edit,2,3,8,6;fill=paint)
        rectangle!(edit,12,3,8,6;fill=paint)
    end
    features = (:fill_path,:float64)
    supported = Capabilities(;features,rasterizable=(:fill_path,),fallback_features=(features...,:gradient),
        fallback_scratch_bytes=64,fallback_transfers=(:cpu_bitmap,:texture_upload))
    backend = SurfaceTestBackend(Symbol[],:none;caps=supported,retain=true)
    for mode in (:strict,:portable)
        @test_throws "requires gradient" prepare(backend,frame;policy=RenderPolicy(mode))
    end
    @test_throws "needs an explicit resolution" prepare(backend,frame;policy=RenderPolicy(:allow_rasterization))
    @test_throws "exceeds payload and scratch budget" prepare(backend,frame;
        policy=RenderPolicy(:allow_rasterization;raster_size=(8,4),byte_budget=383))
    @test isempty(backend.events)
    permitted = RenderPolicy(:allow_rasterization;raster_size=(8,4),byte_budget=384)
    plan = prepare(backend,frame;policy=permitted)
    @test backend.events == [:retain]
    try
        @test map(n -> n.action,plan.nodes) == (:native,:rasterize,:rasterize)
        @test map(entry -> entry.node,plan.report) == (frame.nodes[2].id,frame.nodes[3].id)
        for entry in plan.report
            @test (entry.requirement,entry.action,entry.resolution) == (:gradient,:rasterize,(8,4))
            @test (entry.payload_bytes,entry.scratch_bytes,entry.transfers) == (128,64,(:cpu_bitmap,:texture_upload))
        end
    finally
        close(plan)
    end
    @test backend.events == [:retain,:release]
    @test_throws ModelError Capabilities(max_image_size=(8,))
    @test_throws ModelError Capabilities(max_image_size=(8,0))
    @test_throws ModelError Capabilities(features=(1,))
    @test_throws ModelError Capabilities(fallback_scratch_bytes=-1)
    @test_throws ModelError RenderPolicy(:unknown)
    @test_throws ModelError RenderPolicy(:allow_rasterization;byte_budget=-1)
    @test_throws ModelError RenderPolicy(:allow_rasterization;raster_size=(typemax(Int64),2))

    tuple_frame = Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,Tuple(frame.nodes),frame.resources)
    @test portable_descriptor(frame) == portable_descriptor(tuple_frame)
    @test portable_descriptor((coordinates=(1.25f0,2.5f0),label="paint")) == (coordinates=(1.25f0,2.5f0),label="paint")
    @test_throws ModelError portable_descriptor((1f0,NaN32))
    @test_throws ModelError portable_descriptor(Ptr{Cvoid}(1))
end

"""Exercise the shared owner-thread scheduler with a real source lease and a scripted driver."""
function test_owner_request_scheduler()
    gl,tiles = Vellum.OpenGLBackend,Vellum.ImageTiles
    side = gl.RasterPages.SIDE
    tile = tiles.RgbaTile(side,side,repeat(UInt8[12,24,36,255],side^2))
    authority = tiles.OwnedTileRevision(side,side,(((0,0),tile),);tile_size=side)
    registry = tiles.RasterRegistry(namespace=61,source_bytes=tiles.retained_bytes(authority),
                                    max_assets=1,max_revisions=1,max_leases=2)
    descriptor,publication = tiles.publish_revision!(registry,authority)
    backend = gl.DesktopBackend(;raster_registry=registry)
    requests = gl.QueueRequests()
    canvas = Canvas(size=(side,side))
    earlier = snapshot(canvas)
    transaction!(canvas) do edit
        draw_image!(edit,resource!(edit,:image,descriptor),(0,0,side,side))
    end
    first = snapshot(canvas)
    transaction!(canvas) do edit
        rectangle!(edit,0,0,side/2,side;fill=Solid(1,0,0))
    end
    second = snapshot(canvas)
    try
        initial = gl.request_frame!(requests,first)
        @test gl.request_frame!(requests,first) === initial
        @test_throws "newer requested canvas revision" gl.request_frame!(requests,earlier)
        no_submit(args...) = error("busy or inadmissible request reached the driver")
        @test gl.submit_queue_request!(no_submit,backend,initial,true) === nothing
        @test gl.preparation_status(initial) === :queued
        incapable = SurfaceTestBackend(Symbol[],:none)
        @test_throws CapabilityError gl.submit_queue_request!(no_submit,incapable,initial,false)
        @test gl.preparation_status(initial) === :failed && registry.leases == 1

        rejected = gl.request_frame!(requests,first)
        @test gl.preparation_status(initial) === :superseded
        retention = Ref{tiles.RevisionLease}()
        @test_throws "driver rejected transfer" gl.submit_queue_request!(backend,rejected,false) do plan,cancelled,ticket
            retention[] = plan.retention
            @test registry.leases == 2 && !retention[].closed && !cancelled()
            @test gl.preparation_status(ticket) === :loading
            @test gl.submit_queue_request!(no_submit,backend,ticket,false) === nothing
            gl.accept_queue_request!(ticket;final=false) do
                error("driver rejected transfer")
            end
        end
        @test retention[].closed && registry.leases == 1 && gl.preparation_status(rejected) === :failed

        accepted = Symbol[]
        withdrawn = gl.request_frame!(requests,first)
        @test gl.submit_queue_request!(backend,withdrawn,false) do plan,cancelled,ticket
            retention[] = plan.retention
            gl.accept_queue_request!(() -> push!(accepted,:transfer),ticket;final=false)
            @test gl.preparation_status(ticket) === :loading
            fetch(Threads.@spawn cancel!(ticket))
            @test cancelled() && requests.frame === nothing
            gl.accept_queue_request!(() -> push!(accepted,:withdrawn_draw),ticket)
        end === nothing
        @test accepted == [:transfer] && retention[].closed && registry.leases == 1
        @test gl.preparation_status(withdrawn) === :cancelled

        superseded = gl.request_frame!(requests,first)
        replacement = Ref{gl.QueuePreparation}()
        @test gl.submit_queue_request!(backend,superseded,false) do plan,cancelled,ticket
            replacement[] = fetch(Threads.@spawn gl.request_frame!(requests,second))
            @test cancelled() && gl.preparation_status(ticket) === :superseded
            @test gl.preparation_statistics(requests) ==
                (;second.revision,state=:queued,running=true,queued=true,staged_bytes=0)
            @test gl.submit_queue_request!(no_submit,backend,replacement[],false) === nothing
            gl.accept_queue_request!(() -> push!(accepted,:superseded_draw),ticket)
        end === nothing
        @test gl.preparation_status(replacement[]) === :queued && registry.leases == 1

        ticket = replacement[]
        marker = gl.submit_queue_request!(backend,ticket,false) do plan,cancelled,current
            @test plan.frame === second && !cancelled()
            gl.accept_queue_request!(() -> push!(accepted,:draw),current)
            return :fence
        end
        @test marker === :fence && accepted == [:transfer,:draw] && registry.leases == 1
        @test gl.preparation_status(ticket) === :submitted
        cancel!(ticket)
        @test gl.preparation_status(ticket) === :submitted
        @test_throws "submitted" gl.submit_queue_request!(no_submit,backend,ticket,false)
        @test_throws "newer requested canvas revision" gl.request_frame!(requests,second)

        queued = gl.request_frame!(requests,drawing(size=(side,side)) do edit
            rectangle!(edit,0,0,side,side;fill=Solid(0,0,1))
        end)
        gl.close_queue_requests!(requests)
        @test requests.frame === nothing && gl.preparation_status(queued) === :closed
        @test gl.preparation_status(ticket) === :closed
        @test_throws "queue is closed" gl.request_frame!(requests,second)
    finally
        close(publication)
        close(registry)
    end
end

"""Construct device placements that cross the Float32 error limit at known extents."""
function device_precision_frames()
    extent = (16,8)
    image = Image(2,2)
    fill!(image,rgbx(88,120,156,255))
    placed = drawing(;size=extent) do edit
        configure!(edit;transform=Transform2D(2503,0,0,3,-5000+1/2048,1),sampling=:nearest)
        draw_image!(edit,resource!(edit,image),(0,0,2,2))
    end
    gradient = drawing(;size=extent) do edit
        offset = 2.0^20
        stops = (GradientStop(0,Color(1,0,0)),GradientStop(0.5,Color(0,1,0)),GradientStop(1,Color(0,0,1)))
        fill = LinearGradient((-offset+1/32,0),(offset+1/32,0),stops)
        rectangle!(edit,0,0,16,8;fill)
    end
    clipped = drawing(;size=extent) do edit
        clip(edit,rectangle_path(-2.0^20+1/32,0,2.0^20+6,8))
        rectangle!(edit,0,0,16,8;fill=Solid(1,0,0))
    end
    glyph = drawing(;size=extent) do edit
        font = resource!(edit,:font,FontData("Liberation Sans",read(joinpath(@__DIR__,"fixtures","LiberationSans-Regular.ttf"))))
        configure!(edit;font,font_size=6)
        draw_text!(edit,"A",(2.0^20+1/32,5);glyphs=((0x24,0.0,0.0,0),))
    end
    return (;placed,gradient,clipped,glyph)
end

"""Check desktop quantization against the same placements passed to GLX and GTK."""
function test_device_coordinate_bounds()
    gpu = Vellum.OpenGLBackend
    (;placed,gradient,clipped,glyph) = device_precision_frames()
    node = only(placed.nodes)
    unit = gpu.image_placement(node,placed,Transform2D())
    doubled = gpu.image_placement(node,placed,Transform2D(2,0,0,2))
    @test gpu.device_image_matrix(unit,node.id)[1] == 2503f0
    @test_throws CapabilityError(node.id,:device_image_precision) gpu.device_image_matrix(doubled,node.id)
    node = only(gradient.nodes)
    state = node.operation.state
    @test_throws CapabilityError(node.id,:device_gradient_precision) gpu.device_gradient(state.fill,state,Transform2D(),(16,8),node.id)
    node = only(clipped.nodes)
    clip = only(node.operation.state.clips)
    geom = gpu.device_geometry(clip.path,clip.transform,clip.winding)
    @test_throws CapabilityError(node.id,:device_clip_precision) gpu.device_contours(geom,node.id,:device_clip_precision)
    node = only(glyph.nodes)
    geom = gpu.node_geometry(node,glyph,Transform2D())
    @test_throws CapabilityError(node.id,:device_glyph_precision) gpu.device_contours(geom,node.id,:device_glyph_precision)
end

"""Check the shared portable scene at native and double physical resolution."""
function test_drawing_contract(; backend=nothing, edge_tolerance=1)
    @testset "Portable scene at native and double resolution" begin
        frame = drawing_contract_frame()
        for scale in (1,2)
            image = rasterize(frame; backend, size=frame.size .* scale)
            for (x,y,expected) in drawing_contract_probes()
                actual = image[y*scale+1,x*scale+1]
                @test all(abs(Int(getfield(actual,c))-Int(getfield(expected,c))) <= 1 for c in 1:4)
            end
            x,y,expected = drawing_contract_edge(scale)
            actual = image[y*scale+1,x*scale+1]
            @test all(abs(Int(getfield(actual,c))-Int(getfield(expected,c))) <= edge_tolerance for c in 1:4)
            # The two captured glyphs must occupy both halves of their reference region.
            for columns in (66:76,78:87)
                @test any(image[y,x].r < 96 for y in (11scale):(22scale),
                          x in (first(columns)*scale):(last(columns)*scale))
            end
        end
    end
end

"""Test backend dispatch, explicit pixel transfers and cleanup after driver errors."""
function test_surfaces()
    @testset "Frame submission cleanup and retry" test_frame_submission_cleanup()
    @testset "Portable fallback admission" test_fallback_admission()
    @testset "Physical coordinate precision" test_device_coordinate_bounds()
    @testset "Immediate pixels and retained drawing state" begin
        image = Image(10, 6)
        ctx = Context(image)
        clip_path = new_path()
        rect(clip_path, 0, 0, 6, 6)
        translate(ctx, 2, 0)
        clip(ctx, clip_path)
        resetTransform(ctx)
        rings = new_path()
        rect(rings, 0, 0, 10, 6)
        rect(rings, 4, 2, 2, 2)
        ctx.fillStyle = rgba(255, 0, 0, 128)
        fill(ctx, rings, EvenOdd)
        @test ctx.image === image
        @test image[2, 3] == rgbx(128, 0, 0, 128)
        @test image[3, 5] == rgbx(0, 0, 0, 0)
        @test image[2, 2] == rgbx(0, 0, 0, 0)

        canvas = Canvas(size=(10, 6))
        transaction!(canvas) do edit
            configure!(edit; transform=Transform2D(1, 0, 0, 1, 2, 0))
            clip(edit, rectangle_path(0, 0, 6, 6))
            configure!(edit; transform=Transform2D(), fill=Solid(1, 0, 0, 128/255))
            path = PathData((rectangle_path(0, 0, 10, 6).commands...,
                             rectangle_path(4, 2, 2, 2).commands...))
            draw(edit, path; winding=:evenodd)
        end
        frame = snapshot(canvas)
        @test rasterize(frame).data == image.data
        image[2, 3] = rgbx(0, 255, 0, 255)
        @test ctx.image[2, 3] == image[2, 3]
        transaction!(canvas) do edit
            rectangle!(edit, 0, 0, 10, 6; fill=Solid(0, 0, 1))
        end
        @test rasterize(snapshot(canvas))[2, 3] == rgbx(0, 0, 255, 255)
        @test rasterize(frame)[2, 3] == rgbx(128, 0, 0, 128)
    end
    @testset "Surface ownership at the drawing API" begin
        frame = drawing(size=(8,4)) do edit
            rectangle!(edit,0,0,2,3;fill=Solid(1,0,0))
        end
        backend = SurfaceTestBackend(Symbol[], :none)
        surface = render(frame; backend)
        @test backend.events == [:allocate,:execute]
        close(surface)
        empty!(backend.events)
        @test size(rasterize(frame; backend, size=(16,8))) == (8,16)
        @test backend.events == [:allocate,:execute,:readback,:close]
        for (failure, expected) in ((:execute, [:allocate,:execute,:close]),
                                    (:readback, [:allocate,:execute,:readback,:close]))
            backend = SurfaceTestBackend(Symbol[],failure)
            @test_throws ErrorException rasterize(frame; backend)
            @test backend.events == expected
        end
        cpu = CPUBackend.Renderer()
        try
            surface = render(frame; backend=cpu)
            image = readback(surface)
            fill!(image, rgba(0,0,0,0))
            @test readback(surface)[1,1] == rgbx(255,0,0,255)
            close(surface)
        finally
            close(cpu)
        end
    end
end
