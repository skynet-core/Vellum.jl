"""
    context_path!(painter, coord)

Author the same closed path using scalar or object coordinate overloads.
"""
function context_path!(painter,coord)
    Vellum.begin_path!(painter)
    Vellum.move_to!(painter,coord(4),coord(7))
    Vellum.line_to!(painter,Vec2(9,5))
    Vellum.bezier_curve_to!(painter,coord.((14,2,17,6,17,10))...)
    Vellum.quadratic_curve_to!(painter,Vec2(14,16),Vec2(8,15))
    Vellum.quadratic_curve_to!(painter,coord.((4,14,3,9))...)
    Vellum.close_path!(painter)
    Vellum.move_to!(painter,coord(19),coord(15))
    Vellum.arc_to!(painter,coord.((23,15,23,20,3))...)
    Vellum.arc!(painter,coord.((25,18,3,0,π))...)
    Vellum.close_path!(painter)
    Vellum.ellipse!(painter,Vec2(34,9),4f0,3f0)
    Vellum.ellipse!(painter,coord.((34,18,4,3))...)
    Vellum.rounded_rect!(painter,rect(4,22,10,8),1f0,2f0,1f0,2f0)
    Vellum.rounded_rect!(painter,coord.((18,24,10,8,2,1,2,1))...)
    Vellum.polygon!(painter,coord.((38,28,4))...,5)
    Vellum.polygon!(painter,Vec2(15,39),4f0,6)
    return nothing
end

"""
    context_image_overloads!(painter, stamp)

Draw full images and crops using vector, rectangle and scalar placements.
"""
function context_image_overloads!(painter,stamp)
    Vellum.draw_image!(painter,stamp,Vec2(1,2))
    Vellum.draw_image!(painter,stamp,5,2)
    Vellum.draw_image!(painter,stamp,9f0,2f0)
    Vellum.draw_image!(painter,stamp,rect(13,2,4,4))
    Vellum.draw_image!(painter,stamp,rect(1,0,1,1),rect(17,2,1,1))
    Vellum.draw_image!(painter,stamp,0.8,1.2,1.1,1.1,18,6,1,1)
    return nothing
end

