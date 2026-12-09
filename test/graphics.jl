"""
    test_svg_gradient_export()

Exercise canvas-anchored linear and radial paints, preserve gradient stops,
and reject invalid paint data before replacing the SVG destination.
"""
function test_svg_gradient_export()
    outline = parse_path("M0 0 H8 V8 H0 Z")
    first = ColorStop(rgba(255,0,0,128),0f0)
    last = ColorStop(rgba(0,0,255,255),1f0)
    function gradient(kind, handles; stops=ColorStop[first,last])
        paint = newPaint(kind)
        append!(paint.gradientHandlePositions,handles)
        append!(paint.gradientStops,stops)
        return paint
    end
    handles = (Vec2(4,4),Vec2(12,4))
    linear = gradient(LinearGradientPaint,handles)
    radial = gradient(RadialGradientPaint,(Vec2(12,8),Vec2(16,8),Vec2(12,10)))
    radial.opacity = 0.75f0
    placement = translate(Vec2(4,2))*scale(Vec2(2,2))
    backdrop = Vellum.FillOp(outline,Paint("white"),mat3(),NonZero)
    mktempdir() do dir
        file = joinpath(dir,"transformed.svg")
        picture = Vellum.Picture(Vellum.PicOp[backdrop,
            Vellum.FillOp(outline,linear,placement,NonZero),
            Vellum.FillOp(outline,radial,placement,EvenOdd)],Vec2(24,20))
        document = writeSvg(file,picture)
        @test read(file,String) == document
        @test occursin("id=\"gn1\" gradientUnits=\"userSpaceOnUse\"",document)
        @test occursin("gradientTransform=\"matrix(0.5 0.0 0.0 0.5 -2.0 -1.0)\"",document)
        @test occursin("transform=\"matrix(2.0 0.0 0.0 2.0 4.0 2.0)\"",document)
        @test occursin("stop-color=\"#ff0000\" stop-opacity=\"0.5019608\"",document)
        @test occursin("fill=\"url(#gn2)\" fill-opacity=\"0.75\" fill-rule=\"evenodd\"",document)
        matrix = match(r"<radialGradient [^>]*gradientTransform=\"matrix\(([^)]+)\)\"",document)
        @test parse.(Float32,split(matrix[1])) ≈ [-2f0,0f0,0f0,-1f0,4f0,3f0]
        tiny = scale(Vec2(nextfloat(0f0),1))
        cases = (
            (newPaint(PaintKind(91)),mat3(),"unsupported paint kind PaintKind(91)"),
            (gradient(LinearGradientPaint,handles;stops=ColorStop[]),mat3(),"at least one color stop"),
            (gradient(LinearGradientPaint,handles;stops=reverse([first,last])),mat3(),"non-decreasing"),
            (gradient(LinearGradientPaint,handles;stops=[first,ColorStop(last.color,NaN32)]),mat3(),"non-finite gradient stop"),
            (gradient(LinearGradientPaint,handles;stops=[first,ColorStop(last.color,2f0)]),mat3(),"outside [0, 1]"),
            (gradient(LinearGradientPaint,handles[1:1]),mat3(),"requires 2 handles"),
            (gradient(LinearGradientPaint,(handles[1],handles[1])),mat3(),"coincident handles"),
            (gradient(LinearGradientPaint,(Vec2(0,0),Vec2(1f30,0))),mat3(),"non-finite linear gradient axis"),
            (gradient(RadialGradientPaint,handles),mat3(),"requires 3 handles"),
            (gradient(RadialGradientPaint,(handles[1],handles[1],handles[2])),mat3(),"center == edge"),
            (gradient(RadialGradientPaint,(handles[1],handles[2],handles[1])),mat3(),"center == skew"),
            (gradient(RadialGradientPaint,(Vec2(1,1),Vec2(2,2),Vec2(3,3))),mat3(),"handles must be independent"),
            (linear,scale(Vec2(1,0)),"singular transform"),
            (linear,tiny,"non-finite gradient transform"),
            (gradient(RadialGradientPaint,(Vec2(0,0),Vec2(1f10,0),Vec2(0,1))),
                scale(Vec2(1f-30,1)),"non-finite gradient transform"),
        )
        for (paint,transform,message) in cases
            invalid = Vellum.FillOp(outline,paint,transform,NonZero)
            picture = Vellum.Picture(Vellum.PicOp[backdrop,invalid],Vec2(8,8))
            @test_throws r"SVG op 2.*" writeSvg(file,picture)
            @test_throws message writeSvg(file,picture)
            @test read(file,String) == document
        end
    end
