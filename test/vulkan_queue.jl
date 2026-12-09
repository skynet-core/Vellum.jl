using Vellum, Test

"""Maximum wait in seconds for a queue fixture on a cold software driver."""
const QUEUE_TEST_TIMEOUT = 120

"""Wait for a queue fixture, allowing cold shader compilation on software drivers."""
wait_for_queue(token) = wait(token;timeout=QUEUE_TEST_TIMEOUT)

"""
    check_queue_vectors()

Draw the portable contract on a real Vulkan compute queue and check every channel and the pending-frame lifecycle.
"""
function check_queue_vectors()
    vk = Vellum.VulkanBackend
    @test_throws ArgumentError vk.QueueBackend(device=:unknown)
    @test_throws ArgumentError vk.QueueBackend(device=(true,1))
    @test_throws ArgumentError vk.QueueBackend(source_pool=:unknown)
    @test_throws ArgumentError make_surface(vk.QueueBackend(),(4097,1))
    frame = drawing_contract_frame()
    reference = rasterize(frame)
    backend = vk.QueueBackend()
    @test vk.target_extent(backend) == (4096,4096)
    @test vk.box_blur_radius(backend) == 24
    s = make_surface(backend,frame.size)
    try
        limits = vk.device_limits(s)
        @test vk.target_extent(s) == min.(limits.dispatch_extent,vk.target_extent(backend))
        @test all(Int.(frame.size) .<= limits.extent)
        @test limits.max_storage_bytes >= vk.MAX_ATLAS_BYTES && limits.storage_bindings >= 4
        @test vk.upload_staging_statistics(s) == (capacity_bytes=0,peak_bytes=0,source_batches=0)
        @test vk.transfer_statistics(s) == (source_copy_bytes=0,atlas_copy_bytes=0,transfer_waits=0,
                                           submit_ns=0,gpu_ns=nothing)
        allocation = vk.allocation_statistics(s)
        @test allocation.allocated_buffer_bytes >= allocation.logical_buffer_bytes > 0
        @test allocation.atlas_bytes > 0 && allocation.streamed_page_bytes == 0
        @test_throws ArgumentError readback(s)
        token = submit!(backend,s,frame)
        @test vk.statistics(s).pending
        @test_throws ArgumentError submit!(backend,s,frame)
        @test_throws ArgumentError readback(s)
        @test wait_for_queue(token) === token && completed(token)
        @test wait(token) === token
        check_resident_pixels(s,reference)
        stats = vk.statistics(s)
        @test stats.frames == 1 && !stats.pending && !isempty(stats.renderer)
        @test stats.revision == frame.revision
        transfers = vk.transfer_statistics(s)
        @test transfers.submit_ns > 0 && transfers.gpu_ns == stats.gpu_ns
        @test vk.pass_timings(s) === nothing
        @test transfers.source_copy_bytes == stats.uploaded_bytes
        @test isnothing(stats.gpu_ns) == iszero(stats.timestamp_valid_bits)
        if stats.gpu_ns !== nothing
            @test stats.gpu_ns > 0 && stats.timestamp_period_ns > 0
        end
        @test rasterize(frame;target=:vulkan,device=stats.pci).data == readback(s).data
        withenv("DISPLAY"=>nothing,"WAYLAND_DISPLAY"=>nothing,"WAYLAND_SOCKET"=>nothing) do
            @test rasterize(frame;target=:vulkan).data == readback(s).data
        end
        @test_throws ArgumentError make_surface(vk.QueueBackend(device=(0xfffffffe,0xfffffffe)),frame.size)
        for f in (queue_paints_frame(),frame)
            wait_for_queue(submit!(backend,s,f))
            check_resident_pixels(s,rasterize(f;size=Int.(frame.size)))
        end
        empty_frame = snapshot(Canvas(size=frame.size))
        discarded = submit!(backend,s,empty_frame)
        check_resident_pixels(s,reference)
        cancel!(discarded)
        cancel!(discarded)
        @test !completed(discarded)
        @test_throws ArgumentError wait(discarded)
        check_resident_pixels(s,reference)
        replacement = submit!(backend,s,empty_frame)
        @test timedwait(()->completed(replacement),QUEUE_TEST_TIMEOUT;pollint=0.001) === :ok
        @test all(iszero,readback(s).data)
        @test vk.statistics(s).frames == 4
        pending = submit!(backend,s,frame)
        close(s)
        @test !completed(pending)
        @test_throws ArgumentError readback(s)
        @test_throws ArgumentError submit!(backend,s,frame)
        @test_throws ArgumentError vk.device_limits(s)
        @test_throws ArgumentError vk.allocation_statistics(s)
        @test_throws ArgumentError vk.upload_staging_statistics(s)
        @test_throws ArgumentError vk.transfer_statistics(s)
        @test_throws ArgumentError vk.raster_statistics(s)
        @test_throws ArgumentError vk.page_cache_statistics(s)
        @test s.native.device == s.native.queue == s.native.fence == C_NULL
        @test all(b -> b.handle == C_NULL && b.mapped == C_NULL,(s.native.output...,s.native.atlas,s.native.staging))
        println("Vulkan queue contract: ",stats)
    finally
        close(s)
    end
    doubled = Int.(2 .* frame.size)
    scaled = make_surface(backend,doubled)
    try
        token = submit!(backend,scaled,frame)
        @test timedwait(()->completed(token),QUEUE_TEST_TIMEOUT;pollint=0.001) === :ok
        check_resident_pixels(scaled,rasterize(frame;size=doubled))
    finally
        close(scaled)
    end
