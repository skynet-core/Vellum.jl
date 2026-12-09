using Vellum, Test

"""A revision with a configurable tile read failure."""
mutable struct InterruptedRaster <: Vellum.ImageTiles.AbstractRasterRevision
    source::Vellum.ImageTiles.OwnedTileRevision
    fail::Bool
    reads::Vector{Int}
    fail_at::Int
    on_read::Function
end

"""Start with no read hook and fail on the second page unless a threshold is supplied."""
InterruptedRaster(source,fail,reads,fail_at=2) = InterruptedRaster(source,fail,reads,fail_at,Returns(nothing))

"""Describe the exact underlying test revision."""
Vellum.ImageStorage.image_metadata(s::InterruptedRaster) = Vellum.ImageStorage.image_metadata(s.source)
"""Forward the immutable revision tag."""
Vellum.ImageStorage.storage_revision(s::InterruptedRaster) = Vellum.ImageStorage.storage_revision(s.source)
"""Charge the same validated source storage to the test registry."""
Vellum.ImageTiles.retained_bytes(s::InterruptedRaster) = Vellum.ImageTiles.retained_bytes(s.source)
"""Release the test authority when its final pin closes."""
Base.close(s::InterruptedRaster) = close(s.source)

"""Record each source read and inject a recoverable failure at the selected page."""
function Vellum.ImageStorage.borrow_pixels(s::InterruptedRaster,region;kwargs...)
    push!(s.reads,region[1])
    s.on_read(length(s.reads))
    s.fail && length(s.reads) == s.fail_at && error("injected tile read failure")
    return Vellum.ImageStorage.borrow_pixels(s.source,region;kwargs...)
end

"""Compose a dense patch and two adjacent tiled colors at twice their source scale."""
function resident_frame(descriptor,dense;crop=nothing)
    return drawing(size=(256,16)) do e
        configure!(e;sampling=:linear)
        draw_image!(e,resource!(e,:image,descriptor),(0,0,256,16);source=crop)
        draw_image!(e,resource!(e,:image,dense),(0,0,4,4))
    end
end

"""Compare every physical channel, including the interpolated seam, with the CPU reference."""
function check_resident_pixels(surface,reference)
    actual = readback(surface)
    @test size(actual) == size(reference)
    @test maximum(abs.(Int.(actual.data) .- Int.(reference.data))) <= 1
end

