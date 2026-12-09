# Lesson 03: Typography, Shaping, Paragraphs, Hinting & LCD Subpixel Rendering

Runnable script: `tutorials/guide/03_typography_and_paragraphs.jl`

Why does text often look slightly different across macOS, Linux, and browsers? Font fallback and shaping engines differ per OS. Vellum solves this cleanly at two levels: **portable captured glyphs** (identical pixels everywhere) and **rich paragraph layout** (`VellumParagraphs`).

## 1. Inspecting Typefaces and Low-Level Shaping

Load an OpenType/TrueType font with `read_typeface` / `read_font`, measure text bounds via `layout_bounds(typeset(face, str))`, or shape raw Unicode codepoints with `HarfBuzz_jll`:

```julia
using Vellum, HarfBuzz_jll
tf = read_typeface(latin_path)
clusters = shape_text(tf, UInt32.(collect("Vellum AV Typography")))
```

## 2. Portable Captured Text & Script Fallback Chains

Inside a `Canvas` transaction, register raw font bytes once with `resource!(edit, :font, FontData(name, bytes))`, then draw with `Vellum.capture_text!(edit, text, (x, y); fallback_fonts=(...))`. Vellum shapes the run immediately and embeds the exact glyph IDs, positions, and font revisions in the `Frame`.

Even mixed-script bidirectional text (`"Mixed Latin + שלום fallback chain"`) exports cleanly to PNG, SVG, PDF, OpenGL, Vulkan, and browser Wasm with zero reliance on system font caches!

## 3. Multi-Span Wrapping Paragraphs (`VellumParagraphs`)

For wrapped prose, underlined/colored spans, alignment (`LeftAlign`, `CenterAlign`), and automatic ellipsis truncation:

```julia
import VellumParagraphs as Paragraphs

spans = [new_span("VellumParagraphs ", accent_font), new_span("body prose...", body_font)]
para = Paragraphs.new_paragraph(spans; width=280, height=74, lineHeight=22,
                                hAlign=LeftAlign, overflow=EllipsisOverflow)
layout = Paragraphs.layout_paragraph(para)
Paragraphs.fill_paragraph!(Context(img), layout, 20, 18)
```

You can also stroke glyphs with `Paragraphs.stroke_paragraph!` or inspect line counts and bounding boxes with `Paragraphs.paragraph_metrics(layout)`.

## 4. Grid Hinting & LCD Subpixel Text (`TextHinting`, `rasterize_lcd`)

For sharp UI body copy on desktop LCD panels:
- **Grayscale display fitting**: `rasterize(frame; hinting=TextHinting(mode=:light))` (or pre-fit for any renderer via `hinted_frame(frame; size=..., hinting=...)`).
- **3× subpixel RGB rendering**: capture solid axis-aligned text in its own overlay `Frame`, rasterize the opaque background `Image` first, and blend with `rasterize_lcd(text_frame, background; geometry=:rgb, hinting)`. Subpixel orders `:rgb`, `:bgr`, `:vrgb`, and `:vbgr` match horizontal or vertical physical LCD stripes.

```sh
julia --project=@vellum-examples tutorials/guide/03_typography_and_paragraphs.jl
```

Next: [Lesson 04: Images, Storage Leases, Zoom Pyramids, Tiles & OpenCV](guide_04_images_storage_and_codecs.md).
