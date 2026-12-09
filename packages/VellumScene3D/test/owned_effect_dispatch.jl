using Test, Vellum, VellumScene3D

include(joinpath(pkgdir(Vellum),"test","vulkan_scene.jl"))
const EFFECT = @scene_effect function change(c::UInt32,id::UInt32,x::UInt32,y::UInt32,a::UInt32,b::UInt32,d::UInt32,e::UInt32)::UInt32
    return c | a
end
@testset "Owned effect dispatch" begin
@test Base.get_extension(Vellum,:VellumVulkanExt) === nothing
backend = SceneVulkan()
surface = make_surface(backend,(16,16);effect=EFFECT)
try
    ext = Base.get_extension(Vellum,:VellumVulkanExt)
    @test ext !== nothing
    @test parentmodule(typeof(surface.native)) === ext
    pipeline = surface.native.target.pipeline
    original_load_path = copy(LOAD_PATH)
    empty_project = mktempdir()
    try
        empty!(LOAD_PATH)
        append!(LOAD_PATH,[empty_project,"@stdlib"])
        @test_throws ArgumentError make_surface(backend,(16,16);effect=EFFECT)
        @test set_effect_params!(surface,(7,0,0,0)) === nothing
        @test surface.native.effect.params == (UInt32(7),UInt32(0),UInt32(0),UInt32(0))
        @test_throws ArgumentError set_effect_params!(surface,(-1,0,0,0))
        @test surface.native.effect.params[1] == 7
        @test surface.native.target.pipeline == pipeline
        @test surface.native.effect_compilations == 1
    finally
        empty!(LOAD_PATH)
        append!(LOAD_PATH,original_load_path)
    end
    fixture = vulkan_scene_fixture()
    owned = make_surface(backend,fixture.size;effect=EFFECT)
    try
        ticket = submit!(backend,owned,fixture.scene)
        @test_throws ModelError set_effect_params!(owned,(4,0,0,0))
        cancel!(ticket)
        @test_throws ModelError wait(ticket;timeout=120)
        @test set_effect_params!(owned,(4,0,0,0)) === nothing
        @test owned.native.effect.params[1] == 4
        if Threads.nthreads() > 1
            failures = Channel{Any}(Threads.nthreads())
            Threads.@threads :static for thread in 1:Threads.nthreads()
                if Threads.threadid() != backend.owner
                    err = try
                        set_effect_params!(owned,(5,0,0,0))
                        nothing
                    catch e
                        e
                    end
                    put!(failures,err)
                end
            end
            close(failures)
            errors = collect(failures)
            @test !isempty(errors) && all(e -> e isa ArgumentError,errors)
            @test owned.native.effect.params[1] == 4
        end
    finally
        close(owned)
    end
finally
    close(surface)
end
@test_throws ModelError set_effect_params!(surface,(0,0,0,0))

end