end

"""Render beyond each former profile axis and compare the complete physical output."""
function check_queue_large_extent()
    backend = Vellum.VulkanBackend.QueueBackend()
    for size in ((1921,2),(2,1081))
        canvas = Canvas(;size)
        transaction!(canvas) do edit
            rectangle!(edit,0,0,size...;fill=Solid(0,1,0))
        end
        frame = snapshot(canvas)
        surface = make_surface(backend,size)
        try
            wait_for_queue(submit!(backend,surface,frame))
            @test readback(surface).data == rasterize(frame;size).data
        finally
            close(surface)
        end
    end
end

"""Inject queue failures after a frame has been published, then retry or reopen."""
function check_queue_recovery()
    vk = Vellum.VulkanBackend
    ext = vk.queue_extension()
    loss = Base.invokelatest(getproperty,ext,:VulkanLoss)
    backend = vk.QueueBackend()
    frame(color) = drawing(edit -> rectangle!(edit,0,0,8,8;fill=color);size=(8,8))
    first, second = frame(Solid(1,0,0)), frame(Solid(0,0,1))
    plan = prepare(backend,second)
    try
        surface = render(first;backend)
        try
            published = readback(surface)
            stats = vk.statistics(surface)
            @test_throws "VK_ERROR_OUT_OF_HOST_MEMORY" vk.queue_call(:submit_draw!,surface.native,plan;
                queue_submit=Returns(Base.invokelatest(getproperty,ext,:VK_ERROR_OUT_OF_HOST_MEMORY)))
            @test vk.statistics(surface) == stats
            @test readback(surface).data == published.data

            token = submit!(backend,surface,plan)
            @test !vk.queue_call(:advance!,token,UInt64(0);wait_fences=Returns(Base.invokelatest(getproperty,ext,:VK_TIMEOUT)))
            @test vk.statistics(surface).pending
            @test readback(surface).data == published.data
            @test wait_for_queue(token) === token
            @test readback(surface).data == rasterize(second).data

            token = submit!(backend,surface,first)
            @test_throws loss vk.queue_call(:advance!,token,UInt64(0);
                wait_fences=Returns(Base.invokelatest(getproperty,ext,:VK_ERROR_DEVICE_LOST)))
            @test !completed(token)
            @test_throws ArgumentError wait(token)
            @test_throws ArgumentError submit!(backend,surface,plan)
            @test_throws ArgumentError readback(surface)
            @test published.data == rasterize(first).data
        finally
            close(surface)
        end
        reopened = render(second;backend)
        try
            @test readback(reopened).data == rasterize(second).data
        finally
            close(reopened)
        end
    finally
        close(plan)
    end
end

