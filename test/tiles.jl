"""
    test_mixed_wire_assets(resolver, descriptor, registry)

Replay a packet with both archived tiles and dense pixels. Verify ownership
when a receiver rejects the external raster capability for a successor.
"""
function test_mixed_wire_assets(resolver,descriptor,registry)
    canvas = Canvas(size=(8,8))
    dense = new_image(2,2)
    fill!(dense,rgbx(12,100,230,255))
    dense_ref = transaction!(canvas) do edit
        external = resource!(edit,:image,descriptor)
        inline = resource!(edit,dense)
        draw_image!(edit,external,(0,0,8,8))
        draw_image!(edit,inline,(2,2,4,4))
        inline
    end
    leases = Wire.resolver_usage(resolver).leases
    base = Wire.Snapshot(snapshot(canvas);assets=resolver)
    try
        @test Wire.resolver_usage(resolver).leases == leases+1
        encoded = Wire.encode_snapshot(base;assets=resolver)
        decoded = Wire.decode_snapshot(encoded;assets=resolver)
        try
            @test Wire.resolver_usage(resolver).leases == leases+2
            @test resource(decoded.frame,dense_ref).pixels.bytes == ImageData(dense).pixels.bytes
            @test Wire.encode_snapshot(decoded;assets=resolver) == encoded
            renderer = CPUBackend.Renderer(raster_registry=registry)
            try
                pixels = rasterize(decoded.frame;backend=renderer)
                @test pixels[1,1] == rgbx(255,0,0,255)
                @test pixels[4,4] == dense[1,1]
            finally
                close(renderer)
            end
        finally
            close(decoded)
        end
        transaction!(canvas) do edit
            clear_region!(edit,(0,0,1,1))
        end
        @test_throws "receiver lacks required capabilities" Wire.encode_delta(base,snapshot(canvas);
            assets=resolver,capabilities=Wire.LEGACY_CAPABILITIES)
        @test Wire.resolver_usage(resolver).leases == leases+1
        @test Wire.encode_snapshot(base;assets=resolver) == encoded
    finally
        close(base)
    end
    @test Wire.resolver_usage(resolver).leases == leases
end

"""
    test_archive_chunk_rollback()

Interrupt an export after the first tile installs. Reject an existing
unindexed chunk without replacing or deleting it. After either failure,
the archive and registry must admit an ordinary retry.
"""
function test_archive_chunk_rollback()
    tiles = Vellum.ImageTiles
    pixels = repeat(UInt8[91,8,4,255],256)
    edge = UInt8[3,67,92,255]
    registry = tiles.RasterRegistry(namespace=32,source_bytes=65536,
                                   max_assets=2,max_revisions=2,max_leases=8)
    revision = tiles.OwnedTileRevision(257,1,[((0,0),pixels),((1,0),edge)];tile_size=256)
    descriptor,pin = tiles.publish_revision!(registry,revision)
    try
        mktempdir() do dir
            archive = Wire.RasterAssetStore(joinpath(dir,"assets"))
            try
                m = descriptor.metadata
                first_path = Wire.chunk_path(archive,Wire.tile_digest(m,0,pixels))
                edge_path = Wire.chunk_path(archive,Wire.tile_digest(m,1,edge))
                initial = Wire.asset_usage(archive)
                leases = tiles.registry_usage(registry).leases
                @test_throws InterruptException Wire.export_asset!(archive,registry,descriptor;
                    cancelled=()->isfile(first_path))
                @test !isfile(first_path) && !isfile(edge_path)
                @test Wire.asset_usage(archive) == initial
                @test tiles.registry_usage(registry).leases == leases

                retained_bytes = UInt8[1,2,3,4]
                write(edge_path,retained_bytes)
                @test_throws "asset destination already exists" Wire.export_asset!(archive,registry,descriptor)
                @test isfile(edge_path) && read(edge_path) == retained_bytes
                @test !isfile(first_path)
                @test Wire.asset_usage(archive) == initial
                @test tiles.registry_usage(registry).leases == leases
                @test_throws "complete exact asset unavailable" Wire.asset_binding(archive,descriptor)

                isfile(edge_path) && rm(edge_path)
                for _ in 1:2
                    publication,binding = Wire.export_asset!(archive,registry,descriptor)
                    try
                        @test Wire.asset_binding(archive,descriptor) == Wire.asset_binding(publication) == binding
                        usage = Wire.asset_usage(archive)
                        @test usage.chunks == 2 && usage.disk_bytes == length(pixels)+length(edge)
                        @test usage.revisions == usage.history == usage.leases == 1
                        @test !usage.builder
                        @test read(first_path) == pixels && read(edge_path) == edge
                    finally
                        close(publication)
                    end
                end
            finally
                close(archive)
            end
        end
    finally
        close(pin)
        close(registry)
    end
