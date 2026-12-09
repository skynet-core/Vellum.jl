# Vellum.jl

Contributors use Julia as the source language for browser and GPU programs. The repository rules define the Wasm and Vulkan compilation paths and track the migration of earlier implementations. [Implementation language](AGENTS.md)

Vellum is a Julia drawing library with a CPU rasterizer, retained scenes, text shaping, image codecs, SVG/PDF export, and an interactive WebAssembly viewer. From the checkout, start Julia with `julia --project=.` and run the following.

```julia
using Pkg
Pkg.instantiate()
using Vellum

frame = drawing(size=(128, 96)) do edit
    rectangle!(edit, 16, 12, 80, 56; fill=Solid(0.2, 0.5, 0.8))
end
savepng("rectangle.png", frame)
savehtml("gallery.html", (rectangle=frame, empty=Canvas(size=(128,96))); target=:compare)
```

Move a station on a map to try your first edit. Run `julia --project=. tutorials/route.jl` from the checkout and open `tutorials/output/route.png`, or change `route_y` in the notebook and run its cells. [Route script](tutorials/route.jl) · [Route notebook](tutorials/route.ipynb)

For a full beginner-to-advanced path through every layer of `Vellum.jl`:
- **Foundations starter (core Vellum, no extras)**: Run `julia --project=. tutorials/vellum_foundations.jl` to draw immediate pixels, compose retained gradients/clips/groups/text, mutate nodes by ID, export PNG/SVG/PDF/QOI, and build an interactive Wasm app (`Canvas 2D` / `WebGL2` / `WebGPU`). [Foundations script](tutorials/vellum_foundations.jl) · [Notebook](tutorials/vellum_foundations.ipynb)
- **Complete 8-lesson Curriculum (all subsystems & packages)**: Read the [Start Here Curriculum Guide](docs/src/guide_00_start_here.md) and run the progressive lessons in `tutorials/guide/` covering `Image`/`Context`, retained `Canvas`/SVG/PDF, `VellumParagraphs`/LCD hinting, `ImageStorage`/`ImageCodecs`/`VellumImagePreviews`/OpenCV, multi-target CPU/OpenGL/Vulkan/Wasm/`GLHost`, `VellumGallery`/`DataDrawing`/`VellumCanvasViews`/`VellumBrushes`, `VellumUI` desktops/tables/pickers, and `VellumScene3D`/`@scene_effect`/`VellumMeshIO`/`VellumAssetSync`.

The HTML contains the WebAssembly module, scene data and browser renderer. Julia lowers supported paths, strokes, captured text, clips, groups and dense images to draw commands. Wasmtime assembles the scene program in-process. The browser runs it on scene selection. On every replay, Wasm calls Vellum’s Julia-authored host bindings. Canvas 2D fills paths directly. WebGL2 and WebGPU draw instanced trapezoids from Wasm memory with Vellum’s shaders. Captured text uses shaped outlines. Dynamic browser labels use the browser font engine to create small glyph textures. The page reports unavailable renderers individually. A compatible browser and graphics driver are required for GPU targets. A trusted Julia author file passed to `savehtml` runs in a Julia subprocess.

To run the optional packages individually or try their examples, see the [package guide](packages/README.md).

## Interactive workshops

Edit and run the browser workshops in the [Docker playground](public/playground/readme.md). Each also runs locally as a Julia script or notebook.

Run `julia tools/cli.jl serve ui` from the checkout and open the printed localhost URL. The server uses the bundled WebGL2 desktop and requires only Julia. Use `--renderer webgpu` or `--renderer canvas` to choose a different initial renderer. Drag **Widget Gallery** over **Scene**, click the exposed Scene title to bring it forward, then collapse, resize or close either window. The demo picker reopens closed windows. [WebGL2 desktop](public/playground/previews/ui_demo-webgl2.html) · [WebGPU desktop](public/playground/previews/ui_demo-webgpu.html)

