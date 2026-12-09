using Test, VellumUI
import Vellum, VellumCanvasViews as Views
include("browser_export.jl")
include("views.jl")
include("components.jl")

@testset "Apply captures the current inputs" begin
    input = CheckBox(:snap,"Snap")
    action = Button(:apply,"Apply")
    saved = Label(:saved,(:snap,:apply),(snap,n)->"$n · $snap";on=:apply)
    panel = mount(input,action,saved)
    try
        @test value(panel,:saved) == "0 · false"
        focus!(panel,:snap)
        @test key!(panel,:space)
        @test value(panel,:snap) && value(panel,:saved) == "0 · false"
        @test all(c -> c.id != nodeid(panel,:saved),Vellum.changes(panel.canvas).nodes)
        focus!(panel,:apply)
        @test key!(panel,:enter)
        @test value(panel,:saved) == "1 · true"
        @test key!(panel,:enter)
        @test value(panel,:saved) == "2 · true"
        @test_throws ArgumentError mount(input,saved)
        @test_throws ArgumentError mount(input,action,Label(:bad,(:snap,),string;on=:snap))
    finally
        close(panel)
    end
end

"""Keep the ordinary CPU renderer and view scheduler in the test path; check immutable replay."""
function present(panel,time)
    work = Views.request_work!(panel.view,time)
    @test work isa Views.ViewWork
    image = Vellum.rasterize(work.frame;target=:cpu)
    @test Views.complete!(panel.view,work)
    @test Views.take_ready!(panel.view) === work
    @test Views.next_work_time(panel.view,time) === nothing
    return image
end

@testset "Mount once, type, drag, rotate, sleep" begin
    wakes = Ref(0)
    panel = mount(TextField(:name),Slider(:level,0:100;value=25),
        Label(:summary,(:name,:level),(name,level)->string(name," · ",level,"%")),
        Label(:units,(),()->"Brightness");
        size=(300,208),wake=()->(wakes[] += 1))
    keys = (:name,:level,:summary,:units)
    ids = map(key->nodeid(panel,key),keys)
    try
        initial = Vellum.snapshot(panel.canvas)
        @test value(panel,:summary) == " · 25%"
        @test length(unique(ids)) == length(keys)
        image1 = present(panel,0)
        @test !input_text!(panel,"α")
        x,y,w,h = bounds(panel,:name)
        @test pointer!(panel,:down,x+w/2,y+h/2)
        @test focused(panel) === :name
        pre_edit = Vellum.snapshot(panel.canvas)
        # Decomposed e + acute and precomposed Ž enter through the committed-text API.
        @test input_text!(panel,"Živa Ωe\u0301")
        @test value(panel,:summary) == "Živa Ωe\u0301 · 25%"
        @test key!(panel,:backspace)
        @test value(panel,:name) == "Živa Ω"
        edited = Vellum.snapshot(panel.canvas)
        @test edited.nodes[2] === pre_edit.nodes[2]
        @test edited.nodes[4] === pre_edit.nodes[4]
        @test Set(c.id for c in Vellum.changes(panel.canvas).nodes) == Set((ids[1],ids[3]))
        @test map(key->nodeid(panel,key),keys) == ids
        @test wakes[] == 2 # First completion, then a coalesced group of UI edits.
        image2 = present(panel,1)
        @test image2.data != image1.data
        @test Vellum.rasterize(initial;target=:cpu).data == image1.data
        @test !input_text!(panel,"")
        @test !focus!(panel,:name)
        @test !pointer!(panel,:move,x+w/3,y+h/2)
        count = wakes[]
        @test Views.next_work_time(panel.view,2) === nothing
        @test Views.request_work!(panel.view,2) === nothing
        @test wakes[] == count

        x,y,w,h = bounds(panel,:level)
        @test pointer!(panel,:down,x+w/2,y+h/2)
        @test value(panel,:level) == 50
        # The slider retains pointer capture outside its row.
        @test pointer!(panel,:move,x+w+20,y+h+30)
        @test !pointer!(panel,:up,x+w+20,y+h+30)
        @test !pointer!(panel,:move,x,y)
        @test focused(panel) === :name
        @test value(panel,:summary) == "Živa Ω · 100%"
        adjusted = Vellum.snapshot(panel.canvas)
        @test adjusted.nodes[1] === edited.nodes[1]
        @test adjusted.nodes[4] === edited.nodes[4]
        stale = Views.request_work!(panel.view,3)
        @test resize!(panel,(208,300))
        @test !resize!(panel,(208,300))
        @test !Views.complete!(panel.view,stale)
        @test Views.take_ready!(panel.view) === nothing
        @test value(panel,:summary) == "Živa Ω · 100%"
        @test focused(panel) === :name
        resized = Vellum.snapshot(panel.canvas)
        @test resized.canvas == initial.canvas
        @test resized.size == (208,300)
        @test Tuple(n.id for n in resized.nodes) == ids
        @test bounds(panel,:level) != (x,y,w,h)
        @test Vellum.damage(Vellum.changes(panel.canvas)) !== nothing
        image3 = present(panel,4)
        @test (image3.width,image3.height) == (208,300)
        replay = Vellum.Wire.decode_snapshot(Vellum.Wire.encode_snapshot(resized)).frame
        @test Vellum.rasterize(replay;target=:cpu).data == image3.data
        settled = wakes[]
        for t in (5,10,60)
            @test Views.next_work_time(panel.view,t) === nothing
            @test Views.request_work!(panel.view,t) === nothing
        end
        @test wakes[] == settled
    finally
        close(panel)
    end
    @test_throws ArgumentError input_text!(panel,"x")
end