end

"""
    test_archive_shared_lifetime()

Reopen a catalog with shared chunks and hold both revisions through
resolver and store close. Verify lease accounting, a cancelled staged
read, and release of the archive writer when the final pin closes.
"""
function test_archive_shared_lifetime()
    tiles,storage = Vellum.ImageTiles,Vellum.ImageStorage
    pixels = repeat(UInt8[18,162,71,255],256)
    registry = tiles.RasterRegistry(namespace=33,source_bytes=65536,
                                   max_assets=2,max_revisions=2,max_leases=8)
    source() = tiles.OwnedTileRevision(512,1,[((0,0),copy(pixels)),((1,0),copy(pixels))];tile_size=256)
    first,first_pin = tiles.publish_revision!(registry,source())
    try
        second,second_pin = tiles.publish_revision!(registry,source())
        try
            @test first != second
            mktempdir() do dir
                path = joinpath(dir,"assets")
                limits = Wire.AssetLimits(leases=4)
                archive = Wire.RasterAssetStore(path;limits)
                try
                    for descriptor in (first,second)
                        publication,_ = Wire.export_asset!(archive,registry,descriptor)
                        close(publication)
                    end
                    @test Wire.asset_usage(archive).disk_bytes == length(pixels)
                finally
                    close(archive)
                end

                archive = Wire.RasterAssetStore(path;limits)
                reader = Wire.RasterAssetResolver(archive)
                group = single = nothing
                try
                    @test only(values(archive.chunks)) == (length(pixels),2)
                    @test Wire.asset_binding(archive,first).root == Wire.asset_binding(archive,second).root
                    frame = drawing(size=(4,4)) do edit
                        resource!(edit,:image,first)
                        resource!(edit,:image,second)
                    end
                    group = tiles.retain_frame(reader,frame)
                    @test Wire.resolver_usage(reader).leases == Wire.asset_usage(archive).leases == 2
                    @test_throws ArgumentError storage.image_metadata(group)
                    extra = tiles.retain_revision(group)
                    try
                        @test Wire.resolver_usage(reader).leases == 4
                        @test_throws "asset resolver lease limit" tiles.retain_revision(extra)
                    finally
                        close(extra)
                    end
                    @test Wire.resolver_usage(reader).leases == 2
                    close(reader)
                    close(archive)
                    @test Wire.resolver_usage(reader).closed && Wire.asset_usage(archive).closing
                    @test isdir(joinpath(path,"writer"))
                    @test_throws ArgumentError tiles.acquire_revision(reader,first)
                    single = tiles.acquire_revision(group,first)
                    @test storage.storage_revision(single) == first.revision
                    @test storage.image_metadata(single).width == 512
                    before = Wire.resolver_usage(reader)
                    @test_throws InterruptException storage.borrow_pixels(single,(255,0,2,1);copy_policy=:allow,
                        cancelled=()->Wire.resolver_usage(reader).io_bytes>before.io_bytes)
                    after = Wire.resolver_usage(reader)
                    @test after.leases == before.leases && after.reads == before.reads+1
                    @test after.io_bytes == before.io_bytes+length(pixels) && after.io_reserved == 0
                    @test Wire.asset_usage(archive).reads == 0
                    @test storage.with_pixels(p->storage.read_channel(p,1,2,2),single,(255,0,2,1);
                        copy_policy=:allow,budget_bytes=8,revision=first.revision) == 162
                    close(single)
                    @test isdir(joinpath(path,"writer"))
                finally
                    single === nothing || close(single)
                    group === nothing || close(group)
                    close(reader)
                    close(archive)
                end
                @test !ispath(joinpath(path,"writer"))
            end
        finally
            close(second_pin)
        end
    finally
        close(first_pin)
        close(registry)
    end
end