"""Check strict and explicitly budgeted draws on the actual Float32 desktop renderers."""
function check_desktop_precision(backend)
    (;placed,gradient,clipped,glyph) = device_precision_frames()
    normal = rasterize(placed;backend)
    @test normal[3,4] == rgbx(88,120,156,255)
    @test normal[3,8] == rgbx(0,0,0,0)
    for (frame,requirement) in ((gradient,:device_gradient_precision),(clipped,:device_clip_precision),
                                (glyph,:device_glyph_precision))
        @test_throws CapabilityError(only(frame.nodes).id,requirement) rasterize(frame;backend)
    end

    extent = (32,16)
    surface = make_surface(backend,extent)
    pristine = drawing(e -> rectangle!(e,0,0,16,8;fill=Solid(0,0,1));size=placed.size)
    charge = Int(4*4*prod(extent)+Vellum.CPUBackend.scratch_payload(8,8,4,0,false))
    budget(bytes) = RenderPolicy(:allow_rasterization;raster_size=extent,byte_budget=bytes)
    draw(frame,policy) = begin
        plan = prepare(backend,frame;policy)
        try
            execute!(backend,surface,plan)
        finally
            close(plan)
        end
    end
    try
        draw(pristine,RenderPolicy())
        original = readback(surface).data
        @test_throws CapabilityError(only(placed.nodes).id,:device_image_precision) draw(placed,RenderPolicy())
        @test readback(surface).data == original
        @test_throws ModelError(:resource_limit,"device raster fallback exceeds bitmap and scratch byte budget") draw(placed,budget(charge-1))
        @test readback(surface).data == original
        draw(placed,budget(charge))
        check_resident_pixels(surface,rasterize(placed;size=extent))
    finally
        close(surface)
    end

    op = only(placed.nodes).operation
    pixels = Vellum.resource(placed,op.image)
    grouped = drawing(size=placed.size) do edit
        rectangle!(edit,0,0,16,8;fill=Solid(0,0,1))
        with_group(edit;opacity=0.5) do child
            with_state(child;transform=op.state.transform,sampling=:nearest) do transformed
                draw_image!(transformed,resource!(transformed,:image,pixels),op.destination)
            end
            rectangle!(child,3,3,4,2;fill=Solid(0,1,0))
        end
    end
    group_charge = Int(4*4*prod(extent)+Vellum.CPUBackend.scratch_payload(8,8,4,1,false))
    @test rasterize(grouped;backend,size=extent,policy=budget(group_charge)).data == rasterize(grouped;size=extent).data

    tiles = Vellum.ImageTiles
    registry = tiles.RasterRegistry(namespace=23,source_bytes=4096,max_assets=1,max_revisions=1,max_leases=16)
    authority = tiles.OwnedTileRevision(2,2,[((0,0),pixels.pixels)];tile_size=2)
    source,pin = tiles.publish_revision!(registry,authority)
    cpu = CPUBackend.Renderer(raster_registry=registry)
    try
        provider = typeof(backend)(;raster_registry=registry)
        tiled = drawing(size=placed.size) do edit
            configure!(edit;transform=op.state.transform,sampling=:nearest)
            draw_image!(edit,resource!(edit,:image,source),op.destination)
        end
        provider_charge = charge+4prod(extent)+16*32^2+32*(8*4)^2+12*32^2
        @test_throws ModelError(:resource_limit,"device raster fallback exceeds bitmap and scratch byte budget") begin
            rasterize(tiled;backend=provider,size=extent,policy=budget(provider_charge-1))
        end
        @test rasterize(tiled;backend=provider,size=extent,policy=budget(provider_charge)).data ==
            rasterize(tiled;backend=cpu,size=extent).data
    finally
        close(cpu)
        close(pin)
        close(registry)
    end
end

