using Test, Vellum

"""
    capture_workshop(output::AbstractString, mode::AbstractString)

Run the surface-plot lesson through the selected scene API. Save three
distinct orbit views alongside the browser lesson and its Wasm program.
"""
function capture_workshop(output::AbstractString,mode::AbstractString)
    lesson = Module(gensym(:SceneWorkshop))
    Core.eval(lesson,:(include(path) = Base.include($lesson,path)))
    withenv("VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>"webgl2",
            "VELLUM_TUTORIAL_OUTPUT"=>output) do
        Base.include(lesson,joinpath(pkgdir(Vellum),"tutorials","surface_plot.jl"))
    end
    app,api = Base.invokelatest(() -> (lesson.plot_app,lesson.S))
    S = Vellum.Scene3D
    if mode == "legacy"
        @test api === S
        @test S.ENGINE[] === S.LegacyEngine
    else
        @test nameof(api) === :VellumScene3D
        @test S.ENGINE[] === Base.invokelatest(getproperty,api,:Engine)
    end
    @test length(app.frames) == 9
    @test app.transitions[1,5] == 5 && app.transitions[5,9] == 9
    for number in (1,5,9)
        image = rasterize(app.frames[number])
        @test size(image) == (418,580)
        savepng(joinpath(output,"orbit-$number.png"),image)
    end
    @test read(joinpath(output,"orbit-1.png")) != read(joinpath(output,"orbit-9.png"))
    @test filesize(joinpath(output,"surface-plot.html")) > 0
    @test read(joinpath(output,"surface-plot.wasm"))[1:4] == UInt8[0x00,0x61,0x73,0x6d]
end

@testset "Surface plot through $(last(ARGS)) scene API" capture_workshop(ARGS...)