"""
    test_sparse_gpu_pages(; native=false)

Pack and stage partial, missing and shared pages under rectangular and
affine draws. Check the Julia GPU kernel's pixels against the CPU renderer.
With `native=true` also check the first-party Vulkan queue's readback.
"""
function test_sparse_gpu_pages(; native=false)
    tiles = Vellum.ImageTiles
    gl = Vellum.OpenGLBackend
    pages = gl.RasterPages
    kernel = Vellum.VulkanBackend.QueueKernel
    size = (244,131)
    extent = (194,131)
    colors = (
        ((0,0), UInt8[240,20,30,255]),
        ((2,0), UInt8[10,100,60,255]),
        ((1,1), UInt8[40,30,180,255]),
        ((3,2), UInt8[140,60,50,255]),
    )
    stored = Dict(position => repeat(color,
        min(pages.SIDE,extent[1]-position[1]*pages.SIDE) *
        min(pages.SIDE,extent[2]-position[2]*pages.SIDE)) for (position,color) in colors)
    registry = tiles.RasterRegistry(namespace=81,source_bytes=2^20,max_assets=4,max_revisions=4,max_leases=12)
    revision = tiles.OwnedTileRevision(extent...,collect(stored);tile_size=pages.SIDE,share_pages=true)
    asset,pin = tiles.publish_revision!(registry,revision)
    renderer = CPUBackend.Renderer(raster_registry=registry)
    try
        backend = native ? Vellum.VulkanBackend.QueueBackend(raster_registry=registry) : nothing
        for (kind, sampling) in ((:full,:nearest),(:crop,:linear),(:affine,:linear))
            frame = drawing(;size) do edit
                resource = resource!(edit,:image,asset)
                configure!(edit;sampling)
                kind === :affine && transform!(edit,Transform2D(1,0,0.375,1))
                if kind === :crop
                    draw_image!(edit,resource,(4,4,4,4); source=(0,0,4,4))
                else
                    draw_image!(edit,resource,(0,0,extent...))
                end
            end
            plan = prepare(renderer,frame)
            try
                packet = gl.pack_frame(plan,size)
                active = packet.assets.pages
                expected = kind === :crop ? Set([(0,0)]) : Set(keys(stored))
                @test Set((key.x,key.y) for key in keys(active)) == expected
                @test all(key.identity != 0 for key in keys(active))
                before = tiles.registry_usage(registry).leases
                uploads = pages.stage_uploads(plan,pages.EMPTY,packet.assets,registry)
                @test tiles.registry_usage(registry).leases == before
                @test length(uploads) == length(expected)
                @test isempty(pages.stage_uploads(plan,packet.assets,packet.assets,registry))
                checkpoints = Ref(0)
                cancelled() = (checkpoints[] += 1) == 4
                @test_throws InterruptException pages.stage_uploads(plan,pages.EMPTY,packet.assets,registry;cancelled)
                @test checkpoints[] == 4
                @test tiles.registry_usage(registry).leases == before
                payloads = Dict(item.slot => Vector{UInt8}(codeunits(item.bytes)) for item in uploads)
                @test all(payloads[slot] == stored[(key.x,key.y)] for (key,slot) in active)
                if kind !== :crop
                    edge = only(key for key in keys(active) if (key.x,key.y)==(3,2))
                    @test pages.dimensions(edge) == (2,3)
                end

                base = zeros(Int,maximum(values(active))+1)
                texels = UInt32[]
                for item in uploads
                    base[item.slot+1] = length(texels)
                    append!(texels,reinterpret(UInt32,codeunits(item.bytes)))
                end
                data = (;packet.words,base,texels)
                pixels = [kernel.draw_pixel(data,kernel.PointI(x,y)) for x in 0:size[1]-1, y in 0:size[2]-1]
                independent = rasterize(frame;backend=renderer)
                @test maximum(abs.(Int.(reinterpret(UInt8,vec(pixels))).-Int.(independent.data))) <= 1
                if backend !== nothing
                    device = rasterize(frame;backend)
                    @test maximum(abs.(Int.(device.data).-Int.(independent.data))) <= 1
                end
            finally
                close(plan)
            end
        end
    finally
        close(renderer)
        close(pin)
        close(registry)
    end
end