end

function test_graphics()
    @testset "Recorded SVG gradients" test_svg_gradient_export()
    @testset "Recorded SVG erasure rasterizes the whole picture" begin
        recorder = PictureRecorder(8,8)
        ctx = recorder.ctx
        ctx.fillStyle = "red"
        fillRect(ctx,0,0,8,8)
        clearRect(ctx,2,3,4,2)
        picture = finishRecording(recorder)
        mktempdir() do dir
            file = joinpath(dir,"erasure.svg")
            write(file,"existing")
            @test_throws "SVG op 2 (ClearOp)" writeSvg(file,picture)
            @test read(file,String) == "existing"
            document = writeSvg(file,picture;rasterFallback=true)
            @test read(file,String) == document
            png = only(collect(eachmatch(r"data:image/png;base64,([^\"]+)",document)))
            actual = decodePNG(base64decode(png[1]))
            expected = newImage(8,8)
            drawPicture(expected,picture)
            @test actual.data == expected.data
            @test getColor(actual,2,3) == rgbx(255,0,0,255)
            @test getColor(actual,3,4) == rgbx(0,0,0,0)
        end
    end
    @testset "Recorded SVG validation preserves the destination" begin
        path = parse_path("M1 1 h4 V5 l-4 0 Z")
        solid = Paint("red")
        tiled = newPaint(TiledImagePaint)
        tiled.image = newImage(2,2)
        nonfinite_opacity = Paint(rgba(255,0,0,255); opacity=NaN32)
        projective = Mat3((1f0,0f0,0.25f0,0f0,1f0,0f0,0f0,0f0,1f0))
        linear = newPaint(LinearGradientPaint)
        push!(linear.gradientHandlePositions,Vec2(0,0),Vec2(NaN32,8))
        radial = newPaint(RadialGradientPaint)
        push!(radial.gradientHandlePositions,Vec2(4,4),Vec2(8,4),Vec2(4,Inf32))
        mktempdir() do dir
            destination = joinpath(dir,"recording.svg")
            backdrop = Vellum.FillOp(path,solid,mat3(),NonZero)
            for (paint,matrix,message) in (
                (tiled,mat3(),"TiledImagePaint fills are not SVG-exportable"),
                (solid,projective,"transform must be affine"),
                (nonfinite_opacity,mat3(),"non-finite paint opacity"),
                (linear,mat3(),"non-finite gradient handle coordinate"),
                (radial,mat3(),"non-finite gradient handle coordinate"),
            )
                op = Vellum.FillOp(path,paint,matrix,NonZero)
                picture = Vellum.Picture(Vellum.PicOp[backdrop,op],Vec2(8,8))
                write(destination,"existing")
                @test_throws "SVG op 2 (FillOp): $message" writeSvg(destination,picture)
                @test read(destination,String) == "existing"
            end
            picture = Vellum.Picture(Vellum.PicOp[backdrop],Vec2(8,8))
            document = writeSvg(destination,picture)
            @test read(destination,String) == document
            data = String(match(r"<path d=\"([^\"]+)\"",document)[1])
            @test parse_path(data).commands == path.commands
        end
    end
    @testset "Strict vector export and bounded raster fallback" begin
        frame = drawing(size=(24,20)) do edit
            rectangle!(edit,0,0,24,20;fill=Solid(1,1,1))
            with_group(edit;effect=BoxBlur(2,2)) do group
                rectangle!(group,6,5,8,6;fill=Solid(0,0,1))
            end
        end
        mktempdir() do dir
            for (writer,format) in ((writeSvg,"svg"),(writePdf,"pdf"))
                path = joinpath(dir,"blur."*format)
                write(path,"existing")
                @test_throws CapabilityError writer(path,frame)
                @test read(path,String) == "existing"
                max_policy = RenderPolicy(:allow_rasterization;raster_size=(48,40),byte_budget=1_000_000)
                rendered = writer(path,frame,max_policy)
                report = only(rendered.report)
                @test report.node == last(frame.nodes).id
                @test report.action === :rasterize
                @test all(report.resolution .< max_policy.raster_size)
                @test report.payload_bytes == 4prod(report.resolution)
                @test report.scratch_bytes > 0
                @test read(path,String) == rendered.document
                minimum_budget = report.payload_bytes+report.scratch_bytes
                tight = RenderPolicy(:allow_rasterization;raster_size=(48,40),byte_budget=minimum_budget)
                @test writer(path,frame,tight).document == rendered.document
                short = RenderPolicy(:allow_rasterization;raster_size=(48,40),byte_budget=minimum_budget-1)
                @test_throws ModelError writer(path,frame,short)
                @test read(path,String) == rendered.document
            end
        end
    end
    @testset "Path authoring and transform overloads agree across contexts" begin
        ctx,rec = Context(48,48),PictureRecorder(48,48)
        for dest in (ctx,rec.ctx)
            dest.fillStyle = "red"
            dest.strokeStyle = "white"
            Vellum.translate!(dest,1,2)
            Vellum.scale!(dest,Vec2(1,1))
            Vellum.rotate!(dest,0.0)
            Vellum.transform!(dest,mat3())
            begin_path!(dest)
            Vellum.move_to!(dest,Vec2(3,6))
            Vellum.line_to!(dest,14,6)
            Vellum.bezier_curve_to!(dest,Vec2(20,2),Vec2(24,14),Vec2(28,14))
            Vellum.quadratic_curve_to!(dest,32,15,28,20)
            Vellum.arc_to!(dest,Vec2(26,26),Vec2(20,25),3f0)
            Vellum.arc!(dest,Vec2(10,18),4f0,Vec2(0,Float32(pi)))
            close_path!(dest)
            fill!(dest,EvenOdd)
            stroke!(dest)
            begin_path!(dest)
            Vellum.circle!(dest,circle(Vec2(20,20),4f0))
            Vellum.rect!(dest,rect(29,27,4,4))
            fill!(dest)
            Vellum.translate!(dest,Vec2(1,0))
            Vellum.scale!(dest,1,1)
            for number in (Int,Float32)
                begin_path!(dest)
                Vellum.circle!(dest,number(6),number(8),number(3))
                Vellum.rect!(dest,number(28),number(6),number(4),number(6))
                stroke!(dest)
            end
        end
        replay = Image(48,48)
        drawPicture(replay,finishRecording(rec))
        @test replay.data == ctx.image.data
        @test count(p->p.a>0,replay) > 300
        for coords in ((3,3,9,9),(3f0,3f0,9f0,9f0))
            p = new_path()
            Vellum.rect!(p,coords...)
            Vellum.circle!(p,coords[1],coords[2],coords[3])
            Vellum.transform!(p,translate(Vec2(1,2)))
            @test Vellum.compute_bounds(p).w > 12
        end
    end
    @testset "Explicit path fills and image mutation" begin
        path = new_path()
        Vellum.rect!(path,rect(1,1,6,6);clockwise=false)
        Vellum.circle!(path,circle(Vec2(4,4),2f0))
        image = Image(8,8)
        ctx,rec = Context(8,8),PictureRecorder(8,8)
        ctx.fillStyle = rec.ctx.fillStyle = "navy"
        fill!(ctx,image,path,NonZero)
        fill!(ctx,path,NonZero)
        fill!(rec.ctx,path,NonZero)
        @test image[2,2] == rgbx(0,0,128,255)
        @test image[4,4].a == 0
        replay = Image(8,8)
        drawPicture(replay,finish_recording!(rec))
        @test replay.data == image.data == ctx.image.data
        @test_throws ArgumentError fill!(rec.ctx,path,NonZero)
        for (color,expected) in ((rgb(3,0,9),rgbx(3,0,9,255)),
                                 (rgba(6,0,18,128),rgbx(3,0,9,128)),
                                 (rgbx(3,0,9,128),rgbx(3,0,9,128)))
            fill!(image,color)
            @test all(==(expected),image)
            @test ceil!(image) === nothing
            @test all(==(rgbx(255,0,255,255)),image)
        end
    end
    @testset "Raster filters and alpha masks" begin
        impulse = Image(17,17)
        impulse[9,9] = rgbx(255,255,255,255)
        for radius in (1,2,3,10)
            filtered = copy(impulse)
            blur!(filtered,radius)
            @test filtered[9,9].a >= filtered[8,9].a
            @test filtered[8,9].a == filtered[10,9].a
            @test filtered[9,8].a == filtered[9,10].a
            @test all(p->p.a==p.r==p.g==p.b,filtered)
        end
        @test_throws ArgumentError blur!(copy(impulse),-1)
        grown = copy(impulse)
        spread!(grown,2)
        @test count(p->p.a==255,grown) == 25
        spread!(grown,-2)
        @test count(p->p.a==255,grown) == 1
        mask = Vellum.shadow(impulse,Vec2(2,1),1,0,rgba(255,0,0,255))
        @test mask[10,11] == rgbx(255,0,0,255)
        @test count(p->p.a==255,mask) == 9
        @test impulse[9,9] == rgbx(255,255,255,255)
        for (x,y,w,h) in ((-3,-2,18,17),(3,2,14,14),(3,-2,14,16),(-2,4,16,14))
            extracted = super_image(impulse,x,y,w,h)
            @test extracted[9-y,9-x] == impulse[9,9]
            @test count(p->p.a>0,extracted) == 1
        end
    end
    @testset "Image crop coordinates and painter state" begin
        tile = Image(3,2)
        for row in 1:2, column in 1:3
            tile[row,column] = rgbx(60column,100row,30,255)
        end
        ctx, rec = Context(8,6), PictureRecorder(8,6)
        for painter in (ctx,rec.ctx)
            painter.fillStyle = "navy"
            saved = painter.fillStyle
            for crop in ((-1,0,2,2,2,1,2,2), (1,0,3,2,2,1,2,2),
                         (0,0,0,2,2,1,2,2), (NaN,0,2,2,2,1,2,2),
                         (1f20,0,2,2,2,1,2,2), (0,0,2,2,2,1,0,2))
                @test_throws ArgumentError Vellum.drawImage(painter,tile,crop...)
                @test painter.fillStyle === saved
            end
            Vellum.drawImage(painter,tile,1.75,0,2,2,2,1,2,2)
            Vellum.drawImage(painter,tile,rect(0,1,1,1),rect(5,3,1,1))
            @test painter.fillStyle === saved
        end
        expected = Image(8,6)
        for row in 1:2, column in 1:2
            expected[row+1,column+2] = tile[row,column+1]
        end
        expected[4,6] = tile[2,1]
        replay = Image(8,6)
        drawPicture(replay,finishRecording(rec))
        @test ctx.image.data == replay.data == expected.data
    end
    @testset "SVG primitives, transforms, and paint parsing" begin
        raster(s) = newImage(parseSvg("<svg viewBox=\"0 0 16 16\">$s</svg>"))
        for shape in ("<circle cx='5' cy='5' r='4'/>","<ellipse cx='5' cy='5' rx='4' ry='3'/>",
                      "<rect x='1' y='1' width='8' height='8' rx='2'/>",
                      "<rect x='1' y='1' width='8' height='8' ry='2'/>",
                      "<polygon points='1,1 9,1 9,9 1,9'/>","<polyline points='1 1 9 1 9 9 1 9'/>",
                      "<path d='M1 1H9V9H1Z'/>")
            svg = "<g fill='red' transform='translate(1 1) rotate(0) matrix(1 0 0 1 0 0)'>$shape</g>"
            image = raster(svg)
            @test image[7,7] == rgbx(255,0,0,255)
            @test image[1,1].a == 0
        end
        for cap in ("round","square","butt"), joinstyle in ("round","bevel","miter")
            style = "stroke:red;stroke-width:2px;stroke-linecap:$cap;stroke-linejoin:$joinstyle"
            image = raster("<line x1='1' y1='5' x2='12' y2='5' style='$style'/>")
            @test image[5,5].r > 0
        end
        for attr in ("fill-rule='invalid'","transform='unknown(1)'","stroke-linecap='unknown'","stroke-linejoin='unknown'")
            @test_throws ArgumentError raster("<path d='M1 1H8V8Z' $attr/>")
        end
    end
end
