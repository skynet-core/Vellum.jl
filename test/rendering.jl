import ColorTypes
import LinearAlgebra

"""
    test_geometry_contract()

Check exposed geometry arithmetic and preserve the direction of finite
vectors whose squared length is outside ordinary Float32 range.
"""
function test_geometry_contract()
    a,b = Vec2(3,4),Vec2(-1,2)
    @test a+b == Vec2(2,6)
    @test a-b == Vec2(4,2)
    @test a+2f0 == 2f0+a == Vec2(5,6)
    @test a-2f0 == Vec2(1,2)
    @test 2f0-a == Vec2(-1,-2)
    @test -a == Vec2(-3,-4)
    @test a*2f0 == 2f0*a == Vec2(6,8)
    @test a/2f0 == Vec2(1.5,2)
    @test 12f0/a == Vec2(4,3)
    @test dot(a,b) == 5f0
    @test lengthSq(a) == 25f0
    @test length(a) == LinearAlgebra.norm(a) == 5f0
    @test perpendicular(a) == Vec2(-4,3)
    zero_direction = normalize(Vec2())
    @test isnan(zero_direction.x) && isnan(zero_direction.y)
    @test isnan(length(Vec2(Inf32,NaN32)))
    nonfinite_direction = normalize(Vec2(Inf32,1))
    @test isnan(nonfinite_direction.x) && nonfinite_direction.y == 0f0
    for (x,y) in ((nextfloat(0f0),nextfloat(0f0)),(1f-22,2f-22),
                  (1f20,-2f20),(floatmax(Float32),floatmax(Float32)))
        vector = Vec2(x,y)
        reference = hypot(Float64(x),Float64(y))
        @test length(vector) == Float32(reference)
        unit = normalize(vector)
        @test unit.x ≈ Float32(x/reference)
        @test unit.y ≈ Float32(y/reference)
        @test length(unit) ≈ 1f0
    end

    box = rect(Vec2(-1,2),Vec2(4,5))
    other = rect(1f0,0f0,4f0,4f0)
    @test xy(box) == Vec2(-1,2) && wh(box) == Vec2(4,5)
    @test (left(box),top(box),right(box),bottom(box)) == (-1,2,3,7)
    @test box*2f0 == rect(-2,4,8,10)
    @test box/2f0 == rect(-0.5,1,2,2.5)
    @test box+other == rect(0,2,4,5)
    @test (box|other) == rect(-1,0,6,7)
    @test (box&other) == rect(1,2,2,2)
    @test (box&rect(3,2,2,1)).w == 0f0
    @test (box&rect(5,2,2,1)).w == -2f0
    @test snapToPixels(rect(-0.25,1.5,4,2)) == rect(-1,1,5,3)
    @test circle(a,2).radius == 2f0 && circle(a,3f0).pos == a
    @test segment(a,b).to == b && line(a,b).a == a
    m = translate(Vec2(5,3))*scale(Vec2(-2,4))
    @test transform(m,a) == Vec2(-1,19)
    @test transform(m,rect(-2,1,3,4)) == rect(3,7,6,16)
    @test inv(m)*m == mat3()
    @test LinearAlgebra.det(m) == -8f0
    @test transpose(transpose(m)) == m
    @test transpose(m)[1,3] == m[3,1] == 5f0
    @test_throws BoundsError m[0,1]
    @test rotate(pi/2)[1,2] ≈ 1f0
end