"""Check multi-dispatch filter pixels, cancellation and retained publication on a real queue."""
function check_queue_filters()
    vk = Vellum.VulkanBackend
    backend = vk.QueueBackend(profile_passes=true)
    filtered = queue_filtered_frame()
    deep = queue_deep_frame(8)
    size = (56,40)
    surface = make_surface(backend,size)
    try
        @test vk.pass_timings(surface) === nothing
        # Cold Vulkan pipelines can spend over a second compiling on a software driver.
        token = submit!(backend,surface,deep)
        @test timedwait(()->completed(token),QUEUE_TEST_TIMEOUT;pollint=0.001) === :ok
        check_resident_pixels(surface,rasterize(deep;size))
        baseline = vk.pass_timings(surface)
        cancel!(submit!(backend,surface,filtered))
        @test vk.pass_timings(surface) == baseline
        check_resident_pixels(surface,rasterize(deep;size))
        token = submit!(backend,surface,filtered)
        @test timedwait(()->completed(token),QUEUE_TEST_TIMEOUT;pollint=0.001) === :ok
        check_resident_pixels(surface,rasterize(filtered;size))
        @test vk.statistics(surface).frames == 2
        if vk.statistics(surface).timestamp_valid_bits > 0
            @test only(baseline).stage === :geometry
            timings = vk.pass_timings(surface)
            stages = getproperty.(timings,:stage)
            @test count(==(:horizontal_blur),stages) == 2
            @test count(==(:vertical_blur_composite),stages) == 2
            @test last(stages) === :encode_output
            @test all(row -> isfinite(row.gpu_ns) && row.gpu_ns >= 0,timings)
            empty!(timings)
            @test !isempty(vk.pass_timings(surface))
        else
            @test vk.pass_timings(surface) === nothing
        end
        @test rasterize(filtered;target=:vulkan_queue,size).data == readback(surface).data
    finally
        close(surface)
    end
end

"""
    check_queue_sources(registry,cpu,fixtures)

Check exact page reuse, inactive cache hits, failed provider IO and cancellation on the owned queue.
"""
function check_queue_sources(registry,cpu,fixtures)
    (;first,second,retry,cropped,sparse,reference,changed,faulty) = fixtures
    vk = Vellum.VulkanBackend
    b = vk.QueueBackend(raster_registry=registry,profile_passes=true)
    s = make_surface(b,first.size)
    draw(frame) = wait_for_queue(submit!(b,s,frame))
    try
        draw(first)
        check_resident_pixels(s,reference)
        baseline = vk.statistics(s)
        @test baseline.uploaded_bytes == 4112 && baseline.cached_pages==2
        @test baseline.combined_uploads == 1 && baseline.split_transfers == 0
        @test vk.raster_statistics(s) == (uploaded_bytes=4112,resident_pages=2)
        @test vk.upload_staging_statistics(s) ==
              (capacity_bytes=vk.OpenGLBackend.RasterPages.STREAM_BATCH_BYTES,peak_bytes=4112,source_batches=1)
        candidate = submit!(b,s,second)
        check_resident_pixels(s,reference)
        cancel!(candidate)
        @test vk.statistics(s).committed_upload_bytes == 4112
        @test vk.upload_staging_statistics(s).source_batches == 2
        draw(first)
        @test vk.statistics(s).uploaded_bytes == 4112+2048
        check_resident_pixels(s,reference)
        draw(second)
        check_resident_pixels(s,changed)
        @test vk.statistics(s).committed_upload_bytes == 4112+2048
        @test vk.statistics(s).cached_pages == 3
        @test vk.page_cache_statistics(s) == (active=2,cached=3,inactive=1,
              capacity=baseline.page_capacity,retains_inactive=true)
        before = vk.statistics(s)
        draw(second)
        @test vk.statistics(s).uploaded_bytes == before.uploaded_bytes
        @test vk.statistics(s).combined_uploads == before.combined_uploads
        faulty.fail = true
        empty!(faulty.reads)
        before = vk.statistics(s)
        @test_throws "injected tile read failure" submit!(b,s,retry)
        @test sort(faulty.reads) == [0,64]
        @test vk.statistics(s)==before
        check_resident_pixels(s,changed)
        faulty.fail = false
        draw(retry)
        check_resident_pixels(s,reference)
        draw(sparse)
        check_resident_pixels(s,rasterize(sparse;backend=cpu))
        before = vk.statistics(s)
        draw(cropped)
        check_resident_pixels(s,rasterize(cropped;backend=cpu))
        @test vk.statistics(s).uploaded_bytes == before.uploaded_bytes
        # Grow the dense region while the page cache and an unchanged dense image are resident.
        expanded = drawing(size=first.size) do edit
            for r in first.resources
                rect = r.payload isa Vellum.RasterReference ? (0,0,256,16) : (0,0,4,4)
                draw_image!(edit,resource!(edit,:image,r.payload),rect)
            end
            for i in 1:9
                image = Image(256+i,2)
                fill!(image,rgbx(10i,20i,3i,255))
                draw_image!(edit,resource!(edit,image),(6i,4,5,6))
            end
        end
        expanded_pending = submit!(b,s,expanded)
        growing = vk.allocation_statistics(s)
        @test vk.transfer_statistics(s).atlas_copy_bytes > 0
        @test growing.replacement_atlas_bytes > growing.atlas_bytes
        @test growing.allocated_buffer_bytes >= growing.logical_buffer_bytes
        cancel!(expanded_pending)
        check_resident_pixels(s,rasterize(cropped;backend=cpu))
        draw(cropped)
        @test vk.allocation_statistics(s).replacement_atlas_bytes == 0
        before = vk.statistics(s)
        draw(expanded)
        check_resident_pixels(s,rasterize(expanded;backend=cpu))
        @test vk.statistics(s).committed_upload_bytes-before.committed_upload_bytes == 8sum(257:265)
        if before.timestamp_valid_bits > 0
            @test getproperty.(vk.pass_timings(s),:stage) == [:atlas_relocation,:combined_upload,:geometry]
        end
        draw(second)
        check_resident_pixels(s,changed)
    finally
        close(s)
        empty!(faulty.reads)
        faulty.fail = true
    end
