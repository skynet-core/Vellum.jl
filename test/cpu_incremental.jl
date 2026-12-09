using Test, Vellum
const IncrementalCPU = Vellum.CPUBackend

@testset "Persistent CPU surface damage" begin
    canvas = Canvas(size=(180,120))
    foreground = Ref{UInt64}()
    transaction!(canvas) do e
        rectangle!(e,0,0,180,120;fill=Solid(0.7,0.8,0.9))
        with_state(e;opacity=0.65) do layer
            clip(layer,rectangle_path(20,15,120,80))
            foreground[] = rectangle!(layer,30,25,40,35;fill=Solid(1,0,0))
        end
        rectangle!(e,55,40,45,35;fill=Solid(0.2,0.4,0.1))
    end
    renderer = IncrementalCPU.Renderer()
    surface = make_surface(renderer,(360,240))
    previous = nothing
    function check(frame;expect=nothing)
        result = IncrementalCPU.update_surface!(renderer,surface,frame,previous)
        expect === nothing || @test result == expect
        @test readback(surface).data == rasterize(frame;size=(360,240)).data
        previous = frame
        result
    end
    try
        first = snapshot(canvas)
        check(first;expect=:full)
        check(first;expect=:unchanged)
        transaction!(canvas) do e
            with_state(e;fill=Solid(0,0,1),opacity=0.65) do edit
                clip(edit,rectangle_path(20,15,120,80))
                replace_node!(edit,foreground[],rectangle_path(45,35,50,35))
            end
        end
        edited = snapshot(canvas)
        result = check(edited)
        @test result isa NTuple{4,Int}
        @test result[3] < 360 && result[4] < 240
        blur = transaction!(canvas) do e
            with_group(e;opacity=0.5,effect=BoxBlur(3,2)) do g
                rectangle!(g,82,18,26,24;fill=Solid(1,0.4,0))
            end
        end
        check(snapshot(canvas))
        transaction!(canvas) do e
            remove_node!(e,blur)
            with_group(e;opacity=0.5,effect=BoxBlur(3,2)) do g
                rectangle!(g,92,26,26,24;fill=Solid(0,0.4,1))
            end
        end
        check(snapshot(canvas))
        # Skip one publication and compare directly with the last presented frame.
        transaction!(e -> remove_node!(e,foreground[]),canvas)
        transaction!(e -> rectangle!(e,125,70,30,20;fill=Solid(0.4,0.1,0.7)),canvas)
        latest = snapshot(canvas)
        check(latest)
        # Reverse to an older snapshot, then repeat it.
        check(first)
        check(first;expect=:unchanged)
        transaction!(canvas;size=(200,140)) do e
            rectangle!(e,180,120,10,10;fill=Solid(1,1,0))
        end
        resized = snapshot(canvas)
        check(resized;expect=:full)
        # A different canvas must never reuse pixels from the old surface.
        other = drawing(size=(200,140)) do e
            rectangle!(e,0,0,200,140;fill=Solid(0,0,0))
        end
        check(other;expect=:full)
    finally
        close(surface); close(renderer)
    end
end

@testset "Unbounded text and resource revisions force full redraw" begin
    c = Canvas(size=(100,60))
    font = FontData("Liberation Sans",read(joinpath(@__DIR__,"fixtures","LiberationSans-Regular.ttf")))
    ref = transaction!(e -> resource!(e,:font,font),c)
    before = snapshot(c)
    transaction!(c) do e
        configure!(e;font=ref,font_size=16)
        draw_text!(e,"unclipped",(5,30))
    end
    after = snapshot(c)
    @test IncrementalCPU.frame_damage(before,after,(100,60),32) === :full
    resource_frame = snapshot(c)
    transaction!(e -> resource!(e,:font,font),c)
    @test IncrementalCPU.frame_damage(resource_frame,snapshot(c),(100,60),32) === :full
end

