"""
    VellumScene3D

Render bounded indexed scenes on CPU or an explicitly selected Vulkan queue.
Use depth and object IDs for picking and detach completed color for 2D graphics.
"""
module VellumScene3D

import Vellum.Scene3D as Scenes
using Vellum.Scene3D: Mesh, Camera, Material, Instance, Scene, SceneCPU, SceneVulkan,
                     SceneOverlay, pick, detached_image, shade_image, attach!, timings,
                     window_surface, vulkan_statistics, SceneEffect, @scene_effect, set_effect_params!, effect_red, effect_green, effect_blue, effect_rgb

export Mesh, Camera, Material, Instance, Scene, SceneCPU, SceneVulkan, SceneOverlay,
       pick, detached_image, shade_image, attach!, timings, window_surface, vulkan_statistics, SceneEffect, @scene_effect, set_effect_params!, effect_red, effect_green, effect_blue, effect_rgb

"""CPU and Vulkan operations shared by the public scene interfaces."""
module Engine
import Vellum.Scene3D as Scenes
include("engine.jl")
end

"""
    __init__()

Select the packaged engine for the stable Vellum scene dispatch methods.
Loading the package does not allocate any CPU or GPU surfaces.
"""
__init__() = Scenes.register_engine!(Engine)

end
