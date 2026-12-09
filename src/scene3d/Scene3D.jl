"""Bounded perspective scenes with opaque triangle rendering, depth and picking."""
module Scene3D

import ..Vellum
using ..Vellum: Backend, CanvasEdit, Capabilities, Frame, Image, ImageData, ModelError,
    FrozenBytes, ResourcePayload, ResourceRef, Submission, Surface, VulkanBackend,
    draw_image!, resource, resource!

export Mesh, Camera, Material, Instance, Scene, SceneCPU, pick, detached_image, shade_image, attach!, timings
export SceneVulkan, SceneOverlay, window_surface, vulkan_statistics
export SceneEffect, @scene_effect, set_effect_params!, effect_red, effect_green, effect_blue, effect_rgb

include("effect.jl")
include("model.jl")
include("cpu.jl")
include("vulkan.jl")
include("vulkan_queue.jl")

"""
    LegacyEngine

Use the shared scene renderer when `Vellum.Scene3D` is used without the
optional package. The compatibility path loads its methods on demand.
"""
module LegacyEngine
import ..Scene3D as Scenes
end

"""Protect selection and first-use loading of the scene renderer."""
const ENGINE_LOCK = ReentrantLock()

"""Selected renderer module, written and read under `ENGINE_LOCK`."""
const ENGINE = Ref{Union{Nothing,Module}}(nothing)

"""
    register_engine!(engine::Module)

Select the loaded optional engine for subsequent calls. Both routes use the
same scene, target and submission types so live objects keep their identity.
"""
function register_engine!(engine::Module)
    lock(ENGINE_LOCK) do
        ENGINE[] = engine
    end
    return nothing
end

"""
    scene_engine()

Return the selected renderer, loading the compatibility implementation only
when the first operation needs it.
"""
function scene_engine()
    return lock(ENGINE_LOCK) do
        if ENGINE[] === nothing
            source = joinpath(@__DIR__,"..","..","packages","VellumScene3D","src","engine.jl")
            Base.include(LegacyEngine,source)
            ENGINE[] = LegacyEngine
        end
        ENGINE[]::Module
    end
end

"""
    scene_call(entry::Symbol, args...; kwargs...)

Run the renderer operation in its current method world. Forward arguments,
return values and errors unchanged through the stable scene API.
"""
function scene_call(entry::Symbol,args...;kwargs...)
    engine = scene_engine()
    return Base.invokelatest(() -> getproperty(engine,entry)(args...;kwargs...))
end

end