end

"""Split real Vulkan transfers across the staging limit, including rollback and inactive reuse."""
function check_queue_streaming()
    vk = Vellum.VulkanBackend
    tiles = Vellum.ImageTiles
    pages = Vellum.OpenGLBackend.RasterPages
    budget = pages.STREAM_BATCH_BYTES
    side = pages.SIDE
    extent = (13side,10side)
    rgba = UInt8[80,40,100,255]
    tile = tiles.RgbaTile(side,side,repeat(rgba,side^2))
    chunks = (((x,y),tile) for y in 0:9 for x in 0:12)
    provider = InterruptedRaster(tiles.OwnedTileRevision(extent...,chunks;tile_size=side),true,Int[],129)
    registry = tiles.RasterRegistry(namespace=21,source_bytes=8budget,max_assets=1,max_revisions=1,max_leases=8)
    source,pin = tiles.publish_revision!(registry,provider)
    backend = vk.QueueBackend(raster_registry=registry,profile_passes=true)
    before = drawing(e -> rectangle!(e,0,0,extent...;fill=Solid(1,0,0));size=extent)
    function source_frame(layered)
        return drawing(;size=extent) do e
            paint(child) = draw_image!(child,resource!(child,:image,source),(0,0,extent...))
            if layered
                with_group(paint,e;opacity=0.5)
            else
                paint(e)
            end
        end
    end
    flat,layered = source_frame(false),source_frame(true)
    surface = nothing
    try
        limited = make_surface(backend,pages.COMPACT_EXTENT)
        try
            @test vk.statistics(limited).page_capacity == pages.CAPACITY
            @test_throws ModelError submit!(backend,limited,layered)
            @test isempty(provider.reads) && vk.statistics(limited).staging_bytes == 0
        finally
            close(limited)
        end
        surface = render(before;backend)
        original = vk.statistics(surface)
        baseline = vk.pass_timings(surface)
        @test original.staging_bytes == 0 && original.active_pages == 0
        failed = vk.request_frame!(surface,layered)
        @test_throws "injected tile read failure" submit!(backend,surface,failed)
        @test vk.preparation_status(failed) === :failed
        @test vk.pass_timings(surface) == baseline
        @test length(provider.reads) == 129
        @test vk.statistics(surface) == merge(original,(uploaded_bytes=budget,split_transfers=1,staging_bytes=budget))
        @test vk.upload_staging_statistics(surface) == (capacity_bytes=budget,peak_bytes=budget,source_batches=1)
        @test vk.transfer_statistics(surface).transfer_waits == 1
        @test vk.upload_staging_record(surface,Val(3)) == (budget,budget,1)
        @test vk.upload_staging_record(surface,Val(4)) == (budget,budget,1,1)
        @test_throws ArgumentError vk.upload_staging_record(surface,Val(2))
        @test readback(surface).data[1:4] == UInt8[255,0,0,255]

        provider.fail = false
        empty!(provider.reads)
        canvas = Canvas(;size=extent)
        older_replacement = snapshot(canvas)
        transaction!(canvas) do e
            rectangle!(e,0,0,extent...;fill=Solid(0,0,1))
        end
        replacement = snapshot(canvas)
        queued = vk.request_frame!(surface,before)
        obsolete = vk.request_frame!(surface,flat)
        @test vk.request_frame!(surface,flat) === obsolete
        @test vk.preparation_status(queued) === :superseded
        @test_throws ArgumentError submit!(backend,surface,queued)
        next = Ref{vk.QueuePreparation}()
        provider.on_read = count -> begin
            if count == 129
                @test vk.preparation_status(obsolete) === :loading
                other_pool = Threads.threadpool() === :interactive ? :default : :interactive
                if Threads.nthreads(other_pool) > 0
                    next[], request_thread = fetch(Threads.@spawn other_pool begin
                        (vk.request_frame!(surface,replacement),Threads.threadid())
                    end)
                    @test request_thread != Threads.threadid()
                else
                    next[] = fetch(Threads.@spawn vk.request_frame!(surface,replacement))
                end
                @test vk.preparation_statistics(surface) ==
                    (;replacement.revision,state=:queued,running=true,queued=true,staged_bytes=0)
            end
        end
        @test submit!(backend,surface,obsolete) === nothing
        @test length(provider.reads) == 129
        @test vk.preparation_status(obsolete) === :superseded
        @test vk.preparation_status(next[]) === :queued
        @test_throws ArgumentError vk.request_frame!(surface,older_replacement)
        after_cancel = vk.statistics(surface)
        @test after_cancel.uploaded_bytes == 2budget && after_cancel.split_transfers == 2
        @test after_cancel.frames == original.frames && after_cancel.committed_upload_bytes == 0
        @test readback(surface).data[1:4] == UInt8[255,0,0,255]
        direct = submit!(backend,surface,before)
        @test submit!(backend,surface,next[]) === nothing
        @test vk.preparation_status(next[]) === :queued
        wait_for_queue(direct)
        token = submit!(backend,surface,next[])
        @test vk.preparation_status(next[]) === :submitted
        @test_throws ArgumentError submit!(backend,surface,next[])
        cancel!(next[])
        @test wait_for_queue(token) === token
        @test readback(surface).data[1:4] == UInt8[0,0,255,255]

        empty!(provider.reads)
        withdrawn = vk.request_frame!(surface,flat)
        provider.on_read = count -> count == 1 && cancel!(withdrawn)
        @test submit!(backend,surface,withdrawn) === nothing
        @test vk.preparation_status(withdrawn) === :cancelled
        @test !vk.preparation_statistics(surface).running
        @test length(provider.reads) == 1
        @test vk.statistics(surface).uploaded_bytes == after_cancel.uploaded_bytes
        provider.on_read = Returns(nothing)

        empty!(provider.reads)
        wait_for_queue(submit!(backend,surface,layered))
        active = vk.statistics(surface)
        @test active.active_pages == active.cached_pages == length(provider.reads) == 130
        @test active.committed_upload_bytes == 4prod(extent)
        @test active.uploaded_bytes == 2budget+active.committed_upload_bytes
        @test active.split_transfers == 4 && active.staging_bytes == budget
        if active.timestamp_valid_bits > 0
            @test getproperty.(vk.pass_timings(surface),:stage) == [:split_upload,:split_upload,:geometry]
        end
        @test readback(surface).data == repeat(UInt8[40,20,50,128],prod(extent))

        wait_for_queue(submit!(backend,surface,before))
        idle = vk.statistics(surface)
        @test idle.active_pages == 0 && idle.cached_pages == 130
        empty!(provider.reads)
        wait_for_queue(submit!(backend,surface,flat))
        reused = vk.statistics(surface)
        @test reused.active_pages == 130 && reused.uploaded_bytes == idle.uploaded_bytes
        @test reused.split_transfers == idle.split_transfers && isempty(provider.reads)
        if reused.timestamp_valid_bits > 0
            @test only(vk.pass_timings(surface)).stage === :geometry
        end
        @test readback(surface).data == repeat(rgba,prod(extent))

        dense = Image(1024,513)
        fill!(dense,rgbx(20,140,50,255))
        dense_frame = drawing(;size=extent) do e
            draw_image!(e,resource!(e,dense),(0,0,extent...))
        end
        wait_for_queue(submit!(backend,surface,dense_frame))
        grown = vk.statistics(surface)
        @test grown.split_transfers == reused.split_transfers+2 && grown.staging_bytes == budget
        @test grown.committed_upload_bytes-reused.committed_upload_bytes == length(dense.data)
        @test readback(surface).data == repeat(UInt8[20,140,50,255],prod(extent))
        wait_for_queue(submit!(backend,surface,flat))
        @test vk.statistics(surface).uploaded_bytes == grown.uploaded_bytes
        @test isempty(provider.reads) && readback(surface).data == repeat(rgba,prod(extent))
        queued_at_close = vk.request_frame!(surface,before)
        close(surface)
        @test vk.preparation_status(queued_at_close) === :closed
        @test_throws ArgumentError vk.request_frame!(surface,before)
    finally
        surface === nothing || close(surface)
        close(pin)
        close(registry)
    end
