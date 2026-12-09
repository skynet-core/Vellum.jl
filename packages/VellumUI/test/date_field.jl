using Dates
@testset "Retained date draft and commit" begin
    initial = Date(2024,1,31)
    panel = mount(DateField(:date;value=initial);size=(320,300))
    try
        @test value(panel,:date) == initial
        focus!(panel,:date)
        @test key!(panel,:enter)
        @test key!(panel,:page_down)
        @test value(panel,:date) == initial
        @test key!(panel,:escape)
        @test value(panel,:date) == initial
        @test key!(panel,:enter)
        @test key!(panel,:page_down)
        @test key!(panel,:enter)
        @test value(panel,:date) == Date(2024,2,29)
        @test key!(panel,:enter)
        @test key!(panel,:left)
        @test key!(panel,:enter)
        @test value(panel,:date) == Date(2024,2,28)
        rect = bounds(panel,:date)
        tap(x,y) = (pointer!(panel,:down,x,y); pointer!(panel,:up,x,y))
        tap(rect[1]+2,rect[2]+2)
        g = VellumUI.date_geometry(rect,panel.size)
        tap(g.x+g.width*0.3,g.y+10)
        @test panel.values[1].select === :month
        tap(g.x+g.width*0.5,g.y+35)
        @test panel.values[1].draft == Date(2024,2,28)
        tap(g.x+g.width*0.75,g.y+160)
        @test value(panel,:date) == Date(2024,2,28)
    finally
        close(panel)
    end
end

@testset "Date popup placement and bound output" begin
    p = mount(DateField(:date;value=Date(2024,1,31)),
        Label(:output,(:date,),date::Date->string("Date ",date)))
    try
        rect = bounds(p,:date)
        tap(x,y) = (pointer!(p,:down,x,y); pointer!(p,:up,x,y))
        tap(rect[1]+2,rect[2]+2)
        g = VellumUI.date_geometry(rect,p.size)
        @test 0 < g.scale <= 1
        tap(g.x+g.width*0.3,g.y+10*g.scale)
        tap(g.x+g.width*0.5,g.y+35*g.scale)
        @test value(p,:output) == "Date 2024-01-31"
        tap(g.x+g.width*0.75,g.y+160*g.scale)
        @test value(p,:date) == Date(2024,2,29)
        @test value(p,:output) == "Date 2024-02-29"
    finally
        close(p)
    end
end

@testset "Date browser snapshot" begin
    p = mount(DateField(:date;value=Date(2024,1,31)))
    try
        mktempdir() do dir
            file = joinpath(dir,"date.html")
            Vellum.savehtml(file,p;target=:canvas)
            spec = browser_payload(file)["config"]["extraWindows"][1]["body"]["widgets"][1]
            @test spec["kind"] == "date"
            @test spec["text"] == "2024-01-31"
            @test !spec["open"]
        end
    finally
        close(p)
    end
end
