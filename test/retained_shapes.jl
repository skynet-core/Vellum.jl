using Test, Vellum

@testset "Everyday retained geometry" begin
    c = Canvas(size=(96,80))
    id = transaction!(c) do e
        configure!(e;fill=Solid(0,0,1),stroke=Solid(0,0,0),stroke_style=StrokeStyle(width=3,cap=:round))
        before = e.state
        id = circle!(e,25,25,15;fill=Solid(1,0,0))
        line!(e,5,60,75,60;stroke=Solid(0,1,0),width=5)
        rounded_rect!(e,55,5,30,30,40;fill=Solid(1,1,0))
        @test e.state == before
        id
    end
    old = snapshot(c)
    @test old.nodes[2].operation.state.stroke_style.width == 5
    @test old.nodes[2].operation.state.stroke_style.cap == :round
    oldpixels = rasterize(old).data
    transaction!(c) do e
        with_state(e;fill=Solid(0,1,1)) do scoped
            replace_node!(scoped,id,circle_path(55,35,10))
        end
    end
    new = snapshot(c)
    @test new.nodes[1].id == id
    @test new.nodes[1].revision == old.nodes[1].revision+1
    @test rasterize(new).data != oldpixels
    @test rasterize(old).data == oldpixels
    @test_throws ModelError circle_path(0,0,-1)
    @test_throws ModelError rounded_rect_path(0,0,1,2,Inf)
    @test_throws ModelError line_path(0,0,Inf,1)

    # Lowering captures mutable path commands, including elliptical arc builders.
    path = Vellum.newPath()
    circle!(path,20,20,10)
    captured = drawing(size=(80,60)) do e
        Vellum.draw(e,path)
    end
    bytes = rasterize(captured).data
    circle!(path,50,20,10)
    @test rasterize(captured).data == bytes
    later = drawing(size=(80,60)) do e
        Vellum.draw(e,path)
    end
    @test rasterize(later).data != bytes
    bad = Vellum.newPath(); push!(bad.commands,Float32(1))
    @test_throws ModelError drawing(size=(1,1)) do e
        Vellum.draw(e,bad)
    end
end

@testset "Captured caption exports" begin
    font = FontData("Liberation Sans",read(joinpath(@__DIR__,"fixtures","LiberationSans-Regular.ttf")))
    function label_frame(capture)
        drawing(size=(120,60)) do e
            face = resource!(e,:font,font)
            rectangle!(e,0,0,120,60;fill=Solid(1,1,1))
            with_state(e;font=face,font_size=20,fill=Solid(0,0,0)) do text
                capture ? Vellum.capture_text!(text,"Hello",(8,35)) : draw_text!(text,"Hello",(8,35))
            end
        end
    end
    captured = label_frame(true)
    deferred = label_frame(false)
    @test rasterize(captured).data == rasterize(deferred).data
    mktempdir() do dir
        png = savepng(joinpath(dir,"caption.png"),captured)
        html = savehtml(joinpath(dir,"caption.html"),captured;target=:canvas)
        @test read_image(png).data == rasterize(captured).data
        @test occursin("<!doctype html>",lowercase(read(html,String)))
        err = try
            savehtml(joinpath(dir,"deferred.html"),deferred;target=:canvas)
            nothing
        catch exception
            exception
        end
        @test err isa CapabilityError
        @test err.requirement === :document_captured_text
        @test occursin("Vellum.capture_text!",sprint(showerror,err))
        @test occursin("deferred shaping",sprint(showerror,err))
    end
end

@testset "Path bounds without per-command allocation" begin
    # The reference walks each command with a boxed map_point, exactly as the original did.
    function reference_bounds(path,transform)
        box = nothing
        for command in path.commands
            for i in 2:2:length(command)-1
                x,y = Vellum.map_point(transform,(command[i],command[i+1]))
                box = Vellum.union_bounds(box,(x,y,x,y))
            end
        end
        return box
    end
    path = Vellum.PathData([(:move,1.0,2.0),(:line,5.0,-3.0),(:quad,2.0,9.0,7.0,1.0),
                            (:cubic,0.0,0.0,3.0,3.0,-4.0,6.0),(:close,)])
    for transform in (Vellum.Transform2D(),Vellum.Transform2D(1,0,0,1,10,-5),
                      Vellum.Transform2D(0.5,0.25,-0.75,2,3,4))
        @test Vellum.path_bounds(path,transform) == reference_bounds(path,transform)
    end
    @test Vellum.path_bounds(Vellum.PathData(Tuple[]),Vellum.Transform2D()) === nothing
    @test Vellum.path_bounds(Vellum.rectangle_path(1,2,3,4),Vellum.Transform2D()) == (1.0,2.0,4.0,6.0)
    @test_throws Vellum.ModelError Vellum.path_bounds(path,Vellum.Transform2D(1e308,0,0,1e308,0,0)*
                                                          Vellum.Transform2D(1e308,0,0,1,0,0))