end

"""Allocate distinct tile identities backed by one immutable color payload."""
function streamed_test_source(grid,color;shared=true)
    tiles = Vellum.ImageTiles
    side = Vellum.OpenGLBackend.RasterPages.SIDE
    pixels = Vellum.FrozenBytes(repeat(UInt8[color...],side^2))
    tile = tiles.RgbaTile(side,side,pixels)
    chunks = (((x,y),shared ? tiles.RgbaTile(side,side,pixels) : tile)
              for y in 0:grid[2]-1 for x in 0:grid[1]-1)
    count = prod(grid)
    return tiles.OwnedTileRevision((side.*grid)...,chunks;tile_size=side,max_tiles=count,
        source_bytes=256+count*(256+4side^2),share_pages=shared)
end

"""Render a source crop with optional isolated groups over each half."""
function streamed_test_frame(source,extent;layered=false,extra=nothing,crop=nothing,patch=nothing)
    return drawing(;size=extent) do edit
        image = resource!(edit,:image,source)
        w,h = extent
        if layered
            x,y,width,height = isnothing(crop) ? (0,0,source.metadata.width,source.metadata.height) : crop
            middle = width÷2
            with_group(edit;opacity=0.5) do layer
                draw_image!(layer,image,(0,0,w÷2,h);source=(x,y,middle,height))
            end
            with_group(edit) do layer
                draw_image!(layer,image,(w÷2,0,w÷2,h);source=(x+middle,y,middle,height))
            end
        else
            draw_image!(edit,image,(0,0,w,h);source=crop)
        end
        if extra !== nothing
            draw_image!(edit,resource!(edit,:image,extra),(0,0,1,1);source=(0,0,64,64))
        end
        if patch !== nothing
            draw_image!(edit,resource!(edit,patch),(0,0,1,1))
        end
    end
