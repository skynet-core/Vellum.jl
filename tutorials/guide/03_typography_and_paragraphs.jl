# Lesson 03 — Typography, Shaping, Multilingual BiDi Paragraphs, Hinting, and LCD Subpixels
# Run: julia --project=@vellum-examples tutorials/guide/03_typography_and_paragraphs.jl [output_dir]

using Vellum
import VellumParagraphs as Paragraphs
using HarfBuzz_jll

out_dir = mkpath(isempty(ARGS) ? get(ENV, "VELLUM_TUTORIAL_OUTPUT", joinpath(pkgdir(Vellum), "tutorials", "output")) : only(ARGS))

latin_path = joinpath(pkgdir(Vellum), "test", "fixtures", "LiberationSans-Regular.ttf")
hebrew_path = joinpath(pkgdir(Vellum), "test", "fixtures", "text", "NotoSansHebrew-Regular.ttf")

# 1. Low-level glyph shaping & metrics inspection
face = read_font(latin_path)
face.size = 20
tf = read_typeface(latin_path)
shaped_clusters = shape_text(tf, UInt32.(collect("Vellum AV Typography")))
@assert !isempty(shaped_clusters)
total_width = layout_bounds(typeset(face, "Vellum AV Typography")).x
@assert total_width > 100

# 2. Portable captured glyphs inside a Frame + fallback chain across scripts
bidi_frame = drawing(size=(440, 160)) do edit
    rectangle!(edit, 0, 0, 440, 160; fill=Solid(0.98, 0.98, 0.99))
    latin_ref = resource!(edit, :font, FontData("Liberation Sans", read(latin_path)))
    hebrew_ref = resource!(edit, :font, FontData("Noto Sans Hebrew", read(hebrew_path)))

    with_state(edit; font=latin_ref, font_size=24, fill=Solid(0.10, 0.16, 0.28)) do s
        Vellum.capture_text!(s, "Shaped portable headline", (24, 48))
    end
    with_state(edit; font=latin_ref, font_size=18, fill=Solid(0.22, 0.34, 0.52)) do s
        Vellum.capture_text!(s, "Mixed Latin + שלום fallback chain", (24, 90); fallback_fonts=(hebrew_ref,))
    end
end
savepng(joinpath(out_dir, "03_captured_text.png"), bidi_frame)
writeSvg(joinpath(out_dir, "03_captured_text.svg"), bidi_frame)

# 3. Rich styled multi-span wrapping paragraph with VellumParagraphs
bold_tint = new_font(tf)
bold_tint.size = 18
push!(empty!(bold_tint.paints), Paint(rgba(20, 74, 148, 255)))
bold_tint.underline = true
face.size = 16
push!(empty!(face.paints), Paint(rgba(36, 42, 52, 255)))
spans = [
    new_span("VellumParagraphs ", bold_tint),
    new_span("wraps mixed spans cleanly inside a fixed box and truncates overflowing endings with an ellipsis when needed.", face),
]
para = Paragraphs.new_paragraph(spans; width=280, height=74, lineHeight=22,
                                hAlign=LeftAlign, overflow=EllipsisOverflow)
layout = Paragraphs.layout_paragraph(para)
metrics = Paragraphs.paragraph_metrics(layout)
@assert metrics.lineCount >= 2 && metrics.width <= 280

p_img = new_image(320, 110)
fill!(p_img, rgba(250, 250, 252, 255))
p_ctx = Context(p_img)
Paragraphs.fill_paragraph!(p_ctx, layout, 20, 18)
savepng(joinpath(out_dir, "03_paragraph.png"), p_img)

# 4. Display grid fitting (TextHinting) & LCD RGB subpixel antialiasing
bg_frame = drawing(size=(260, 64)) do edit
    rectangle!(edit, 0, 0, 260, 64; fill=Solid(1, 1, 1))
end
text_only = drawing(size=(260, 64)) do edit
    latin_ref = resource!(edit, :font, FontData("Liberation Sans", read(latin_path)))
    with_state(edit; font=latin_ref, font_size=15, fill=Solid(0.08, 0.08, 0.10)) do s
        Vellum.capture_text!(s, "Crisp display subpixel text", (14, 38))
    end
end
hinting = TextHinting(mode=:light)
bg_opaque = rasterize(bg_frame)
lcd_img = rasterize_lcd(text_only, bg_opaque; geometry=:rgb, hinting)
grayscale_img = rasterize(text_only; hinting)
@assert any(p -> p.r != p.b, lcd_img)
@assert grayscale_img.data != lcd_img.data
savepng(joinpath(out_dir, "03_lcd_text.png"), lcd_img)

println("Lesson 03 complete -> lines=", metrics.lineCount, " width=", round(total_width; digits=1))
