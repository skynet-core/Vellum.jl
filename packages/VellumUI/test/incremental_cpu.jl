@testset "Incremental CPU retained panels" begin
    views = Page(:views,"Views",Choice(:view,("Plan","Front","Side")),
                 Label(:summary,(:view,),v -> string("View ",v)))
    material = Page(:material,"Material",Slider(:red,0:255;value=42),
                    Slider(:green,0:255;value=120),Slider(:blue,0:255;value=200),
                    ColorSwatch(:color,(:red,:green,:blue)))
    panel = mount(views,material;title="Scene inspector",size=(640,360))
    backend = Vellum.CPUBackend.Renderer()
    surface = Vellum.make_surface(backend,(640,360))
    previous = nothing
    function check(;expected=nothing)
        frame = Vellum.snapshot(panel.canvas)
        region = Vellum.CPUBackend.update_surface!(backend,surface,frame,previous)
        expected === nothing || @test region == expected
        @test Vellum.readback(surface).data == Vellum.rasterize(frame;target=:cpu,size=(640,360)).data
        previous = frame
        return region
    end
    try
        check(expected=:full)
        focus!(panel,:view)
        @test check() isa NTuple{4,Int}
        key!(panel,:end)
        region = check()
        @test region isa NTuple{4,Int}
        @test region[3]*region[4] < 640*360
        selectpage!(panel,:material)
        check()
        selectpage!(panel,:views)
        check()
        # Multiple edits can be coalesced before presenting.
        key!(panel,:home)
        key!(panel,:end)
        check()
        check(expected=:unchanged)
        resize!(panel,(480,300))
        check(expected=:full)
    finally
        close(surface); close(backend); close(panel)
    end
end
