using Test, Vellum

const Storage = Vellum.ImageStorage
const Tiles = Vellum.ImageTiles

"""
    render_preview(path, lease)

Replay the prepared RGBA pixels in a Vellum frame and return its PNG bytes.
The caller retains ownership of the staging lease.
"""
function render_preview(path,lease)
    (;width,height) = Storage.image_metadata(lease.buffer)
    data = UInt8[Storage.read_channel(lease,y,x,c)
                 for y in 1:height for x in 1:width for c in 1:4]
    image = Image(width,height,data)
    frame = drawing(size=(width,height)) do encoder
        configure!(encoder;sampling=:nearest)
        ref = resource!(encoder,image)
        draw_image!(encoder,ref,(0,0,width,height))
    end
    savepng(path,frame)
    @test read_image(path).data == data
    return read(path)
end

"""
    compare_packaged_preview(dir, source, region, worker, ticket, baseline)

Read a queued legacy result through the packaged API, then render the same
viewport using a new package-created cache and pyramid.
"""
function compare_packaged_preview(dir,source,region,worker,ticket,baseline)
    Previews = VellumImagePreviews
    @test Tiles.PREVIEW_ENGINE[] === Previews.Engine
    @test Previews.Previewer === Tiles.Previewer
    completed = Previews.take_ready!(worker;wait=true)
    try
        @test completed.ticket == ticket
        @test completed.error === nothing
        @test render_preview(joinpath(dir,"pending.png"),completed.pixels) == baseline
    finally
        close(completed)
    end

    cache = Previews.cached(source;tile_size=4,cache_bytes=256)
    try
        Storage.with_pixels(cache,(4,4,4,4);copy_policy=:allow) do lease
            @test Storage.read_channel(lease,1,1,1) == 48
        end
        @test Previews.cache_stats(cache).loads == 1
    finally
        close(cache)
    end

    pyramid = Previews.pyramid(source;tile_size=4,chunk_size=4)
    try
        view = Previews.view_request(pyramid,region;zoom=0.5)
        prepared = Previews.prepare_region(pyramid,view)
        try
            @test render_preview(joinpath(dir,"packaged.png"),prepared) == baseline
            @test Previews.pyramid_stats(pyramid).source_requests > 0
        finally
            close(prepared)
        end
    finally
        close(pyramid)
    end
end

@testset "Packaged image previews and live migration" begin
    @test Tiles.PREVIEW_ENGINE[] === nothing
    width,height = 17,13
    data = UInt8[value for y in 0:height-1 for x in 0:width-1
                 for value in (10x+2y,2x+12y,4x+6y,255)]
    source = Storage.wrap_buffer(data,Storage.PixelDescriptor(width,height))
    region = (0,0,width,height)
    legacy = Tiles.pyramid(source;tile_size=4,chunk_size=4)
    try
        @test Tiles.PREVIEW_ENGINE[] === Tiles.LegacyPreviewEngine
        mktempdir() do dir
            view = Tiles.view_request(legacy,region;zoom=0.25,dpi=2)
            @test view.level == 1
            prepared = Tiles.prepare_region(legacy,view)
            baseline = try
                metadata = Storage.image_metadata(prepared.buffer)
                @test (metadata.width,metadata.height) == (9,7)
                @test Storage.read_channel(prepared,1,1,1) == 6
                @test Storage.read_channel(prepared,7,9,1) == 184
                render_preview(joinpath(dir,"legacy.png"),prepared)
            finally
                close(prepared)
            end

            worker = Tiles.Previewer(legacy)
            try
                ticket = Tiles.request!(worker,region;zoom=0.5,preview=false)
                @eval import VellumImagePreviews
                Base.invokelatest(compare_packaged_preview,dir,source,region,worker,ticket,baseline)
            finally
                close(worker)
            end
        end
    finally
        close(legacy)
        close(source)
    end
end
