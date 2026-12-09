module NativeBridgeTests

using Libdl, Test, Vellum
import ..InterruptedRaster

const GL = Vellum.OpenGLBackend
const VK = Vellum.VulkanBackend
const Pages = GL.RasterPages
const Upload = GL.RasterAssets.Upload
const Tiles = Vellum.ImageTiles

"""Script native return codes and record arguments at the Julia-to-C boundary."""
mutable struct Driver
    status::Dict{Symbol,Cint}
    calls::Vector{Tuple}
    missing::Set{Symbol}
    combined_budget::Csize_t
end

# The startup and profile ABI has no caller context. Keep the fixture rooted
# during this serial suite. All callbacks are ordinary C pointers.
const ACTIVE = Ref{Driver}()
driver(handle) = unsafe_pointer_to_objref(handle)::Driver

function record(d, operation, args...)
    push!(d.calls,(operation,args...))
    return get(d.status,operation,Cint(0))
end

function open_target(kind, words, count, vendor, product, epoch, args...)
    d = ACTIVE[]
    status = record(d,kind,count,vendor,product,epoch,unsafe_load(words,4),args...)
    return status == 0 ? pointer_from_objref(d) : C_NULL
end

open_plain(words,count,vendor,product,epoch) = open_target(:open,words,count,vendor,product,epoch)
open_egl(words,count,vendor,product,epoch) = open_target(:open_egl,words,count,vendor,product,epoch)
open_bound(words,count,vendor,product,epoch,display,window) =
    open_target(:open_bound,words,count,vendor,product,epoch,display,window)

upload_data(ptr,count) = [(item.slot,item.bytes,unsafe_load(item.pixels))
                          for item in (unsafe_load(ptr,i) for i in 1:Int(count))]

open_raster(words,count,vendor,product,epoch,egl,uploads,length) =
    open_target(:open_raster,words,count,vendor,product,epoch,egl,upload_data(uploads,length))

function submit_target(handle, words, count, base, token)
    unsafe_store!(token,base+UInt64(100))
    return record(driver(handle),:submit,base,unsafe_load(words,4))
end

function submit_uploaded(kind,handle,words,count,base,token,uploads,length)
    unsafe_store!(token,base+UInt64(100))
    return record(driver(handle),kind,base,unsafe_load(words,4),upload_data(uploads,length))
end

submit_raster(args...) = submit_uploaded(:submit_raster,args...)
submit_latest(args...) = submit_uploaded(:submit_latest,args...)

wait_target(handle,token,timeout) = record(driver(handle),:wait,token,timeout)
abandon_target(handle,token) = record(driver(handle),:abandon,token)
close_target(handle) = record(driver(handle),:close)

function pixels_target(handle, output, count)
    for i in 1:Int(count)
        unsafe_store!(output,UInt8(i % 4 == 0 ? 255 : 16),i)
    end
    return record(driver(handle),:pixels,count)
end

function stats_target(handle, output, count)
    for i in 1:Int(count)
        unsafe_store!(output,UInt64(i),i)
    end
    return record(driver(handle),:stats,count)
end

draw_target(handle,width,height,refresh) = record(driver(handle),:draw,width,height,refresh)
present_target(handle,width,height) = record(driver(handle),:present,width,height)
target_extent() = UInt32((1920 << 16) | 1080)
blur_radius() = UInt32(32)
page_slots() = Cuint(Pages.EXTENDED_CAPACITY)
stream_capacity() = Cuint(Pages.STREAM_ACTIVE)
layer_capacity() = Cuint(Pages.LAYER_ACTIVE)
combined_capacity() = ACTIVE[].combined_budget
begin_stream(handle,words,count,base) = record(driver(handle),:begin,base,unsafe_load(words,4))
stream_pages(handle,uploads,count) = record(driver(handle),:transfer,upload_data(uploads,count))
abort_stream(handle) = record(driver(handle),:abort)

function finish_stream(kind,handle,token,uploads,count)
    unsafe_store!(token,UInt64(901))
    return record(driver(handle),kind,upload_data(uploads,count))
end

finish_split(handle,token,uploads,count) = finish_stream(:finish,handle,token,uploads,count)
finish_combined(handle,token,uploads,count) = finish_stream(:combined,handle,token,uploads,count)