"""Exercise source reuse, failure, cancellation, retry and release using the public drawing lifecycle."""
function test_desktop_images(;
        check_gsk=get(ENV,"VELLUM_TEST_VULKAN","") == "required" ? check_gsk_sources : nothing,
        crop=(55.5,0,16,8))
    pages = Vellum.ImageTiles
    gpu = Vellum.OpenGLBackend
    registry = pages.RasterRegistry(namespace=18,source_bytes=1024^2,max_assets=8,max_revisions=8,max_leases=32)
    pins = pages.AbstractRevisionLease[]
    cpu = CPUBackend.Renderer(raster_registry=registry)
    try
        page(color) = pages.RgbaTile(64,8,repeat(UInt8[color...],64*8))
        shared = page((255,0,0,255))
        right = page((0,0,255,255))
        green = page((0,255,0,255))
        source(other) = pages.OwnedTileRevision(128,8,[((0,0),shared),((1,0),other)];tile_size=64,share_pages=true)
        first_ref,pin = pages.publish_revision!(registry,source(right))
        push!(pins,pin)
        next_ref,pin = pages.publish_revision!(registry,source(green);asset=first_ref.asset)
        push!(pins,pin)
        faulty = InterruptedRaster(source(right),true,Int[])
        retry_ref,pin = pages.publish_revision!(registry,faulty)
        push!(pins,pin)
        blank_ref,pin = pages.publish_revision!(registry,pages.OwnedTileRevision(128,8,[];tile_size=64,share_pages=true))
        push!(pins,pin)
        patch = Image(2,2)
        fill!(patch,rgbx(50,80,100,255))
        dense = ImageData(patch)
        first = resident_frame(first_ref,dense)
        second = resident_frame(next_ref,dense)
        retry = resident_frame(retry_ref,dense)
        cropped = resident_frame(first_ref,dense;crop)
        sparse = resident_frame(blank_ref,dense)
        reference = rasterize(first;backend=cpu)
        changed = rasterize(second;backend=cpu)
        backend = gpu.DesktopBackend(raster_registry=registry)
        @test_throws CapabilityError prepare(gpu.DesktopBackend(),first)
        plan = prepare(backend,second)
        try
            placement = gpu.image_placement(second.nodes[1],second,Transform2D())
            @test gpu.desktop_page_grid((63,0,65,1)) == (0:1,0:0)
            @test_throws ModelError gpu.desktop_page_grid((0,0,16384,16384))
            visited = Int[]
            gpu.visit_desktop_pages(plan.retention,placement) do key,(x,y),bytes
                @test y == 0
                push!(visited,x)
                @test sizeof(bytes()) == 64*8*4
            end
            @test visited == [0,64]
        finally
            close(plan)
        end
        @test_throws ModelError gpu.visit_desktop_pages((args...)->nothing,plan.retention,
            gpu.image_placement(second.nodes[1],second,Transform2D()))
        retry_plan = prepare(backend,retry)
        try
            p = gpu.image_placement(retry.nodes[1],retry,Transform2D())
            @test_throws ErrorException gpu.visit_desktop_pages(retry_plan.retention,p) do key,offset,load
                load()
            end
            @test faulty.reads == [0,64]
            empty!(faulty.reads)
        finally
            close(retry_plan)
        end
        fixtures = (;first,second,retry,cropped,sparse,reference,changed,faulty)
        isnothing(check_gsk) || check_gsk(registry,cpu,fixtures)
        if get(ENV,"VELLUM_TEST_VULKAN_QUEUE","") == "required"
            check_queue_sources(registry,cpu,fixtures)
        end
        if get(ENV,"VELLUM_TEST_OPENGL","") == "required"
            check_gl_source_budget(registry,fixtures)
            check_gl_sources(backend,cpu,fixtures)
            check_gl_inactive_pages(registry,fixtures)
            check_gl_request_supersession(backend,fixtures)
        end
    finally
        close(cpu)
        foreach(close,pins)
        close(registry)
    end
end

"""Check retained textures, node reuse, CPU pixel parity and rollback on a GSK renderer."""
function check_gsk_sources(registry,cpu,fixtures; surface_factory=make_surface,
                           texture_types=("GdkDmabufTexture","GdkGLTexture","GdkVulkanTexture"))
    (;first,second,retry,cropped,sparse,reference,changed,faulty) = fixtures
    vk = Vellum.VulkanBackend
    backend = vk.DesktopBackend(raster_registry=registry)
    surface = surface_factory(backend,first.size)
    draw(frame) = begin
        prepared = prepare(backend,frame)
        try
            execute!(backend,surface,prepared)
        finally
            close(prepared)
        end
    end
    try
        draw(first)
        check_resident_pixels(surface,reference)
        original = vk.statistics(surface)
        @test original.uploaded_bytes == 2*64*8*4 + 2*2*4
        @test original.resident_images == 3
        for texture in values(surface.sources.images)
            storage = unsafe_string(ccall((:g_type_name_from_instance,Vellum.VulkanBackend.GTK),
                                          Cstring,(Ptr{Cvoid},),texture))
            @test storage in texture_types
        end
        draw(second)
        committed = vk.statistics(surface)
        @test committed.uploaded_bytes-original.uploaded_bytes == 64*8*4
        check_resident_pixels(surface,changed)
        draw(second)
        @test vk.statistics(surface).uploaded_bytes == committed.uploaded_bytes
        @test vk.statistics(surface).reused == length(second.nodes)
        before_error = vk.statistics(surface)
        completed_nodes,completed_texture = surface.nodes,surface.texture
        @test_throws ErrorException draw(retry)
        @test faulty.reads == [0,64]
        @test vk.statistics(surface) == merge(before_error,(uploaded_bytes=before_error.uploaded_bytes+64*8*4,))
        @test surface.frame === second && surface.nodes === completed_nodes && surface.texture == completed_texture
        check_resident_pixels(surface,changed)
        faulty.fail = false
        draw(retry)
        check_resident_pixels(surface,reference)
        draw(cropped)
        check_resident_pixels(surface,rasterize(cropped;backend=cpu))
        draw(sparse)
        check_resident_pixels(surface,rasterize(sparse;backend=cpu))
        @test vk.statistics(surface).resident_images == 1
        draw(snapshot(Canvas(size=first.size)))
        @test vk.statistics(surface).resident_images == 0 && all(iszero,readback(surface).data)
        println("GSK committed texture transfers: ",original," -> ",committed)
    finally
        close(surface)
        empty!(faulty.reads)
        faulty.fail = true
    end