"""
    test_raster_clipping_and_masks()

Check that trapezoid clipping preserves edge coverage. Exercise translucent
and transparent masks in the sampled and solid span paths.
"""
function test_raster_clipping_and_masks()
    opaque = rgbx(255,0,0,255)
    backdrop = rgbx(32,64,96,255)
    foreground = rgba(201,17,67,128)
    left_edges = ("M-.25 1 H5 V2 H.25 Z","M.25 1 H5 V2 H-.25 Z")
    right_edges = ("M-3 1 H-.25 L.25 2 H-3 Z","M-3 1 H.25 L-.25 2 H-3 Z")
    for outline in (left_edges...,right_edges...), mode in (NormalBlend,OverwriteBlend,MaskBlend,MultiplyBlend)
        actual = newImage(8,4)
        shifted = newImage(16,4)
        fill!(actual,backdrop)
        fill!(shifted,backdrop)
        fillPath(actual,outline,foreground;blendMode=mode)
        fillPath(shifted,outline,foreground;blendMode=mode,transform=translate(Vec2(4,0)))
        @test all(getColor(actual,x,y)==getColor(shifted,x+4,y) for x in 1:8, y in 1:4)
    end
    for (outline,coverage) in zip((left_edges...,right_edges...),(239,239,16,16))
        image = newImage(8,4)
        fillPath(image,outline,opaque;blendMode=OverwriteBlend)
        @test getColor(image,1,2).a == coverage
    end

    outline = "M1.25 .25 H7.75 V5.75 H1.25 Z M6 2.25 H7 V2.75 H6 Z"
    expected = Vellum.blendMask(backdrop,rgbx(foreground))
    for paint in (foreground,Paint(foreground;blendMode=MaskBlend))
        image = newImage(10,7)
        fill!(image,backdrop)
        if paint isa Paint
            fillPath(image,outline,paint;windingRule=EvenOdd)
        else
            fillPath(image,outline,paint;windingRule=EvenOdd,blendMode=MaskBlend)
        end
        @test getColor(image,4,3) == expected
        @test getColor(image,4,2) == expected
        @test getColor(image,1,3) == rgbx(0,0,0,0)
    end
    empty = rgba(0,0,0,0)
    image = newImage(8,8)
    fill!(image,backdrop)
    fillPath(image,"M2 2 H6 V6 H2 Z",empty;blendMode=OverwriteBlend)
    @test getColor(image,3,3) == rgbx(0,0,0,0)
    @test getColor(image,2,2) == backdrop
    for paint in (empty,Paint(empty;blendMode=MaskBlend))
        fill!(image,backdrop)
        if paint isa Paint
            fillPath(image,outline,paint;windingRule=EvenOdd)
        else
            fillPath(image,outline,paint;windingRule=EvenOdd,blendMode=MaskBlend)
        end
        @test all(iszero,image.data)
    end
end

"""
    test_svg_path_commands()

Check SVG number and flag parsing, repeated commands, reflected controls
and the filled contours produced by absolute and relative moves.
"""
function test_svg_path_commands()
    @test isempty(parse_path("").commands)
    @test isempty(parse_path(" \t\r\n\f").commands)
    compact = parse_path("M00.5-.25 01.25 2e+1")
    @test compact.commands == Float32[Int(Vellum.Move), 0.5, -0.25, Int(Vellum.LineTo), 1.25, 20]
    @test parse_path("m1.2.3 +2e-1-1.e+1").commands ==
        Float32[Int(Vellum.RMove), 1.2, 0.3, Int(Vellum.RLine), 0.2, -10]
    for command in ("A", "a")
        adjacent = parse_path("M0 0 $(command)3 5 0 012.5 3 3 5 0 10-2.5 4")
        separated = parse_path("M0,0 $(command)3,5,0,0,1,2.5,3 $(command)3,5,0,1,0,-2.5,4")
        @test adjacent.commands == separated.commands
        @test adjacent.commands[5:11] == Float32[3, 5, 0, 0, 1, 2.5, 3]
        @test adjacent.commands[13:19] == Float32[3, 5, 0, 1, 0, -2.5, 4]
    end
    for invalid in ("0 0", "L1 2", "M", "M0 0 L", "M0 0 Z9", "M0 0 L1",
                    "M0 0,", "M,0 0", "M0,,0", "M0 0,L1 1", "M1e+ 0",
                    "M1e99 0", "M2é 3", String(UInt8[0x4d,0x31,0xff]),
                    "M0 0 A3 5 0 02 3 3", "M0 0 A3 5 0 +0 1 3 3")
        @test_throws ArgumentError parse_path(invalid)
    end

    for (short, explicit) in (
        ("M1 3 S4 5 7 3 S9 1 11 3", "M1 3 C1 3 4 5 7 3 C10 1 9 1 11 3"),
        ("M1 3 T5 3 T9 3", "M1 3 Q1 3 5 3 Q9 3 9 3"),
        ("M1 3 Q2 6 5 3 T9 3", "M1 3 Q2 6 5 3 Q8 0 9 3"),
        ("M1 3 c1 2 2 3 3 0 S7 1 9 3", "M1 3 C2 5 3 6 4 3 C5 0 7 1 9 3"))
        @test Vellum.commandsToShapes(parse_path(short), false, 1f0) ==
            Vellum.commandsToShapes(parse_path(explicit), false, 1f0)
    end

    relative = parse_path("M1 1 L4 1 L4 4 m3 2 l1 0 l0 1")
    absolute = parse_path("M1 1 L4 1 L4 4 M7 6 L8 6 L8 7")
    for close_subpaths in (false, true)
        contours = Vellum.commandsToShapes(relative, close_subpaths, 1f0)
        @test contours == Vellum.commandsToShapes(absolute, close_subpaths, 1f0)
        @test (first(contours[1]) == last(contours[1])) == close_subpaths
    end
    for (path, expected) in (
        ("M00.5 1 H4 V4 H00.5 z", "M0.5 1 H4 V4 H0.5 Z"),
        ("M1 1 L4 1 L4 4 m3 2 l1 0 l0 1", "M1 1 L4 1 L4 4 Z M7 6 L8 6 L8 7 Z"))
        render(d) = new_image(parse_svg("<svg viewBox=\"0 0 10 9\"><path d=\"$d\"/></svg>"))
        @test render(path).data == render(expected).data
    end
