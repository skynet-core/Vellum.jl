using Test, Vellum, Sockets

"""
    with_asset_connection(f, loopback)

Run a client and service on independent ends of a duplex connection.
Use caller-owned streams in the default offline run and a localhost socket
when running the transport integration.
"""
function with_asset_connection(f,loopback)
    if !loopback
        requests,replies = Base.BufferStream(),Base.BufferStream()
        try
            return f(replies,requests,requests,replies)
        finally
            close(requests)
            close(replies)
        end
    end
    host = ip"127.0.0.1"
    server = listen(host,0)
    try
        client = connect(host,last(getsockname(server)))
        try
            peer = accept(server)
            try
                return f(client,client,peer,peer)
            finally
                close(peer)
            end
        finally
            close(client)
        end
    finally
        close(server)
    end
end

"""
    publish_strip(registry, right; asset=nothing)

Publish a two-tile strip with an invariant left tile and a replaceable
right tile. Return the raster reference and its registry pin.
"""
function publish_strip(registry,right;asset=nothing)
    red = repeat(UInt8[210,25,30,255],256*4)
    edge = repeat(UInt8[right.r,right.g,right.b,right.a],4*4)
    source = ImageTiles.OwnedTileRevision(260,4,[((0,0),red),((1,0),edge)];tile_size=256)
    ImageTiles.publish_revision!(registry,source;asset)
end

"""
    accept_successor(sync, client, service, receiver, resolver, previous, binding, packet)

Cancel one import, retry on the same connection, and validate and display
the successor while the earlier frame retains its original pixels.
"""
function accept_successor(sync,client,service,receiver,resolver,previous,binding,packet)
    @test Wire.ASSET_SYNC_ENGINE[] === sync.Engine
    @test sync.AssetService === Wire.AssetService
    @test sync.AssetClient === Wire.AssetClient
    @test_throws ArgumentError Wire.apply_delta(previous,packet;assets=resolver)
    before = Wire.asset_usage(receiver)
    @test_throws InterruptException sync.import_asset!(receiver,client,binding;cancelled=Returns(true))
    @test Wire.asset_usage(receiver) == before
    @test isempty(service.leases)
    @test Wire.asset_usage(service.store).transfers == 0
    imported = sync.import_asset!(receiver,client,binding)
    try
        @test Wire.asset_binding(imported) == binding
        @test Wire.asset_usage(receiver).chunks == before.chunks+1
        @test Wire.asset_usage(receiver).revisions == before.revisions+1
        @test isempty(service.leases)
        updated = Wire.apply_delta(previous,packet;assets=resolver)
        renderer = CPUBackend.Renderer(raster_registry=resolver)
        try
            @test updated.frame.canvas == previous.frame.canvas
            @test updated.frame.revision == previous.frame.revision+1
            old_image = rasterize(previous.frame;backend=renderer)
            new_image = rasterize(updated.frame;backend=renderer)
            @test old_image[2,257] == rgbx(40,80,220,255)
            @test new_image[2,257] == rgbx(30,170,70,255)
            @test old_image[2,256] == new_image[2,256] == rgbx(210,25,30,255)
        finally
            close(renderer)
            close(updated)
        end
    finally
        close(imported)
    end
end

"""
    sync_scene(emit, registry, sender, resolver)

Author and publish two snapshots of the same raster resource. Supply the
initial packet followed by the bound successor delta to the connection test.
"""
function sync_scene(emit,registry,sender,resolver)
    first,pin = publish_strip(registry,rgbx(40,80,220,255))
    changed,next_pin = publish_strip(registry,rgbx(30,170,70,255);asset=first.asset)
    try
        first_pub,first_binding = Wire.export_asset!(sender,registry,first)
        next_pub,next_binding = Wire.export_asset!(sender,registry,changed)
        try
            canvas = Canvas(size=(260,4))
            ref,node = transaction!(canvas) do edit
                configure!(edit;sampling=:nearest)
                ref = resource!(edit,:image,first)
                ref,draw_image!(edit,ref,(0,0,260,4))
            end
            initial = Wire.encode_snapshot(snapshot(canvas);assets=resolver)
            previous = Wire.decode_snapshot(initial;assets=resolver)
            try
                replacement = transaction!(canvas) do edit
                    configure!(edit;sampling=:nearest)
                    next_ref = revise_resource!(edit,ref,changed)
                    remove_node!(edit,node)
                    release_resource!(edit,ref)
                    draw_image!(edit,next_ref,(0,0,260,4))
                    next_ref
                end
                @test replacement.id == ref.id && replacement.revision == ref.revision+1
                packet,next_state = Wire.encode_delta(previous,snapshot(canvas);assets=resolver)
                try
                    emit(initial,first_binding,packet,next_binding)
                finally
                    close(next_state)
                end
            finally
                close(previous)
            end
        finally
            close(next_pub)
            close(first_pub)
        end
    finally
        close(next_pin)
        close(pin)
    end
end

@testset "Asset sessions and scene synchronization" begin
    isempty(ARGS) || ARGS == ["--loopback"] || error("expected --loopback")
    mktempdir() do dir
        registry = ImageTiles.RasterRegistry(namespace=31,source_bytes=65536,
                                             max_assets=1,max_revisions=2,max_leases=16)
        sender,receiver = (Wire.RasterAssetStore(joinpath(dir,name)) for name in ("sender","receiver"))
        outbound,inbound = Wire.RasterAssetResolver(sender),Wire.RasterAssetResolver(receiver)
        try
            sync_scene(registry,sender,outbound) do initial,first_binding,packet,next_binding
                @test Wire.ASSET_SYNC_ENGINE[] === nothing
                with_asset_connection(!isempty(ARGS)) do input,output,request,response
                    service = Wire.AssetService(sender;session=7,namespaces=[first_binding.descriptor.namespace])
                    client = Wire.AssetClient(input,output;session=7)
                    @test Wire.ASSET_SYNC_ENGINE[] === Wire.LegacyAssetSyncEngine
                    serving = @async try
                        while !eof(request)
                            Wire.serve_asset!(service,request,response)
                        end
                    finally
                        close(response)
                    end
                    try
                        first = Wire.import_asset!(receiver,client,first_binding)
                        try
                            @test Wire.asset_binding(first) == first_binding
                            previous = Wire.decode_snapshot(initial;assets=inbound)
                            try
                                @eval import VellumAssetSync
                                Base.invokelatest() do
                                    accept_successor(VellumAssetSync,client,service,receiver,inbound,
                                                     previous,next_binding,packet)
                                end
                            finally
                                close(previous)
                            end
                        finally
                            close(first)
                        end
                    finally
                        close(client)
                        close(output)
                        try
                            wait(serving)
                        finally
                            close(service)
                        end
                    end
                    @test Wire.asset_usage(sender).sessions == 0
                end
                @test Wire.asset_usage(receiver).leases == 0
            end
        finally
            close(inbound)
            close(outbound)
            close(receiver)
            close(sender)
            close(registry)
        end
    end
end
