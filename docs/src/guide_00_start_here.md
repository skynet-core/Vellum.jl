# Start Here: Complete Vellum.jl Curriculum

Welcome to **Vellum.jl**. Whether you want to draw a single diagram to PNG/SVG/PDF, animate 2D scenes in WebAssembly, paint pressure-sensitive strokes, build cross-platform UI apps in pure Julia, or render interactive 3D meshes on CPU and Vulkan, this guide takes you from your first pixel to full mastery.

## Two Drawing Models in 30 Seconds

Vellum separates **how you describe a picture** from **where you draw it**:

| Concept | Best when you want… | Core Types | Outputs |
| --- | --- | --- | --- |
| **Immediate (`Context` + `Image`)** | Paint pixels straight into a caller-owned RGBA buffer, run image filters, blend pixels, or record a quick `Picture` | `Image`, `Context`, `Paint`, `Path` | PNG, BMP, QOI, PPM, JPEG, WebP, SVG/PDF (via `PictureRecorder`) |
| **Retained (`Canvas` + `Frame`)** | Build a structured scene graph once, revise objects by node ID, take immutable snapshots, and replay on any backend | `Canvas`, `CanvasEdit`, `Frame`, `PathData`, `Solid`, `LinearGradient` | CPU, OpenGL, Vulkan, Vulkan queue, SVG, PDF, Canvas 2D, WebGL2, WebGPU, native windows |

Once you own a `Frame`, switching targets is a single keyword or function call:

```julia
using Vellum

frame = drawing(size=(240, 140)) do edit
    rectangle!(edit, 0, 0, 240, 140; fill=Solid(0.95, 0.96, 0.99))
    with_state(edit; fill=Solid(0.16, 0.44, 0.74)) do s
        draw(s, rounded_rect_path(24, 24, 192, 92, 16))
    end
end

savepng("card.png", frame)                 # Headless CPU -> PNG
writeSvg("card.svg", frame)                # Resolution-independent vector SVG
writePdf("card.pdf", frame; dpi=96)        # Single-page vector PDF
savehtml("card.html", frame; target=:compare) # Offline Canvas 2D + WebGL2 + WebGPU Wasm
```

Notice the coordinate system used everywhere in drawing APIs:
- **Drawing coordinates (`x, y`)**: origin `(0, 0)` is the **top-left**, `+x` points **right**, `+y` points **down**.
- **Julia `Image` indexing (`img[row, col]`)**: 1-based **row first (`y`), column second (`x`)**, just like standard Julia matrices. `size(img)` returns `(height, width)`.

## Setting Up Your Environment

### Core 2D Drawing, Codecs, SVG, PDF & Wasm (No Extras Required)

From the repository checkout root:

```sh
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=. tutorials/vellum_foundations.jl
```

### Full Ecosystem Showcase (`@vellum-examples`)

Install Vellum plus all nine optional packages (`VellumUI`, `VellumGallery`, `VellumCanvasViews`, `VellumBrushes`, `VellumParagraphs`, `VellumImagePreviews`, `VellumScene3D`, `VellumMeshIO`, `VellumAssetSync`), typography shaping (`HarfBuzz_jll`), native window hosting (`GLFW_jll`), and Vulkan support (`VulkanCore`, `Shaderc_jll`):

```sh
julia --project=@vellum-examples -e '
using Pkg
Pkg.develop(path=pwd())
Pkg.develop([Pkg.PackageSpec(path=p) for p in readdir("packages"; join=true) if isfile(joinpath(p, "Project.toml"))])
Pkg.add(["HarfBuzz_jll", "JSON"])
# Optional for native windows & Vulkan rendering:
Pkg.add(["GLFW_jll", "VulkanCore", "Shaderc_jll"])
'
```

## Course Map

Start with the single-file runnable playground tour [Vellum Foundations](vellum_foundations.md), or work sequentially through every lesson and its standalone runnable script in `tutorials/guide/`:

| Lesson | Topic | Runnable Script |
| --- | --- | --- |
| **Warmup** | End-to-end Lighthouse card: immediate pixels to Wasm | `tutorials/vellum_foundations.jl` |
| [Lesson 01](guide_01_pixels_and_context.md) | Pixels, premultiplied colors, `Context`, paths, blends & raster codecs | `tutorials/guide/01_pixels_colors_and_context.jl` |
| [Lesson 02](guide_02_retained_canvas_and_vectors.md) | Retained `Canvas`, node edits, clips, groups, `BoxBlur`, SVG & PDF | `tutorials/guide/02_retained_canvas_and_vectors.jl` |
| [Lesson 03](guide_03_typography_and_paragraphs.md) | Fonts, HarfBuzz shaping, BiDi fallbacks, `VellumParagraphs`, hinting & LCD | `tutorials/guide/03_typography_and_paragraphs.jl` |
| [Lesson 04](guide_04_images_storage_and_codecs.md) | `ImageStorage` leases, codecs, TIFF pages, pyramids, tiles & OpenCV | `tutorials/guide/04_images_storage_tiles_and_codecs.jl` |
| [Lesson 05](guide_05_targets_and_windows.md) | Surfaces across CPU, Vulkan, OpenGL, Wasm `:compare`, `Wire` & windows | `tutorials/guide/05_multi_target_rendering_and_windows.jl` |
| [Lesson 06](guide_06_wasm_views_and_brushes.md) | `InteractiveDrawing`, `DataDrawing`, `CanvasView` & `VellumBrushes` | `tutorials/guide/06_interactive_wasm_views_and_brushes.jl` |
| [Lesson 07](guide_07_retained_ui_and_desktops.md) | `VellumUI` widgets, `RGBPicker`, 50k `Table`, Liquid Glass & desktops | `tutorials/guide/07_retained_ui_and_desktops.jl` |
| [Lesson 08](guide_08_3d_meshes_shaders_and_sync.md) | `VellumScene3D`, `@scene_effect`, `VellumMeshIO` & `VellumAssetSync` | `tutorials/guide/08_3d_meshes_shaders_and_sync.jl` |

You can run any guide script directly from the checkout root (outputs are written under `./tutorials/output/` by default, or pass a custom directory or set `VELLUM_TUTORIAL_OUTPUT`):

```sh
julia --project=@vellum-examples tutorials/guide/01_pixels_colors_and_context.jl
```

Continue to [Lesson 01: Pixels, Colors & Immediate Context](guide_01_pixels_and_context.md).