end

"""
    test_path_builders()

Verify the cursor and geometry of tangent arcs, winding directions and
axis-aligned path transformations.
"""
function test_path_builders()
    circle = new_path()
    @test_throws ArgumentError Vellum.arc(circle, 4, 4, -2, 0, 1)
    Vellum.arc(circle, 4, 4, 0, 0, 1)
    @test isempty(circle.commands)
    Vellum.arc(circle, 4, 4, 2, 0, 2pi)
    @test length(circle.commands) == 19
    @test circle.start == circle.at == Vec2(6,4)
    bounds = compute_bounds(circle)
    @test isapprox(bounds.x, 2; atol=0.03) && isapprox(bounds.y, 2; atol=0.03)
    @test isapprox(bounds.w, 4; atol=0.06) && isapprox(bounds.h, 4; atol=0.06)

    arc = new_path()
    Vellum.arc(arc, 4, 4, 2, 0, -pi / 2)
    @test arc.at == Vec2(4,2)
    @test arc.commands[8:9] == [1f0, 1f0]

    tangents = new_path()
    @test_throws ArgumentError Vellum.arcTo(tangents, 1, 0, 2, 0, -1)
    Vellum.arcTo(tangents, 1, 0, 2, 1, 0)
    @test tangents.start == Vec2(0,0)
    unchanged = copy(tangents.commands)
    Vellum.arcTo(tangents, tangents.at, Vec2(2,1), 1f0)
    @test tangents.commands == unchanged
    Vellum.arcTo(tangents, 2, 0, 4, 0, 1)
    @test tangents.at == Vec2(2,0)

    for clockwise in (true, false)
        rounded = new_path()
        Vellum.roundedRect(rounded, 2, 3, 8, 6, 1, 1, 1, 1; clockwise)
        shape = only(Vellum.commandsToShapes(rounded, true, 1f0))
        twice_area = sum(a.x*b.y - a.y*b.x for (a,b) in zip(shape, @view(shape[2:end])))
        @test clockwise ? twice_area > 0 : twice_area < 0
        @test compute_bounds(rounded) == rect(2,3,8,6)
        unrounded = new_path()
        Vellum.roundedRect(unrounded, 2, 3, 8, 6, 0, 0, 0, 0; clockwise)
        @test compute_bounds(unrounded) == rect(2,3,8,6)
    end
    @test_throws ArgumentError Vellum.polygon(new_path(), 1, 1, 1, 2)

    path = parse_path("m1 2 H4 v3 A1 2 0 0 1 5 6 a2 1 0 1 0 2 3")
    Vellum.transform(path, translate(Vec2(7,9)) * scale(Vec2(2,3)))
    @test path.commands == parse_path("M9 15 H15 v9 A2 6 0 0 1 17 27 a4 3 0 1 0 4 9").commands
    @test compute_bounds(parse_path("M2 1 H6 V4 H2 Z"), translate(Vec2(7,8))) == rect(9,9,4,3)
end

