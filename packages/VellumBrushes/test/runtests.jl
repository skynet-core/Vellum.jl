using Test, Vellum
import VellumBrushes
include("../examples/paint_layer.jl")

"""
    paint_pixels(brushes, layer; preview=true)

Read a fresh paint revision as owned RGBA bytes, then release its source.
"""
function paint_pixels(brushes,layer;preview=true)
    source = brushes.paint_revision(layer;preview)
    try
        storage = Vellum.ImageStorage
        metadata = storage.image_metadata(source)
        return storage.with_pixels(source,(0,0,metadata.width,metadata.height);copy_policy=:allow) do lease
            [storage.read_channel(lease,y,x,c) for c in 1:4,x in 1:metadata.width,y in 1:metadata.height]
        end
    finally
        close(source)
    end
end

"""
    check_layer(brushes)

Check pressure, failed batch rollback, independent snapshots, and history
through the selected brush API. Return committed bytes for cross-API parity.
"""
function check_layer(brushes)
    layer = brushes.PaintLayer(30,20;tile_size=8,max_entries=2)
    brush = brushes.RoundBrush(;diameter=10,color=(200,40,70))
    first_sample = brushes.PointerSample(5.5,9.5,0,1;pressure=0.25)
    stroke = brushes.begin_stroke!(layer,brush,first_sample)
    initial = paint_pixels(brushes,layer)
    committed = paint_pixels(brushes,layer;preview=false)
    @test all(iszero,committed)
    @test initial[:,6,10] == UInt8[200,40,70,255]
    @test all(iszero,initial[:,6,13])
    before = brushes.paint_usage(layer)
    @test_throws ArgumentError brushes.append_samples!(layer,stroke,(
        brushes.PointerSample(12,9,1,1),brushes.PointerSample(18,9,0,1)))
    @test brushes.paint_usage(layer) == before
    @test paint_pixels(brushes,layer) == initial

    registry = ImageTiles.RasterRegistry(;namespace=15,source_bytes=2^20,max_assets=1,max_revisions=2,max_leases=8)
    renderer = CPUBackend.Renderer(;raster_registry=registry)
    canvas = Canvas(size=(30,20))
    try
        PaintLayerExample.with_paint(brushes,layer,registry) do first
            ref,node = transaction!(canvas) do edit
                resource = resource!(edit,:image,first)
                return resource,draw_image!(edit,resource,(0,0,30,20))
            end
            previous = snapshot(canvas)
            previous_bytes = rasterize(previous;backend=renderer).data
            @test brushes.append_samples!(layer,stroke,(brushes.PointerSample(25.5,9.5,2,1;pressure=1),)) > 0
            PaintLayerExample.with_paint(brushes,layer,registry;asset=first.asset) do changed
                @test changed.asset == first.asset && changed.revision == first.revision+1
                revised = transaction!(canvas) do edit
                    replacement = revise_resource!(edit,ref,changed)
                    remove_node!(edit,node)
                    release_resource!(edit,ref)
                    draw_image!(edit,replacement,(0,0,30,20))
                    return replacement
                end
                @test revised.id == ref.id && revised.revision == ref.revision+1
                current = snapshot(canvas)
                @test resource(current,revised) == changed
                @test rasterize(current;backend=renderer)[10,26] == rgbx(200,40,70,255)
                @test rasterize(previous;backend=renderer).data == previous_bytes
            end
        end
        @test ImageTiles.registry_usage(registry).leases == 0
    finally
        close(renderer)
        close(registry)
    end

    preview = paint_pixels(brushes,layer)
    @test preview[4,26,13] == 255
    @test brushes.commit_stroke!(layer,stroke).tiles ≥ 3
    @test paint_pixels(brushes,layer) == preview
    @test brushes.undo!(layer) == stroke
    @test paint_pixels(brushes,layer) == committed
    @test brushes.redo!(layer) == stroke
    @test paint_pixels(brushes,layer) == preview

    eraser = brushes.RoundBrush(;diameter=10,mode=:erase)
    pending = brushes.begin_stroke!(layer,eraser,brushes.PointerSample(25.5,9.5,3,1))
    @test paint_pixels(brushes,layer)[4,26,10] == 0
    brushes.cancel_stroke!(layer,pending)
    @test paint_pixels(brushes,layer) == preview
    return preview
end

@testset "VellumBrushes consumer migration" begin
    @test VellumBrushes.PaintLayer === Brushes.PaintLayer
    @test VellumBrushes.RoundBrush === Brushes.RoundBrush
    @test VellumBrushes.PointerSample === Brushes.PointerSample
    @test !Brushes.COMPATIBILITY_LOADED[]
    canonical = check_layer(VellumBrushes)
    @test !Brushes.COMPATIBILITY_LOADED[]
    @test check_layer(Brushes) == canonical
    @test Brushes.COMPATIBILITY_LOADED[]
    mktempdir() do out
        current,legacy = (joinpath(out,name) for name in ("paint.png","legacy.png"))
        image = PaintLayerExample.save_paint_layer(current)
        previous = PaintLayerExample.save_paint_layer(legacy;brushes=Brushes)
        @test image.data == previous.data
        @test read(current) == read(legacy)
        @test read_image(current).data == image.data
        @test image[13,41] == rgbx(200,40,70,255)
        @test image[1,1] == rgbx(255,255,255,255)
    end
end
