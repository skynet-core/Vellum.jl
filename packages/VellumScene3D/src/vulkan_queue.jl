"""
    window_surface(backend::SceneVulkan, size, window::VulkanBackend.X11Window; overlay=nothing)

Open a first-party scene target at the supplied physical size on a borrowed X11 drawable. The caller closes the surface before destroying the window.
"""
function window_surface(backend::SceneVulkan,size,window::VulkanBackend.X11Window;
                        overlay::Union{Nothing,SceneOverlay}=nothing,effect=nothing)
    isempty(backend.library) || throw(ArgumentError("the scene bridge accepts Wayland windows"))
    return open_surface(backend,size,overlay,window;effect)
end

"""
    window_surface(backend::SceneVulkan, size, window::Vellum.GLHost.Window; overlay=nothing)

Open the view on a borrowed GLFW window with `client_api=:none`. The host manages event dispatch and native window ownership.
"""
function window_surface(backend::SceneVulkan,size,window::Vellum.GLHost.Window;
                        overlay::Union{Nothing,SceneOverlay}=nothing,effect=nothing)
    return window_surface(backend,size,VulkanBackend.glfw_native_window(window);overlay,effect)
end

"""
    submit_scene!(backend::SceneVulkan, surface::QueueSceneSurface, scene::Scene)

Resolve the immutable scene and queue projection, clipping and rasterization on the owner thread. Return a ticket that owns an unpublished generation until its fence completes.
"""
function submit_scene!(backend::SceneVulkan,surface::QueueSceneSurface,scene::Scene)
    started = time_ns()
    surface.backend === backend || invalid("foreign Vulkan scene backend")
    require_owner(backend)
    camera,objects = resolve_scene(scene,backend.faces)
    token,generation,uploaded = VulkanBackend.queue_call(:submit_scene!,surface.native,camera,objects,scene.background)
    return QueueSceneTicket(surface,token,camera,generation,uploaded-started,time_ns()-uploaded,UInt64(0),nothing)
end

"""
    wait_scene(ticket::QueueSceneTicket; timeout=1)

Wait on the owner thread for up to `timeout` seconds. Publish all scene planes
on completion and keep the ticket pending if the fence times out.
"""
function wait_scene(ticket::QueueSceneTicket;timeout::Real=1)
    require_owner(ticket.surface.backend)
    timeout_ns = VulkanBackend.fence_timeout_ns(timeout)
    ticket.token.state === :complete && return ticket
    ticket.token.state === :pending || stale("Vulkan scene ticket is unavailable")
    started = time_ns()
    VulkanBackend.queue_call(:wait_scene!,ticket.surface.native,ticket.token;timeout_ns) || error("Vulkan scene fence timed out")
    ticket.complete_ns = time_ns()-started
    ticket.gpu_ns = vulkan_statistics(ticket.surface).gpu_ns
    return ticket
end

"""
    scene_completed(ticket::QueueSceneTicket)

Return whether this ticket's fence has published its scene. Read that state without polling the driver.
"""
scene_completed(ticket::QueueSceneTicket) = ticket.token.state === :complete

"""
    cancel_scene!(ticket::QueueSceneTicket)

Withdraw the candidate on the owner thread. Keep the previous completed generation available.
"""
function cancel_scene!(ticket::QueueSceneTicket)
    require_owner(ticket.surface.backend)
    return VulkanBackend.queue_call(:cancel_draw!,ticket.token)
end

"""
    detached_image(ticket::QueueSceneTicket)

Copy the current completed color plane into an immutable drawing resource. A pending, closed or superseded generation raises an error.
"""
function detached_image(ticket::QueueSceneTicket)
    require_owner(ticket.surface.backend)
    scene_completed(ticket) || stale("Vulkan scene ticket is unavailable")
    image = VulkanBackend.queue_call(:scene_capture,ticket.surface.native,ticket.generation)
    return ImageData(image)
end

