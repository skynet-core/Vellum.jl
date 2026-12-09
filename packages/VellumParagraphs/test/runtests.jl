using Test, Vellum
include("workshop.jl")

"""
    verify_packaged_paragraphs(dir, font_path, legacy, unshaped, portable)

Compare bounded layouts and PNGs across both APIs. Draw a layout created
before the optional package was loaded.
"""
function verify_packaged_paragraphs(dir,font_path,legacy,unshaped,portable)
    @test Vellum.PARAGRAPH_ENGINE[] === VellumParagraphs.Engine
    @test VellumParagraphs.ParagraphLayout === ParagraphLayout
    @test VellumParagraphs.Paragraph === Paragraph
    image = new_image(144,136)
    fill!(image,rgba(245,246,251,255))
    context = Context(image)
    VellumParagraphs.fill_paragraph!(context,legacy.wrapped,12,4)
    VellumParagraphs.stroke_paragraph!(context,legacy.caption,12,102;strokeWidth=0.8)
    @test image.data == legacy.image.data

    packaged = paragraph_workshop(VellumParagraphs,font_path,joinpath(dir,"packaged.png"))
    @test VellumParagraphs.paragraph_metrics(packaged.wrapped) == paragraph_metrics(legacy.wrapped)
    @test VellumParagraphs.paragraph_metrics(packaged.caption) == paragraph_metrics(legacy.caption)
    @test packaged.caption.clusters == legacy.caption.clusters
    @test read(joinpath(dir,"packaged.png")) == read(joinpath(dir,"legacy.png"))

    layout = unshaped_text_workshop(VellumParagraphs,font_path,joinpath(dir,"unshaped-packaged.png"))
    @test layout.lines == unshaped.lines
    @test layout.positions == unshaped.positions
    @test layout.selectionRects == unshaped.selectionRects
    @test read(joinpath(dir,"unshaped-packaged.png")) == read(joinpath(dir,"unshaped.png"))
    @test rasterize(Wire.decode_snapshot(Wire.encode_snapshot(portable)).frame).data ==
          read_image(joinpath(dir,"portable.png")).data
end

"""
    verify_ellipsis_boundaries(font_path)

Force the ellipsis to replace the first visible grapheme in a multispan
paragraph, then compare it with an independently shaped marker. Also
check rejection when the marker itself exceeds the box.
"""
function verify_ellipsis_boundaries(font_path)
    font = read_font(font_path)
    marker = VellumParagraphs.layout_paragraph(new_paragraph("…",font))
    extent = VellumParagraphs.paragraph_metrics(marker)
    spans = Span[new_span("",font),new_span("Wide wide words",font),new_span(" followed by a third span",font)]
    options = (;width=extent.width,height=extent.height)
    shortened = VellumParagraphs.layout_paragraph(new_paragraph(spans;options...,overflow=EllipsisOverflow))
    @test length(shortened.clusters) == 1
    @test only(shortened.clusters) == Cluster(2,1,2)
    @test VellumParagraphs.paragraph_metrics(shortened) == extent
    @test shortened.paragraph.spans === spans
    @test_throws "Paragraph box cannot fit its ellipsis" VellumParagraphs.layout_paragraph(
        new_paragraph(spans;width=extent.width/2,height=extent.height,overflow=EllipsisOverflow))
    packed = Image(64,48)
    reference = Image(64,48)
    bounded = VellumParagraphs.layout_paragraph(new_paragraph("…",font;options...))
    VellumParagraphs.fill_paragraph!(packed,shortened,3,2)
    VellumParagraphs.fill_paragraph!(reference,bounded,3,2)
    @test packed.data == reference.data && any(pixel->pixel.a>0,packed)
    VellumParagraphs.stroke_paragraph!(packed,shortened,3,2;strokeWidth=1.5)
    VellumParagraphs.stroke_paragraph!(Context(reference),bounded,3,2;strokeWidth=1.5)
    @test packed.data == reference.data
end

@testset "Packaged paragraph layout and core glyph positioning" begin
    font_path = joinpath(pkgdir(Vellum),"test","fixtures","LiberationSans-Regular.ttf")
    mktempdir() do dir
        @test Vellum.PARAGRAPH_ENGINE[] === nothing
        portable = portable_text_workshop(font_path,joinpath(dir,"portable.png"))
        @test Vellum.PARAGRAPH_ENGINE[] === nothing
        @test !isempty(typeset(read_font(font_path),"Unbounded text").positions)
        @test Vellum.PARAGRAPH_ENGINE[] === nothing

        legacy = paragraph_workshop(Vellum,font_path,joinpath(dir,"legacy.png"))
        @test Vellum.PARAGRAPH_ENGINE[] === Vellum.LegacyParagraphEngine
        @test paragraph_metrics(legacy.wrapped).lineCount == 3
        @test paragraph_metrics(legacy.caption).lineCount == 1
        @test length(legacy.caption.clusters) < length(legacy.caption.paragraph.spans[1].text)
        @test paragraph_metrics(legacy.caption).width <= legacy.caption.paragraph.width
        @test all(legacy.wrapped.shapedPos[i].baselineY < legacy.wrapped.shapedPos[i+1].baselineY
                  for i in 1:2)
        @test legacy.wrapped.shapedPos[1].order != sort(legacy.wrapped.shapedPos[1].order)
        unshaped = unshaped_text_workshop(Vellum,font_path,joinpath(dir,"unshaped.png"))
        @test length(unshaped.lines) == 3
        @test first(unshaped.positions).x > 0
        @test minimum(getproperty.(unshaped.positions,:y)) > 20
        @eval import VellumParagraphs
        Base.invokelatest(verify_packaged_paragraphs,dir,font_path,legacy,unshaped,portable)
        @testset "Ellipsis grapheme and pixel bounds" Base.invokelatest(verify_ellipsis_boundaries,font_path)
    end
end
