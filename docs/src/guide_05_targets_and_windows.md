# Lesson 05: Unified Multi-Target Rendering, Wire Snapshots & Windows

Runnable script: `tutorials/guide/05_multi_target_rendering_and_windows.jl`

The superpower of a portable `Frame` is that **one definition runs on every output target** without rewriting your drawing code.

## 1. The Explicit Execution Lifecycle

Every Vellum backend implements the same four-stage contract:

1. `capabilities(backend)` — query supported features, formats, and profiles before running work.
2. `plan = prepare(backend, frame)` — validate capabilities and stage backend resources.
3. `surface = make_surface(backend, (w, h))` + `execute!(backend, surface, plan)` — render onto a caller-owned surface (`render(frame; backend)` combines `prepare`, `make_surface`, and `execute!`).
4. `img = readback(surface)` — detach pixels back into CPU memory when needed (or present a live GPU surface directly without readback).

For one-shot convenience, `rasterize(frame; target=...)` wraps the full pipeline on any target:

| Target | Backend Selected | Requirements |
| --- | --- | --- |
| `:cpu` | `CPUBackend.Renderer()` | None (always available) |
| `:vulkan_queue` | Vellum's owned Vulkan compute queue | `VulkanCore`, `Shaderc_jll`, Vulkan driver |
| `:vulkan` | GTK 4.14+ Vulkan renderer (or queue fallback headless) | Vulkan driver / GTK4 |
| `:opengl` | First-party GLX/Skia GPU backend | `Skia`, `Xorg_libX11_jll`, X11 `DISPLAY` |

## 2. Browser WebAssembly Export & Wire Snapshots

`savehtml("compare.html", frame; target=:compare)` compiles the frame into standalone WebAssembly that renders identically side by side on **Canvas 2D**, **WebGL2**, and **WebGPU** in an offline HTML file (or choose `:canvas`, `:webgl2`, `:webgpu` individually).

For saving or transmitting retained scenes between Julia processes cleanly, encode any snapshot with `Wire.encode_snapshot(frame)` (`.vtrw`) and decode later with `Wire.decode_snapshot(bytes)`.

## 3. Live Native Windows (`GLHost`, `GdkPresenter`, `WaylandSHM`)

Attach the exact same `Frame` to a live OS window via `GLHost.with_frame_window`:

```sh
julia --project=@vellum-examples tutorials/guide/05_multi_target_rendering_and_windows.jl --window
```

Inside a GTK4 window host, `GdkPresenter(surface_ptr; target=:vulkan)` coalesces frame updates cleanly on Wayland and X11; headless Wayland compositors can also present CPU frames via `WaylandSHM.Presenter`.

Next: [Lesson 06: Interactive Wasm Galleries, Data Layers, Views & Digital Brushes](guide_06_wasm_views_and_brushes.md).
