using Test, Vellum

"""
    compare_gallery_exports(dir, scenes, app, legacy, interactive, wasm)

Compare packaged and compatibility exports for the same scene collection
and for an existing portable interactive drawing.
"""
function compare_gallery_exports(dir,scenes,app,legacy,interactive,wasm)
    @test Vellum.GALLERY_ENGINE[] === VellumGallery.Engine
    @test VellumGallery.InteractiveDrawing === InteractiveDrawing
    @test VellumGallery.wasm_module(app) == read(wasm)
    page = VellumGallery.savehtml(joinpath(dir,"packaged.html"),scenes;target=:compare)
    @test read(page) == read(legacy)
    packaged_wasm = joinpath(dir,"packaged.wasm")
    page = VellumGallery.savehtml(joinpath(dir,"packaged-app.html"),app;target=:compare,module_path=packaged_wasm)
    @test read(page) == read(interactive)
    @test read(packaged_wasm) == read(wasm)
end

@testset "Gallery host and standalone replay" begin
    red = drawing(size=(12,8)) do e
        rectangle!(e,0,0,12,8;fill=Solid(1,0,0))
    end
    blue = drawing(size=(12,8)) do e
        rectangle!(e,0,0,12,8;fill=Solid(0,0,1))
    end
    scenes = (;red,blue)
    controls = [(label="Toggle",kind=:switch,steps=1,rect=(0,0,12,8))]
    app = InteractiveDrawing("Two states",collect(values(scenes)),controls,reshape([2,1],2,1),reshape([1,2],2,1))
    bytes = wasm_module(app)
    @test Vellum.GALLERY_ENGINE[] === nothing
    mktempdir() do dir
        page = savehtml(joinpath(dir,"single.html"),scenes.red)
        @test !occursin("<select>",read(page,String))
        @test !occursin("pointermove",read(page,String))
        @test Vellum.GALLERY_ENGINE[] === nothing

        legacy = savehtml(joinpath(dir,"legacy.html"),scenes;target=:compare)
        @test occursin("<select>",read(legacy,String))
        @test Vellum.GALLERY_ENGINE[] === Vellum.LegacyGalleryEngine
        one = savehtml(joinpath(dir,"one-scene-gallery.html"),(;scenes.red))
        @test occursin("<select>",read(one,String))
        wasm = joinpath(dir,"legacy.wasm")
        interactive = savehtml(joinpath(dir,"legacy-app.html"),app;target=:compare,module_path=wasm)
        @test occursin("pointermove",read(interactive,String))
        @test read(wasm) == bytes

        @eval import VellumGallery
        Base.invokelatest(compare_gallery_exports,dir,scenes,app,legacy,interactive,wasm)
    end
end
