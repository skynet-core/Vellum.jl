"""
    opentype_words(values...)

Encode signed or unsigned 16-bit fixture fields in big-endian order.
"""
opentype_words(values...) = UInt8[byte for value in values for byte in ((value >> 8)&0xff,value&0xff)]

"""
    test_opentype_metrics_and_names(font_path)

Check compact hmtx metrics, missing glyph lookup, versioned maxp extents and
Unicode names with valid and unpaired UTF-16 surrogates.
"""
function test_opentype_metrics_and_names(font_path)
    V = Vellum
    font = parse_open_type(read(font_path))
    missing = UInt32(0x10ffff)
    @test !V.hasGlyph(font,missing)
    @test V._otGlyphId(font,missing) === UInt16(0)
    default = V._otParseGlyfGlyph(font,UInt16(0))
    V.transform(default,scale(Vec2(1,-1)))
    @test get_glyph_path(font,missing).commands == default.commands
    @test get_glyph_path(font,missing) === get_glyph_path(font,missing)

    hhea, maxp = V.OtcHhea(20,-5,3,2), V.OtcMaxp(4)
    hmtx = opentype_words(80,-4,90,6,-11,13)
    font.hmtx = V._otParseHmtx(hmtx,1,hhea,maxp)
    @test_throws ArgumentError V._otParseHmtx(hmtx[1:end-1],1,hhea,maxp)
    for (glyph, expected) in enumerate(((80,-4),(90,6),(90,-11),(90,13),(90,0)))
        rune = UInt32(0xe000+glyph)
        font.cmap.runeToGlyphId[rune] = UInt16(glyph-1)
        @test (get_advance(font,rune),get_left_side_bearing(font,rune)) == expected
    end
    v05 = opentype_words(0,0x5000,4)
    v10 = opentype_words(1,0,4)
    @test V._otParseMaxp(v05,1).numGlyphs == 4
    @test V._otParseMaxp(vcat(v10,zeros(UInt8,26)),1).numGlyphs == 4
    @test_throws ArgumentError V._otParseMaxp(v10,1)
    @test_throws ArgumentError V._otParseMaxp(opentype_words(2,0,4),1)

    records = UInt8[]
    strings = UInt8[]
    names = (
        (3,1,1033,6,opentype_words(0x41,0xd83d,0xde80,0xd800,0x42,0xdc00,0xd800)),
        (3,10,1041,6,opentype_words(0x65e5,0x672c)),
        (0,4,0,1,opentype_words(0xe9)),
        (1,0,0,1,UInt8[0x4d,0x61,0x63]),
    )
    for (platform,encoding,language,id,name) in names
        append!(records,opentype_words(platform,encoding,language,id,length(name),length(strings)))
        append!(strings,name)
    end
    buf = vcat(opentype_words(0,length(names),6+length(records)),records,strings)
    font.name = V._otParseName(buf,1)
    @test font.name.records == [(6,1033,"A🚀□B□□"),(6,1041,"日本"),(1,0,"é"),(1,0,"Mac")]
    @test V.fullName(font) == "A🚀□B□□"
    @test_throws ArgumentError V._otParseName(buf[1:end-1],1)
    font.name = V.OtcName(font.name.records[2:end])
    @test isempty(V.fullName(font))
end

"""
    test_opentype_composites(font_path)

Transform a triangle encoded as a simple TrueType glyph. Compare uniform,
anisotropic and sheared composite coordinates and both offset modes.
"""
function test_opentype_composites(font_path)
    V = Vellum
    font = parse_open_type(read(font_path))
    triangle = vcat(opentype_words(1,0,0,10,12,2,0),UInt8[1,1,1],
                    opentype_words(0,10,-10,0,0,12))
    font.glyf = V.OtcGlyf(UInt32[0])
    for (flags,matrix,points) in (
        (0x000b,(0x2000,),((4,14),(4,8),(9,8))),
        (0x080b,(0x2000,),((2,10),(2,4),(7,4))),
        (0x1043,(0x6000,0x2000),((4,14),(4,8),(19,8))),
        (0x0883,(0x4000,0x2000,-0x1000,0x6000),((-1,32),(2,14),(12,19))),
    )
        component = opentype_words(flags,0,4,8,matrix...)
        font.buf = vcat(triangle,component)
        glyph = V._otParseCompositeGlyph(font,length(triangle)+1,0)
        expected = new_path()
        move_to!(expected,points[1]...)
        for (x,y) in (points[2],points[3],points[1])
            line_to!(expected,x,y)
        end
        close_path!(expected)
        @test glyph.commands == expected.commands
        font.buf = font.buf[1:end-1]
        @test_throws ArgumentError V._otParseCompositeGlyph(font,length(triangle)+1,0)
    end

    # A contour with two off-curve end controls starts at their midpoint.
    contour = vcat(opentype_words(2,0),UInt8[0,1,0],opentype_words(0,10,-10,0,0,12))
    outline = V._otParseGlyphPath(contour,1,1)
    @test outline.commands[2:3] == Float32[0,6]
    @test outline.commands[end] == Float32(Int(V.Close))