end

"""Reject a replacement before provider IO if it would evict a still-published texture."""
function check_gl_source_budget(registry,fixtures)
    gpu = Vellum.OpenGLBackend
    (;first,retry,sparse,reference,faulty) = fixtures
    resident_bytes = 2*64*8*4 + 2*2*4
    @test_throws ArgumentError gpu.DesktopBackend(source_cache_bytes=-1)
    @test_throws ArgumentError gpu.DesktopBackend(source_cache_bytes=true)
    @test_throws ArgumentError gpu.DesktopBackend(page_cache_slots=-1)
    @test_throws ArgumentError gpu.DesktopBackend(page_cache_slots=true)
    @test_throws ArgumentError gpu.DesktopBackend(page_cache_slots=gpu.RasterPages.STREAM_SLOTS+1)
    @test_throws ArgumentError make_surface(gpu.DesktopBackend(device=(0xffff,0xffff)),first.size)
    empty_cache = gpu.DesktopBackend(raster_registry=registry,source_cache_bytes=0)
    @test_throws "OpenGL source cache exceeds its byte budget" render(first;backend=empty_cache)
    backend = gpu.DesktopBackend(raster_registry=registry,source_cache_bytes=resident_bytes)
    surface = render(first;backend)
    try
        before = gpu.source_cache_statistics(surface)
        @test before == (resident_bytes=resident_bytes,pending_bytes=0,capacity_bytes=resident_bytes,inactive_bytes=0)
        stats = gpu.statistics(surface)
        empty!(faulty.reads)
        @test_throws "OpenGL source cache exceeds its byte budget" submit!(backend,surface,retry)
        @test isempty(faulty.reads)
        @test gpu.source_cache_statistics(surface) == before && gpu.statistics(surface) == stats
        check_resident_pixels(surface,reference)
        wait(submit!(backend,surface,sparse))
        @test gpu.source_cache_statistics(surface) == merge(before,(resident_bytes=16,inactive_bytes=4096))
        wait(submit!(backend,surface,first))
        @test gpu.source_cache_statistics(surface) == before
        @test gpu.statistics(surface).uploaded_bytes == stats.uploaded_bytes
        check_resident_pixels(surface,reference)
    finally
        close(surface)
    end
    @test_throws ArgumentError gpu.source_cache_statistics(surface)
    @test_throws ArgumentError gpu.page_cache_statistics(surface)
    @test_throws ArgumentError gpu.raster_statistics(surface)
    @test_throws ArgumentError gpu.target_extent(surface)
end

