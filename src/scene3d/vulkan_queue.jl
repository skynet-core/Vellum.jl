"""Float64 camera words shared by both scene packet writers."""
function scene_camera(camera::Camera,size)
    w,h = size
    return (camera.eye...,0.0,camera.right...,0.0,camera.up...,0.0,camera.forward...,0.0,
            camera.half_height*w/h,camera.half_height,camera.near,camera.far)
end

"""The owned Vulkan scene target and its owner-thread backend."""
struct QueueSceneSurface{T} <: Surface
    backend::SceneVulkan
    native::T
end

"""The native fence and publication generation for one first-party scene submission."""
mutable struct QueueSceneTicket{S,T} <: Submission
    surface::S
    token::T
    camera::Camera
    generation::UInt64
    prepare_ns::UInt64
    submit_ns::UInt64
    complete_ns::UInt64
    gpu_ns::Union{Nothing,Float64}
end

"""Attach a first-party Vulkan scene to a live X11 drawable owned by the host."""
window_surface(backend::SceneVulkan,size,window::VulkanBackend.X11Window;
                        overlay::Union{Nothing,SceneOverlay}=nothing,effect::Union{Nothing,SceneEffect}=nothing) =
    scene_call(:window_surface, backend, size, window; overlay,effect)

"""Borrow a GLFW window with `client_api=:none` for first-party scene presentation."""
window_surface(backend::SceneVulkan,size,window::Vellum.GLHost.Window;
                        overlay::Union{Nothing,SceneOverlay}=nothing,effect::Union{Nothing,SceneEffect}=nothing) =
    scene_call(:window_surface, backend, size, window; overlay,effect)

"""Resolve immutable objects and queue projection, clipping and rasterization on Vulkan."""
Vellum.submit!(backend::SceneVulkan,surface::QueueSceneSurface,scene::Scene) =
    scene_call(:submit_scene!, backend, surface, scene)

"""
    Base.wait(ticket::QueueSceneTicket; timeout=1)

Wait up to `timeout` seconds and publish the scene's color, reciprocal depth
and IDs together. A timeout leaves the ticket pending for a retry or cancellation.
"""
Base.wait(ticket::QueueSceneTicket;kwargs...) =
    scene_call(:wait_scene, ticket; kwargs...)

"""Report whether the owner published this scene ticket."""
Vellum.completed(ticket::QueueSceneTicket) =
    scene_call(:scene_completed, ticket)

"""Withdraw a scene candidate and keep the previous publication available."""
Vellum.cancel!(ticket::QueueSceneTicket) =
    scene_call(:cancel_scene!, ticket)

"""Copy the current completed color plane into an immutable drawing resource."""
detached_image(ticket::QueueSceneTicket) =
    scene_call(:detached_image, ticket)

"""
    shade_image(shader, ticket::QueueSceneTicket) -> Image

Copy the current first-party Vulkan scene's depth and object IDs, then run
`shader(world_position, object_id)` on the CPU. The ticket must be complete
and current, and the target must be idle on its owner thread.
"""
shade_image(shader,ticket::QueueSceneTicket) =
    scene_call(:shade_image, shader, ticket)

"""Read the visible ID and camera-space depth at a zero-based physical pixel."""
pick(ticket::QueueSceneTicket,x::Integer,y::Integer) =
    scene_call(:pick, ticket, x, y)

"""Read the latest published color plane from an idle first-party scene surface."""
Vellum.readback(surface::QueueSceneSurface) =
    scene_call(:read_scene, surface)

"""Report mesh and overlay bytes, explicit read copies and Vulkan timing counters. `pick_read_bytes` includes bulk depth and ID copies for shading."""
vulkan_statistics(surface::QueueSceneSurface) =
    scene_call(:vulkan_statistics, surface)

"""Return CPU preparation, host submission, wait and GPU time in nanoseconds."""
timings(ticket::QueueSceneTicket) =
    scene_call(:timings, ticket)

"""Drain the first-party queue before releasing the scene buffers and borrowed window lease."""
Base.close(surface::QueueSceneSurface) =
    scene_call(:close_scene!, surface)

"""Present the completed color plane through the owned queue's swapchain."""
VulkanBackend.present!(surface::QueueSceneSurface,extent::Tuple{Integer,Integer};buffer_scale=nothing) =
    scene_call(:present_scene!, surface, extent; buffer_scale)

"""Report first-party swapchain activity and device transfer time."""
VulkanBackend.window_statistics(surface::QueueSceneSurface) =
    scene_call(:scene_window_statistics, surface)

"""
    set_effect_params!(surface::QueueSceneSurface, params) -> Nothing

Copy four UInt32-compatible integers for the next draw on this idle effect-enabled surface.
Call on the Vulkan owner thread. Updates retain the compiled pipeline. Invalid values and unavailable surfaces raise an error.
"""
set_effect_params!(surface::QueueSceneSurface,params) = scene_call(:set_scene_effect_params!,surface,params)