end

"""
    test_opentype_pair_positioning(font_path)

Check range coverage in explicit pairs, class-based advances and ordered
legacy kern addition and override using independently encoded table fields.
"""
function test_opentype_pair_positioning(font_path)
    V = Vellum
    font = parse_open_type(read(font_path))
    left,right,other = UInt32.(('A','V','X'))
    font.cmap.runeToGlyphId[left] = 12
    font.cmap.runeToGlyphId[right] = 23
    font.cmap.runeToGlyphId[other] = 42
    explicit = opentype_words(1,22,7,0,1,12, 1,23,8,9,-40, 2,1,12,12,0)
    pair = V._otParsePairPos(explicit,1)
    @test pair.coveredGlyphs == Set(UInt16[12])
    @test pair.glyphPairAdjustments == Dict((UInt16(12),UInt16(23))=>-40)
    wrong_index = copy(explicit)
    wrong_index[end] = 1
    @test_throws ArgumentError V._otParsePairPos(wrong_index,1)

    classes = opentype_words(2,24,4,0,30,38,2,2, 0,0,-13,-57, 1,1,12,
                             1,12,1,1, 2,1,23,23,1)
    class_pair = V._otParsePairPos(classes,1)
    font.gpos = V.OtcGpos([pair,class_pair])
    @test get_kerning_adjustment(font,left,right) === -40f0
    @test get_kerning_adjustment(font,left,other) === -13f0
    font.gpos = V.OtcGpos([class_pair])
    @test get_kerning_adjustment(font,left,right) === -57f0
    @test get_kerning_adjustment(font,right,left) === 0f0
    @test get_kerning_adjustment(font,left,UInt32(0x10ffff)) === 0f0
    @test isempty(V._otParseGpos(opentype_words(1,1,0,0,14,0,0,0),1).pairPosTables)
    @test_throws ArgumentError V._otParseGpos(opentype_words(1,2,0,0,12,0,0),1)
    @test_throws ArgumentError V._otParsePairPos(opentype_words(3,0),1)
    @test_throws ArgumentError V._otParseCoverage(opentype_words(3,0),1)
    @test_throws ArgumentError V._otClassDef(opentype_words(3),1,Dict{UInt16,UInt16}())

    kern = opentype_words(0,4)
    for (coverage,adjustment) in ((1,-18),(1,-6),(9,-37),(0,-99))
        append!(kern,opentype_words(0,20,coverage,1,0,0,0,12,23,adjustment))
    end
    font.gpos = nothing
    font.kern = V._otParseKern(kern,1)
    @test get_kerning_adjustment(font,left,right) === -37f0
    @test get_kerning_adjustment(font,left,other) === 0f0
    @test isempty(V._otParseKern(opentype_words(1,0),1).kerningPairs)
    @test_throws ArgumentError V._otParseKern(opentype_words(2,0),1)
end

"""
    test_opentype_tables(font_path)

Exercise metrics, outlines and kerning without a native text provider.
"""
function test_opentype_tables(font_path)
    @testset "Horizontal metrics and name records" test_opentype_metrics_and_names(font_path)
    @testset "Composite glyph coordinates" test_opentype_composites(font_path)
    @testset "Pair positioning and legacy kern" test_opentype_pair_positioning(font_path)
end