"""
    check_recording_path_lifetime()

Compare the immediate and recorded path from each coordinate representation.
After finishing, require both spellings of each affected mutator to reject
further changes, leaving the path and replay pixels intact.
"""
function check_recording_path_lifetime()
    recorder = PictureRecorder(48,48)
    immediate = Context(48,48)
    path_mutators = (
        (Vellum.arc, Vellum.arc!, (20f0,10f0,3f0,0f0,Float32(pi))),
        (Vellum.arc, Vellum.arc!, (20,10,3,0,pi)),
        (Vellum.arc, Vellum.arc!, (Vec2(20,10),3f0,Vec2(0,pi))),
        (Vellum.arcTo, Vellum.arc_to!, (10f0,8f0,10f0,12f0,2f0)),
        (Vellum.arcTo, Vellum.arc_to!, (10,8,10,12,2)),
        (Vellum.arcTo, Vellum.arc_to!, (Vec2(10,8),Vec2(10,12),2f0)),
        (Vellum.rect, Vellum.rect!, (13f0,4f0,5f0,6f0)),
        (Vellum.rect, Vellum.rect!, (13,4,5,6)),
        (Vellum.ellipse, Vellum.ellipse!, (28f0,12f0,4f0,3f0)),
        (Vellum.ellipse, Vellum.ellipse!, (28,12,4,3)),
        (Vellum.roundedRect, Vellum.rounded_rect!, (12f0,20f0,8f0,8f0,1f0,2f0,1f0,2f0)),
        (Vellum.roundedRect, Vellum.rounded_rect!, (rect(12,20,8,8),1f0,2f0,1f0,2f0)),
        (Vellum.roundedRect, Vellum.rounded_rect!, (12,20,8,8,1,2,1,2)),
        (Vellum.circle, Vellum.circle!, (33f0,22f0,4f0)),
        (Vellum.circle, Vellum.circle!, (33,22,4)),
        (Vellum.circle, Vellum.circle!, (Vellum.circle(Vec2(33,22),4f0),)),
        (Vellum.polygon, Vellum.polygon!, (24f0,36f0,4f0,6)),
        (Vellum.polygon, Vellum.polygon!, (24,36,4,6)),
        (Vellum.polygon, Vellum.polygon!, (Vec2(24,36),4f0,6)),
    )
    for painter in (immediate,recorder.ctx)
        Vellum.beginPath(painter)
        Vellum.moveTo(painter,Vec2(5,8))
        Vellum.lineTo(painter,7f0,8f0)
        Vellum.bezierCurveTo(painter,8f0,3f0,10f0,3f0,11f0,5f0)
        Vellum.quadraticCurveTo(painter,14f0,7f0,8f0,8f0)
        Vellum.closePath(painter)
        for (legacy,_,args) in path_mutators
            Vellum.moveTo(painter,Vec2(5,8))
            legacy(painter,args...)
        end
    end
    commands = copy(recorder.ctx.path.commands)
    @test commands == immediate.path.commands
    for painter in (immediate,recorder.ctx)
        painter.fillStyle,painter.strokeStyle = "orange","navy"
        offset,stretch,angle = Vec2(1,2),Vec2(1,0.75),0.125f0
        Vellum.setTransform(painter,translate(Vec2(2,1)))
        Vellum.translate(painter,offset)
        Vellum.scale(painter,stretch)
        Vellum.rotate(painter,angle)
        Vellum.transform(painter,translate(Vec2(-1,-1)))
        @test Vellum.getTransform(painter) ==
              translate(Vec2(2,1))*translate(offset)*scale(stretch)*Vellum.rotate(angle)*translate(Vec2(-1,-1))
        Vellum.resetTransform(painter)
        @test Vellum.getTransform(painter) == mat3()
        Vellum.setLineDash(painter,Float32[2,1])
        Vellum.fill(painter)
        Vellum.stroke(painter)
        Vellum.strokeRect(painter,rect(2,37,5,5))
        Vellum.strokeRect(painter,37f0,39f0,6f0,5f0)
        Vellum.strokeSegment(painter,8f0,43f0,15f0,43f0)
        Vellum.strokeSegment(painter,18,43,25,43)
        Vellum.fillRect(painter,rect(38,5,5,5))
        Vellum.fillRect(painter,38f0,13f0,5f0,5f0)
        Vellum.fillRect(painter,38,21,5,5)
        Vellum.clearRect(painter,39f0,22f0,3f0,3f0)
        Vellum.clearRect(painter,39,14,3,3)
    end
    picture = Vellum.finishRecording(recorder)
    @test_throws "recorder already finished" Vellum.finish_recording!(recorder)
    for (legacy,modern,args) in path_mutators
        @test_throws ArgumentError legacy(recorder.ctx,args...)
        if modern !== legacy
            @test_throws ArgumentError modern(recorder.ctx,args...)
        end
    end
    @test recorder.ctx.path.commands == commands
    replay = Image(48,48)
    Vellum.draw_picture!(replay,picture)
    @test replay.data == immediate.image.data
    @test any(pixel->pixel.a != 0,replay)
end

