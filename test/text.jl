
include("fixtures/text/corpus.jl")
include("opentype.jl")

"""Verify that the offline comparison cases exercise their intended shaping features."""
function test_text_corpus()
    @testset "Pinned multi-face text corpus" begin
        fonts = comparison_fonts()
        shaped = Dict{String,Any}()
        cpu = CPUBackend.Renderer()
        for case in TEXT_CASES
            frame,glyphs = comparison_frame(case,fonts)
            shaped[case.id] = glyphs
            @test !isempty(glyphs) && all(g -> g.id>0 && isfinite(g.x) && isfinite(g.y),glyphs)
            @test Set(getproperty.(glyphs,:face)) == Set(case.faces)
            @test all(g -> isvalid(case.text,Int(g.cluster)+1),glyphs)
            extent = TEXT_EXTENT .* case.density
            image = rasterize(frame;backend=cpu,size=extent)
            @test size(image) == reverse(extent)
            alpha = @view image.data[4:4:end]
            @test 0 < count(!iszero,alpha) < length(alpha)
            if case.id == "mixed-rtl"
                saved = Wire.decode_snapshot(Wire.encode_snapshot(frame)).frame
                @test rasterize(saved;backend=cpu,size=extent).data == image.data
            end
        end
        kerned,unkerned = shaped["kerning"],shaped["kerning-disabled"]
        @test getproperty.(kerned,:id) == getproperty.(unkerned,:id)
        @test last(kerned).x < last(unkerned).x
        @test length(shaped["ligature"]) == 8 && length(shaped["ligature-disabled"]) == 10
        hindi,marathi = shaped["devanagari-hindi"],shaped["devanagari-marathi"]
        @test getproperty.(hindi,:cluster) == getproperty.(marathi,:cluster)
        @test first(hindi).id != first(marathi).id
        marks = shaped["combining-marks"]
        @test marks[1].cluster == marks[2].cluster == 0 && marks[1].id != marks[2].id
        @test marks[4].cluster == marks[5].cluster == 4 && marks[5].y > marks[4].y
        @test issorted(getproperty.(shaped["arabic"],:cluster);rev=true)
        @test issorted(getproperty.(shaped["hebrew"],:cluster);rev=true)
        han = filter(g -> g.face == :cjk,shaped["cjk-fallback"])
        @test getproperty.(han,:cluster) == [3,6,9,12]
        @test first(shaped["mixed-ltr"]).cluster == 0 && first(shaped["mixed-rtl"]).cluster == 31
        for direction in ("mixed-ltr","mixed-rtl")
            @test only(filter(g -> g.cluster == 15,shaped[direction])).face == :arabic
            @test only(filter(g -> g.cluster == 30,shaped[direction])).face == :hebrew
        end
        no_space_face = comparison_case("fallback-without-space","漢 A",16;faces=(:liberation,:cjk))
        _,glyphs = comparison_frame(no_space_face,fonts)
        @test only(filter(g -> g.cluster == 3,glyphs)).face == :liberation
        plain = comparison_case("plain-han","A漢",16;faces=(:liberation,:cjk))
        joiner = comparison_case("fallback-grapheme-retry","A漢\u200d",16;faces=plain.faces)
        plain_frame,plain_glyphs = comparison_frame(plain,fonts)
        retry_frame,retry_glyphs = comparison_frame(joiner,fonts)
        @test retry_glyphs == plain_glyphs
        @test getproperty.(retry_glyphs,:face) == [:liberation,:cjk]
        @test rasterize(retry_frame;backend=cpu).data == rasterize(plain_frame;backend=cpu).data
        unavailable = comparison_case("unavailable-grapheme-retry","A漢\u200d",16)
        @test_throws "Missing font/presentation" comparison_frame(unavailable,fonts)
        new_line = comparison_case("line-break-face","سَلَام\n A",16;faces=(:liberation,:arabic))
        _,glyphs = comparison_frame(new_line,fonts)
        @test only(filter(g -> g.cluster == 13,glyphs)).face == :liberation
        test_raw_shaping(fonts,shaped["arabic"])
        missing = comparison_case("missing","\U0010ffff",16;faces=(:liberation,:variable))
        @test_throws "No font in the fallback chain covers grapheme" comparison_frame(missing,fonts)
        bitmap = comparison_case("bitmap-color","😀",16;faces=(:emoji,))
        @test_throws "Unsupported font glyph outlines" comparison_frame(bitmap,fonts)
    end