end

"""Exercise both full-size profiles on the owned queue and abort after overwriting inactive pages."""
function check_large_queue_pools()
    vk = Vellum.VulkanBackend
    tiles = Vellum.ImageTiles
    pages = Vellum.OpenGLBackend.RasterPages
    budget = pages.STREAM_BATCH_BYTES
    page_bytes = 4pages.SIDE^2
    for (profile,extent,limit) in ((:streamed_8k,(120,68),pages.STREAM_ACTIVE),
                                   (:streamed_layers,(128,80),pages.LAYER_ACTIVE))
        @testset "$profile source pool" begin
            layered = profile === :streamed_layers
            registry = tiles.RasterRegistry(namespace=22,source_bytes=512*1024^2,
                max_assets=3,max_revisions=3,max_leases=12)
            pins = tiles.AbstractRevisionLease[]
            surface = nothing
            try
                red,blue = (100,20,30,255),(20,60,140,255)
                source,pin = tiles.publish_revision!(registry,streamed_test_source(extent,red))
                push!(pins,pin)
                replacement,pin = tiles.publish_revision!(registry,streamed_test_source(extent,blue))
                push!(pins,pin)
                fault = InterruptedRaster(streamed_test_source((13,10),(40,80,160,255);shared=false),true,Int[],129)
                fault_ref,pin = tiles.publish_revision!(registry,fault)
                push!(pins,pin)
                first = streamed_test_frame(source,extent;layered)
                backend = vk.QueueBackend(raster_registry=registry,source_pool=profile)
                surface = render(first;backend)
                before = vk.statistics(surface)
                @test before.active_pages == before.active_page_capacity == limit
                @test before.cached_pages == limit && before.page_capacity == pages.STREAM_SLOTS
                @test before.staging_bytes == budget && before.committed_upload_bytes == limit*page_bytes
                @test before.split_transfers == cld(limit*page_bytes,budget)
                original = readback(surface).data
                @test original[end-3:end] == UInt8[red...]
                @test original[1:4] == (layered ? UInt8[50,10,15,128] : UInt8[red...])

                overflow = streamed_test_frame(source,extent;layered,extra=fault_ref)
                @test_throws ModelError submit!(backend,surface,overflow)
                @test isempty(fault.reads) && vk.statistics(surface) == before
                replacement_crop = nothing
                if layered
                    oversized_union = streamed_test_frame(replacement,extent;layered)
                    @test_throws ModelError submit!(backend,surface,oversized_union)
                    @test vk.statistics(surface) == before && readback(surface).data == original
                    replacement_crop = (0,0,80pages.SIDE,76pages.SIDE)
                end

                second = streamed_test_frame(replacement,extent;layered,crop=replacement_crop)
                wait_for_queue(submit!(backend,surface,second))
                full = vk.statistics(surface)
                @test full.active_pages == pages.STREAM_SLOTS-limit && full.cached_pages == pages.STREAM_SLOTS
                @test full.committed_upload_bytes == pages.STREAM_SLOTS*page_bytes
                blue_row = layered ? vcat(repeat(UInt8[10,30,70,128],extent[1]÷2),
                                          repeat(UInt8[blue...],extent[1]÷2)) : repeat(UInt8[blue...],extent[1])
                replaced = repeat(blue_row,extent[2])
                @test readback(surface).data == replaced

                candidate = streamed_test_frame(fault_ref,extent)
                @test_throws "injected tile read failure" submit!(backend,surface,candidate)
                @test length(fault.reads) == 129
                after = vk.statistics(surface)
                @test after == merge(full,(uploaded_bytes=full.uploaded_bytes+budget,
                    cached_pages=full.cached_pages-budget÷page_bytes,split_transfers=full.split_transfers+1))
                @test readback(surface).data == replaced

                wait_for_queue(submit!(backend,surface,first))
                repaired = vk.statistics(surface)
                @test repaired.uploaded_bytes == after.uploaded_bytes+budget
                @test repaired.combined_uploads == after.combined_uploads+1
                @test repaired.cached_pages == pages.STREAM_SLOTS && readback(surface).data == original

                fault.fail = false
                small = streamed_test_frame(fault_ref,extent;crop=(0,0,64,64))
                discarded = submit!(backend,surface,small)
                cancel!(discarded)
                cancelled = vk.statistics(surface)
                @test cancelled.cached_pages == repaired.cached_pages-1
                @test cancelled.committed_upload_bytes == repaired.committed_upload_bytes
                @test cancelled.uploaded_bytes == repaired.uploaded_bytes+page_bytes
                @test readback(surface).data == original
                wait_for_queue(submit!(backend,surface,second))
                restored = vk.statistics(surface)
                @test restored.uploaded_bytes == cancelled.uploaded_bytes+page_bytes
                @test readback(surface).data == replaced

                patch = Image(1,1)
                fill!(patch,rgbx(2,3,4,255))
                mixed = streamed_test_frame(replacement,extent;layered,crop=replacement_crop,patch)
                wait_for_queue(submit!(backend,surface,mixed))
                @test vk.statistics(surface).uploaded_bytes == restored.uploaded_bytes+4
                @test readback(surface).data == vcat(UInt8[2,3,4,255],replaced[5:end])
                wait_for_queue(submit!(backend,surface,second))
                @test vk.statistics(surface).uploaded_bytes == restored.uploaded_bytes+4
                @test readback(surface).data == replaced
            finally
                surface === nothing || close(surface)
                foreach(close,pins)
                close(registry)
            end
        end
    end