"""
    test_context_recordings()

Compare immediate drawing with replay and with independent expected pixels.
Use the packaged test font. Exercise state, image ownership and rollback.
"""
function test_context_recordings()
    @testset "Recording path lifetime" check_recording_path_lifetime()
    @testset "Path overloads and transformed hit testing" begin
        immediate,recorder = Context(48,48),PictureRecorder(48,48)
        for painter in (immediate,recorder.ctx)
            @test_throws ArgumentError Vellum.restore!(painter)
            geometry = [begin
                context_path!(painter,coord)
                copy(painter.path.commands)
            end for coord in (Float32,Float64)]
            @test geometry[1] == geometry[2]
            painter.fillStyle = "navy"
            painter.strokeStyle = "red"
            Vellum.save_layer!(painter)
            Vellum.set_transform!(painter,translate(Vec2(1,1)))
            Vellum.translate!(painter,1f0,1f0)
            Vellum.scale!(painter,1f0,1f0)
            @test Vellum.get_transform(painter) == translate(Vec2(2,2))
            fill!(painter)
            Vellum.stroke!(painter)
            Vellum.stroke_rect!(painter,rect(29,23,6,6))
            Vellum.stroke_rect!(painter,29f0,31f0,6f0,6f0)
            Vellum.stroke_rect!(painter,37,31,6,6)
            Vellum.stroke_segment!(painter,segment(Vec2(30,40),Vec2(43,40)))
            Vellum.stroke_segment!(painter,30f0,42f0,43f0,42f0)
            Vellum.stroke_segment!(painter,30,44,43,44)
            Vellum.fill_rect!(painter,1f0,33f0,6f0,4f0)
            Vellum.clear_rect!(painter,2f0,34f0,4f0,2f0)
            Vellum.reset_transform!(painter)
            @test Vellum.get_transform(painter) == mat3()
            Vellum.restore!(painter)
            @test Vellum.get_transform(painter) == mat3()
            @test painter.path.commands == geometry[1]
        end
        replay = Image(48,48)
        Vellum.draw_picture!(replay,Vellum.finish_recording!(recorder))
        @test replay.data == immediate.image.data
        @test replay[36,4] == rgbx(0,0,128,255)
        @test replay[37,5].a == 0

        polygon = parse_path("M1 1H7V7H1Z M3 3H5V5H3Z")
        Vellum.set_transform!(immediate,translate(Vec2(2,3))*scale(Vec2(2,2)))
        for (point,nonzero,evenodd) in ((Vec2(5,6),true,true), (Vec2(10,11),true,false),
                                          (Vec2(2,4),false,false))
            for (rule,expected) in ((NonZero,nonzero),(EvenOdd,evenodd))
                x,y = point.x,point.y
                @test Vellum.is_point_in_path(immediate,polygon,point,rule) == expected
                @test Vellum.is_point_in_path(immediate,polygon,x,y,rule) == expected
                @test Vellum.is_point_in_path(immediate,polygon,Int(x),Int(y),rule) == expected
                immediate.path = polygon
                @test Vellum.is_point_in_path(immediate,point,rule) == expected
                @test Vellum.is_point_in_path(immediate,x,y,rule) == expected
                @test Vellum.is_point_in_path(immediate,Int(x),Int(y),rule) == expected
            end
        end
        Vellum.reset_transform!(immediate)
        @test Vellum.is_point_in_path(immediate,polygon,Vec2(2,2))
    end
    @testset "Recorded text baselines, opacity and stroke state" begin
        raw_font = Vellum.read_font(fontfile)
        raw_font.size = 15f0
        text = "Hg"
        ascent = Vellum.ascent(raw_font.typeface)*Vellum.scale(raw_font)
        descent = Vellum.descent(raw_font.typeface)*Vellum.scale(raw_font)
        baseline_offsets = ((TopBaseline,0f0),(HangingBaseline,0f0),
                            (MiddleBaseline,(ascent-descent)/2),
                            (AlphabeticBaseline,ascent),(IdeographicBaseline,ascent-descent),
                            (BottomBaseline,ascent-descent))
        occupied_rows = Int[]
        for (baseline,offset) in baseline_offsets
            immediate,recorder = Context(72,48),PictureRecorder(72,48)
            for painter in (immediate,recorder.ctx)
                @test_throws ArgumentError Vellum.measure_text(painter,text)
                painter.font = fontfile
                painter.fontSize = raw_font.size
                painter.textAlign = CenterAlign
                painter.textBaseline = baseline
                @test Vellum.measure_text(painter,text).width == Vellum.layout_bounds(Vellum.typeset(raw_font,text)).x
                Vellum.fill_text!(painter,text,32f0,21f0)
            end
            reference = Image(72,48)
            y = 21-round(Int,offset,RoundNearestTiesAway)
            fillText(reference,raw_font,text;transform=translate(Vec2(32,y)),hAlign=CenterAlign)
            replay = Image(72,48)
            Vellum.draw_picture!(replay,Vellum.finish_recording!(recorder))
            @test replay.data == immediate.image.data == reference.data
            row = findfirst(i -> any(x -> replay[i,x].a > 0,1:72),1:48)
            @test row !== nothing
            push!(occupied_rows,row)
        end
        @test occupied_rows[1] == occupied_rows[2] > occupied_rows[3] > occupied_rows[4] >= occupied_rows[5]
        @test occupied_rows[5] == occupied_rows[6]

        immediate,recorder = Context(72,48),PictureRecorder(72,48)
        dash = Float32[2,1]
        for painter in (immediate,recorder.ctx)
            painter.font,painter.fontSize = fontfile,15f0
            Vellum.set_line_dash!(painter,dash)
            returned = Vellum.get_line_dash(painter)
            returned[1] = 99f0
            @test Vellum.get_line_dash(painter) == dash
            Vellum.save!(painter)
            Vellum.set_line_dash!(painter,Float32[])
            Vellum.restore!(painter)
            @test Vellum.get_line_dash(painter) == dash
            Vellum.rect!(painter,0,0,34,48)
            Vellum.clip!(painter)
            Vellum.save_layer!(painter)
            painter.globalAlpha = 0.5f0
            Vellum.fill_text!(painter,"ABCDE",8f0,21f0)
            Vellum.stroke_text!(painter,"foo",9f0,42f0)
            Vellum.restore!(painter)
        end
        dash[1] = 99f0
        @test Vellum.get_line_dash(immediate) == Vellum.get_line_dash(recorder.ctx) == Float32[2,1]
        replay = Image(72,48)
        Vellum.draw_picture!(replay,Vellum.finish_recording!(recorder))
        @test replay.data == immediate.image.data
        @test maximum(pixel.a for pixel in replay) in (0x7f,0x80)
        @test any(row -> replay[row,33].a > 0,1:48)
        @test all(i -> all(x -> replay[i,x].a == 0,35:72),1:48)
    end
    @testset "Image snapshots and drawing admission" begin
        stamp = Image(2,2,UInt8[255,0,0,255, 0,255,0,255, 0,0,255,255, 128,128,128,255])
        expected = copy(stamp)
        immediate,recorder = Context(20,12),PictureRecorder(20,12)
        for painter in (immediate,recorder.ctx)
            context_image_overloads!(painter,stamp)
            painter.fillStyle = "navy"
            for args in ((0f0,0f0,0f0,3f0),(0f0,0f0,2f0,NaN32),(Inf32,0f0,2f0,3f0))
                @test_throws ArgumentError Vellum.draw_image!(painter,stamp,args...)
                @test painter.fillStyle == "navy"
            end
            for source in (rect(0,0,0,1),rect(2,0,1,1),rect(-1,0,1,1),
                           rect(Float32(typemax(Int))*2,0,1,1),rect(0,Inf32,1,1))
                @test_throws ArgumentError Vellum.draw_image!(painter,stamp,source,rect(1,1,1,1))
                @test painter.fillStyle == "navy"
            end
            @test_throws ArgumentError Vellum.draw_image!(painter,stamp,rect(0,0,1,1),rect(1,1,0,1))
            Vellum.save_layer!(painter)
            Vellum.fill_rect!(painter,0,0,20,12)
        end
        fill!(stamp,rgb(255,255,255))
        replay = Image(20,12)
        Vellum.draw_picture!(replay,Vellum.finish_recording!(recorder))
        @test replay.data == immediate.image.data
        for x in (2,6,10,14)
            @test replay[3,x] == expected[1,1]
            @test replay[4,x+1] == (x==14 ? expected[1,1] : expected[2,2])
        end
        @test replay[3,18] == expected[1,2]
        @test replay[7,19] == expected[2,1]
        @test replay[10,18].a == 0
    end
    @testset "Recording failures discard pending layers and edits" begin
        recorder = PictureRecorder(8,8)
        painter = recorder.ctx
        Vellum.fill_rect!(painter,0,0,3,3)
        Vellum.clip!(painter,parse_path("M0 0H5V6H0Z"))
        painter.globalAlpha = 0.5f0
        baseline = copy(painter.ops)
        @test_throws "paint failed" Vellum._recWrap(painter,() -> begin
            push!(painter.ops,first(baseline))
            error("paint failed")
        end)
        @test painter.ops == baseline && painter.layer == 0 && isempty(painter.stateStack)
        tiled = Paint(TiledImagePaint)
        tiled.image = Image(2,2)
        painter.fillStyle = tiled
        @test_throws "TiledImagePaint fills are not recordable" Vellum.fill_rect!(painter,0,0,8,8)
        @test painter.ops == baseline
        painter.fillStyle = "blue"
        Vellum.fill_rect!(painter,4,4,4,4)
        replay = Image(8,8)
        Vellum.draw_picture!(replay,Vellum.finish_recording!(recorder))
        @test replay[1,1] == rgbx(0,0,0,255)
        @test replay[5,5] == rgbx(0,0,128,128)
        @test replay[5,6].a == 0
    end
    @testset "Transformed linear paint replay" begin
        recorder = PictureRecorder(12,12)
        paint = Paint(LinearGradientPaint)
        paint.gradientHandlePositions = [Vec2(0,0),Vec2(12,12)]
        paint.gradientStops = [Vellum.color_stop("red",0f0),Vellum.color_stop("blue",1f0)]
        recorder.ctx.fillStyle = paint
        Vellum.fill_rect!(recorder.ctx,0,0,12,12)
        picture = Vellum.finish_recording!(recorder)
        @test picture.ops[1].paint !== paint
        paint.gradientStops[1] = Vellum.color_stop("lime",0f0)
        replay = Image(36,24)
        Vellum.draw_picture!(replay,picture;tform=translate(Vec2(1,1)))
        @test replay[1,1].a == 0
        for (x,y) in ((6,4),(9,8),(18,12),(27,18))
            t = ((x/3-1)+(y/2-1))/24
            a = replay[y+1,x+1]
            @test abs(Int(a.r)-round(Int,255*(1-t))) <= 1
            @test abs(Int(a.b)-round(Int,255*t)) <= 1
            @test a.g == 0 && a.a == 255
        end
    end
end