"""Reuse inactive pages under independent byte and slot pressure and protect candidate references."""
function check_gl_inactive_pages(registry,fixtures)
    gpu = Vellum.OpenGLBackend
    (;first,second,retry,sparse,reference,changed,faulty) = fixtures
    page_bytes = 64*8*4
    dense_bytes = 2*2*4
    working_bytes = 2page_bytes+dense_bytes
    for (source_cache_bytes,page_cache_slots,reason) in
        ((working_bytes,gpu.RasterPages.STREAM_SLOTS,"byte budget"),
         (gpu.DESKTOP_SOURCE_CACHE_BYTES,2,"page slot budget"))
        backend = gpu.DesktopBackend(;raster_registry=registry,source_cache_bytes,page_cache_slots)
        surface = render(first;backend)
        cache(active,inactive) = (;active,cached=active+inactive,inactive,
                                   capacity=page_cache_slots,retains_inactive=true)
        try
            initial = gpu.statistics(surface)
            @test gpu.page_cache_statistics(surface) == cache(2,0)
            empty!(faulty.reads)
            @test_throws "OpenGL source cache exceeds its $reason" submit!(backend,surface,retry)
            @test isempty(faulty.reads)
            @test gpu.statistics(surface) == initial
            check_resident_pixels(surface,reference)

            wait(submit!(backend,surface,sparse))
            @test gpu.page_cache_statistics(surface) == cache(0,2)
            sparse_pixels = readback(surface).data
            candidate = submit!(backend,surface,second)
            @test gpu.page_cache_statistics(surface) == cache(0,1)
            @test gpu.source_cache_statistics(surface) ==
                  (;resident_bytes=dense_bytes,pending_bytes=page_bytes,capacity_bytes=source_cache_bytes,
                    inactive_bytes=page_bytes)
            @test readback(surface).data == sparse_pixels
            cancel!(candidate)
            @test gpu.page_cache_statistics(surface) == cache(0,1)
            @test gpu.source_cache_statistics(surface).pending_bytes == 0
            @test gpu.statistics(surface).committed_upload_bytes == initial.committed_upload_bytes
            @test readback(surface).data == sparse_pixels

            wait(submit!(backend,surface,second))
            @test gpu.page_cache_statistics(surface) == cache(2,0)
            @test gpu.statistics(surface).uploaded_bytes == initial.uploaded_bytes+2page_bytes
            @test gpu.statistics(surface).committed_upload_bytes == initial.committed_upload_bytes+page_bytes
            check_resident_pixels(surface,changed)
            @test_throws "OpenGL source cache exceeds its $reason" submit!(backend,surface,first)
            check_resident_pixels(surface,changed)

            wait(submit!(backend,surface,sparse))
            @test gpu.page_cache_statistics(surface) == cache(0,2)
            wait(submit!(backend,surface,first))
            @test gpu.statistics(surface).uploaded_bytes == initial.uploaded_bytes+3page_bytes
            @test gpu.page_cache_statistics(surface) == cache(2,0)
            check_resident_pixels(surface,reference)
            wait(submit!(backend,surface,sparse))
            @test gpu.page_cache_statistics(surface) == cache(0,2)
        finally
            close(surface)
        end
        @test isempty(surface.native.inactive) && surface.native.inactive_bytes == 0
    end

    # Keep three inactive pages with distinct last-use order, then add a fourth.
    one_page(frame,x) = resident_frame((r.payload for r in frame.resources)...;crop=(x,0,64,8))
    oldest,middle,latest,extra = one_page(first,0),one_page(first,64),one_page(second,64),one_page(retry,0)
    backend = gpu.DesktopBackend(raster_registry=registry,page_cache_slots=3)
    surface = render(oldest;backend)
    try
        for frame in (middle,latest,sparse)
            wait(submit!(backend,surface,frame))
        end
        @test gpu.page_cache_statistics(surface).inactive == 3
        wait(submit!(backend,surface,extra))
        @test gpu.page_cache_statistics(surface).cached == 3
        uploaded = gpu.raster_statistics(surface).uploaded_bytes
        for frame in (middle,latest)
            wait(submit!(backend,surface,frame))
            @test gpu.raster_statistics(surface).uploaded_bytes == uploaded
        end
        wait(submit!(backend,surface,oldest))
        @test gpu.raster_statistics(surface).uploaded_bytes == uploaded+page_bytes
    finally
        empty!(faulty.reads)
        close(surface)
    end