end

"""
    check_queue_damage()

Damage-scoped dispatch must reproduce full dispatches exactly: successive
edits share one target while a fresh target re-renders the final frame. The
scoped counter proves the published-buffer copy and sub-rect dispatch ran.
"""
function check_queue_damage()
    backend = Vellum.VulkanBackend.QueueBackend()
    extent = (96,72)
    canvas = Canvas(size=(96,72))
    transaction!(canvas) do e
        rectangle!(e,0,0,96,72;fill=Solid(0.2,0.2,0.2))
        rectangle!(e,10,10,16,16;fill=Solid(1,0,0))
    end
    first = snapshot(canvas)
    @test Vellum.CPUBackend.frame_damage(first,first,extent,8) === :unchanged
    transaction!(canvas) do e
        rectangle!(e,60,8,16,16;fill=Solid(0,0,1))
    end
    moved = snapshot(canvas)
    transaction!(canvas) do e
        rectangle!(e,6,50,16,16;fill=Solid(0,1,0))
    end
    added = snapshot(canvas)
    @test Vellum.CPUBackend.frame_damage(first,moved,extent,8) isa NTuple{4,Int}
    @test Vellum.CPUBackend.frame_damage(moved,added,extent,8) isa NTuple{4,Int}
    surface = make_surface(backend,extent)
    try
        for frame in (first,moved,added)
            token = submit!(backend,surface,frame)
            @test wait_for_queue(token) === token
            check_resident_pixels(surface,rasterize(frame;size=extent))
        end
        @test surface.native.scoped_draws == 2
        fresh = make_surface(backend,extent)
        try
            token = submit!(backend,fresh,added)
            @test wait_for_queue(token) === token
            @test readback(surface).data == readback(fresh).data
        finally
            close(fresh)
        end
    finally
        close(surface)
    end
