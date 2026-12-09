# Lesson 06: Interactive Wasm Galleries, Live Data Layers, Scheduled Views & Brushes

Runnable script: `tutorials/guide/06_interactive_wasm_views_and_brushes.jl`

Moving beyond static images, Vellum gives you four distinct models for interactive graphics depending on what kind of responsiveness your app needs.

## 1. Zero-Runtime Browser & Native State Machines (`InteractiveDrawing` + `VellumGallery`)

Want interactive controls offline in an HTML file with **zero JavaScript hand-authored by you** and instant 60 FPS state switching? Express states and transitions in Julia with `InteractiveDrawing`:

- Define logical button/switch/range/segment hit boxes (`controls`) aligned directly with your drawn controls.
- Supply `transitions[state, action]` and `values[state, control]` (optionally with `feedback=true` for hover/press/focus highlights and `timers` for animations).
- `VellumGallery.savehtml("app.html", app; target=:compare)` lowers all frames and transition tables into one Wasm module (`wasm_module(app)`), while keeping accessibility semantics synchronized automatically.

## 2. Live Formula-Driven Layers (`DataDrawing`)

When geometry and text depend continuously on dynamic tabular rows (such as live charts, sparklines, or station tables), `drawing_layer` records symbolic row/model expressions (`row.pos`, `model.scale`) that compile directly to both CPU draws and Wasm memory loops without regenerating frames per frame.

## 3. Scheduled Editor Views (`VellumCanvasViews`)

For interactive vector editors with animation ticks and selective invalidation:
1. Hit-test vector objects with `is_point_in_path(ctx, path, x, y)`.
2. Call `invalidate!(view)` after edits or request animated ticks via `request_work!(view, clock_seconds; animate=...)`.
3. Hand the ready ticket (`take_ready!(view)`) to your presenter.
4. Sleep with zero timer CPU load whenever `next_work_time(view, now)` returns `nothing`.

## 4. Pressure-Sensitive Digital Painting (`VellumBrushes`)

`VellumBrushes` adds tiled bitmap painting with stroke smoothing and undo/redo history:
- `PaintLayer(w, h; tile_size=16)` and `RoundBrush(; diameter, color)`
- `begin_stroke!`, `append_samples!` (carrying `(x, y, time, pressure)`), `commit_stroke!`
- `undo!(layer)` and `redo!(layer)`
- Publish immutable tile snapshots (`paint_revision`) into `ImageTiles.RasterRegistry` for zero-tearing composite replay on `Canvas`.

```sh
julia --project=@vellum-examples tutorials/guide/06_interactive_wasm_views_and_brushes.jl
```

Next: [Lesson 07: Retained Reactive UIs, Pickers, 50k Tables & Floating Desktops](guide_07_retained_ui_and_desktops.md).
