# Lesson 02: Retained `Canvas`, Transforms, Groups, Effects & SVG/PDF Export

Runnable script: `tutorials/guide/02_retained_canvas_and_vectors.jl`

Immediate drawing mutates pixels once and forgets how they were constructed. **Retained drawing** builds a tree of immutable visual operations inside a `Canvas` so you can inspect node IDs, swap geometry cleanly across revisions, and export the exact same drawing to raster surfaces **or** infinitely sharp vector SVG and PDF files.

## 1. Transactions, Node IDs & Snapshots

Every edit happens inside `transaction!(canvas) do edit ... end`:

```julia
canvas = Canvas(; size=(420, 240))
ids = transaction!(canvas) do edit
    backdrop = rectangle!(edit, 0, 0, 420, 240; fill=Solid(0.97, 0.96, 0.92))
    badge = with_state(edit; fill=Solid(0.14, 0.38, 0.64)) do s
        draw(s, rounded_rect_path(25, 40, 160, 90, 14); mode=:fill)
    end
    (; backdrop, badge)
end
rev1 = snapshot(canvas)
```

Notice two crucial properties:
1. `ids.badge` is a stable `UInt64` identifier returned by `draw` / `rectangle!`.
2. `rev1` is a **pure immutable `Frame`**. Later transactions on `canvas` (`replace_node!`, `Vellum.update_node!`, `remove_node!`) produce `rev2` without changing `rev1`, making undo/history, comparison tests, and background thread rendering safe by construction.

## 2. Scoped Transforms, Linear Gradients, Clips & Groups

- **`Transform2D`**: compose affine transforms (`t_outer * t_inner`, right operand applied first) inside `with_state(edit; transform=...)`.
- **`LinearGradient`**: interpolate across `GradientStop`s either in `:local` shape space or `:canvas` space.
- **`with_group(edit; opacity=..., blend=..., effect=...)`**: isolate child nodes before applying group opacity, clipping (`clip(g, circle_path(...))`), or `BoxBlur(rx, ry)`.

## 3. Recording Vectors from Immediate Commands (`PictureRecorder`)

If you already wrote immediate-mode `Context` code (`begin_path!`, `rounded_rect!`, `circle!`, `fill!`, `stroke!`), `PictureRecorder(width, height)` exposes a matching `RecordingContext` (`recorder.ctx`). Calling `finish_recording!(recorder)` yields a resolution-independent `Picture` ready for `write_svg!` and `write_pdf!`.

## 4. Strict Portable Vectors vs. `RenderPolicy` Fallbacks

By default, `writeSvg("out.svg", frame)` and `writePdf("out.pdf", frame; dpi=144)` enforce the strict `:portable2d` profile (`CapabilityError` if a frame contains `BoxBlur` or dashed strokes that cannot stay pure vector without rasterizing). When you intentionally want a blur effect in SVG/PDF, pass:

```julia
policy = RenderPolicy(:allow_rasterization; raster_size=(200, 100), byte_budget=4 * 1024 * 1024)
result = writeSvg("blur.svg", blur_frame, policy)
```

Only the blurred group becomes an embedded cropped image while surrounding vector artwork remains crisp paths, and `result.report` details every rasterized node and memory byte.

```sh
julia --project=@vellum-examples tutorials/guide/02_retained_canvas_and_vectors.jl
```

Next: [Lesson 03: Typography, Shaping, BiDi Paragraphs & Display Fitting](guide_03_typography_and_paragraphs.md).