"""
    test_gpu_page_replacement()

Check inactive reuse, ordered eviction, protected streamed pages and
rollback when a replacement would exceed the physical page pool.
"""
function test_gpu_page_replacement()
    pages = Vellum.OpenGLBackend.RasterPages
    source = Vellum.RasterReference(1,1,1,
        ImageMetadata(2*pages.SIDE*pages.STREAM_SLOTS,pages.SIDE;storage=:tiled))
    keys = [pages.TileKey(source,x,0) for x in 0:(2*pages.STREAM_SLOTS-1)]
    dense = pages.EMPTY.dense
    select(items,capacity) = begin
        selection = pages.Selection(capacity)
        for key in items
            pages.append_page!(selection,key)
        end
        selection
    end
    first = pages.allocate_slots!(select(keys[1:2],2),pages.EMPTY,dense)
    second = pages.allocate_slots!(select(keys[2:2],2),first,dense)
    again = pages.allocate_slots!(select(keys[1:1],2),second,dense)
    @test again.cached === first.cached
    @test again.pages[keys[1]] == first.pages[keys[1]]
    @test again.recency == reverse(first.recency)
    evicted = pages.allocate_slots!(select(keys[3:3],2),again,dense)
    @test evicted.pages[keys[3]] == first.pages[keys[2]]
    @test !haskey(evicted.cached,keys[2]) && haskey(again.cached,keys[2])
    uncached = pages.allocate_slots!(select(keys[2:2],2),pages.with_cache(first,false),dense)
    @test uncached.cached === uncached.pages
    @test !haskey(uncached.cached,keys[1])
    uncached_next = pages.allocate_slots!(select(keys[3:3],2),uncached,dense)
    @test uncached_next.cached === uncached_next.pages
    @test !haskey(uncached_next.cached,keys[2])
    rows = Float64[]
    pages.append_pages!(rows,select(keys[1:2],2),first.pages)
    @test rows == [0,0,first.pages[keys[1]],64,64,1,0,first.pages[keys[2]],64,64]

    capacity = pages.STREAM_SLOTS
    dense_slots = length(dense)
    first_inactive = dense_slots+pages.STREAM_ACTIVE
    current = Dict(keys[i] => dense_slots+i-1 for i in 1:pages.STREAM_ACTIVE)
    cached = pages.partitioned_cache(Dict(keys[i] => dense_slots+i-1 for i in 1:capacity),dense_slots)
    recency = UInt16.(dense_slots:dense_slots+capacity-1)
    published = pages.Resident(dense,current,cached,recency,true)
    next = pages.allocate_slots!(select(keys[capacity+1:capacity+1],1),published,dense;streamed=true)
    @test only(values(next.pages)) == first_inactive
    @test !haskey(next.cached,keys[pages.STREAM_ACTIVE+1])
    @test all(next.cached[tile] == slot for (tile,slot) in current)
    @test length(next.cached) == capacity
    @test cached[keys[pages.STREAM_ACTIVE+1]] == first_inactive
    resolved = Int[-1]
    overflow = select(keys[capacity+1:capacity+pages.STREAM_ACTIVE+1],pages.LAYER_ACTIVE)
    @test_throws Vellum.ModelError pages.allocate_slots!(overflow,published,dense,resolved;streamed=true)
    @test isempty(resolved)
    @test length(published.cached) == capacity && published.recency == recency
    @test all(published.cached[tile] == slot for (tile,slot) in current)
end