Set up the shared `@vellum-examples` environment once using the command in the [package guide](packages/README.md#run-examples-and-keep-the-output). From the repository root, run a lesson below; open its PNG or HTML output under `./tutorials/output/`. Each notebook uses the same environment. `VELLUM_TUTORIAL_OUTPUT` selects another output directory for these workshops.

| Workshop | Run from the repository root | Output | Notebook |
| --- | --- | --- | --- |
| [Live Binance candlesticks](tutorials/candlesticks.jl) | `julia --project=@vellum-examples tutorials/candlesticks.jl` | `candlesticks.html`, `candlesticks.wasm` | [Notebook](tutorials/candlesticks.ipynb) |
| [Orbiting 3D surface](tutorials/surface_plot.jl) | `julia --project=@vellum-examples tutorials/surface_plot.jl` | `surface-plot.html`, `surface-plot.wasm` | [Notebook](tutorials/surface_plot.ipynb) |
| [Touch controls](tutorials/touch_controls.jl) | `julia --project=@vellum-examples tutorials/touch_controls.jl` | `touch-controls.html`, `touch-controls.wasm` | [Notebook](tutorials/touch_controls.ipynb) |
| [Retained component studio](tutorials/ui_demo.jl) | `julia --project=@vellum-examples tutorials/ui_demo.jl` | `panel.png`, `ui-demo.html`, `ui-demo.wasm`, `floating-windows/desktop.html`, `table/stations.html` | [Notebook](tutorials/ui_demo.ipynb) |
| [Signal dashboard](tutorials/signal_desk.jl) | `julia --project=@vellum-examples tutorials/signal_desk.jl` | `signal-desk.html`, `signal-desk.wasm` | [Notebook](tutorials/signal_desk.ipynb) |
| [Glass market](tutorials/glass_market.jl) | `julia --project=@vellum-examples tutorials/glass_market.jl` | `glass-market.html`, `glass-market.wasm` | [Notebook](tutorials/glass_market.ipynb) |
| [Liquid Glass framework](tutorials/liquid_glass.jl) | `julia --project=@vellum-examples tutorials/liquid_glass.jl` | `liquid-glass.html`, `liquid-glass.wasm` | [Notebook](tutorials/liquid_glass.ipynb) |
| [Glass toolbar](tutorials/glass_controls.jl) | `julia --project=@vellum-examples tutorials/glass_controls.jl` | `glass-controls.html`, `glass-controls.wasm` | [Notebook](tutorials/glass_controls.ipynb) |
| [Extrude a phone stand](tutorials/mesh_print.jl) | `julia --project=@vellum-examples tutorials/mesh_print.jl` | `phone-stand.obj`, `phone-stand.stl`, `phone-stand.png` | [Notebook](tutorials/mesh_print.ipynb) |
| [Repaint a crystal](tutorials/mesh_paint.jl) | `julia --project=@vellum-examples tutorials/mesh_paint.jl` | `crystal.glb`, `crystal.png` | [Notebook](tutorials/mesh_paint.ipynb) |
| [Import and instance a mesh](tutorials/mesh_interchange.jl) | `julia --project=@vellum-examples tutorials/mesh_interchange.jl` | `markers.gltf`, `markers.glb`, `markers.png` | [Notebook](tutorials/mesh_interchange.ipynb) |

To highlight a crystal facet in Julia, set `preview_effect = true` in the crystal notebook and change `highlight_strength`. The same effect runs on CPU or Vulkan by changing one renderer setting. The package guide also shows how to supply a native shader with a Julia CPU variant. [Crystal notebook](tutorials/mesh_paint.ipynb) · [Scene effect instructions](packages/README.md#run-a-julia-authored-scene-effect)

The HTML workshops run offline after export. The candlestick chart fetches public Binance market data without a key. On Linux, set `VELLUM_TUTORIAL_HOST=wayland` or `x11` to open supported workshops in a native window; see the [desktop and UI setup](packages/README.md#run-examples-and-keep-the-output). The mesh lessons read bundled models and render previews on the CPU.

## Tests and visual reports

The [Vellum wiki](https://github.com/skynet-core/Vellum.jl/wiki) and its [in-repository guides](docs/wiki/Home.md) cover installation, testing, profiling, and drawing from an immutable frame into an owned surface.

Run `using Pkg; Pkg.test()` with the repository project active. The generated reports open locally in a browser. To reproduce the desktop workload on Linux, set `ENV["VELLUM_TEST_GLFW"]="true"` and `ENV["VELLUM_TEST_WAYLAND"]="required"` in a Julia session with access to X11 and Wayland before running the tests or coverage tool.

| Report | What it measures |
| --- | --- |
| Source line coverage (`reports/coverage.html`) | Expand a file to see execution counts, missed lines and Julia source. |
| Coverage for editors (`reports/coverage.info`) | LCOV counts and repository-relative paths for source coverage overlays. |
| CPU samples (`profiles/cpu.html`) | Inclusive samples in the warmed test workload, with an inventory of package methods. |
| Direct CPU timings (`profiles/cpu-methods.html`) | Median and p95 time per input, allocations per batch, and the method definitions exercised by the pixel, geometry and codec workloads. |
| CPU stacks for VS Code (`profiles/cpu.cpuprofile`) | Open the file directly in VS Code to inspect the sampled stacks. |
| GPU timings (`profiles/gpu.html`) | CUDA event measurements for pixel blends, color helpers and geometry methods, checked against CPU results. Expand the method inventory to see which methods still lack a device measurement. |
| OpenGL frame profile (`profiles/opengl.html`) | Host submission, GPU timestamps and readback for a warmed frame, with a downloadable Perfetto timeline. |
| Vulkan queue profile (`profiles/vulkan.html`) | Host submission, checked device timestamps and mapped readback for an offscreen production draw, with a Perfetto timeline. The companion `profiles/vulkan-methods.html` measures 13 Julia device functions. |
| Raw Vulkan window captures (`reports/vulkan-windows/index.html`) | Whole Wayland compositor outputs beside CPU references, plus per-frame error and GPU blit time. The Linux matrix publishes these captures for each architecture. |
| Browser frame profiles (`profiles/canvas.html`, `profiles/webgl2.html`, `profiles/webgpu.html`) | Submission and pixel readback for 51 Wasm replays on each backend, with device timing on WebGL2 and WebGPU. |
| Cairo and Skia glyph comparisons (`reports/fonts.html`) | Actual-size and enlarged masks for the same positioned glyphs, with per-renderer alpha differences. |

Regenerate the coverage report with `julia --project=tools/coverage tools/coverage.jl reports/coverage.tsv`. It measures a fresh source copy and writes the HTML before enforcing the 95% minimum. To regenerate the CPU reports, run the following in the repository project.

```julia
using Pkg
Pkg.test(; test_args=["--profile", abspath("profiles")])
```

For GPU measurements, instantiate the environment with `julia --project=tools/profile/gpu -e 'using Pkg; Pkg.instantiate()'`. Then run the following in Julia with the repository project active on a CUDA-capable machine. The script reports any numerical differences and exits unsuccessfully when its comparison tolerance is exceeded.

```julia
push!(LOAD_PATH, abspath("tools/profile/gpu"))
push!(ARGS, abspath("profiles/gpu.tsv"))
include("tools/profile/gpu.jl")
```

The [browser integration check](tools/browser/check.jl) drives Chromium through its local DevTools connection. It uses a disposable profile and checks actual pixels before and after switching scenes on all three targets. Instantiate `tools/browser`, then add that directory to `LOAD_PATH` and include the check in the repository project. Use `--headed` for a desktop session and `--reports` to open the coverage and profile reports, expand a source listing, and validate the CPU sample file. The [link checker](tools/check_links.jl) checks relative source references and contacts the external documentation and artifact URLs.

## Native integrations

The default installation supports headless CPU drawing, PNG/JPEG and Wasm export. The desktop project adds shaping, WebP and window providers. Applications can add individual providers and enable OpenCV separately. [Provider installation guide](docs/wiki/Building.md)

On Linux, `WaylandSHM.Presenter(display, shm, surface; max_size)` presents CPU surfaces through Wayland shared memory. On an X11 display, `rasterize(frame; target=:opengl)` can render solid paths, strokes, clips and isolated groups through a first-party GLX/Skia backend. It owns its offscreen context and reads back premultiplied RGBA pixels. On a Linux desktop with Vulkan-enabled GTK 4.14+, `target=:vulkan` selects the native GSK Vulkan renderer. A headless `target=:vulkan` request, or an explicit Vulkan device selection, runs Vellum’s Julia draw kernel on its own Vulkan queue. The desktop project includes VulkanCore and Shaderc_jll. See the wiki for the compact profile limits and asynchronous submission API. The extended bridge APIs remain available. The chart accepts a host and a renderer independently.

The tutorial rendering report (`reports/tutorials/index.html`) compares each tutorial's Julia drawing on the CPU, native OpenGL, native Vulkan and WebGL2. Run the browser check with `--headed --tutorial-proof --workshops --live-binance` to regenerate the images and exercise the controls. The live chart uses Vellum's `DataDrawing` layer API. Its platform adapters deliver input and market data.

For a Linux application that owns a GDK window, `GdkPresenter(window_pointer; target=:opengl)` or `target=:vulkan` draws directly to that window on Wayland and X11. Submit the same retained `Frame` with `present!`. The presenter handles redraw and resize through the GTK frame clock. [Window ownership and example](docs/wiki/Library-usage.md)

## License

Vellum's code, documentation and tutorials are licensed under the [Apache License, Version 2.0](LICENSE). The [project notice](NOTICE) identifies the copyright holders. Third-party components carry their own terms. See the [text fixture licenses](test/fixtures/text/README.md) for the bundled test fonts.

The compact Vulkan queue also presents directly to X11 and Wayland. Pass `target=Vellum.VulkanBackend.QueueBackend()` to `Vellum.GLHost.with_frame_window` and choose `platform=:x11` or `:wayland`. [Runnable window example](docs/wiki/Library-usage.md)
