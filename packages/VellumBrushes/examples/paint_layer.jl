"""
    PaintLayerExample

Publish a pressure-sensitive stroke into a Vellum canvas and save its PNG.
"""
module PaintLayerExample

using Vellum
import VellumBrushes

"""
    with_paint(f, brushes, layer, registry; preview=true, asset=nothing)

Publish an immutable paint revision and pass its descriptor to `f` while
its pin is live. An existing `asset` keeps the same registry identity.
Release the pin on return and close unpublished sources on failure.
"""
function with_paint(f,brushes,layer,registry;preview=true,asset=nothing)
    source = brushes.paint_revision(layer;preview)
    descriptor,pin = try
        ImageTiles.publish_revision!(registry,source;asset)
    catch
        close(source)
        rethrow()
    end
    try
        return f(descriptor)
    finally
        close(pin)
    end
end

"""
    save_paint_layer(path::AbstractString; brushes=VellumBrushes)

Draw a pressure ramp across tile boundaries, commit it, and undo and redo
the stroke. Composite the final paint over a background and write it as PNG.
The returned image owns its pixels. File and renderer errors propagate.
"""
function save_paint_layer(path::AbstractString;brushes=VellumBrushes)
    layer = brushes.PaintLayer(48,32;tile_size=8)
    brush = brushes.RoundBrush(;diameter=10,color=(200,40,70))
    stroke = brushes.begin_stroke!(layer,brush,brushes.PointerSample(5.5,19.5,0,1;pressure=0.2))
    brushes.append_samples!(layer,stroke,(
        brushes.PointerSample(19.5,16.5,0.3,1;pressure=0.5),
        brushes.PointerSample(40.5,12.5,0.8,1;pressure=1),
    ))
    brushes.commit_stroke!(layer,stroke)
    brushes.undo!(layer)
    brushes.redo!(layer)

    registry = ImageTiles.RasterRegistry(;namespace=11,source_bytes=2^20,max_assets=1,max_revisions=1,max_leases=8)
    try
        return with_paint(brushes,layer,registry) do descriptor
            frame = drawing(size=(48,32)) do edit
                rectangle!(edit,0,0,48,32;fill=Solid(1,1,1))
                draw_image!(edit,resource!(edit,:image,descriptor),(0,0,48,32))
            end
            renderer = CPUBackend.Renderer(;raster_registry=registry)
            try
                image = rasterize(frame;backend=renderer)
                savepng(path,image)
                return image
            finally
                close(renderer)
            end
        end
    finally
        close(registry)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    save_paint_layer(only(ARGS))
end

end