const COMMON = (;
    open=@cfunction(open_plain,Ptr{Cvoid},(Ptr{Cdouble},Csize_t,UInt32,UInt32,UInt32)),
    submit=@cfunction(submit_target,Cint,(Ptr{Cvoid},Ptr{Cdouble},Csize_t,UInt64,Ptr{UInt64})),
    wait=@cfunction(wait_target,Cint,(Ptr{Cvoid},UInt64,UInt64)),
    abandon=@cfunction(abandon_target,Cint,(Ptr{Cvoid},UInt64)),
    close=@cfunction(close_target,Cint,(Ptr{Cvoid},)),
    pixels=@cfunction(pixels_target,Cint,(Ptr{Cvoid},Ptr{UInt8},Csize_t)),
    stats=@cfunction(stats_target,Cint,(Ptr{Cvoid},Ptr{UInt64},Csize_t)),
    target_extent=@cfunction(target_extent,UInt32,()),
    box_blur_radius=@cfunction(blur_radius,UInt32,()),
    page_cache_slots=@cfunction(page_slots,Cuint,()),
    submit_raster=@cfunction(submit_raster,Cint,(Ptr{Cvoid},Ptr{Cdouble},Csize_t,UInt64,Ptr{UInt64},Ptr{Upload},Csize_t)))
const OPENGL = (;
    open_window=@cfunction(open_egl,Ptr{Cvoid},(Ptr{Cdouble},Csize_t,UInt32,UInt32,UInt32)),
    open_raster=@cfunction(open_raster,Ptr{Cvoid},(Ptr{Cdouble},Csize_t,UInt32,UInt32,UInt32,Cuchar,Ptr{Upload},Csize_t)),
    submit_latest=@cfunction(submit_latest,Cint,(Ptr{Cvoid},Ptr{Cdouble},Csize_t,UInt64,Ptr{UInt64},Ptr{Upload},Csize_t)),
    draw_window=@cfunction(draw_target,Cint,(Ptr{Cvoid},Cint,Cint,Cuchar)),
    window_stats=COMMON.stats)
const VULKAN = (;
    open_stream=@cfunction(open_bound,Ptr{Cvoid},(Ptr{Cdouble},Csize_t,UInt32,UInt32,UInt32,Ptr{Cvoid},Ptr{Cvoid})),
    stream_capacity=@cfunction(stream_capacity,Cuint,()),
    layer_stream_capacity=@cfunction(layer_capacity,Cuint,()),
    combined_source_capacity=@cfunction(combined_capacity,Csize_t,()),
    begin_stream=@cfunction(begin_stream,Cint,(Ptr{Cvoid},Ptr{Cdouble},Csize_t,UInt64)),
    stream_pages=@cfunction(stream_pages,Cint,(Ptr{Cvoid},Ptr{Upload},Csize_t)),
    finish_stream=@cfunction(finish_split,Cint,(Ptr{Cvoid},Ptr{UInt64},Ptr{Upload},Csize_t)),
    finish_stream_combined=@cfunction(finish_combined,Cint,(Ptr{Cvoid},Ptr{UInt64},Ptr{Upload},Csize_t)),
    abort_stream=@cfunction(abort_stream,Cint,(Ptr{Cvoid},)),
    present=@cfunction(present_target,Cint,(Ptr{Cvoid},UInt32,UInt32)),
    window_stats=COMMON.stats, diagnostics=COMMON.stats, upload_staging=COMMON.stats)

function lookup(_, name)
    name in ACTIVE[].missing && return C_NULL
    word = String(name)
    specific = startswith(word,"vetra_vector_") ? OPENGL : VULKAN
    entry = Symbol(replace(word,r"^vetra_(vector|vulkan)_" => ""))
    return get(specific,entry,get(COMMON,entry,C_NULL))
end

calls(d,operation) = filter(call -> first(call) === operation,d.calls)

function solid_revision(canvas)
    transaction!(canvas) do e
        rectangle!(e,0,0,4,4;fill=Solid(1,0,0))
    end
    return snapshot(canvas)
end