end

"""
    test_raw_shaping(fonts, arabic)

Compare standalone shaping with the captured Arabic glyphs, checking logical
cluster order and visual glyph order within each cluster. Exercise ligature
toggles, input validation and native GID outlines on the same pinned faces.
"""
function test_raw_shaping(fonts,arabic)
    script = UInt32(0x41726162)
    face = parse_ttf(fonts.arabic.bytes)
    word = UInt32.(collect("سَلَام"))
    clusters = shape_text(face,word;direction=RightToLeft)
    logical = sort!(unique(g.cluster for g in arabic))
    @test [getproperty.(cluster,:gid) for cluster in clusters] ==
        [[g.id for g in arabic if g.cluster == key] for key in logical]
    @test shape_text(face,word;script,direction=RightToLeft,language="ar") == clusters
    @test all(g -> isfinite(g.advance) && isfinite(g.xOffset) && isfinite(g.yOffset),Iterators.flatten(clusters))

    latin = parse_ttf(fonts.ligatures.bytes)
    ligatures = UInt32.(collect("office ffi"))
    @test sum(length,shape_text(latin,ligatures;features=((:liga,1),))) == 8
    @test sum(length,shape_text(latin,ligatures;features=((:liga,0),))) == 10
    space = UInt32[' ']
    @test shape_text(latin,space) == shape_text(latin,space;script=UInt32(0x5a797979),language="en")
    @test isempty(shape_text(latin,UInt32[]))
    @test_throws ArgumentError shape_text(latin,UInt32[0xd800])
    @test_throws ArgumentError shape_text(latin,UInt32[0x110000])
    @test_throws ArgumentError shape_text(latin,ligatures;direction=TextDirection(2))
    for language in ("","en\0GB","é")
        @test_throws ArgumentError shape_text(latin,ligatures;language)
    end
    @test_throws ArgumentError shape_text(latin,ligatures;features=(:mark,))
    gid = only(only(shape_text(latin,UInt32['o']))).gid
    @test gid > 0
    @test !isempty(glyph_path_by_gid(latin,gid).commands)
    missing = glyph_path_by_gid(latin,0)
    @test glyph_path_by_gid(latin,-1).commands == missing.commands
    @test glyph_path_by_gid(latin,typemax(Int)).commands == missing.commands
end

"""
    test_bundled_bidi_tables()

Check table lookups for representative letters, digits, neutral punctuation
and mirror pairs. Check fallback for missing entries and values outside the
table's basic-plane coverage.
"""
function test_bundled_bidi_tables()
    for (character,class) in (('A',1),('א',2),('ا',3),('7',4),('٧',5),
                              ('.',6),('(',9),('\u0378',9),('😀',9))
        @test Vellum._hbBidiClass(UInt32(character)) == class
    end
    ltr,rtl = UInt32(4),UInt32(5)
    for (cluster,base,direction) in (("..Aא",rtl,ltr),("..אA",ltr,rtl),
                                     ("..اA",ltr,rtl),("(7א",rtl,ltr),
                                     ("(٧א",rtl,ltr),("...",rtl,rtl),("",ltr,ltr))
        @test Vellum._hbResolvedDir(UInt32.(collect(cluster)),base) == direction
    end
    for (first,second) in (('(',')'),('[',']'),('⟨','⟩'))
        @test Vellum._hbMirror(UInt32(first)) == UInt32(second)
        @test Vellum._hbMirror(UInt32(second)) == UInt32(first)
    end
    for character in ('A','\u0378','😀')
        @test Vellum._hbMirror(UInt32(character)) == UInt32(character)
    end
    @test Vellum._hbScript(UInt32('\u0378')) == 0x5a797979
end

