# Lesson 04: Images, Storage Leases, Codecs, Zoom Pyramids & Tiles

Runnable script: `tutorials/guide/04_images_storage_and_codecs.jl`

Vellum separates raw pixel ownership (`ImageStorage`), encoded file formats (`ImageCodecs`), zoomed pyramid caches (`VellumImagePreviews`), and GPU/tile upload registries (`ImageTiles`).

## 1. Drawing Cropped Images with `:nearest` vs. `:linear` Sampling

Register a dense `Image` resource with `resource!(edit, image)` and paint any rectangular subset via `draw_image!(edit, ref, dest_rect; source=src_rect)`:
- `sampling=:nearest`: keeps sharp pixel-art edges without blurring.
- `sampling=:linear`: smoothly interpolates premultiplied texels inside the source footprint without bleeding outside pixels.

## 2. Zero-Copy Pixel Buffers & Scoped Damage Tracking (`Vellum.ImageStorage`)

Instead of copying gigabytes of pixel arrays, `ImageStorage` wraps existing byte buffers with explicit format, alpha, and stride metadata (`PixelDescriptor`), hands out scoped `:read` or `:write` leases (`with_pixels`), and records exact dirty byte ranges (`damage_since`) for downstream uploaders.

## 3. Bounded Codecs, Multipage TIFF & Custom Format Plugins (`ImageCodecs`)

- Inspect headers safely before decoding pixels (`inspect_image`) with byte-budget enforcement.
- Read multipage documents (`inspect_pages`, `read_page`) or animated sequences (`eachframe` on GIF/WebP).
- Register your own binary format cleanly into a `CodecRegistry` with a prefix `probe`, header inspector, and decoder.

## 4. Zoom Pyramids & Shared Tile Revisions (`VellumImagePreviews`, `ImageTiles`)

- **`VellumImagePreviews`**: Build multi-level mipmap pyramids (`pyramid(source; tile_size=32)`) and fetch scaled viewports cleanly (`view_request`, `prepare_region`), closing each `lease` and `levels` handle when done.
- **`ImageTiles.RasterRegistry`**: Publish immutable tile collections (`OwnedTileRevision(..., share_pages=true)`). Replacing only one tile reuses unchanged tile hashes, avoiding redundant CPU-to-GPU uploads on desktop/OpenGL/Vulkan backends.

## 5. Optional OpenCV Interoperability (`OpenCV_jll`)

When `OpenCV_jll` is present in the project, `opencv_invert!` and `opencv_gray` borrow `ImageStorage` buffers safely over zero-copy ROI leases without mutating pixels outside the requested ROI.

```sh
julia --project=@vellum-examples tutorials/guide/04_images_storage_tiles_and_codecs.jl
```

Next: [Lesson 05: Multi-Target Rendering, Snapshots & Native Windows](guide_05_targets_and_windows.md).