end

"""Check GL fence publication, cancellation and cleanup through the public surface API."""
function check_gl_sources(backend,cpu,fixtures)
    gpu = Vellum.OpenGLBackend
    (;first,second,retry,cropped,sparse,reference,changed,faulty) = fixtures
    surface = make_surface(backend,first.size)
    try
        limits = gpu.device_limits(surface)
        @test gpu.target_extent(surface) == limits.extent
        @test all(Int.(first.size) .<= limits.extent .<= limits.max_texture_side)
        @test gpu.box_blur_radius(backend) == 24
        token = submit!(backend,surface,first)
        @test gpu.statistics(surface).pending
        @test !gpu.glx_call(:advance!,token,UInt64(0);wait_sync=Returns(0x911b))
        @test gpu.source_cache_statistics(surface).pending_bytes == 4112
        @test gpu.raster_statistics(surface).resident_pages == 0
        @test_throws ArgumentError readback(surface)
        @test_throws ArgumentError submit!(backend,surface,second)
        @test wait(token) === token && completed(token)
        check_resident_pixels(surface,reference)
        original = gpu.statistics(surface)
        @test original.resident_images == 3
        @test original.revision == first.revision
        @test original.uploaded_bytes == 2*64*8*4 + 2*2*4
        @test gpu.raster_statistics(surface) == (uploaded_bytes=4112,resident_pages=2)
        @test gpu.page_cache_statistics(surface) == (active=2,cached=2,inactive=0,
              capacity=gpu.RasterPages.STREAM_SLOTS,retains_inactive=true)
        @test gpu.source_cache_statistics(surface).resident_bytes == 4112
        @test_throws ArgumentError cancel!(token)
        token = submit!(backend,surface,second)
        @test gpu.source_cache_statistics(surface).pending_bytes == 2048
        check_resident_pixels(surface,reference)
        cancel!(token)
        cancel!(token)
        @test !completed(token)
        @test_throws ArgumentError wait(token)
        @test gpu.source_cache_statistics(surface).pending_bytes == 0
        @test gpu.statistics(surface) == merge(original,(uploaded_bytes=original.uploaded_bytes+64*8*4,))
        check_resident_pixels(surface,reference)
        token = submit!(backend,surface,second)
        @test timedwait(()->completed(token),5) === :ok
        check_resident_pixels(surface,changed)
        committed = gpu.statistics(surface)
        @test committed.committed_upload_bytes - original.committed_upload_bytes == 64*8*4
        @test committed.uploaded_bytes - original.uploaded_bytes == 2*64*8*4
        @test committed.resident_images == 3
        wait(submit!(backend,surface,second))
        @test gpu.statistics(surface).uploaded_bytes == committed.uploaded_bytes
        before_error = gpu.statistics(surface)
        @test_throws ErrorException submit!(backend,surface,retry)
        @test faulty.reads == [0,64]
        @test gpu.statistics(surface) == merge(before_error,(uploaded_bytes=before_error.uploaded_bytes+64*8*4,))
        check_resident_pixels(surface,changed)
        faulty.fail = false
        wait(submit!(backend,surface,retry))
        @test faulty.reads == [0,64,0,64]
        check_resident_pixels(surface,reference)
        wait(submit!(backend,surface,cropped))
        check_resident_pixels(surface,rasterize(cropped;backend=cpu))
        wait(submit!(backend,surface,sparse))
        check_resident_pixels(surface,rasterize(sparse;backend=cpu))
        @test gpu.statistics(surface).resident_images == 1
        last = readback(surface).data
        failed_wait = submit!(backend,surface,second)
        @test_throws "OpenGL fence wait failed" gpu.glx_call(:advance!,failed_wait,UInt64(0);wait_sync=Returns(0x911d))
        @test failed_wait.state === :failed && readback(surface).data == last
        closing = submit!(backend,surface,second)
        close(surface)
        @test !completed(closing)
        @test_throws ArgumentError wait(closing)
        @test_throws ArgumentError readback(surface)
        @test_throws ArgumentError gpu.statistics(surface)
        @test surface.native.context == C_NULL && surface.native.drawable == 0
        println("OpenGL committed texture transfers: ",original," -> ",committed)
    finally
        close(surface)
    end
    recreated = render(first;backend)
    try
        check_resident_pixels(recreated,reference)
    finally
        close(recreated)
    end