"""
    test_paragraph_cluster_contract(font)

Preserve the positional paragraph constructors and their layout across
the compatibility entry points. Check Unicode grapheme offsets and reject
style boundaries within a live grapheme. Exercise the bundled legacy
pairwise helpers with their supported codepoint classes.
"""
function test_paragraph_cluster_contract(font)
    span = new_span("Office A\u0301",font)
    options = (Span[span],0,0,Vellum.autoLineHeight,LeftAlign,TopAlign,ClipOverflow,LeftToRight)
    plain = Paragraph(options...)
    tagged = Paragraph(options...,UInt32(0x4c61746e),"en")
    baseline = layout_paragraph(new_paragraph(span.text,font))
    baseline_pixels = Image(96,40)
    fill_paragraph!(baseline_pixels,baseline,2,2)
    for paragraph in (plain,tagged)
        @test isempty(paragraph.features)
        pixels = Image(96,40)
        layout = layout_paragraph(paragraph)
        @test layout.clusters == baseline.clusters
        @test paragraph_metrics(layout) == paragraph_metrics(baseline)
        fill_paragraph!(pixels,layout,2,2)
        @test pixels.data == baseline_pixels.data
    end
    @test plain.script === plain.language === nothing
    @test tagged.script == 0x4c61746e && tagged.language == "en"

    mixed = "A\u0301\r\n👩\u200d💻\u1100\u1161\u11a8"
    clusters = Vellum._clustersInSpan(7,mixed)
    @test [(c.span,c.first,c.last) for c in clusters] == [(7,1,3),(7,3,5),(7,5,8),(7,8,11)]
    starts = Vellum._charStarts(mixed)
    @test starts == [collect(eachindex(mixed));ncodeunits(mixed)+1]
    for (prefix,suffix) in (("A","\u0301"),("\r","\n"),("👩","\u200d💻"),("\u1100","\u1161\u11a8"))
        @test_throws "Style spans must end at a grapheme boundary" new_paragraph(
            [new_span(prefix,font),new_span(suffix,font)])
    end
    @test_throws ArgumentError new_paragraph(String(UInt8[0xff]),font)
    ranges = UInt32[3,4,9,10,13,13]
    for (value,inside) in ((1,false),(3,true),(8,false),(9,true),(10,true),(13,true),(14,false))
        @test Vellum._inRanges(UInt32(value),ranges) == inside
    end
    for (character,kind) in (('\u1100',1),('\u1161',2),('\u11a8',3),('각',4),('A',0))
        @test Vellum._hangulClass(UInt32(character)) == kind
    end
    for (a,b,breaks) in (
        ('\r','\n',false),('A','\u0301',false),('क','\u093e',false),
        ('\u200d','💻',false),('\u1100','\u1161',false),('\u1161','\u11a8',false),
        ('각','\u11a8',false),('A','B',true),('\u11a8','A',true),
    )
        @test Vellum._canBreakCluster(UInt32(a),UInt32(b)) == breaks
    end
    @test Vellum._isCC(UInt32(0x85)) && !Vellum._isCC(UInt32('A'))
end

"""
    test_shaped_whitespace(font)

Check the line boxes, tabs, hard breaks and strikeout path of shaped text.
"""
function test_shaped_whitespace(font)
    script = UInt32(0x4c61746e)
    layout(text) = layout_paragraph(new_paragraph(text,font;script))
    empty = layout("")
    @test isempty(empty.clusters)
    @test length(empty.lines) == 1
    @test paragraph_metrics(empty).width == 0
    @test paragraph_metrics(empty).height > 0
    @test paragraph_metrics(layout("A\tB")).width ≈ paragraph_metrics(layout("A    B")).width
    broken = layout("A\r\nB\u2028")
    @test length(broken.lines) == 3
    @test isempty(last(broken.lines).clusters)
    @test paragraph_metrics(broken).height > paragraph_metrics(layout("AB")).height

    struck = copy(font)
    struck.strikethrough = true
    plain_image = new_image(128,48)
    marked_image = new_image(128,48)
    fill_paragraph!(plain_image,layout("Abcd"),2,2)
    fill_paragraph!(marked_image,layout_paragraph(new_paragraph("Abcd",struck;script)),2,2)
    @test count(p -> p.a > 0,marked_image) > count(p -> p.a > 0,plain_image)
end

"""Reject cycles when extending the public typeface fallback chain."""
function test_text_fallback_cycles()
    faces = comparison_fonts()
    latin = parse_ttf(faces.liberation.bytes)
    han = parse_ttf(faces.cjk.bytes)
    with_han = with_fallback(latin,Typeface[han])
    @test Vellum.fallbackTypeface(with_han,UInt32('漢')) === han
    @test_throws "already reachable" with_fallback(with_han,Typeface[han])
    push!(han.fallbacks,latin)
    @test_throws "already reachable" with_fallback(latin,Typeface[han])
    push!(latin.fallbacks,han)
    @test_throws "appears in its own fallback chain" with_fallback(latin,Typeface[])
