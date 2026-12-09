"""Read PDF objects through their byte offsets and verify the cross-reference table."""
function pdf_objects(document)
    marker = last(findlast("startxref\n",document))
    xref = parse(Int,first(split(SubString(document,marker+1),'\n')))
    lines = split(SubString(document,xref+1),'\n')
    @test lines[1] == "xref"
    first_object, entries = parse.(Int,split(lines[2]))
    @test first_object == 0 && lines[3] == "0000000000 65535 f "
    @test lines[entries+3] == "trailer" && occursin("/Size $entries ",lines[entries+4])
    offsets = [parse(Int,line[1:10]) for line in lines[4:entries+2]]
    @test issorted(offsets) && allunique(offsets)
    push!(offsets,xref)
    bytes = codeunits(document)
    return map(1:entries-1) do i
        object = String(bytes[offsets[i]+1:offsets[i+1]])
        @test startswith(object,"$i 0 obj\n") && endswith(object,"\nendobj\n")
        object
    end
end

"""Read a PDF stream by its declared byte length, including binary samples."""
function pdf_stream(object)
    delimiter = findfirst("\nstream\n",object)
    header = object[1:first(delimiter)-1]
    count = parse(Int,only(match(r"/Length (\d+)",header).captures))
    start = last(delimiter)+1
    bytes = codeunits(object)
    @test bytes[start+count:end] == codeunits("\nendstream\nendobj\n")
    return bytes[start:start+count-1]
end

"""Draw a translated even-odd clip, a second clip and an asymmetric RGBA image."""
function pdf_clip_picture()
    recorder = PictureRecorder(64,48)
    ctx = recorder.ctx
    ctx.fillStyle = "white"
    fillRect(ctx,0,0,64,48)
    saveLayer(ctx)
    setTransform(ctx,translate(Vec2(4,4)))
    clip(ctx,parsePath("M0 0 H32 V24 H0 Z M8 6 H24 V18 H8 Z"),EvenOdd)
    resetTransform(ctx)
    clip(ctx,parsePath("M0 6 H32 V26 H0 Z"))
    ctx.globalAlpha = 0.5f0
    ctx.fillStyle = "red"
    fillRect(ctx,0,0,40,32)
    restore(ctx)
    image = Image(2,2,UInt8[255,0,0,255, 0,255,0,255, 0,0,255,255, 0,0,0,128])
    drawImage(ctx,image,40,4,16,16)
    return finishRecording(recorder)
end

"""Create a recorded gradient while keeping stop admission in the PDF writer."""
function pdf_test_gradient(kind,handles,stops; opacity=1f0)
    paint = Paint(kind)
    paint.gradientHandlePositions = handles
    paint.gradientStops = stops
    paint.opacity = opacity
    return paint
end

