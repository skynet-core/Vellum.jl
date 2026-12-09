# Lesson 04 — Images, Storage Leases, Zoom Pyramids, Tile Revisions, Codecs, and OpenCV
# Run: julia --project=@vellum-examples tutorials/guide/04_images_storage_tiles_and_codecs.jl [output_dir]

using Vellum
import VellumImagePreviews as Previews

out_dir = mkpath(isempty(ARGS) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(ARGS))

# 1. Draw with :nearest vs :linear sampling from a single Image resource
checker = new_image(4, 4)
for r in 1:4, c in 1:4
    checker[r, c] = isodd(r + c) ? rgbx(24, 66, 128, 255) : rgbx(242, 184, 62, 255)
end
sampling_frame = drawing(size=(220, 100)) do edit
    ref = resource!(edit, checker)
    with_state(edit; sampling=:nearest) do s
        draw_image!(s, ref, (12, 12, 76, 76))
    end
    with_state(edit; sampling=:linear) do s
        draw_image!(s, ref, (128, 12, 76, 76))
    end
end
s_img = rasterize(sampling_frame)
@assert s_img[25, 25] != s_img[25, 145] # crisp block vs interpolated gradient
savepng(joinpath(out_dir, "04_sampling.png"), s_img)

# 2. Zero-copy pixel leases and damage tracking with Vellum.ImageStorage
S = Vellum.ImageStorage
raw = zeros(UInt8, 4 * 6 * 4)
desc = S.PixelDescriptor(6, 4; format=:rgba8, alpha=:premultiplied)
buf = S.wrap_buffer(raw, desc)
rev0 = S.storage_revision(buf)
S.with_pixels(buf, (1, 1, 3, 2); access=:write) do lease
    for y in 1:2, x in 1:3
        S.write_channel!(lease, 0x20 * UInt8(x), y, x, 1)
        S.write_channel!(lease, 0x80, y, x, 3)
        S.write_channel!(lease, 0xff, y, x, 4)
    end
end
@assert S.damage_since(buf, rev0) != (0, 0)
close(buf)

# 3. Multipage TIFF inspection + custom ImageCodecs registry
tiff_path = joinpath(pkgdir(Vellum), "test", "fixtures", "pages-packbits.tiff")
pages = ImageCodecs.inspect_pages(tiff_path)
@assert !isempty(pages)
decoded_page = ImageCodecs.read_page(tiff_path, 1)
@assert decoded_page.source.width > 0
close(decoded_page)

registry = ImageCodecs.CodecRegistry()
probe = prefix -> prefix == UInt8[0x56, 0x4d]
inspect_custom = (io, limits, cancelled) -> begin
    probe(read(io, 2)) || throw(ArgumentError("bad magic"))
    ImageCodecs.ImageHeader(1, 1, :custom_px, :rgba, 8, :straight, :srgb, :declared, 1)
end
decode_custom = (bytes, header, limits, cancelled) -> begin
    out = Image(1, 1)
    out[1, 1] = rgbx(rgba(bytes[3], bytes[4], bytes[5], bytes[6]))
    return out
end
ImageCodecs.register_provider!(registry, ImageCodecs.CodecProvider(:custom, :custom_px, Returns(true),
    inspect_custom, decode_custom, nothing; probe, probe_bytes=2))
custom_res = ImageCodecs.decode_image(UInt8[0x56, 0x4d, 30, 140, 210, 255]; registry)
close(custom_res)

# 4. Tile pyramids & zoomed region leases via VellumImagePreviews
source_img = new_image(128, 128)
ctx = Context(source_img)
ctx.fillStyle = Paint(rgba(22, 108, 142, 255))
fill_rect!(ctx, 0f0, 0f0, 128f0, 128f0)
ctx.fillStyle = Paint(rgba(244, 128, 60, 255))
begin_path!(ctx); circle!(ctx, 64f0, 64f0, 42f0); fill!(ctx)
wrapped = S.wrap_buffer(source_img.data, S.PixelDescriptor(128, 128); owner=source_img)
levels = Previews.pyramid(wrapped; tile_size=32)
try
    view = Previews.view_request(levels, (16, 16, 64, 64); zoom=0.5)
    lease = Previews.prepare_region(levels, view)
    try
        vw, vh = view.region[3:4]
        zoomed = Image(vw, vh, UInt8[S.read_channel(lease, r, c, ch) for r in 1:vh for c in 1:vw for ch in 1:4])
        savepng(joinpath(out_dir, "04_pyramid_zoom.png"), zoomed)
    finally
        close(lease)
    end
finally
    close(levels); close(wrapped)
end

# 5. Tile registry revision reuse (upload only changed tiles)
treg = ImageTiles.RasterRegistry(; namespace=41, source_bytes=65536, max_assets=2, max_revisions=4, max_leases=16)
try
    left_tile = repeat(UInt8[220, 40, 40, 255], 64 * 8)
    right_a = repeat(UInt8[40, 120, 220, 255], 64 * 8)
    rev_a = ImageTiles.OwnedTileRevision(128, 8, [((0, 0), left_tile), ((1, 0), right_a)]; tile_size=64, share_pages=true)
    desc_a, pin_a = ImageTiles.publish_revision!(treg, rev_a)
    t_cpu = CPUBackend.Renderer(; raster_registry=treg)
    try
        tframe = drawing(size=(128, 8)) do edit
            draw_image!(edit, resource!(edit, :image, desc_a), (0, 0, 128, 8))
        end
        img_a = rasterize(tframe; backend=t_cpu)
        @assert img_a[4, 10] == rgbx(220, 40, 40, 255) && img_a[4, 90] == rgbx(40, 120, 220, 255)
    finally
        close(t_cpu)
        close(pin_a)
    end
finally
    close(treg)
end

# 6. Optional OpenCV acceleration on leased CPU buffers (when OpenCV_jll is installed)
if Base.find_package("OpenCV_jll") !== nothing
    @eval import OpenCV_jll
    provider = opencv_provider()
    cv_buf = S.allocate_buffer(8, 6; format=:bgr8, alpha=:none)
    try
        opencv_invert!(cv_buf; roi=(1, 1, 4, 3), library=provider)
        gray = opencv_gray(cv_buf; library=provider)
        @assert gray.report.copied_bytes == 48
        close(gray.buffer)
    finally
        close(cv_buf)
    end
    println("Lesson 04 complete (including OpenCV bridge) -> ", out_dir)
else
    println("Lesson 04 complete (OpenCV_jll not in active project; skipped OpenCV step) -> ", out_dir)
end