end

function test_text()
    @testset "OpenType table qualification" test_opentype_tables(fontfile)
    @testset "Shaping, layout, and captured outlines" begin
        font = read_font(fontfile)
        @test has_glyph(font.typeface,UInt32('A'))
        @test get_advance(font.typeface,UInt32('A')) > 0
        for str in ("Hello", "A\u0301", "abc אבג", "office")
            p = new_paragraph(str,font)
            layout = layout_paragraph(p)
            @test paragraph_metrics(layout).width > 0
            im = new_image(128,48)
            fill_paragraph!(im, layout, 2, 2)
            @test any(p -> p.a > 0, im)
        end
        f = drawing(size=(80,32)) do edit
            ref = resource!(edit,:font,FontData("Liberation Sans",read(fontfile)))
            configure!(edit;font=ref,font_size=16)
            draw_text!(edit,"Hello",(2,20))
        end
        @test count(p -> p.a > 0,rasterize(f)) > 100
        @test rasterize(Wire.decode_snapshot(Wire.encode_snapshot(f)).frame).data == rasterize(f).data
        test_shaped_whitespace(font)
        @testset "Paragraph cluster and constructor contracts" test_paragraph_cluster_contract(font)
    end
    @testset "Bundled bidi compatibility tables" test_bundled_bidi_tables()
    test_text_corpus()
    @testset "Fallback graph cycle admission" test_text_fallback_cycles()
end

function test_hinting()
    @testset "Captured glyph groups and reusable hinting sessions" begin
        frame = drawing(size=(100,40)) do e
            ref = resource!(e,:font,FontData("Liberation Sans",read(fontfile)))
            configure!(e;font=ref,font_size=15)
            Vellum.capture_text!(e,"Hello",(3,25);features=((:liga,1),))
        end
        @test !isempty(frame.nodes)
        @test rasterize(Wire.fork_canvas(Wire.decode_snapshot(Wire.encode_snapshot(frame))) |> snapshot).data == rasterize(frame).data
        if Vellum.GridFitting.supported_abi()
            for mode in (:normal,:light,:unhinted)
                hinting = TextHinting(;mode)
                hinted = hinted_frame(frame;size=(200,80),hinting)
                im = rasterize(hinted;size=(200,80))
                @test any(p->p.a>0, im)
                @test rasterize(frame;size=(200,80),hinting).data == im.data
                @test_throws ArgumentError hinted_frame(frame;size=(0,0),hinting)
            end
        end
        @test_throws ArgumentError TextHinting(mode=:invalid)
    end

    if Vellum.GridFitting.supported_abi()
        @testset "Fitting the pinned multi-face corpus" begin
            fonts = comparison_fonts()
            sessions = [TextHinting(;mode) for mode in (:normal,:light,:unhinted)]
            for case in TEXT_CASES
                frame,_ = comparison_frame(case,fonts)
                extent = TEXT_EXTENT .* case.density
                if !iszero(case.angle)
                    @test_throws "axis-aligned transform" hinted_frame(frame;size=extent)
                    continue
                end
                source = only(frame.nodes).operation.nodes
                images = map(sessions) do hinting
                    fitted = hinted_frame(frame;size=extent,hinting)
                    paths = only(fitted.nodes).operation.nodes
                    @test fitted.resources === frame.resources
                    @test [(n.id,n.revision) for n in paths] == [(n.id,n.revision) for n in source]
                    @test all(i -> paths[i].operation isa Vellum.FillPath &&
                                   paths[i].operation.state === source[i].operation.state,eachindex(paths))
                    image = rasterize(fitted;size=extent)
                    @test any(p -> 0 < p.a < 255,image)
                    @test rasterize(frame;size=extent,hinting).data == image.data
                    return image
                end
                case.id == "kerning" && @test images[1].data != images[3].data
            end
        end
        @testset "Fallback provenance on cached fitted runs" begin
            case = only(c for c in TEXT_CASES if c.id == "cjk-fallback")
            frame,_ = comparison_frame(case,comparison_fonts())
            hinting = TextHinting()
            original = rasterize(frame;hinting).data
            node = first(only(frame.nodes).operation.nodes)
            run = node.operation
            function with_fallback_references(refs)
                altered = Vellum.TextRun(run.text,run.position,run.state,run.glyphs,
                    run.language,run.script,run.features,refs)
                children = (Vellum.SemanticNode(node.id,node.revision,altered),)
                return Frame(frame.schema_version,frame.canvas,frame.revision,frame.size,children,frame.resources)
            end
            @test_throws "duplicate text font reference" hinted_frame(with_fallback_references((run.state.font,));hinting)
            ref = only(run.fallback_fonts)
            foreign = ResourceRef(0,ref.id,ref.revision,ref.kind)
            stale = ResourceRef(ref.canvas,ref.id,ref.revision+1,ref.kind)
            @test_throws "invalid scoped font reference" hinted_frame(with_fallback_references((foreign,));hinting)
            @test_throws Vellum.ModelError hinted_frame(with_fallback_references((stale,));hinting)
            @test_throws "font count exceeded" hinted_frame(with_fallback_references(ntuple(_ -> ref,16));hinting)
            @test rasterize(frame;hinting).data == original
        end
        test_lcd_text()
    end