function workspace(f,backend,frames)
    d = Driver(Dict{Symbol,Cint}(),Tuple[],Set{Symbol}(),Csize_t(Pages.STREAM_BATCH_BYTES))
    ACTIVE[] = d
    surface = make_surface(backend,first(frames).size)
    plans = map(frame -> prepare(backend,frame),frames)
    try
        f(d,surface,plans...)
    finally
        empty!(d.status)
        close(surface)
        foreach(close,plans)
    end
end

"""Inject startup, submission, capture, fence, window and teardown outcomes."""
function lifecycle(lib)
    backend = GL.Backend(lib,0x1002,0x1234)
    canvas = Canvas(size=(8,8))
    first_frame = solid_revision(canvas)
    second_frame = solid_revision(canvas)
    third_frame = solid_revision(canvas)
    workspace(backend,(first_frame,second_frame,third_frame)) do d,surface,first,second,third
        @test GL.bridge_profile(lib,:opengl;lookup) == (;extent=GL.MAX_EXTENT,radius=GL.BoxBlurPlan.MAX_RADIUS)
        @test GL.bridge_profile(lib,:vulkan).extent == Pages.COMPACT_EXTENT
        @test_throws ArgumentError readback(surface)
        push!(d.missing,:vetra_vector_wait)
        @test_throws "missing vetra_vector_wait" GL.initialize!(surface,backend,first;lookup)
        @test isempty(d.calls)
        empty!(d.missing)
        d.status[:open] = 2
        @test_throws "startup rejected" GL.initialize!(surface,backend,first;lookup)
        @test surface.session === nothing && surface.committed === nothing && !surface.preparing
        @test GL.initialize!(surface,backend,first;lookup,current_context=true) === surface
        @test only(calls(d,:open_egl))[3:4] == (backend.vendor,backend.product)
        @test GL.page_cache_statistics(surface).retains_inactive
        @test GL.preparation_statistics(surface).state === :idle
        @test GL.statistics(surface).dispatches == 4
        pixels = GL.readback(surface)
        @test pixels.data == repeat(UInt8[16,16,16,255],64)
        pixels.data[1] = 0
        @test readback(surface).data[1] == 16
        d.status[:pixels] = 5
        @test_throws ArgumentError readback(surface)
        d.status[:pixels] = 4
        @test_throws "capture failed" readback(surface)
        @test_throws ArgumentError submit!(backend,surface,third)
        for status in (2,5,4)
            d.status[:submit] = status
            @test_throws (status == 4 ? ErrorException : ArgumentError) submit!(backend,surface,second)
            @test surface.valid && surface.item === nothing && surface.committed === first_frame && !surface.preparing
        end
        d.status[:submit] = 0
        item = submit!(backend,surface,second)
        @test last(d.calls) == (:submit,first_frame.revision,second_frame.revision)
        @test_throws ArgumentError submit!(backend,surface,second)
        @test_throws ArgumentError readback(surface)
        d.status[:wait] = 1
        @test !completed(item)
        @test last(d.calls) == (:wait,item.value,0)
        @test_throws "fence timed out" wait(item)
        @test last(d.calls) == (:wait,item.value,GL.WAIT_NS)
        d.status[:wait] = 5
        @test_throws ArgumentError wait(item)
        @test surface.committed === first_frame && surface.item === item
        d.status[:wait] = 0
        @test wait(item) === item && completed(item) && surface.committed === second_frame
        @test_throws ArgumentError cancel!(item)
        for (status,result) in ((0,:drawn),(1,:busy),(6,:unchanged),(7,:suspended),(8,:transition))
            d.status[:draw] = status
            @test GL.draw_window!(surface,(16,8);refresh=true) === result
            @test last(d.calls) == (:draw,16,8,1)
        end
        @test GL.window_statistics(surface).fence_tracked == 7
        @test_throws ArgumentError GL.draw_window!(surface,(-1,0))
        for status in (2,5)
            d.status[:draw] = status
            @test_throws ArgumentError GL.draw_window!(surface,(8,8))
        end
        pending = submit!(backend,surface,third)
        d.status[:close] = 1
        @test_throws "close failed" close(surface)
        @test surface.item === pending && surface.committed === second_frame && !surface.closed
        d.status[:close] = 0
        close(surface)
        close(surface)
        @test length(calls(d,:close)) == 2
        @test !completed(pending) && pending.state === :cancelled && surface.session === nothing && surface.closed
        @test_throws ArgumentError readback(surface)
    end
    for fault in (:wait,:abandon,:submit,:draw)
        workspace(backend,(first_frame,second_frame)) do d,surface,first,second
            GL.initialize!(surface,backend,first;lookup)
            d.status[fault] = 3
            if fault === :submit
                @test_throws "submission failed" submit!(backend,surface,second)
            elseif fault === :draw
                @test_throws "window draw failed" GL.draw_window!(surface,(8,8))
            else
                item = submit!(backend,surface,second)
                if fault === :wait
                    @test_throws "fence failed" completed(item)
                    @test item.state === :failed && !completed(item)
                else
                    @test_throws "cancellation failed" cancel!(item)
                    @test surface.valid && surface.item === item && item.state === :pending
                    d.status[:abandon] = 0
                    cancel!(item)
                    cancel!(item)
                    @test item.state === :cancelled && length(calls(d,:abandon)) == 2
                end
            end
            @test !surface.valid && surface.item === nothing && surface.committed === first_frame
            @test_throws ArgumentError submit!(backend,surface,second)
        end
    end