"""
    test_portable_stroke_geometry()

Check exact dash intervals on straight edges, phase continuity across
vertices, seam joining and geometric bounds for degenerate and round caps.
"""
function test_portable_stroke_geometry()
    G = Vellum.PortableGeometry
    points = G.Point[(0,0),(7,0)]
    work = G.budget(256)
    odd = G.dash_runs(points,false,[2.0],0.0,work)
    @test [run.points for run in odd] == [[(0,0),(2,0)],[(4,0),(6,0)]]
    @test all(!run.closed for run in odd)
    offset = G.dash_runs(points,false,[2.0],-1.0,work)
    @test [run.points for run in offset] == [[(1,0),(3,0)],[(5,0),(7,0)]]
    elbow = G.Point[(0,0),(4,0),(4,0),(4,4)]
    continuous = G.dash_runs(elbow,false,[5.0,2.0],0.0,work)
    @test [run.points for run in continuous] == [[(0,0),(4,0),(4,1)],[(4,3),(4,4)]]
    dots = G.dash_runs(points,false,[0.0,3.0],0.0,work)
    @test [run.points for run in dots] == [[(0,0)],[(3,0)],[(6,0)]]
    endpoint = G.dash_runs(G.Point[(0,0),(6,0)],false,[0.0,3.0],0.0,work)
    @test [run.points for run in endpoint] == [run.points for run in dots]
    @test isempty(G.dash_runs(G.Point[],false,[2.0,1.0],0.0,work))

    square = G.Point[(0,0),(4,0),(4,4),(0,4)]
    seam = only(G.dash_runs(square,true,[6.0,4.0],0.0,work))
    @test seam.points == [(2,4),(0,4),(0,0),(4,0),(4,2)]
    @test !seam.closed
    full = only(G.dash_runs(square,true,[20.0,4.0],0.0,work))
    @test full.closed && full.points == [square;[first(square)]]
    start = G.Point[(5,5),(5,5)]
    @test only(G.dash_runs(start,false,[2.0,2.0],0.0,work)).points == start
    @test isempty(G.dash_runs(start,false,[2.0,2.0],2.0,work))
    @test points == [(0.0,0.0),(7.0,0.0)]
    @test_throws "geometry vertex budget exhausted" G.dash_runs(points,false,[2.0],0.0,G.budget(1))
    @test_throws "invalid dash period" G.dash_runs(points,false,[0.0],0.0,work)

    paint = Solid(1,0,0)
    segment = PathData(((:move,3,8),(:line,13,8)))
    round = G.lower_stroke(segment,paint,StrokeStyle(width=4,cap=:round))
    square_cap = G.lower_stroke(segment,paint,StrokeStyle(width=4,cap=:square))
    butt = G.lower_stroke(segment,paint,StrokeStyle(width=4))
    @test G.geometry_bounds(square_cap) == (1,6,15,10)
    @test G.geometry_bounds(butt) == (3,6,13,10)
    @test G.contains(round,(2.5,8)) && G.contains(square_cap,(2.5,8))
    @test !G.contains(butt,(2.5,8))
    @test !G.contains(round,(1.25,6.25)) && G.contains(square_cap,(1.25,6.25))

    isolated = PathData(((:move,5,5),(:line,5,5)))
    @test G.geometry_bounds(G.lower_stroke(isolated,paint,StrokeStyle(width=4))) === nothing
    dot = G.lower_stroke(isolated,paint,StrokeStyle(width=4,cap=:square,dashes=(2,2)))
    @test G.geometry_bounds(dot) == (3,3,7,7)
    @test G.contains(dot,(3.25,4)) && G.contains(dot,(6.75,4))
    @test isempty(G.lower_stroke(isolated,paint,StrokeStyle(width=4,cap=:square,dashes=(2,2),dash_offset=2)).contours)
    @test_throws "round geometry exceeds budget" G.lower_stroke(isolated,paint,
        StrokeStyle(width=4,cap=:round);max_vertices=8)
    frame = drawing(size=(18,16)) do edit
        configure!(edit;stroke=paint,stroke_style=StrokeStyle(width=4,dashes=(3,3)))
        draw(edit,segment;mode=:stroke)
    end
    pixels = rasterize(frame)
    @test pixels[8,5] == pixels[8,11] == rgbx(255,0,0,255)
    @test pixels[8,8] == rgbx(0,0,0,0)
end

"""
    test_mapped_contours()

Check the coordinates and lifetime of contours produced from reused scratch.
Warm both operations before measuring preparation of the same 32 cubic paths.
"""
function test_mapped_contours()
    G = Vellum.PortableGeometry
    commands = Tuple[]
    for i in 0:31
        x,y = (i%8)*12.0+1,(i÷8)*12.0+1
        append!(commands,((:move,x,y),(:cubic,x+2,y+10,x+5,y-2,x+9,y+4),
                          (:line,x+7,y+8),(:close,)))
    end
    path = PathData(Tuple(commands))
    transform = Transform2D(0.975,0.11,-0.03,0.975,0.75,-0.25)
    paint,style = Solid(1,0.75,0.25),StrokeStyle(width=1,join=:bevel)
    lower_fill() = G.lower_fill(path,paint;transform)
    lower_stroke() = G.lower_stroke(path,paint,style;transform)
    fill,stroke = lower_fill(),lower_stroke()
    for (actual,source) in ((fill.contours,G.flatten(path)),
                            (stroke.contours,G.lower_stroke(path,paint,style).contours))
        @test length(actual) == length(source)
        @test all(zip(actual,source)) do (contour,original)
            contour.closed == original.closed && length(contour.points) == length(original.points) &&
                all(i -> contour.points[i] == G.mapped(transform, original.points[i]),
                    eachindex(original.points))
        end
    end
    # Include the returned immutable geometry in each allowance.
    @test (@allocated lower_fill()) <= 192 * 1024
    @test (@allocated lower_stroke()) <= 3 * 1024^2
