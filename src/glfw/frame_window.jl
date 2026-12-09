"""
    with_frame_window(callback, width, height, title; platform, target=:cpu, overlay=nothing)

Open a window with the default GLFW provider and pass the window and a
frame presenter to `callback`. The host closes its window and rendering
resources when the callback returns or throws. An optional `overlay(image)`
adjusts the pixels each blit offer uploads before they reach the window.
"""
function with_frame_window(callback,width,height,title;platform,target=:cpu,overlay=nothing)
    return with_frame_window(callback,nothing,width,height,title;platform,target,overlay)
end

"""
    with_frame_window(callback, provider::Union{Nothing,Provider}, width, height, title; platform, target=:cpu, overlay=nothing)

Present frames through the selected GLFW provider. The presenter accepts
`before_swap(image)` for optional pixel inspection and `overlay(image)` for
pre-upload pixel adjustment; the Vulkan queue target ignores `overlay` because
it presents device pixels directly. A pipelined Vulkan queue presenter shows
each frame one offer later; `present(nothing; settle=true)` displays a frame it
still holds when the UI goes idle. An invalid renderer raises `ArgumentError`.
"""
const QUEUE_PENDING_WINDOWS = IdDict{Any,Bool}()
@inline set_queue_pending!(window,pending::Bool) = (QUEUE_PENDING_WINDOWS[window] = pending; pending)
@inline clear_queue_pending!(window) = (delete!(QUEUE_PENDING_WINDOWS,window); nothing)
@inline queue_pending(window)::Bool = get(QUEUE_PENDING_WINDOWS,window,false)

function with_frame_window(callback,provider::Union{Nothing,Provider},width,height,title;platform,target=:cpu,overlay=nothing)
    target in (:cpu,:opengl,:vulkan,:vulkan_queue) || target isa Vellum.VulkanBackend.QueueBackend ||
        throw(ArgumentError("expected a native frame renderer"))
    return host_call(provider,:with_frame_window,callback,width,height,title;platform,target,overlay)
end