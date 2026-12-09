# Lesson 01: Pixels, Colors, Immediate `Context`, Blends & Codecs

Runnable script: `tutorials/guide/01_pixels_colors_and_context.jl`

In this lesson you learn how Vellum stores images in memory, why colors are stored **premultiplied**, how to draw shapes immediately with `Context`, how to combine shapes with layers and blend modes, and how to read/write raster image files.

## 1. Straight vs. Premultiplied Alpha

Humans naturally write colors in **straight alpha** (`rgba(r, g, b, a)`), where `r = 220` means the surface pigment is bright coral even at `a = 128` (~50% opacity). Graphics pipelines store **premultiplied alpha** (`ColorRGBX`, constructed via `rgbx(...)` or `to_premultiplied_alpha(...)`), where red, green, and blue are already scaled by alpha:

```julia
straight = rgba(220, 80, 40, 128)
premul = rgbx(straight)                 # premul.r <= premul.a always holds
back_to_straight = to_straight_alpha(premul)
```

Premultiplying avoids dark fringes during bilinear filtering and compositing. Vellum `Image` buffers store premultiplied `ColorRGBX` bytes top-to-bottom, row-major.

You can also parse standard CSS strings via `parse_html_color("#2e6fa8")` or `parse_html_color("rgba(46, 111, 168, 0.8)")`.

## 2. Immediate Drawing with `Context`

Create an image with `new_image(width, height)` and attach a painter context via `Context(img)`:

- **Shapes & SVG paths**: `rounded_rect!(ctx, x, y, w, h, nw, ne, se, sw)`, `circle!(ctx, cx, cy, r)`, `ellipse!(ctx, cx, cy, rx, ry)`, `polygon!(ctx, cx, cy, r, sides)`, or parse standard SVG path strings with `add_path!(ctx.path, parse_path("M 0 0 L 40 40 ..."))`.
- **State stack**: `save!(ctx)` saves transforms, clips, line styles, and paints before `translate!`, `rotate!`, or `scale!`; `restore!(ctx)` unwinds cleanly.
- **Winding rules**: `fill!(ctx)` (`NonZero`) fills the union of paths, whereas `fill!(ctx, EvenOdd)` punches holes where paths overlap an odd number of times.
- **Strokes & dashes**: configure `ctx.lineWidth`, `ctx.lineCap` (`ButtCap`, `RoundCap`, `SquareCap`), `ctx.lineJoin` (`MiterJoin`, `RoundJoin`, `BevelJoin`), and `set_line_dash!(ctx, Float32[12, 7])` before calling `stroke!(ctx)`.

## 3. Isolated Layers, Blends & Pixel Filters

When you draw translucent elements inside a `save_layer!(ctx) ... restore!(ctx)` pair, Vellum renders the layer into an offscreen buffer and composites it once when `restore!` runs. `Context` supports all standard compositing blend modes (`NormalBlend`, `MultiplyBlend`, `ScreenBlend`, `OverlayBlend`, `DifferenceBlend`, `ExclusionBlend`, `HueBlend`, `ColorBlend`, etc.) and pixel filter helpers directly on `Image` (`blur!`, `invert!`, `spread!`, `apply_opacity!`, `flip_horizontal!`, `flip_vertical!`).

## 4. Saving & Reopening Multiple Image Formats

`write_file!` dispatches by extension across `.png`, `.qoi`, `.ppm`, `.bmp`, `.jpg`/`.jpeg`, and `.webp` (lossless QOI & PNG round-trip identically!).

```sh
julia --project=@vellum-examples tutorials/guide/01_pixels_colors_and_context.jl
```

Next: [Lesson 02: Retained Canvas, Groups, Effects & Vector Exports](guide_02_retained_canvas_and_vectors.md).