end

"""
    check_queue_move()

A rigid opaque window move translates published pixels instead of re-dispatching
the moved window: every move frame must equal a fresh full render exactly, for
both strip rasterization (no statics) and strip carry (disjoint statics). The
move counter proves the translated copies ran.
"""
function check_queue_move()
    backend = Vellum.VulkanBackend.QueueBackend()
    extent = (96,72)
    canvas = Canvas(size=(96,72))
    moving = Ref{UInt64}()
    transaction!(canvas) do e
        rectangle!(e,0,0,96,72;fill=Solid(0.2,0.2,0.2))
        moving[] = rectangle!(e,20,20,30,24;fill=Solid(1,0,0))
    end
    frames = Tuple{Vellum.Frame,NTuple{4,Float64}}[]
    push!(frames,(snapshot(canvas),(20.0,20.0,30.0,24.0)))
    for dx in (3.0,6.0,9.0)
        transaction!(canvas) do e
            remove_node!(e,moving[])
            moving[] = rectangle!(e,20-dx,20,30,24;fill=Solid(1,0,0))
        end
        push!(frames,(snapshot(canvas),(20.0-dx,20.0,30.0,24.0)))
    end
    statics = [(88.0,64.0,6.0,6.0)]
    for use_statics in (false,true)
        surface = make_surface(backend,extent)
        try
            for (i,(f,b)) in enumerate(frames)
                hint = Vellum.FrameMove((:drag,),b,use_statics ? statics : Vector{NTuple{4,Float64}}())
                plan = prepare(backend,f)
                try
                    token = submit!(backend,surface,plan;move=hint)
                    @test wait_for_queue(token) === token
                finally
                    close(plan)
                end
                i == 1 && continue
                fresh = make_surface(backend,extent)
                try
                    fplan = prepare(backend,f)
                    try
                        ftoken = submit!(backend,fresh,fplan)
                        @test wait_for_queue(ftoken) === ftoken
                    finally
                        close(fplan)
                    end
                    @test readback(surface).data == readback(fresh).data
                finally
                    close(fresh)
                end
                check_resident_pixels(surface,rasterize(f;size=extent))
            end
            @test surface.native.move_draws == length(frames)-1
            # A subsequent damaged frame without a move hint must fall back cleanly to scoped damage.
            transaction!(canvas) do e
                rectangle!(e,4,4,12,12;fill=Solid(0,1,0))
            end
            changed = snapshot(canvas)
            cplan = prepare(backend,changed)
            try
                ctoken = submit!(backend,surface,cplan;move=nothing)
                @test wait_for_queue(ctoken) === ctoken
            finally
                close(cplan)
            end
            @test surface.native.last_move === nothing
            check_resident_pixels(surface,rasterize(changed;size=extent))
        finally
            close(surface)
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    include("fixtures/drawing_contract.jl")
    include("queue_kernel.jl")
    include("desktop_images.jl")
    include("tiles.jl")
    include("vulkan_scene.jl")
    @testset "Owned Vulkan queue" begin
        check_queue_vectors()
        check_queue_large_extent()
        check_queue_recovery()
        check_queue_filters()
        check_queue_damage()
        check_queue_move()
        check_queue_streaming()
        check_large_queue_pools()
        @testset "Sparse affine Vulkan images" test_sparse_gpu_pages(;native=true)
        @testset "First-party Vulkan scene planes" test_first_party_vulkan_scene()
        withenv("VELLUM_TEST_VULKAN_QUEUE"=>"required") do
            test_desktop_images()
        end
    end
end