end

@testset "Captured group translation matches direct lowering" begin
    function draw_sample!(edit)
        local_grad = Vellum.LinearGradient((0.0,0.0),(18.0,12.0),
            (Vellum.GradientStop(0.0,Solid(0.15,0.42,0.78).color),
             Vellum.GradientStop(1.0,Solid(0.85,0.65,0.20).color)); space=:local)
        canvas_grad = Vellum.LinearGradient((0.0,0.0),(64.0,48.0),
            (Vellum.GradientStop(0.0,Solid(0.20,0.50,0.90).color),
             Vellum.GradientStop(1.0,Solid(0.95,0.25,0.40).color)); space=:canvas)
        Vellum.with_group(edit) do g
            Vellum.with_state(g; fill=local_grad) do s
                Vellum.draw(s,Vellum.rectangle_path(2,3,18,12))
            end
            Vellum.with_state(g; fill=canvas_grad) do s
                Vellum.draw(s,Vellum.rectangle_path(12,10,16,12))
            end
            Vellum.with_state(g; stroke=Solid(0.95,0.2,0.25),
                              stroke_style=Vellum.StrokeStyle(width=2.0)) do s
                Vellum.clip(s,Vellum.rectangle_path(4,5,24,18))
                Vellum.draw(s,Vellum.rectangle_path(6,6,20,14); mode=:stroke)
            end
            Vellum.with_group(g; opacity=0.75) do inner
                Vellum.transform!(inner,Vellum.Transform2D(1,0,0,1,4,5))
                Vellum.with_state(inner; fill=Solid(0.1,0.75,0.35)) do s
                    Vellum.draw(s,Vellum.rectangle_path(0,0,10,8))
                end
            end
        end
    end
    cached_canvas = Canvas(; size=(64,48))
    group = nothing
    transaction!(cached_canvas) do e
        group = Vellum.capture_group(e) do ce
            draw_sample!(ce)
        end
    end
    prev_id = nothing
    for (dx,dy,clip_path) in ((12.0,9.0,nothing),(-3.5,7.25,Vellum.rectangle_path(6,8,32,26)))
        direct_canvas = Canvas(; size=(64,48))
        transaction!(direct_canvas) do e
            if clip_path !== nothing
                Vellum.clip(e,clip_path)
            end
            Vellum.transform!(e,Vellum.Transform2D(1,0,0,1,dx,dy))
            draw_sample!(e)
        end
        transaction!(cached_canvas) do e
            prev_id === nothing || Vellum.remove_node!(e,prev_id)
            prev_id = Vellum.emit_translated_group!(e,group,dx,dy,clip_path)
        end
        direct = snapshot(direct_canvas)
        cached = snapshot(cached_canvas)
        @test cached.nodes[1].operation.nodes.root === group.nodes.root
        @test rasterize(cached).data == rasterize(direct).data
        @test Vellum.Wire.decode_snapshot(Vellum.Wire.encode_snapshot(cached)).frame |> rasterize |> x -> x.data ==
              rasterize(direct).data
        cdmg = Vellum.CPUBackend.damage_operation_bounds(cached.nodes[1].operation)
        ddmg = Vellum.CPUBackend.damage_operation_bounds(direct.nodes[1].operation)
        dpaint = Vellum.CPUBackend.painted_bounds(direct.nodes[1].operation)
        if clip_path === nothing
            @test cdmg == ddmg
        else
            @test cdmg !== nothing && dpaint !== nothing && ddmg !== nothing
            @test ddmg[1] <= cdmg[1] <= dpaint[1] && ddmg[2] <= cdmg[2] <= dpaint[2] &&
                  dpaint[3] <= cdmg[3] <= ddmg[3] && dpaint[4] <= cdmg[4] <= ddmg[4]
        end
        @test Vellum.CPUBackend.painted_bounds(cached.nodes[1].operation) == dpaint
    end
end