function test_tiles()
    @testset "Archive publication rollback" test_archive_chunk_rollback()
    @testset "Shared archive chunk and lease lifecycle" test_archive_shared_lifetime()
    T, S = Vellum.ImageTiles, Vellum.ImageStorage
    @testset "Sparse GPU image page selection" test_sparse_gpu_pages()
    @testset "GPU image page replacement" test_gpu_page_replacement()
    @testset "Tiled views, previews and streamed export" begin
        image = new_image(17,13)
        fill!(image,rgba(255,0,0,255))
        desc = S.PixelDescriptor(17,13)
        source = S.wrap_buffer(image.data,desc;owner=image)
        cache = T.cached(source;tile_size=4,cache_bytes=256)
        pyramid = T.pyramid(source;tile_size=4,chunk_size=4)
        try
            @test length(collect(T.visible_tiles(source,(3,3,2,2);tile_size=4))) == 4
            for region in ((3,3,2,2),(3,3,2,2),(6,5,10,5))
                @test S.with_pixels(l->S.read_channel(l,1,1,1),cache,region;copy_policy=:allow) == 255
            end
            @test T.cache_stats(cache).hits > 0
            for zoom in (1,0.5,0.25)
                view = T.view_request(pyramid,(0,0,17,13);zoom)
                lease = T.prepare_region(pyramid,view)
                try
                    @test S.read_channel(lease,1,1,1) == 255
                finally
                    close(lease)
                end
            end
            worker = T.Previewer(pyramid)
            try
                T.request!(worker,(0,0,17,13);zoom=0.5,preview=false)
                result = T.take_ready!(worker;wait=true)
                try
                    @test isnothing(result.error)
                    @test S.read_channel(result.pixels,1,1,1) == 255
                finally
                    close(result)
                end
                @test isnothing(T.take_ready!(worker))
                T.cancel!(worker)
            finally
                close(worker)
            end
            io = IOBuffer()
            report = T.write_p6(io,source;chunk_pixels=3,matte=(0,0,0))
            data = take!(io)
            @test length(data) == report.written_bytes
            @test decodePPM(data).data == image.data
            @test_throws ArgumentError T.write_p6(IOBuffer(),source;max_pixels=4)
            @test_throws InterruptException T.write_p6(IOBuffer(),source;cancelled=()->true)
        finally
            close(cache)
            close(pyramid)
            close(source)
        end
    end
    @testset "Portable raster assets and offline bundles" begin
        mktempdir() do dir
            registry = T.RasterRegistry(namespace=31, source_bytes=65536, max_assets=4, max_revisions=4,max_leases=16)
            tile = repeat(UInt8[255,0,0,255],16)
            revision = T.OwnedTileRevision(4,4,[((0,0),tile)];tile_size=4)
            descriptor,pin = T.publish_revision!(registry,revision)
            store = Wire.RasterAssetStore(joinpath(dir,"assets"))
            resolver = Wire.RasterAssetResolver(store)
            try
                publication, binding = Wire.export_asset!(store,registry,descriptor)
                try
                    @test Wire.asset_binding(publication) == binding == Wire.asset_binding(store,descriptor)
                    received = Wire.RasterAssetStore(joinpath(dir,"transferred"))
                    service = Wire.AssetService(store; session=7, namespaces=[descriptor.namespace])
                    requests, replies = Base.BufferStream(), Base.BufferStream()
                    client = Wire.AssetClient(replies,requests; session=7)
                    server = @async try
                        while !eof(requests)
                            Wire.serve_asset!(service,requests,replies)
                        end
                    finally
                        close(replies)
                    end
                    try
                        for _ in 1:2
                            remote = Wire.import_asset!(received,client,binding)
                            try
                                @test Wire.asset_binding(remote) == binding
                            finally
                                close(remote)
                            end
                        end
                        @test Wire.asset_binding(received,descriptor) == binding
                        @test isempty(service.leases)
                    finally
                        close(client)
                        close(requests)
                        try
                            wait(server)
                        finally
                            close(service)
                            close(received)
                        end
                    end
                    frame = drawing(size=(8,8)) do e
                        ref = resource!(e,:image,descriptor)
                        draw_image!(e,ref,(0,0,8,8))
                    end
                    renderer = CPUBackend.Renderer(raster_registry=registry)
                    try
                        @test rasterize(frame;backend=renderer)[4,4] == rgbx(255,0,0,255)
                        plan = prepare(renderer,frame)
                        try
                            gl = Vellum.OpenGLBackend
                            pages = gl.RasterPages
                            for streamed in (false,true)
                                packet = gl.pack_frame(plan,(8,8);streamed)
                                staged = pages.stage_uploads(plan,pages.EMPTY,packet.assets,registry)
                                @test only(staged).bytes == tile
                                @test only(gl.RasterAssets.describe(staged)).bytes == length(tile)
                                @test isempty(pages.stage_uploads(plan,packet.assets,packet.assets,registry))
                                slot = only(values(packet.assets.pages))
                                @test_throws ErrorException pages.forget_slots(packet.assets,BitSet([slot]))
                            end
                        finally
                            close(plan)
                        end
                    finally
                        close(renderer)
                    end
                    @testset "Mixed inline and archived raster packet" test_mixed_wire_assets(resolver,descriptor,registry)
                    bytes = Wire.encode_snapshot(frame;assets=resolver)
                    state = Wire.decode_snapshot(bytes;assets=resolver)
                    bundle = joinpath(dir,"scene.bundle")
                    try
                        Wire.export_bundle(bundle,state;assets=resolver)
                    finally
                        close(state)
                    end
                    dest = joinpath(dir,"receiver")
                    for loaded in (()->Wire.import_bundle(bundle,dest),()->Wire.open_bundle_store(dest))
                        recovered = loaded()
                        try
                            @test Wire.encode_snapshot(recovered.snapshot;assets=recovered.resolver) == bytes
                            lease = T.acquire_revision(recovered.resolver,descriptor)
                            try
                                @test S.with_pixels(l->S.read_channel(l,1,1,1),lease,(0,0,1,1);copy_policy=:allow) == 255
                            finally
                                close(lease)
                            end
                        finally
                            close(recovered.snapshot)
                            close(recovered.resolver)
                            close(recovered.store)
                        end
                    end
                finally
                    close(publication)
                end
            finally
                close(resolver)
                close(store)
                close(pin)
                close(registry)
            end
        end
    end
end
