using Test, Vellum
import VellumScene3D
include(joinpath(pkgdir(Vellum),"test","vulkan_scene.jl"))
include("effects.jl")
include("vulkan_effects.jl")

"""
    check_workshop_mesh()

Compare the workshop's 450 indexed faces at three camera angles. Check the
detached color, picking and depth planes and the presented frames with captured labels.
"""
function check_workshop_mesh()
    lesson = Module(gensym(:VulkanWorkshop))
    Core.eval(lesson,:(include(path) = Base.include($lesson,path)))
    mktempdir() do output
        withenv("VELLUM_TUTORIAL_HOST"=>"browser","VELLUM_TUTORIAL_RENDERER"=>"webgl2",
                "VELLUM_TUTORIAL_OUTPUT"=>output) do
            Base.include(lesson,joinpath(pkgdir(Vellum),"tutorials","surface_plot.jl"))
        end
    end
    S = VellumScene3D
    cpu,gpu = S.SceneCPU(faces=512),S.SceneVulkan(faces=512)
    extent,expected_app,actual_app = Base.invokelatest() do
        lesson.mesh_extent,lesson.plot_app,lesson.orbit_application(gpu)
    end
    @test actual_app.transitions == expected_app.transitions
    @test actual_app.values == expected_app.values
    reference = make_surface(cpu,extent)
    try
        target = make_surface(gpu,extent)
        try
            println("Vulkan orbit renderer · ",S.vulkan_statistics(target).renderer)
            for i in (1,5,9)
                scene = Base.invokelatest(() -> lesson.wave_scene(lesson.orbit_camera(lesson.angles[i])))
                @test sum(length(resource(scene.assets,object.mesh).triangles) for object in scene.instances) == 450
                expected = wait(submit!(cpu,reference,scene))
                actual = wait(submit!(gpu,target,scene))
                @test S.detached_image(actual).pixels.bytes == S.detached_image(expected).pixels.bytes
                @test !isempty(compare_vulkan_scene_ids(expected,actual,extent))

                frame = actual_app.frames[i]
                titles = [child.operation for node in frame.nodes if node.operation isa Vellum.CompositeGroup
                          for child in node.operation.nodes if child.operation isa Vellum.TextRun &&
                          child.operation.text=="Wave surface"]
                @test !isempty(only(titles).glyphs)
                baseline = rasterize(expected_app.frames[i])
                presented = rasterize(frame;target=:vulkan_queue)
                @test size(presented) == size(baseline)
                @test maximum(abs(Int(a)-Int(b)) for (a,b) in zip(presented.data,baseline.data)) <= 2
            end
        finally
            close(target)
        end
    finally
        close(reference)
    end
end

@testset "Optional Vulkan scene renderer" begin
    @test Scene3D.ENGINE[] === VellumScene3D.Engine
    extension = VulkanBackend.queue_extension()
    @test !Base.invokelatest(() -> extension.SCENE_LOADED[])
    flat = drawing(size=(8,4)) do edit
        rectangle!(edit,0,0,8,4;fill=Solid(1,0,0))
    end
    @test rasterize(flat;target=:vulkan_queue).data == rasterize(flat).data
    @test !Base.invokelatest(() -> extension.SCENE_LOADED[])
    test_first_party_vulkan_scene()
    check_vulkan_effects()
    @test Base.invokelatest(() -> extension.SCENE_LOADED[])
    check_workshop_mesh()
end
