"""Exercise the public scene and Vulkan adapters at their driver boundary."""
module SceneQueueTests

using Test, Vellum
import VellumScene3D as Scenes
import Vellum.VulkanBackend as Vulkan

"""
    SceneQueueFixture

Driver callbacks for a synthetic scene surface. Only this type uses the
scripted operations, so other tests keep the normal Vulkan dispatch.
"""
struct SceneQueueFixture{T}
    calls::T
end

"""Invoke the selected operation for this fixture surface only."""
function Vulkan.queue_call(entry,fixture::SceneQueueFixture,args...;kwargs...)
    getproperty(fixture.calls,entry)(args...;kwargs...)
end

"""
    SceneFixtureFence

Track the generation reserved by a submission and its publication state.
"""
mutable struct SceneFixtureFence
    generation::UInt64
    state::Symbol
end

"""Withdraw exactly the pending fixture submission."""
function Vulkan.queue_call(entry,token::SceneFixtureFence)
    @test entry === :cancel_draw! && token.state === :pending
    token.state = :cancelled
    return nothing
end

"""
    run(scene)

Check owner-side submission, timeout, publication, detachment, shading,
picking and window arguments through the default public scene interfaces.
Ensure an older frame survives cancellation and stale generations reject
readback after a newer publication.
"""
function run(scene)
    backend = Scenes.SceneVulkan()
    yield_fence = Ref(false)
    pending = Ref{Union{Nothing,SceneFixtureFence}}(nothing)
    published = Ref(UInt64(0))
    sequence = Ref(UInt64(0))
    events = Tuple[]
    colors = Image(2,2)
    fill!(colors,rgbx(33,17,9,255))
    function submit_scene!(camera,objects,background)
        @test length(objects) == 1 && objects[1][1] == 7
        @test camera isa Scenes.Camera && background == scene.background
        @test pending[] === nothing || pending[].state !== :pending
        sequence[] += 1
        token = SceneFixtureFence(sequence[],:pending)
        pending[] = token
        return token,token.generation,time_ns()
    end
    function wait_scene!(token;timeout_ns)
        @test pending[] === token && token.state === :pending
        push!(events,(:wait,timeout_ns))
        yield_fence[] || return false
        token.state = :complete
        published[] = token.generation
        pending[] = nothing
        return true
    end
    function require_generation(generation)
        pending[] !== nothing && pending[].state === :pending && error("fixture scene still pending")
        generation === nothing || generation == published[] || error("fixture scene superseded")
    end
    function scene_capture(generation)
        require_generation(generation)
        push!(events,(:capture,generation))
        return copy(colors)
    end
    function scene_shading_planes(generation)
        require_generation(generation)
        return (2,2),UInt32[7,0,0,0],Float64[0.5,0,0,0]
    end
    function scene_pick(generation,x,y)
        require_generation(generation)
        return (x,y)==(0,0) ? (;id=UInt32(7),depth=2.0) : nothing
    end
    function scene_present!(extent,scale)
        @test published[] > 0
        push!(events,(:present,extent,scale))
        return iszero(first(extent)) ? :suspended : :accepted
    end
    function close_scene_target!()
        @test pending[] === nothing || pending[].state !== :pending
        push!(events,(:close,))
        return nothing
    end
    counters = (;gpu_ns=438.0,mesh_upload_bytes=512)
    native = SceneQueueFixture((;submit_scene!,wait_scene!,scene_capture,scene_shading_planes,
        scene_pick,scene_present!,close_scene_target!,scene_queue_statistics=Returns(counters),
        scene_window_stats=Returns((;accepted=1))))
    surface = Scenes.Engine.QueueSceneSurface(backend,native)
    try
        @test_throws ModelError submit!(Scenes.SceneVulkan(device=:amd),surface,scene)
        first = submit!(backend,surface,scene)
        @test !completed(first)
        @test_throws ModelError Scenes.detached_image(first)
        @test_throws ModelError Scenes.pick(first,0,0)
        @test_throws ModelError Scenes.shade_image((point,id)->rgbx(0,0,0,255),first)
        @test_throws ArgumentError wait(first;timeout=-1)
        @test_throws "Vulkan scene fence timed out" wait(first;timeout=0.25)
        @test last(events) == (:wait,UInt64(250_000_000)) && !completed(first)
        yield_fence[] = true
        @test wait(first) === first && completed(first)
        @test wait(first) === first
        @test Scenes.vulkan_statistics(surface) === counters
        @test Scenes.timings(first).gpu_ns == counters.gpu_ns
        @test Scenes.detached_image(first).pixels.bytes == ImageData(colors).pixels.bytes
        @test readback(surface).data == colors.data && last(events) == (:capture,nothing)
        @test Scenes.pick(first,0,0) == (id=UInt32(7),depth=2.0)
        @test Scenes.pick(first,1,1) === nothing
        shaded = Scenes.shade_image(first) do point,id
            @test point[3] ≈ 2 && id == 7
            rgbx(50,70,90,255)
        end
        @test shaded[1,1] == rgbx(50,70,90,255) && shaded[1,2].a == 0
        @test Vulkan.present!(surface,(0,24)) === :suspended
        @test Vulkan.present!(surface,(32,24)) === :accepted
        @test last(events) == (:present,(32,24),nothing)
        @test_throws ArgumentError Vulkan.present!(surface,(-1,24))
        @test Vulkan.window_statistics(surface).accepted == 1

        abandoned = submit!(backend,surface,scene)
        @test_throws "fixture scene still pending" readback(surface)
        cancel!(abandoned)
        @test_throws ModelError wait(abandoned)
        @test !completed(abandoned) && completed(first)
        @test readback(surface).data == colors.data
        current = wait(submit!(backend,surface,scene))
        @test_throws "fixture scene superseded" Scenes.detached_image(first)
        @test completed(current) && Scenes.pick(current,0,0).id == 7
    finally
        close(surface)
    end
    @test last(events) == (:close,)
end

end
