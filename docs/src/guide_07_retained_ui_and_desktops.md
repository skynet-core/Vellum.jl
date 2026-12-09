# Lesson 07: Retained UI Widgets, Pickers, Virtual Tables & Desktops (`VellumUI`)

Runnable script: `tutorials/guide/07_retained_ui_and_desktops.jl`

`VellumUI` builds complete interactive applications and multi-window floating desktops in pure Julia—running identically headlessly for tests, exported offline to HTML+WebAssembly (`Canvas 2D`, `WebGL2`, `WebGPU`), or natively on Wayland/X11 via CPU, OpenGL, and Vulkan.

## 1. Declarative Widgets, Reactive Labels & Multi-Page Navigation

Mount reactive controls onto a `Panel` and bind live labels with pure dependency lists:

- **Text & numeric inputs**: `TextField`, `NumberField`, `Slider`, `NumberStepper`, `DateField`, `CodeTheme` / `CodeLine`, `Link`
- **Buttons & selectors**: `Button(..., command=Increment(:target))`, `CheckBox`, `Choice`, `Reveal`
- **Color pickers**: `RGBPicker` (atomic 3-channel RGB + Swatch popup) and `ColorPicker` (alpha `:blend`/`:additive` modes, HEX/Linear switch, clipboard copy, hue/SV pad)
- **Pages & reusable views**: group controls into `Page(:key, "Title", ...; description, captions)` or author reusable custom `View` structs addressed safely via `viewkey(view, :child)`.

## 2. Virtualized Large Tables (`Table`)

Mount tens of thousands of records (`Table(:stations, 50_000; ...)` or custom lazy `TableSource(n, id_at, cell_at)`) with constant-memory layout—Vellum only lowers rows intersecting the scroll viewport. Select (`select_row!`), reverse sort (`reverse_rows!`), scroll (`reveal_row!`), and resize columns interactively or from tests.

## 3. Themes (`LiquidGlassDesign`) & Floating Multi-Window Desktops

- Switch look and feel cleanly without changing app logic: `design!(studio, LiquidGlassDesign())` (or implement your own `AbstractDesign` via `surface_recipe`).
- Wrap multiple independent panels inside `floating_window(:id, "Title", (x, y, w, h); body=panel)` and combine them with `mount_desktop(...)`.
- Test any interaction headlessly with `pointer!`, `key!`, `value`, and `focused`.

## 4. Exporting to WebAssembly or Launching Natively with Live `DebugHUD`

```sh
julia --project=@vellum-examples tutorials/guide/07_retained_ui_and_desktops.jl
# Or open natively with live FPS / frame timing HUD overlay (press F12 to toggle!):
julia --project=@vellum-examples tutorials/guide/07_retained_ui_and_desktops.jl --window
```

Inside any native window (`run_window(desktop; target=:vulkan_queue, hud=true)` or `VELLUM_DEBUG_HUD=1`), press **`F12`** at any time to toggle the live FPS, step latency, present latency, and backend tag overlay (`vulkan` / `opengl` / `cpu`).

Next: [Lesson 08: Indexed 3D Scenes, `@scene_effect`, Mesh IO & Live AssetSync](guide_08_3d_meshes_shaders_and_sync.md).