"""
    shade_image(shader, ticket::QueueSceneTicket)

Copy depth and object IDs from the current publication and call `shader(world_position, object_id)` on the CPU for visible pixels. Return the shaded image.
"""
function shade_image(shader,ticket::QueueSceneTicket)
    require_owner(ticket.surface.backend)
    scene_completed(ticket) || stale("Vulkan scene ticket is unavailable")
    size,ids,depth = VulkanBackend.queue_call(:scene_shading_planes,ticket.surface.native,ticket.generation)
    return shade_planes(shader,ticket.camera,size,ids,depth)
end

"""
    pick(ticket::QueueSceneTicket, x::Integer, y::Integer)

Read the visible ID and camera-space depth in scene units at a zero-based physical pixel of the completed generation. Return `nothing` when the pixel has no visible object.
"""
function pick(ticket::QueueSceneTicket,x::Integer,y::Integer)
    require_owner(ticket.surface.backend)
    scene_completed(ticket) || stale("Vulkan scene ticket is unavailable")
    return VulkanBackend.queue_call(:scene_pick,ticket.surface.native,ticket.generation,x,y)
end

"""
    read_scene(surface::QueueSceneSurface)

Copy the latest published color plane from an idle scene surface on the owner thread.
"""
function read_scene(surface::QueueSceneSurface)
    require_owner(surface.backend)
    return VulkanBackend.queue_call(:scene_capture,surface.native,nothing)
end

"""
    vulkan_statistics(surface::QueueSceneSurface)

Return mesh and overlay transfer bytes, explicit readback bytes, completed render counts and Vulkan durations in nanoseconds.
"""
vulkan_statistics(surface::QueueSceneSurface) = VulkanBackend.queue_call(:scene_queue_statistics,surface.native)

"""
    timings(ticket::QueueSceneTicket)

Return CPU preparation, host submission, wait and GPU times in nanoseconds. Unavailable GPU time is `nothing`.
"""
timings(ticket::QueueSceneTicket) = (;ticket.prepare_ns,ticket.submit_ns,ticket.complete_ns,ticket.gpu_ns)

"""
    close_scene!(surface::QueueSceneSurface)

Drain on the owner thread before releasing scene buffers and the borrowed window lease.
"""
function close_scene!(surface::QueueSceneSurface)
    require_owner(surface.backend)
    return VulkanBackend.queue_call(:close_scene_target!,surface.native)
end

"""
    present_scene!(surface::QueueSceneSurface, extent::Tuple{Integer,Integer}; buffer_scale=nothing)

Present the completed color plane at the window's physical framebuffer extent. On Linux, an explicit Wayland buffer scale must divide both axes.
"""
function present_scene!(surface::QueueSceneSurface,extent::Tuple{Integer,Integer};buffer_scale=nothing)
    require_owner(surface.backend)
    all(0 .<= extent .<= VulkanBackend.MAX_WINDOW_EXTENT) || throw(ArgumentError("scene framebuffer extent outside profile"))
    scale = VulkanBackend.window_buffer_scale(buffer_scale,extent)
    return VulkanBackend.queue_call(:scene_present!,surface.native,Int.(extent),scale)
end

"""
    scene_window_statistics(surface::QueueSceneSurface)

Report completed offers, swapchain activity and device transfer time for the borrowed window.
"""
scene_window_statistics(surface::QueueSceneSurface) = VulkanBackend.queue_call(:scene_window_stats,surface.native)

"""Set effect parameters on the owner thread without replacing the compiled pipeline."""
function set_scene_effect_params!(surface::QueueSceneSurface,params)
    require_owner(surface.backend)
    values = Scenes.effect_params(params)
    extension = Base.get_extension(Vellum,:VellumVulkanExt)
    if extension !== nothing && parentmodule(typeof(surface.native)) === extension
        # This native object was created by the already-loaded extension. New
        # targets still take the ordinary provider-discovery path.
        return Base.invokelatest() do
            getproperty(extension,:set_scene_effect_params!)(surface.native,values)
        end
    end
    return VulkanBackend.queue_call(:set_scene_effect_params!,surface.native,values)
end