@testset "Validation, keyboard, and failed edits" begin
    @test_throws ArgumentError mount(TextField(:a),TextField(:a))
    @test_throws ArgumentError mount(Label(:a,(:b,),identity))
    @test_throws ArgumentError mount(Label(:a,(:b,),identity),Label(:b,(:a,),identity))
    @test_throws ArgumentError TextField(:name;text="first\nsecond")
    @test_throws ArgumentError Slider(:s,1:1)
    @test_throws ArgumentError Slider(:s,1:2;value=0)
    format(s) = s == "bad" ? error("bad binding") : "constant"
    field = TextField(:a)
    panel = mount(Label(:b,(:a,),format),field,Slider(:s,-1.0:0.5:1);size=(120,128))
    try
        @test key!(panel,:tab)
        @test focused(panel) === :a
        before = Vellum.snapshot(panel.canvas)
        @test_throws ErrorException input_text!(panel,"bad")
        @test_throws ArgumentError input_text!(panel,"\0")
        @test_throws ArgumentError focus!(panel,:b)
        @test_throws ArgumentError resize!(panel,(0,1))
        @test_throws ArgumentError pointer!(panel,:up,NaN,0)
        @test before === Vellum.snapshot(panel.canvas)
        @test value(panel,:a) == ""
        @test input_text!(panel,"é")
        @test only(Vellum.changes(panel.canvas).nodes).id == nodeid(panel,:a)
        @test field.text == ""
        @test key!(panel,:shift_tab)
        @test focused(panel) === :s
        @test key!(panel,:right)
        @test value(panel,:s) == -0.5
        @test key!(panel,:end)
        @test !key!(panel,:right)
        @test key!(panel,:home)
        @test value(panel,:s) == -1
        @test !input_text!(panel,"unused")
        x,y,w,h = bounds(panel,:s)
        @test pointer!(panel,:down,x+w/2,y+h/2)
        @test !pointer!(panel,:cancel,x,y)
        @test !pointer!(panel,:move,x+w,y)
        @test value(panel,:s) == 0
        @test focus!(panel,nothing)
        @test !key!(panel,:backspace)
    finally
        close(panel)
    end
end

include("text_editing.jl")
include("choice.jl")
include("buttons.jl")
include("workspace.jl")
include("table.jl")

@testset "Panel snapshot" begin
    panel = mount(TextField(:field;text="hello"))
    frame = Vellum.snapshot(panel.canvas)
    @test Vellum.snapshot(panel) === frame
    mktempdir() do dir
        panel_png = Vellum.savepng(joinpath(dir,"panel.png"),panel)
        frame_png = Vellum.savepng(joinpath(dir,"frame.png"),frame)
        @test read(panel_png) == read(frame_png)
    end
    close(panel)
    @test Vellum.snapshot(panel) === frame
end
include("native_desktop.jl")
include("native_cursor.jl")
include("incremental_cpu.jl")
include("drag_reuse.jl")
include("debug_hud.jl")

include("code_example.jl")

include("link.jl")

include("native_wheel.jl")
include("date_field.jl")
include("color_emoji.jl")
include("native_shadow.jl")
include("demo_windows.jl")
include("portable_modal_model.jl")

struct SquareInsetDesign <: VellumUI.AbstractDesign end
VellumUI.surface_recipe(::SquareInsetDesign, ::Symbol) = (radius=0.0, inset=4.0, highlight=0.0, fill_opacity=1.0)

@testset "Reusable surface designs preserve panel state" begin
    p = mount(TextField(:name;text="Ada"), Slider(:level,0:10;value=3); design=LiquidGlassDesign())
    try
        focus!(p,:name)
        ids = (nodeid(p,:name),nodeid(p,:level))
        before = Vellum.snapshot(p.canvas)
        before_pixels = copy(Vellum.rasterize(before;target=:cpu).data)
        @test design!(p,SquareInsetDesign())
        @test Vellum.snapshot(p.canvas) !== before
        @test Vellum.rasterize(Vellum.snapshot(p.canvas);target=:cpu).data != before_pixels
        @test (nodeid(p,:name),nodeid(p,:level)) == ids
        @test value(p,:name) == "Ada" && value(p,:level) == 3
        @test focused(p) == :name
        @test design!(p,ClassicDesign())
        @test !design!(p,ClassicDesign())
    finally
        close(p)
    end
end

@testset "Desktop surface design switches without replacing state" begin
    p = mount(TextField(:name;text="Ada"))
    d = mount_desktop(floating_window(:main,"Main",(20,40,200,100);body=p);design=LiquidGlassDesign())
    try
        id = nodeid(p,:name)
        pixels = copy(Vellum.rasterize(Vellum.snapshot(d);target=:cpu).data)
        @test design!(d,SquareInsetDesign())
        @test Vellum.rasterize(Vellum.snapshot(d);target=:cpu).data != pixels
        @test value(p,:name) == "Ada" && nodeid(p,:name) == id
        @test !design!(d,SquareInsetDesign())
    finally
        close(d)
        close(p)
    end
end

module SurfaceSheenFixture
include(joinpath(@__DIR__,"..","src","portable_surface_sheen.jl"))
end
@testset "Portable glass sheen geometry" begin
    @test SurfaceSheenFixture.sheen_edge(0.0,40.0,8.0) == 8.0
    @test SurfaceSheenFixture.sheen_edge(20.0,40.0,8.0) == 0.0
    @test SurfaceSheenFixture.sheen_edge(40.0,40.0,8.0) == 8.0
    @test isnothing(SurfaceSheenFixture.surface_sheen!(nothing,0.0,0.0,100.0,40.0,8.0,15000000.0,0.0))
end