end

"""Verify staged dense pixels remain valid across both raster ABI calls."""
function dense_upload(lib)
    backend = GL.Backend(lib,0x1002,0x1234)
    canvas = Canvas(size=(8,8))
    function revision(value)
        transaction!(canvas) do e
            img = Image(2,2,repeat(UInt8[value,0,0,255],4))
            draw_image!(e,resource!(e,img),(0,0,8,8))
        end
        return snapshot(canvas)
    end
    frames = (revision(16),revision(64))
    workspace(backend,frames) do d,surface,first,second
        GL.initialize!(surface,backend,first;lookup)
        @test only(last(only(calls(d,:open_raster))))[2:3] == (16,16)
        item = submit!(backend,surface,second)
        @test only(last(only(calls(d,:submit_raster))))[2:3] == (16,64)
        @test completed(item) && surface.committed === last(frames)
    end
end

"""Wait for a specific preparation result and report the observed state on timeout."""
function await_preparation(ticket,expected)
    timedwait(() -> GL.preparation_status(ticket) === expected,15) === :ok ||
        error("expected $expected preparation, got $(GL.preparation_status(ticket))")
    return nothing
end

"""Exercise worker generations, independent staging memory and retryable native rejection."""
function source_worker(lib)
    side = Pages.SIDE
    extent = (side,side)
    tile = Tiles.RgbaTile(side,side,repeat(UInt8[40,80,120,255],side^2))
    source = InterruptedRaster(Tiles.OwnedTileRevision(extent...,(((0,0),tile),);tile_size=side),true,Int[],1)
    registry = Tiles.RasterRegistry(namespace=27,source_bytes=Tiles.retained_bytes(source),
                                    max_assets=1,max_revisions=1,max_leases=8)
    descriptor,publication = Tiles.publish_revision!(registry,source)
    backend = GL.Backend(lib,0x1002,0x1234;raster_registry=registry)
    canvas = Canvas(;size=extent)
    before = solid_revision(canvas)
    transaction!(canvas) do edit
        draw_image!(edit,resource!(edit,:image,descriptor),(0,0,extent...))
    end
    older = snapshot(canvas)
    newer = solid_revision(canvas)
    withdrawn = solid_revision(canvas)
    last_frame = solid_revision(canvas)
    try
        workspace(backend,(before,)) do d,surface,initial_plan
            GL.initialize!(surface,backend,initial_plan;lookup)
            pool = Threads.threadpool() === :interactive ? :default : :interactive
            if Threads.nthreads(pool) == 0
                @test_throws "asynchronous GPU preparation" GL.request_frame!(surface,older)
                return
            end
            @test_throws "newer revision" GL.request_frame!(surface,before)
            failed = GL.request_frame!(surface,older)
            await_preparation(failed,:failed)
            @test_throws "injected tile read failure" submit!(backend,surface,failed)
            @test isempty(calls(d,:submit_latest)) && surface.committed === before
            @test registry.leases == 1 && GL.preparation_statistics(surface).staged_bytes == 0

            source.fail = false
            entered,release = Channel{Int}(1),Channel{Nothing}(1)
            block_at = length(source.reads)+1
            source.on_read = count -> begin
                if count == block_at
                    put!(entered,Threads.threadid())
                    take!(release)
                end
            end
            local current
            obsolete = GL.request_frame!(surface,older)
            try
                arrived() = isready(entered) || GL.preparation_status(obsolete) === :failed
                timedwait(arrived,15) === :ok || error("the tile reader did not start")
                isready(entered) || submit!(backend,surface,obsolete)
                @test take!(entered) != Threads.threadid()
                @test GL.request_frame!(surface,older) === obsolete
                @test submit!(backend,surface,obsolete) === nothing
                current = GL.request_frame!(surface,newer)
                @test GL.preparation_status(obsolete) === :superseded
                @test_throws "superseded" submit!(backend,surface,obsolete)
                @test_throws "older than" GL.request_frame!(surface,older)
                cancel!(obsolete)
                @test GL.preparation_statistics(surface) ==
                    (;newer.revision,state=:queued,running=true,queued=true,staged_bytes=0)
            finally
                put!(release,nothing)
            end

            await_preparation(current,:ready)
            @test length(source.reads) == 3 && registry.leases == 1
            @test GL.preparation_statistics(surface).staged_bytes == 4prod(extent)
            d.status[:submit_latest] = 5
            @test_throws ArgumentError submit!(backend,surface,current)
            @test GL.preparation_status(current) === :ready && surface.committed === before
            @test GL.preparation_statistics(surface).staged_bytes == 4prod(extent)
            d.status[:submit_latest] = 0
            item = submit!(backend,surface,current)
            @test GL.preparation_status(current) === :submitted && surface.committed === before
            @test submit!(backend,surface,current) === nothing
            @test wait(item) === item && surface.committed === newer
            @test_throws "submitted" submit!(backend,surface,current)
            attempts = calls(d,:submit_latest)
            @test length(attempts) == 2 && first(attempts) == last(attempts)
            @test first(attempts)[2:3] == (before.revision,newer.revision)
            @test only(last(first(attempts)))[2:3] == (4prod(extent),40)

            cancelled = GL.request_frame!(surface,withdrawn)
            await_preparation(cancelled,:ready)
            @test length(source.reads) == 3 && GL.preparation_statistics(surface).staged_bytes == 0
            cancel!(cancelled)
            cancel!(cancelled)
            @test GL.preparation_status(cancelled) === :cancelled
            @test_throws "cancelled" submit!(backend,surface,cancelled)
            @test length(calls(d,:submit_latest)) == 2

            fatal = GL.request_frame!(surface,last_frame)
            await_preparation(fatal,:ready)
            d.status[:submit_latest] = 3
            @test_throws "submission failed" submit!(backend,surface,fatal)
            @test GL.preparation_status(fatal) === :superseded
            @test !surface.valid && surface.committed === newer && surface.item === nothing
            close(surface)
            @test GL.preparation_status(fatal) === :closed
            @test_throws ArgumentError GL.request_frame!(surface,last_frame)
            @test registry.leases == 1
        end
    finally
        close(publication)
        close(registry)
    end