end

function test_rendering()
    @testset "Mapped fill and stroke contours" test_mapped_contours()
    @testset "Geometry arithmetic and range" test_geometry_contract()
    @testset "Raster clipping and mask coverage" test_raster_clipping_and_masks()
    @testset "SVG path commands" test_svg_path_commands()
    @testset "Path builders and transforms" test_path_builders()
    @testset "Recorded drawing matches immediate drawing" begin
        font = read_font(fontfile)
        tile = new_image(4,4)
        fill!(tile,rgba(128,220,24,255))
        function paint_scene(ctx)
            ctx.font = fontfile
            ctx.fontSize = 11
            for (index,spec) in enumerate((
                "M1 2L12 2l0 6h-6v3z", "m2,2 q4,8 8,0 t8,0",
                "M1 8 C1 1 8 1 9 8 s8 8 9 0", "M1 6 A6 4 25 0 1 12 6 a4 3 0 1 0 8 0"))
                save(ctx)
                translate(ctx,Vec2(2,index*10-9))
                ctx.fillStyle = "#6a4"
                ctx.strokeStyle = "rgb(255,0,0)"
                path = parse_path(spec)
                fill(ctx,path,index%2==1 ? EvenOdd : NonZero)
                ctx.lineWidth = 1.5
                setLineDash(ctx,Float32[2,1])
                stroke(ctx,path)
                restore(ctx)
            end
            saveLayer(ctx)
            beginPath(ctx)
            rect(ctx,1,1,44,44)
            clip(ctx)
            ctx.globalAlpha = 0.6
            Vellum.drawImage(ctx,tile,30,9,8,7)
            ctx.fillStyle = "navy"
            fillText(ctx,"ab",26,28)
            strokeText(ctx,"c",38,36)
            restore(ctx)
            for shape in (c->ellipse(c,39,6,3,2), c->circle(c,47,6,2),
                          c->roundedRect(c,27,38,9,6,1,2,1,2), c->polygon(c,45,40,4,5))
                beginPath(ctx)
                shape(ctx)
                ctx.fillStyle="lime"
                fill(ctx)
            end
        end
        ctx, rec = Context(55,50), PictureRecorder(55,50)
        paint_scene(ctx)
        paint_scene(rec.ctx)
        picture = finishRecording(rec)
        image = new_image(55,50)
        drawPicture(image,picture)
        @test image.data == ctx.image.data
        @test count(p -> p.a > 0, image) > 150
        @test_throws ArgumentError finishRecording(rec)
        @test_throws ArgumentError fillRect(rec.ctx,1,1,2,2)
        mktempdir() do dir
            @test occursin("stroke-dasharray",writeSvg(joinpath(dir,"recording.svg"),picture))
            @test occursin("/Type /Page",writePdf(joinpath(dir,"recording.pdf"),picture))
        end
        for case in (NormalCase,UpperCase,LowerCase,TitleCase), align in (LeftAlign,CenterAlign,RightAlign)
            font.textCase = case
            a = typeset(font,"Vienna äE\nsecond line";bounds=Vec2(65,80),hAlign=align,vAlign=MiddleAlign)
            @test length(a.runes) == length(a.positions) > 10
            img = new_image(65,80)
            fillText(img,a)
            @test any(p->p.a>0,img)
        end
        matrix = Vellum.toColors(image)
        @test Vellum.fromColors(matrix).data == image.data
        @test size(Vellum.fromColors(permutedims(matrix))) == reverse(size(image))
        red = ColorTypes.RGB{Float32}(1,0,0)
        @test Vellum.fromColors(fill(red,2,3))[1] == rgbx(255,0,0,255)
        @test_throws ArgumentError Vellum.fromColors(zeros(2,2))
    end
    @testset "Portable strokes and GPU command preparation" begin
        test_portable_stroke_geometry()
        for cap in (:butt,:round,:square), join_style in (:miter,:round,:bevel)
            frame = drawing(size=(40,40)) do e
                configure!(e; stroke=Solid(1,0,0),stroke_style=StrokeStyle(width=3,cap=cap,join=join_style))
                draw(e,rectangle_path(2,2,32,29);mode=:stroke)
            end
            im = rasterize(frame)
            @test im[2,10].a > 0 && im[10,10].a == 0
            packet = Vellum.OpenGLBackend.pack_frame(frame,(40,40))
            @test all(isfinite, packet.words)
            @test packet.words[2:3] == [40,40]
            @test packet.words[5] > 0
        end
    end
end
