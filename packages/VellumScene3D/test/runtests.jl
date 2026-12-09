using Test, Vellum

"""
    compatibility_submission()

Create a pending CPU scene through the compatibility interface before loading
the package. The caller owns the returned surface and submission.
"""
function compatibility_submission()
    S = Scene3D
    canvas = Canvas(size=(32,24))
    camera,object = transaction!(canvas) do edit
        lens = resource!(edit,:camera,S.Camera((0,0,0),(0,0,1),(0,1,0)))
        mesh = resource!(edit,:mesh,S.Mesh(((-1,-1,2),(1,-1,2),(0,1,2)),((1,2,3),)))
        paint = resource!(edit,:material,S.Material(220,40,70))
        lens,S.Instance(7,mesh,paint)
    end
    scene = S.Scene(snapshot(canvas),camera,(object,))
    backend = S.SceneCPU()
    surface = make_surface(backend,(32,24))
    try
        return (;scene,backend,surface,ticket=submit!(backend,surface,scene))
    catch
        close(surface)
        rethrow()
    end
end

@test Scene3D.ENGINE[] === nothing
legacy = compatibility_submission()
@test Scene3D.ENGINE[] === Scene3D.LegacyEngine
import VellumScene3D

include("pixel_kernel.jl")
include("face_kernel.jl")
include("effects.jl")

@testset "Scene migration preserves live compatibility objects" begin
    S = VellumScene3D
    @test Scene3D.ENGINE[] === S.Engine
    for name in (:Mesh,:Camera,:Material,:Instance,:Scene,:SceneCPU,:SceneVulkan,:SceneOverlay)
        @test getproperty(S,name) === getproperty(Scene3D,name)
    end
    (;scene,backend,surface,ticket) = legacy
    try
        @test !completed(ticket)
        @test wait(ticket) === ticket
        @test completed(ticket)
        @test S.pick(ticket,16,12) == (id=7,depth=2.0)
        @test S.pick(ticket,16,12) == Scene3D.pick(ticket,16,12)
        @test isnothing(S.pick(ticket,0,0))
        image = S.detached_image(ticket)
        next = submit!(backend,surface,scene)
        cancel!(next)
        @test_throws ModelError wait(next)
        @test S.detached_image(ticket).pixels.bytes == image.pixels.bytes
        @test S.timings(ticket).raster_ns > 0
    finally
        close(surface)
    end
end

include("queue.jl")
@testset "Owned Vulkan scene interface" SceneQueueTests.run(legacy.scene)

if Sys.islinux()
    include("bridge.jl")
    SceneBridgeTests.run(legacy.scene)
end