end

"""Supersede a requested frame during provider IO and preserve its previous publication."""
function check_gl_request_supersession(backend,fixtures)
    gl = Vellum.OpenGLBackend
    (;first,second,retry,reference,changed,faulty) = fixtures
    surface = render(first;backend)
    try
        faulty.fail = false
        first_request = gl.request_frame!(surface,first)
        obsolete = gl.request_frame!(surface,retry)
        @test gl.request_frame!(surface,retry) === obsolete
        @test gl.preparation_status(first_request) === :superseded
        @test_throws ArgumentError submit!(backend,surface,first_request)
        direct = submit!(backend,surface,first)
        @test submit!(backend,surface,obsolete) === nothing
        @test gl.preparation_status(obsolete) === :queued
        wait(direct)
        before = gl.statistics(surface)
        empty!(faulty.reads)
        newest = Ref{gl.QueuePreparation}()
        faulty.on_read = count -> begin
            count == 2 || return
            @test gl.preparation_status(obsolete) === :loading
            other_pool = Threads.threadpool() === :interactive ? :default : :interactive
            if Threads.nthreads(other_pool) > 0
                owner = Threads.threadid()
                newest[],requester = fetch(Threads.@spawn other_pool begin
                    (gl.request_frame!(surface,second),Threads.threadid())
                end)
                @test requester != owner && Threads.threadid() == owner
            else
                newest[] = gl.request_frame!(surface,second)
            end
        end
        @test submit!(backend,surface,obsolete) === nothing
        @test faulty.reads == [0,64]
        @test gl.preparation_status(obsolete) === :superseded
        @test gl.preparation_statistics(surface) ==
              (;second.revision,state=:queued,running=false,queued=true,staged_bytes=0)
        @test gl.statistics(surface) == merge(before,(uploaded_bytes=before.uploaded_bytes+64*8*4,))
        check_resident_pixels(surface,reference)
        accepted = submit!(backend,surface,newest[])
        @test gl.preparation_status(newest[]) === :submitted
        cancel!(newest[])
        @test_throws ArgumentError submit!(backend,surface,newest[])
        wait(accepted)
        check_resident_pixels(surface,changed)

        empty!(faulty.reads)
        withdrawn = gl.request_frame!(surface,retry)
        faulty.on_read = _ -> cancel!(withdrawn)
        @test submit!(backend,surface,withdrawn) === nothing
        @test gl.preparation_status(withdrawn) === :cancelled
        @test faulty.reads == [0]
        check_resident_pixels(surface,changed)
        outstanding = gl.request_frame!(surface,first)
        close(surface)
        @test gl.preparation_status(outstanding) === :closed
        @test_throws ArgumentError gl.request_frame!(surface,second)
    finally
        faulty.on_read = Returns(nothing)
        faulty.fail = true
        empty!(faulty.reads)
        close(surface)
    end
end