end

"""Check LCD channel ordering, translation, linear blending and admission on an opaque image."""
function test_lcd_text()
    @testset "Opaque text with physical LCD stripe geometry" begin
        hinting = TextHinting(mode=:light)
        make_text(x; alpha=1, grouped=false) = drawing(size=(64,48)) do edit
            font = resource!(edit,:font,FontData("Liberation Sans",read(fontfile)))
            configure!(edit;font,font_size=24,fill=Solid(0,0,0,alpha),opacity=grouped ? 0.5 : 1)
            Vellum.capture_text!(edit,"H",(x,34.5))
        end
        frame = make_text(12.25)
        white = rgbx(255,255,255,255)
        background = Image(64,48)
        fill!(background,white)
        for (first_order,reverse_order) in ((:rgb,:bgr),(:vrgb,:vbgr))
            normal = rasterize_lcd(frame,background;geometry=first_order,hinting)
            reverse = rasterize_lcd(frame,background;geometry=reverse_order,hinting)
            @test any(p -> p.r != p.b,normal)
            @test any(p -> p.r == p.g == p.b == 0,normal)
            @test all(pair -> begin
                a,b = pair
                a.a == b.a == 255 && (a.r,a.g,a.b) == (b.b,b.g,b.r)
            end,zip(normal,reverse))
        end
        horizontal = rasterize_lcd(frame,background;geometry=:rgb,hinting)
        @test horizontal.data != rasterize_lcd(frame,background;geometry=:vrgb,hinting).data
        shifted = rasterize_lcd(make_text(13.25),background;geometry=:rgb,hinting)
        @test all(shifted[y,x+1] == horizontal[y,x] for x in 1:63,y in 1:48)
        clipped = rasterize_lcd(make_text(-1.75),background;geometry=:rgb,hinting)
        @test all(clipped[y,x] == horizontal[y,x+14] for x in 1:50,y in 1:48)
        fractional = rasterize_lcd(make_text(12.75),background;geometry=:rgb,hinting)
        @test fractional.data != horizontal.data
        half = rasterize_lcd(make_text(12.25;alpha=0.5),background;geometry=:rgb,hinting)
        @test any(p -> p.r == p.g == p.b == 188,half)

        @test_throws "geometry" rasterize_lcd(frame,background;geometry=:unknown)
        transparent = copy(background)
        transparent[1,1] = rgbx(0,0,0,0)
        @test_throws "must be opaque" rasterize_lcd(frame,transparent;geometry=:rgb)
        @test_throws "unit-opacity" rasterize_lcd(make_text(12.25;grouped=true),background;geometry=:rgb,hinting)
        @test rasterize_lcd(frame,background;geometry=:rgb,hinting).data == horizontal.data
        @test all(==(white),background)

        fonts = comparison_fonts()
        for id in ("mixed-ltr","mixed-rtl","cjk-fallback")
            case = only(c for c in TEXT_CASES if c.id == id)
            text,_ = comparison_frame(case,fonts)
            opaque = Image(TEXT_EXTENT...)
            fill!(opaque,white)
            image = rasterize_lcd(text,opaque;geometry=:rgb,hinting)
            @test all(p -> p.a == 255,image)
            @test any(p -> p != white,image)
        end
    end
end