end

"""Check that partial streamed transfers abort without publishing the candidate."""
function streaming(lib)
    side = Pages.SIDE
    extent = (13side,10side)
    tile = Tiles.RgbaTile(side,side,repeat(UInt8[40,80,120,255],side^2))
    tiles = (((x,y),tile) for y in 0:9 for x in 0:12)
    source = InterruptedRaster(Tiles.OwnedTileRevision(extent...,tiles;tile_size=side),true,Int[],130)
    registry = Tiles.RasterRegistry(namespace=21,source_bytes=8 * Pages.STREAM_BATCH_BYTES,
                                    max_assets=1,max_revisions=1,max_leases=8)
    descriptor,pin = Tiles.publish_revision!(registry,source)
    backend = VK.Backend(lib,0x1002,0x1234;raster_registry=registry)
    backend.source_pool = :streamed_8k
    backend.extent = GL.MAX_EXTENT
    canvas = Canvas(size=extent)
    initial = solid_revision(canvas)
    transaction!(canvas) do e
        draw_image!(e,resource!(e,:image,descriptor),(0,0,extent...))
    end
    streamed = snapshot(canvas)
    resident = solid_revision(canvas)
    try
        workspace(backend,(initial,streamed,resident)) do d,surface,first,second,third
            @test GL.check_stream_bridge(lib,:streamed_8k;lookup) === nothing
            @test GL.check_stream_bridge(lib,:streamed_layers;lookup) === nothing
            @test_throws ArgumentError GL.check_stream_bridge(lib,:streamed_8k)
            d.status[:begin] = 2
            @test_throws ArgumentError GL.initialize!(surface,backend,first;lookup)
            @test surface.session === nothing && surface.committed === nothing && !surface.preparing
            @test length(calls(d,:close)) == 1 && isempty(calls(d,:abort))
            d.status[:begin] = 0
            GL.initialize!(surface,backend,first;lookup)
            @test GL.combined_source_capacity(surface) == Pages.STREAM_BATCH_BYTES
            push!(d.missing,:vetra_vulkan_finish_stream_combined)
            @test GL.combined_source_capacity(surface) == 0
            empty!(d.missing)
            @test VK.statistics(surface).gpu_ns == 2
            @test VK.upload_staging_statistics(surface).source_batches == 3
            @test_throws "injected tile read failure" submit!(backend,surface,second)
            @test length(source.reads) == 130
            @test length(last(only(calls(d,:transfer)))) == 128
            @test last(d.calls) == (:abort,)
            @test surface.valid && surface.item === nothing && surface.committed === initial
            @test GL.page_cache_statistics(surface).active == 0
            source.fail = false
            d.status[:transfer] = 2
            @test_throws ArgumentError submit!(backend,surface,second)
            @test last(d.calls) == (:abort,) && surface.valid && surface.committed === initial
            d.status[:transfer] = 0
            d.status[:finish] = 2
            @test_throws ArgumentError submit!(backend,surface,second)
            @test last(d.calls) == (:abort,) && surface.valid && surface.committed === initial
            d.status[:finish] = 0
            item = submit!(backend,surface,second)
            @test length.(last.(calls(d,:transfer)[end-1:end])) == [128,2]
            @test sum(upload -> upload[2],last(calls(d,:transfer)[end-1])) == Pages.STREAM_BATCH_BYTES
            @test all(upload -> upload[3] == 40,last(last(calls(d,:transfer))))
            @test surface.committed === initial && wait(item) === item && surface.committed === streamed
            @test GL.page_cache_statistics(surface).active == 130
            empty!(source.reads)
            @test wait(submit!(backend,surface,third)).state === :complete
            @test isempty(source.reads) && last(calls(d,:submit))[2] == streamed.revision
            for (status,result) in ((0,:accepted),(1,:busy),(5,:unchanged),(6,:resize),(7,:suspended))
                d.status[:present] = status
                @test VK.present!(surface,(16,8)) === result
            end
            @test Base.first(values(VK.window_statistics(surface))) == 1
        end
        source.fail = false
        small = Canvas(size=(side,side))
        before = solid_revision(small)
        transaction!(small) do e
            configure!(e;sampling=:nearest)
            draw_image!(e,resource!(e,:image,descriptor),(0,0,side,side);source=(0,0,side,side))
        end
        after = snapshot(small)
        workspace(backend,(before,after)) do d,surface,first,second
            GL.initialize!(surface,backend,first;lookup)
            @test wait(submit!(backend,surface,second)).state === :complete
            @test length(last(only(calls(d,:combined)))) == 1
            @test isempty(calls(d,:transfer))
        end
    finally
        close(pin)
    end
end

function run()
    lib = Libdl.dlpath("libjulia")
    @testset "Native bridge lifecycle" lifecycle(lib)
    @testset "Native bridge raster ABI" dense_upload(lib)
    @testset "Native bridge source worker" source_worker(lib)
    @testset "Native bridge streaming" streaming(lib)
end

end