@testset "Persistent surface ownership and cancellation" begin
    canvas = Canvas(size=(40,40))
    id = transaction!(e -> rectangle!(e,5,5,10,10;fill=Solid(1,0,0)),canvas)
    first = snapshot(canvas)
    transaction!(e -> with_state(x -> replace_node!(x,id,rectangle_path(6,6,10,10)),e;fill=Solid(0,0,1)),canvas)
    second = snapshot(canvas)
    a,b = IncrementalCPU.Renderer(),IncrementalCPU.Renderer(samples=2)
    surface = make_surface(a,(40,40))
    try
        @test IncrementalCPU.update_surface!(a,surface,first) === :full
        @test IncrementalCPU.update_surface!(a,surface,second,first) isa NTuple{4,Int}
        # A stale caller history or different renderer cannot reuse pixels.
        @test IncrementalCPU.update_surface!(a,surface,first,first) === :full
        @test IncrementalCPU.update_surface!(b,surface,second,first) === :full
        @test readback(surface).data == rasterize(second;backend=b).data
        plan = prepare(b,first)
        try
            execute!(b,surface,plan)
        finally
            close(plan)
        end
        @test IncrementalCPU.update_surface!(b,surface,second,second) === :full
        token = IncrementalCPU.Cancellation(); IncrementalCPU.cancel!(token)
        @test_throws IncrementalCPU.RenderCancelled IncrementalCPU.update_surface!(b,surface,second,second;cancellation=token)
        @test readback(surface).data == rasterize(second;backend=b).data
        @test IncrementalCPU.update_surface!(b,surface,second,second) === :unchanged
        transaction!(e -> rectangle!(e,100,100,5,5;fill=Solid(1,0,0)),canvas)
        offscreen = snapshot(canvas)
        @test IncrementalCPU.update_surface!(b,surface,offscreen,second) === :unchanged
        transaction!(e -> rectangle!(e,1,1,3,3;fill=Solid(0,1,0)),canvas)
        visible = snapshot(canvas)
        @test IncrementalCPU.update_surface!(b,surface,visible,offscreen) isa NTuple{4,Int}
        @test readback(surface).data == rasterize(visible;backend=b).data
    finally
        close(surface); close(a); close(b)
    end
end

@testset "Concurrent persistent draw cancellation" begin
    if Threads.nthreads() < 2
        @test_skip Threads.nthreads() >= 2
    else
        frame = drawing(size=(1024,1024)) do e
            rectangle!(e,0,0,1024,1024;fill=Solid(0.3,0.4,0.7))
        end
        renderer = IncrementalCPU.Renderer()
        surface = make_surface(renderer,(1024,1024))
        try
            IncrementalCPU.update_surface!(renderer,surface,frame)
            token = IncrementalCPU.Cancellation()
            job = Threads.@spawn try
                IncrementalCPU.update_surface!(renderer,surface,frame,nothing;cancellation=token)
            catch e
                e
            end
            while surface.valid[] && !istaskdone(job)
                yield()
            end
            IncrementalCPU.cancel!(token)
            @test fetch(job) isa IncrementalCPU.RenderCancelled
            @test IncrementalCPU.update_surface!(renderer,surface,frame,frame) === :full
            @test readback(surface).data == rasterize(frame).data
        finally
            close(surface); close(renderer)
        end
    end
end

@testset "Subtree damage identity and HiDPI translation reuse" begin
    # Verify subtree-skipping frame_damage matches direct node diffing across shared subtrees.
    c = Canvas(size=(200,150))
    ids = transaction!(c) do e
        [rectangle!(e,10*i,5,8,8;fill=Solid(0.05*i,0.2,0.3)) for i in 1:12]
    end
    f1 = snapshot(c)
    @test IncrementalCPU.frame_damage(f1,f1,(200,150),8) === :unchanged
    transaction!(c) do e
        replace_node!(e,ids[10],rectangle_path(120,20,12,12))
    end
    f2 = snapshot(c)
    @test IncrementalCPU.frame_damage(f1,f2,(200,150),8) == (96,0,40,40)

    # Verify HiDPI 2x translation repair compares scaled painted bounds rather than logical bounds.
    renderer = IncrementalCPU.Renderer()
    surface = make_surface(renderer,(400,300))
    try
        function make_drag_frame(x,y)
            canvas = Canvas(size=(200,150))
            transaction!(canvas) do e
                rectangle!(e,0,0,200,150;fill=Solid(0.15,0.2,0.25))
                with_group(e) do g
                    # Logical extent (x..x+60) fits inside [20..80], i.e. physical [40..160],
                    # while edge extends past 100 physical if unscaled check misbehaves.
                    rectangle!(g,x,y,60,40;fill=Solid(0.9,0.2,0.1))
                end
            end
            return snapshot(canvas)
        end
        prev = make_drag_frame(20.0,30.0)
        cur = make_drag_frame(26.0,30.0)
        @test IncrementalCPU.update_surface!(renderer,surface,prev) === :full
        # Copy (40,60,120,80) shifted by (12,0) -> dest rect (52,60,172,140).
        IncrementalCPU.update_surface!(renderer,surface,cur,prev;opaque_move=(40,60,120,80,12,0,()))
        @test readback(surface).data == rasterize(cur;size=(400,300)).data
    finally
        close(surface); close(renderer)
    end
end
