using Test, Vellum
include("../examples/selection.jl")

"""Exercise the three scheduler probes a host makes on wake, with a changing clock."""
function settled_passes(view,start)
    for i in 1:128
        now = start+i/128
        Vellum.next_work_time(view,now) === nothing || error("unexpected deadline")
        Vellum.request_work!(view,now) === nothing || error("unexpected work")
        Vellum.take_ready!(view) === nothing || error("unexpected frame")
    end
end

"""
    check_editor(views, view, ticket, editor, selected)

Present a legacy ticket through the packaged API, then edit a host-selected
node while keeping its ID and the unrelated sibling. Reject stale work and
compare the completed PNG with the immutable earlier frame.
"""
function check_editor(views,view,ticket,editor,selected)
    @test Vellum.CANVAS_VIEW_ENGINE[] === views.Engine
    @test views.CanvasView === Vellum.CanvasView
    @test views.ViewWork === Vellum.ViewWork
    @test views.complete!(view,ticket)
    @test views.take_ready!(view) === ticket
    @test views.request_work!(view,0.25) === nothing

    @test editor.selection === nothing
    @test SelectionExample.select_node!(editor,selected) === selected
    recolor(edit,color) = SelectionExample.recolor_selected!(edit,editor,color)
    views.invalidate!(view)
    intermediate = views.request_work!(view,0.5;animate=(edit,time)->recolor(edit,Solid(0,1,0)))
    @test intermediate isa views.ViewWork
    @test views.valid_work(view,intermediate)
    @test intermediate.frame.nodes[2].id == selected

    transaction!(edit->recolor(edit,Solid(0,0,1)),editor.canvas)
    @test !views.valid_work(view,intermediate)
    @test !views.complete!(view,intermediate)
    @test views.take_ready!(view) === nothing
    @test views.request_work!(view,0.75) === nothing
    updated = views.request_work!(view,1.0)
    @test views.complete!(view,updated)
    @test views.take_ready!(view) === updated
    @test updated.frame.nodes[1] === ticket.frame.nodes[1]
    @test updated.frame.nodes[2].id == selected

    mktempdir() do dir
        path = savepng(joinpath(dir,"selected.png"),updated.frame)
        before = rasterize(ticket.frame)
        after = read_image(path)
        @test before[5,16] == rgbx(255,0,0,255)
        @test after[5,16] == rgbx(0,0,255,255)
        @test before[5,4] == after[5,4] == rgbx(255,255,255,255)
    end
    @test views.request_work!(view,1.5) === nothing
    @test SelectionExample.select_node!(editor,0) === nothing
end

@testset "Host selection and canvas view migration" begin
    editor,nodes = SelectionExample.example_editor()
    @test Vellum.CANVAS_VIEW_ENGINE[] === nothing
    view = Vellum.CanvasView(editor.canvas;rate_limit=2)
    try
        @test Vellum.CANVAS_VIEW_ENGINE[] === Vellum.LegacyCanvasViewEngine
        ticket = Vellum.request_work!(view,0)
        @eval import VellumCanvasViews
        Base.invokelatest() do
            check_editor(VellumCanvasViews,view,ticket,editor,last(nodes))
        end
    finally
        close(view)
    end
end

@testset "Sleeping view, paced invalidations and worker completions" begin
    views = VellumCanvasViews
    canvas = Canvas(size=(16,16))
    signals = Threads.Atomic{Int}(0)
    view = views.CanvasView(canvas;rate_limit=2,wake=()->Threads.atomic_add!(signals,1))
    first = views.request_work!(view,0)
    @test views.next_work_time(view,0) === nothing
    @test fetch(Threads.@spawn views.complete!(view,first))
    @test signals[] == 1
    @test views.take_ready!(view) === first
    @test views.next_work_time(view,0.1) === nothing

    @sync for _ in 1:8
        Threads.@spawn views.invalidate!(view)
    end
    @test signals[] == 2
    @test views.request_work!(view,0.125) === nothing
    @test views.next_work_time(view,0.125) == 0.5
    @test views.request_work!(view,prevfloat(0.5)) === nothing
    second = views.request_work!(view,0.5)
    @test second.generation == first.generation + 8
    @test views.request_work!(view,0.6) === nothing
    views.invalidate!(view)
    @test signals[] == 3
    @test views.request_work!(view,0.75) === nothing
    @test !fetch(Threads.@spawn views.complete!(view,second))
    @test signals[] == 4
    @test views.take_ready!(view) === nothing
    @test views.next_work_time(view,0.75) == 1.0

    third = views.request_work!(view,1)
    views.suspend!(view)
    @test views.next_work_time(view,2) === nothing
    @test !views.complete!(view,third)
    views.invalidate!(view)
    @test signals[] == 4
    views.resume!(view)
    views.invalidate!(view)
    @test signals[] == 5
    last = views.request_work!(view,2)
    @test !views.complete!(view,last;success=false)
    @test !views.complete!(view,last)
    @test signals[] == 6
    @test views.next_work_time(view,2) == 2.5
    final_work = views.request_work!(view,2.5)
    close(view)
    @test !views.complete!(view,final_work)
    @test signals[] == 6
    @test_throws ModelError views.next_work_time(view,3)
end

@testset "Continuous deadlines and failed host signals" begin
    views = VellumCanvasViews
    canvas = Canvas(size=(16,16))
    attempts = Ref(0)
    function signal()
        attempts[] += 1
        attempts[] == 1 && error("host signal failed")
    end
    paced = views.CanvasView(canvas;continuous=true,rate_limit=4,wake=signal)
    @test views.next_work_time(paced,0) == 0
    @test_throws ErrorException views.invalidate!(paced)
    views.invalidate!(paced)
    views.invalidate!(paced)
    @test attempts[] == 2
    work = views.request_work!(paced,0.125)
    @test views.next_work_time(paced,0.125) === nothing
    @test views.complete!(paced,work)
    @test views.take_ready!(paced) === work
    @test views.next_work_time(paced,0.125) == 0.375
    @test_throws ModelError views.next_work_time(paced,0)
    @test_throws ModelError views.next_work_time(paced,Inf)
    close(paced)

    # An animation can suspend its own view during the edit.
    on_demand = views.CanvasView(canvas)
    @test views.request_work!(on_demand,0;animate=(edit,time)->views.suspend!(on_demand)) === nothing
    @test views.next_work_time(on_demand,1) === nothing
    views.resume!(on_demand)
    work = views.request_work!(on_demand,1)
    @test views.complete!(on_demand,work)
    @test views.take_ready!(on_demand) === work
    @test views.next_work_time(on_demand,1) === nothing
    transaction!(canvas) do edit
        rectangle!(edit,0,0,8,8;fill=Solid(1,0,0))
    end
    @test views.next_work_time(on_demand,1) == 1
    work = views.request_work!(on_demand,1)
    @test views.complete!(on_demand,work)
    @test views.take_ready!(on_demand) === work
    settled_passes(on_demand,1.0)
    # Allow clock boxing on supported Julia releases, while catching the old
    # per-call captured closures (160 bytes per idle pass).
    @test (@allocated settled_passes(on_demand,2.0)) <= 64*128
    close(on_demand)
end