"""Check physical pixels for standalone and isolated multiply plus a transformed, clipped clear."""
function check_gl_compositing(backend)
    frame = drawing(size=(16,12)) do edit
        rectangle!(edit,0,0,16,12;fill=Solid(0.8,0.6,0.4))
        configure!(edit;blend=:multiply)
        rectangle!(edit,1,1,10,10;fill=Solid(0.4,0.6,0.8))
        configure!(edit;blend=:source_over)
        with_group(edit;opacity=0.75,blend=:multiply) do child
            rectangle!(child,2,3,10,6;fill=Solid(0.6,0.7,0.8))
            rectangle!(child,4,2,10,6;fill=Solid(0.7,0.85,0.5))
        end
        clip(edit,rectangle_path(6,6,3,3))
        configure!(edit;opacity=0.25,transform=Transform2D(1,0,0,1,2,1))
        clear_region!(edit,(2,3,6,6))
    end
    surface = render(frame;backend)
    try
        reference = rasterize(frame)
        @test reference[7,7] == rgbx(0,0,0,0)
        @test readback(surface)[7,7] == reference[7,7]
        check_resident_pixels(surface,reference)
    finally
        close(surface)
    end
end

"""Compare physical filter pixels with the CPU through resize, cancellation and rejection."""
function check_gl_filters(backend)
    first = drawing(size=(28,20)) do edit
        rectangle!(edit,0,0,28,20;fill=Solid(0,1,0))
    end
    filtered = queue_filtered_frame()
    edge = drawing(size=(28,20)) do edit
        with_group(edit;effect=BoxBlur(24,0)) do layer
            rectangle!(layer,-24,0,24,20;fill=Solid(1,0,0))
        end
    end
    rejected = drawing(size=(28,20)) do edit
        with_group(edit;effect=BoxBlur(25)) do layer
            rectangle!(layer,5,2,5,8;fill=Solid(1,0,0))
        end
    end
    budget_frame = drawing(size=(56,40)) do edit
        function nest(layer,remaining)
            if remaining == 0
                rectangle!(layer,5,2,5,8;fill=Solid(1,0,0))
            else
                with_group(layer;effect=BoxBlur(24)) do child
                    nest(child,remaining-1)
                end
            end
        end
        nest(edit,18)
    end
    for size in ((28,20),(56,40))
        surface = render(first;backend,size)
        try
            original = readback(surface).data
            cancel!(submit!(backend,surface,filtered))
            @test readback(surface).data == original
            @test_throws ArgumentError submit!(backend,surface,rejected)
            @test readback(surface).data == original
            if size == (56,40)
                @test_throws "OpenGL filter scratch exceeds its byte budget" submit!(backend,surface,budget_frame)
                @test readback(surface).data == original
            end
            wait(submit!(backend,surface,filtered))
            expected = rasterize(filtered;size)
            @test maximum(abs.(Int.(readback(surface).data).-Int.(expected.data))) <= 2
            if size == (28,20)
                wait(submit!(backend,surface,edge))
                check_resident_pixels(surface,rasterize(edge;size))
                @test readback(surface)[1,1].r > 0
            end
        finally
            close(surface)
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    if any(name -> get(ENV,name,"") == "required",("VELLUM_TEST_OPENGL","VELLUM_TEST_VULKAN"))
        include("surfaces.jl")
    end
    if get(ENV,"VELLUM_TEST_OPENGL","") == "required"
        include("queue_kernel.jl")
        include("fixtures/drawing_contract.jl")
        test_drawing_contract(; backend=OpenGLBackend.DesktopBackend(), edge_tolerance=32)
        @testset "GLX device precision" check_desktop_precision(OpenGLBackend.DesktopBackend())
        @testset "GLX clear and multiply" check_gl_compositing(OpenGLBackend.DesktopBackend())
        @testset "GLX nested box filters" check_gl_filters(OpenGLBackend.DesktopBackend())
    end
    if get(ENV,"VELLUM_TEST_VULKAN","") == "required"
        @testset "GSK device precision" check_desktop_precision(Vellum.VulkanBackend.DesktopBackend())
    end
    if get(ENV,"VELLUM_TEST_VULKAN_QUEUE","") == "required"
        include("vulkan_queue.jl")
    end
    @testset "Desktop resident images" test_desktop_images()
end