function test_pdf_paths(path)
    recorder = PictureRecorder(112,60)
    ctx = recorder.ctx
    # Exercise reflection after both a matching curve and a different command.
    curve = parsePath("M6 12 l9 2 h6 v5 H28 V17 L32 14 c4 -3 8 1 12 3 s8 8 10 4
                       S65 13 70 17 C75 21 79 21 81 17 q5 -6 8 -4 t5 6 T101 23
                       Q104 29 107 21 a6 5 0 0 1 -5 10 A5 6 0 0 0 92 39 z
                       m2 4 S15 25 19 30 T24 33 h4")
    stops = ColorStop[ColorStop(rgba(255,0,0,255),0.25f0),
                      ColorStop(rgba(0,0,255,255),0.75f0)]
    ctx.strokeStyle = Paint(rgba(0,0,0,128))
    ctx.lineCap = SquareCap
    ctx.lineJoin = BevelJoin
    setLineDash(ctx,Float32[3,2])
    setTransform(ctx,translate(Vec2(0,4)))
    stroke(ctx,curve)
    ctx.fillStyle = pdf_test_gradient(RadialGradientPaint,
        [Vec2(55,28),Vec2(84,28),Vec2(55,48)],stops;opacity=0.75f0)
    fill(ctx,curve)
    ctx.fillStyle = pdf_test_gradient(LinearGradientPaint,
        [Vec2(12,44),Vec2(40,44)],stops;opacity=0.5f0)
    fillRect(ctx,12,44,28,5)
    resetTransform(ctx)
    ctx.fillStyle = pdf_test_gradient(LinearGradientPaint,
        [Vec2(1,1),Vec2(3,1)],stops[1:1])
    fillRect(ctx,0,0,5,4)
    ctx.fillStyle = "black"
    fill(ctx,parsePath("M0 42 H8 V56 H0Z M2 44 H6 V52 H2Z"),EvenOdd)
    setLineDash(ctx,Float32[])
    ctx.strokeStyle = "black"
    # Zero radii yield a straight line. Repeated endpoints omit the arc.
    stroke(ctx,parsePath("M8 35 A0 3 0 0 1 24 35 A3 3 0 0 1 24 35 v5"))
    setTransform(ctx,translate(Vec2(2,1)))
    clip(ctx,parsePath("M3 34 A4 0 0 0 1 9 34 A4 4 0 0 1 9 34 V39 H3 Z"))
    fillRect(ctx,0,32,20,12)
    picture = finishRecording(recorder)
    doc = writePdf(path,picture;dpi=72f0)
    @test read(path,String) == doc
    objects = pdf_objects(doc)
    @test occursin("/MediaBox [0 0 112.0 60.0]",objects[3])
    commands = String(pdf_stream(objects[4]))
    @test occursin("28.0 33.0 l\n",commands)
    @test occursin("[3.0 2.0] 0 d\n",commands)
    @test occursin("2 J\n2 j\n",commands)
    @test occursin("f*\n",commands)
    @test occursin("8.0 35.0 m\n24.0 35.0 l\n24.0 40.0 l\n",commands)
    @test occursin("/ca 0.75 /CA 0.75",doc) && occursin("/ca 0.5 /CA 0.5",doc)
    @test count(obj -> occursin("/ShadingType 2",obj),objects) == 2
    @test count(obj -> occursin("/ShadingType 3",obj),objects) == 1
    @test occursin("/Bounds [0.25 0.75]",doc)
    @test occursin("/C0 [1.0 0 0] /C1 [1.0 0 0]",doc)
    @test !occursin(r"\d[eE][+-]?\d",doc)
    for (value,decimal) in ((1e20,"100000000000000000000"),(1.25e-6,"0.00000125"),
                            (-9.1e-5,"-0.000091"),(-0.0,"0"))
        @test Vellum._pdfNum(value) == decimal
        @test parse(Float64,decimal) == value
    end
end

function test_pdf_refusals(path)
    shape = parsePath("M1 1 H7 V7 H1Z")
    red = ColorStop(rgba(255,0,0,255),0f0)
    blue = ColorStop(rgba(0,0,255,255),1f0)
    handles = [Vec2(1,1),Vec2(7,1)]
    linear(stops;h=handles) = pdf_test_gradient(LinearGradientPaint,h,stops)
    radial(h) = pdf_test_gradient(RadialGradientPaint,h,[red,blue])
    function rejects(draw,message)
        recorder = PictureRecorder(12,12)
        draw(recorder.ctx)
        write(path,"previous PDF")
        @test_throws message writePdf(path,finishRecording(recorder))
        @test read(path,String) == "previous PDF"
    end
    for (paint,message) in (
            (Paint(AngularGradientPaint),"angular gradients"),
            (Paint(Image(2,2)),"ImagePaint fills"),
            (Paint(rgba(255,0,0,255);blendMode=MultiplyBlend),"non-Normal blend"),
            (linear(ColorStop[]),"at least 1 color stop"),
            (linear([red,ColorStop(blue.color,NaN32)]),"non-finite gradient stop"),
            (linear([red,ColorStop(blue.color,1.25f0)]),"outside [0, 1]"),
            (linear([red,ColorStop(blue.color,0f0)]),"strictly increasing"),
            (linear([red,ColorStop(rgba(0,0,255,128),1f0)]),"semi-transparent gradient stops"),
            (linear([red,blue];h=handles[1:1]),"requires 2 handles"),
            (linear([red,blue];h=fill(handles[1],2)),"coincident handles"),
            (radial(handles),"requires 3 handles"),
            (radial([handles[1],handles[1],handles[2]]),"center == edge"),
            (radial([handles[1],handles[2],handles[1]]),"center == skew"))
        rejects(message) do ctx
            ctx.fillStyle = paint
            fill(ctx,shape)
        end
    end
    rejects("even-odd gradient fills") do ctx
        ctx.fillStyle = linear([red,blue])
        fill(ctx,shape,EvenOdd)
    end
    rejects("singular transform") do ctx
        ctx.fillStyle = linear([red,blue])
        setTransform(ctx,scale(Vec2(1,0)))
        fill(ctx,shape)
    end
    rejects("non-finite transform coordinate") do ctx
        setTransform(ctx,translate(Vec2(Inf32,0)))
        fill(ctx,shape)
    end
    rejects("non-finite path coordinate") do ctx
        invalid = copy(shape)
        invalid.commands[2] = Inf32
        fill(ctx,invalid)
    end
    rejects("non-finite stroke width") do ctx
        ctx.lineWidth = Inf32
        stroke(ctx,shape)
    end
    rejects("non-finite miter limit") do ctx
        ctx.miterLimit = Inf32
        stroke(ctx,shape)
    end
    rejects("non-finite dash value") do ctx
        setLineDash(ctx,Float32[2,Inf])
        stroke(ctx,shape)
    end
    rejects("non-Normal blend mode") do ctx
        ctx.strokeStyle = Paint(rgba(255,0,0,255);blendMode=MultiplyBlend)
        stroke(ctx,shape)
    end
    rejects("non-finite group opacity") do ctx
        ctx.globalAlpha = NaN32
        fill(ctx,shape)
    end
    rejects("PDF numbers must be finite") do ctx
        ctx.fillStyle = Paint(rgba(255,0,0,255);opacity=NaN32)
        fill(ctx,shape)
    end
    rejects("PDF op 2 (ClearOp)") do ctx
        fillRect(ctx,1,1,6,6)
        clearRect(ctx,2,2,3,3)
    end
    picture = pdf_clip_picture()
    for dpi in (0f0,-72f0,Inf32,NaN32), fallback in (false,true)
        @test_throws "DPI must be finite and positive" writePdf(path,picture;dpi,rasterFallback=fallback)
        @test read(path,String) == "previous PDF"
    end
end

function test_pdf_images(path)
    objects = pdf_objects(writePdf(path,pdf_clip_picture();dpi=72f0))
    forms = filter(obj -> occursin("/Subtype /Form",obj),objects)
    @test length(forms) == 2
    @test all(form -> occursin("/I true",form),forms)
    @test all(form -> occursin("W* n\n",String(pdf_stream(form))),forms)
    @test all(form -> occursin("W n\n",String(pdf_stream(form))),forms)
    @test occursin("16.0 0 0 -16.0 40.0 20.0 cm\n",String(pdf_stream(objects[4])))
    images = filter(obj -> occursin("/Subtype /Image",obj),objects)
    @test length(images) == 2
    @test pdf_stream(images[1]) == UInt8[255,0,0, 0,255,0, 0,0,255, 0,0,0]
    @test pdf_stream(images[2]) == UInt8[255,255,255,128]

    recorder = PictureRecorder(6,4)
    ctx = recorder.ctx
    ctx.fillStyle = "blue"
    fillRect(ctx,0,0,6,4)
    clearRect(ctx,1,1,2,2)
    fallback = pdf_objects(writePdf(path,finishRecording(recorder);dpi=72f0,rasterFallback=true))
    @test length(fallback) == 6
    @test String(pdf_stream(fallback[4])) == "q\n6.0 0 0 4.0 0 0 cm\n/Im1 Do\nQ\n"
    @test pdf_stream(fallback[6]) ==
        UInt8[255,255,255,255,255,255, 255,0,0,255,255,255, 255,0,0,255,255,255, 255,255,255,255,255,255]
    @test pdf_stream(fallback[5])[1:3] == UInt8[0,0,255]

    recorder = PictureRecorder(12,6)
    ctx = recorder.ctx
    ctx.lineWidth = 2f0
    stroke(ctx,parsePath("M2 3 A0 4 0 0 1 10 3 A4 4 0 0 1 10 3"))
    fallback = pdf_objects(writePdf(path,finishRecording(recorder);rasterFallback=true))
    alpha = reshape(pdf_stream(fallback[6]),12,6)
    @test alpha[5,3] == alpha[5,4] == 255
    @test alpha[5,1] == alpha[5,6] == 0
end

function test_pdf_documents()
    mktempdir() do dir
        path = joinpath(dir,"export.pdf")
        @testset "PDF vector paths and shading" test_pdf_paths(path)
        @testset "PDF preflight preserves files" test_pdf_refusals(path)
        @testset "PDF clips, image masks and fallback" test_pdf_images(path)
    end
end
