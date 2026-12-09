"""
    leased_windows

Window handles claimed by this provider until its Vulkan surface is released.
"""
const leased_windows = Set{Backend.QueueWindow}()
"""
    window_lock

Serialize claims from toolkit threads sharing a native window.
"""
const window_lock = ReentrantLock()

"""
    WindowState

Presentation resources owned by a queue target. The native display and window remain borrowed.
"""
Base.@kwdef mutable struct WindowState
    host::Backend.QueueWindow
    surface::VkSurfaceKHR = C_NULL
    physical::VkPhysicalDevice = C_NULL
    chain::VkSwapchainKHR = C_NULL
    images::Vector{VkImage} = VkImage[]
    format::VkFormat = VK_FORMAT_UNDEFINED
    extent::NTuple{2,Int} = (0,0)
    source::VkImage = C_NULL
    memory::VkDeviceMemory = C_NULL
    fence::VkFence = C_NULL
    queries::VkQueryPool = C_NULL
    last_device_ns::Union{Nothing,Float64} = nothing
    recreate::Bool = true
    failed::Bool = false
    offered_frame::Int = 0
    last_scale::Union{Nothing,Int} = nothing
    revision::UInt64 = 0
    accepted::Int = 0
    swapchains::Int = 0
    transfer_bytes::Int = 0
    queue_present_ns::UInt64 = 0
    present_mode::VkPresentModeKHR = VK_PRESENT_MODE_FIFO_KHR
    acquire_semaphores::Vector{VkSemaphore} = VkSemaphore[]
    present_semaphores::Vector{VkSemaphore} = VkSemaphore[]
    blit_fences::Vector{VkFence} = VkFence[]
    blit_pools::Vector{VkCommandPool} = VkCommandPool[]
    blit_commands::Vector{VkCommandBuffer} = VkCommandBuffer[]
    blit_busy::Vector{Bool} = Bool[]
    blit_slot::Int = 1
    blit_query_slot::Vector{Int} = Int[0,0]
end

"""
    lease_window(window)

Claim exclusive use of a borrowed native window until the owning target closes.
"""
function lease_window(window)
    state = WindowState(host=window)
    lock(window_lock) do
        window in leased_windows && throw(ArgumentError("window already has a Vulkan queue surface"))
        push!(leased_windows,window)
    end
    return state
end

"""
    native_surface(instance,w::Backend.X11Window,create=vkCreateXlibSurfaceKHR)

Create an instance-owned Vulkan surface from an Xlib connection and window ID.
"""
function native_surface(instance,w::Backend.X11Window,create=vkCreateXlibSurfaceKHR)
    info = VkXlibSurfaceCreateInfoKHR(VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR,C_NULL,0,w.display,w.xid)
    return create_handle(VkSurfaceKHR,create,instance,Ref(info))
end

@static if isdefined(VulkanCore.LibVulkan,:VkWaylandSurfaceCreateInfoKHR)
    @doc """
        WaylandSurfaceInfo

    VulkanCore's native Wayland surface creation structure. The caller owns
    the display and surface pointers while Vulkan references them.
    """ const WaylandSurfaceInfo = VulkanCore.LibVulkan.VkWaylandSurfaceCreateInfoKHR
else
    @doc """
        WaylandSurfaceInfo

    C layout of `VkWaylandSurfaceCreateInfoKHR` for bindings that omit the
    type. `stype` identifies the Wayland structure and `next` is its optional
    extension chain. `flags` is reserved. `display` and `surface` are borrowed
    from the caller's Wayland connection.
    """ struct WaylandSurfaceInfo
        stype::VkStructureType
        next::Ptr{Cvoid}
        flags::VkFlags
        display::Ptr{Cvoid}
        surface::Ptr{Cvoid}
    end
end

"""
    native_surface(instance,w::Backend.WaylandWindow,resolve=vkGetInstanceProcAddr)

Create an instance-owned Vulkan surface from a Wayland connection and configured wl_surface.
"""
function native_surface(instance,w::Backend.WaylandWindow,resolve=vkGetInstanceProcAddr)
    create = resolve(instance,"vkCreateWaylandSurfaceKHR")
    create != C_NULL || throw(ArgumentError("the Vulkan instance has no Wayland surface command"))
    info = WaylandSurfaceInfo(VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR,C_NULL,0,w.display,w.surface)
    surface = Ref{VkSurfaceKHR}(C_NULL)
    result = ccall(create,VkResult,
        (VkInstance,Ref{WaylandSurfaceInfo},Ptr{VkAllocationCallbacks},Ref{VkSurfaceKHR}),
        instance,Ref(info),C_NULL,surface)
    checked(result,:vkCreateWaylandSurfaceKHR)
    return surface[]
end

"""
    Win32SurfaceInfo

C layout of `VkWin32SurfaceCreateInfoKHR`. `instance` and `handle` borrow the
host's application instance and window. The flags are reserved.
"""
struct Win32SurfaceInfo
    stype::VkStructureType
    next::Ptr{Cvoid}
    flags::VkFlags
    instance::Ptr{Cvoid}
    handle::Ptr{Cvoid}
end

"""
    native_surface(instance, w::Backend.Win32Window, resolve=vkGetInstanceProcAddr)

Resolve the enabled Win32 command and create an instance-owned Vulkan surface
for the host window. Propagate Vulkan errors before publishing a handle.
"""
function native_surface(instance,w::Backend.Win32Window,resolve=vkGetInstanceProcAddr)
    create = resolve(instance,"vkCreateWin32SurfaceKHR")
    create != C_NULL || throw(ArgumentError("the Vulkan instance has no Win32 surface command"))
    info = Win32SurfaceInfo(VK_STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR,C_NULL,0,w.instance,w.handle)
    surface = Ref{VkSurfaceKHR}(C_NULL)
    # Only 32-bit x86 Windows uses VKAPI_CALL (__stdcall); 64-bit targets use C ABI and AArch64 LLVM aborts on x86_stdcallcc.
    result = @static if Sys.iswindows() && Sys.ARCH === :i686
        ccall(create,stdcall,VkResult,
            (VkInstance,Ref{Win32SurfaceInfo},Ptr{VkAllocationCallbacks},Ref{VkSurfaceKHR}),
            instance,Ref(info),C_NULL,surface)
    else
        ccall(create,VkResult,
            (VkInstance,Ref{Win32SurfaceInfo},Ptr{VkAllocationCallbacks},Ref{VkSurfaceKHR}),
            instance,Ref(info),C_NULL,surface)
    end
    checked(result,:vkCreateWin32SurfaceKHR)
    return surface[]
end

"""
    surface_extension(::Backend.X11Window)

Instance extension that enables Vulkan presentation on a borrowed X11 window.
"""
surface_extension(::Backend.X11Window) = "VK_KHR_xlib_surface"
"""
    surface_extension(::Backend.WaylandWindow)

Instance extension that enables Vulkan presentation on a borrowed Wayland window.
"""
surface_extension(::Backend.WaylandWindow) = "VK_KHR_wayland_surface"
"""
    surface_extension(::Backend.Win32Window)

Instance extension that enables Vulkan presentation on a borrowed Win32 window.
"""
surface_extension(::Backend.Win32Window) = "VK_KHR_win32_surface"

"""
    wsi_list(::Type{T},query,args...) where T

Read a Vulkan enumeration whose size may change between the count and fill calls.
"""
function wsi_list(::Type{T},query,args...) where T
    count = Ref{UInt32}(0)
    while true
        checked(query(args...,count,C_NULL),nameof(query))
        count[] > 0 || throw(ArgumentError("empty Vulkan enumeration from $(nameof(query))"))
        items = Vector{T}(undef,count[])
        result = query(args...,count,items)
        result == VK_INCOMPLETE && continue
        checked(result,nameof(query))
        return resize!(items,count[])
    end
end

"""
    SWAPCHAIN_DRIVER

Vulkan entry points used to negotiate, allocate and release a swapchain.
"""
const SWAPCHAIN_DRIVER = (;capabilities=vkGetPhysicalDeviceSurfaceCapabilitiesKHR,
    formats=vkGetPhysicalDeviceSurfaceFormatsKHR,format_properties=vkGetPhysicalDeviceFormatProperties,
    wait_idle=vkQueueWaitIdle,create_chain=vkCreateSwapchainKHR,chain_images=vkGetSwapchainImagesKHR,
    create_image=vkCreateImage,image_requirements=vkGetImageMemoryRequirements,allocate=vkAllocateMemory,
    bind_image=vkBindImageMemory,create_fence=vkCreateFence,create_queries=vkCreateQueryPool,
    create_semaphore=vkCreateSemaphore,destroy_semaphore=vkDestroySemaphore,
    create_pool=vkCreateCommandPool,allocate_commands=vkAllocateCommandBuffers,destroy_pool=vkDestroyCommandPool,
    destroy_chain=vkDestroySwapchainKHR,destroy_image=vkDestroyImage,free_memory=vkFreeMemory,
    destroy_queries=vkDestroyQueryPool,destroy_fence=vkDestroyFence,
    present_modes=vkGetPhysicalDeviceSurfacePresentModesKHR)

"""
    window_formats(w,driver=SWAPCHAIN_DRIVER)

Find a swapchain color format and corresponding RGBA blit source that preserve authored sRGB bytes.
"""
function window_formats(w,driver=SWAPCHAIN_DRIVER)
    supported = wsi_list(VkSurfaceFormatKHR,driver.formats,w.physical,w.surface)
    for output in (VK_FORMAT_B8G8R8A8_UNORM,VK_FORMAT_R8G8B8A8_UNORM,VK_FORMAT_B8G8R8A8_SRGB,VK_FORMAT_R8G8B8A8_SRGB)
        i = findfirst(f -> f.colorSpace == VK_COLOR_SPACE_SRGB_NONLINEAR_KHR &&
                           f.format in (output,VK_FORMAT_UNDEFINED),supported)
        isnothing(i) && continue
        source = output in (VK_FORMAT_R8G8B8A8_SRGB,VK_FORMAT_B8G8R8A8_SRGB) ? VK_FORMAT_R8G8B8A8_SRGB : VK_FORMAT_R8G8B8A8_UNORM
        props = Ref{VkFormatProperties}()
        driver.format_properties(w.physical,output,props)
        iszero(props[].optimalTilingFeatures & VK_FORMAT_FEATURE_BLIT_DST_BIT) && continue
        driver.format_properties(w.physical,source,props)
        iszero(props[].optimalTilingFeatures & VK_FORMAT_FEATURE_BLIT_SRC_BIT) && continue
        return (;output,source,space=supported[i].colorSpace)
    end
    throw(ArgumentError("window has no supported 8-bit sRGB blit formats"))
end

"""
    free_chain!(device,w,driver=SWAPCHAIN_DRIVER)

Release acquired image handles, swapchain and intermediate transfer image after queue work retires.
"""
function _destroy_handles!(device, handles, destroy)
    if destroy !== nothing
        for h in handles
            h != C_NULL && destroy(device,h,C_NULL)
        end
    end
    empty!(handles)
    return nothing
end

has_wsi_semaphores(w::WindowState) =
    !isempty(w.acquire_semaphores) && !isempty(w.present_semaphores) &&
    length(w.blit_fences) == 2 && length(w.blit_pools) == 2 && length(w.blit_commands) == 2

function wait_blit_fences!(t, wait_fences=WINDOW_BLIT_DRIVER.wait_fences)
    w = t.window
    w === nothing && return nothing
    for i in eachindex(w.blit_busy)
        if w.blit_busy[i]
            wait_fence_checked(t.device,w.blit_fences[i],wait_fences)
            w.blit_busy[i] = false
        end
    end
    return nothing
end

function free_chain!(device,w,driver=SWAPCHAIN_DRIVER)
    w.chain != C_NULL && driver.destroy_chain(device,w.chain,C_NULL)
    w.source != C_NULL && driver.destroy_image(device,w.source,C_NULL)
    w.memory != C_NULL && driver.free_memory(device,w.memory,C_NULL)
    w.chain,w.source,w.memory = C_NULL,C_NULL,C_NULL
    _destroy_handles!(device,w.present_semaphores,hasproperty(driver,:destroy_semaphore) ? driver.destroy_semaphore : nothing)
    fill!(w.blit_busy,false)
    fill!(w.blit_query_slot,0)
    empty!(w.images)
    w.extent = (0,0)
    w.offered_frame = 0
    w.recreate = true
end

"""
    free_window_device!(t,driver=SWAPCHAIN_DRIVER)

Release a window's device objects during partial initialization or final teardown.
"""
function free_window_device!(t,driver=SWAPCHAIN_DRIVER)
    w = t.window
    free_chain!(t.device,w,driver)
    _destroy_handles!(t.device,w.acquire_semaphores,hasproperty(driver,:destroy_semaphore) ? driver.destroy_semaphore : nothing)
    _destroy_handles!(t.device,w.blit_fences,hasproperty(driver,:destroy_fence) ? driver.destroy_fence : nothing)
    _destroy_handles!(t.device,w.blit_pools,hasproperty(driver,:destroy_pool) ? driver.destroy_pool : nothing)
    empty!(w.blit_commands)
    empty!(w.blit_busy)
    w.blit_slot = 1
    w.queries != C_NULL && hasproperty(driver,:destroy_queries) && driver.destroy_queries(t.device,w.queries,C_NULL)
    w.queries = C_NULL
    w.fence != C_NULL && hasproperty(driver,:destroy_fence) && driver.destroy_fence(t.device,w.fence,C_NULL)
    w.fence = C_NULL
end

"""
    window_present_mode(w, driver=SWAPCHAIN_DRIVER)

Choose `VK_PRESENT_MODE_MAILBOX_KHR` when the surface advertises it so interactive
updates replace any queued image without multi-frame FIFO lag; fall back to
`VK_PRESENT_MODE_FIFO_KHR`.
"""
function window_present_mode(w,driver=SWAPCHAIN_DRIVER)
    hasproperty(driver,:present_modes) || return VK_PRESENT_MODE_FIFO_KHR
    modes = wsi_list(VkPresentModeKHR,driver.present_modes,w.physical,w.surface)
    return VK_PRESENT_MODE_MAILBOX_KHR in modes ? VK_PRESENT_MODE_MAILBOX_KHR : VK_PRESENT_MODE_FIFO_KHR
end

"""
    make_chain!(t,extent,driver=SWAPCHAIN_DRIVER)

Create the swapchain (`MAILBOX` when available, otherwise `FIFO`) and a
format-matched, device-local image for scaling and channel conversion.
"""
function make_chain!(t,extent,driver=SWAPCHAIN_DRIVER)
    w = t.window
    caps = Ref{VkSurfaceCapabilitiesKHR}()
    checked(driver.capabilities(w.physical,w.surface,caps),:vkGetPhysicalDeviceSurfaceCapabilitiesKHR)
    c = caps[]
    current = (Int(c.currentExtent.width),Int(c.currentExtent.height))
    c.currentExtent.width != typemax(UInt32) && current != extent && return :resize
    c.minImageExtent.width <= extent[1] <= c.maxImageExtent.width &&
        c.minImageExtent.height <= extent[2] <= c.maxImageExtent.height || return :resize
    usage = VK_IMAGE_USAGE_TRANSFER_DST_BIT
    iszero(c.supportedUsageFlags & usage) && throw(ArgumentError("window does not support Vulkan transfer destinations"))
    formats = window_formats(w,driver)
    present_mode = window_present_mode(w,driver)
    # Prefer opaque presentation when fitting a frame against the black window background.
    modes = (VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR,VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR,
             VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR)
    alpha = findfirst(mode -> !iszero(c.supportedCompositeAlpha & mode),modes)
    isnothing(alpha) && throw(ArgumentError("window lacks a compatible composite alpha mode"))
    checked(driver.wait_idle(t.queue),:vkQueueWaitIdle)
    free_chain!(t.device,w,driver)
    count = c.maxImageCount == 0 ? c.minImageCount+1 : min(c.minImageCount+1,c.maxImageCount)
    info = VkSwapchainCreateInfoKHR(VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,C_NULL,0,w.surface,count,formats.output,
        formats.space,VkExtent2D(extent...),1,usage,VK_SHARING_MODE_EXCLUSIVE,0,C_NULL,c.currentTransform,
        modes[alpha],present_mode,1,C_NULL)
    try
        chain = Ref{VkSwapchainKHR}(C_NULL)
        result = driver.create_chain(t.device,Ref(info),C_NULL,chain)
        result == VK_ERROR_OUT_OF_DATE_KHR && return :resize
        checked(result,:vkCreateSwapchainKHR)
        w.chain = chain[]
        w.images = wsi_list(VkImage,driver.chain_images,t.device,w.chain)
        image = VkImageCreateInfo(VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,C_NULL,0,VK_IMAGE_TYPE_2D,formats.source,
            VkExtent3D(t.size...,1),1,1,VK_SAMPLE_COUNT_1_BIT,VK_IMAGE_TILING_OPTIMAL,
            VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT,VK_SHARING_MODE_EXCLUSIVE,
            0,C_NULL,VK_IMAGE_LAYOUT_UNDEFINED)
        w.source = create_handle(VkImage,driver.create_image,t.device,Ref(image))
        req = Ref{VkMemoryRequirements}()
        driver.image_requirements(t.device,w.source,req)
        w.memory = allocate_memory(t,req[],UInt32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT),driver.allocate)
        checked(driver.bind_image(t.device,w.source,w.memory,0),:vkBindImageMemory)
        if w.fence == C_NULL
            fence = VkFenceCreateInfo(VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,C_NULL,0)
            w.fence = create_handle(VkFence,driver.create_fence,t.device,Ref(fence))
        end
        has_sem = hasproperty(driver,:create_semaphore)
        if has_sem
            sem_info = VkSemaphoreCreateInfo(VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO,C_NULL,0)
            for _ in 1:length(w.images)
                push!(w.present_semaphores,create_handle(VkSemaphore,driver.create_semaphore,t.device,Ref(sem_info)))
            end
            while length(w.acquire_semaphores) < 2
                push!(w.acquire_semaphores,create_handle(VkSemaphore,driver.create_semaphore,t.device,Ref(sem_info)))
            end
            while length(w.blit_fences) < 2
                f = VkFenceCreateInfo(VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,C_NULL,0)
                push!(w.blit_fences,create_handle(VkFence,driver.create_fence,t.device,Ref(f)))
                push!(w.blit_busy,false)
            end
            if hasproperty(driver,:create_pool) && hasproperty(driver,:allocate_commands)
                while length(w.blit_pools) < 2
                    pinfo = VkCommandPoolCreateInfo(VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,C_NULL,0,t.family)
                    bp = create_handle(VkCommandPool,driver.create_pool,t.device,Ref(pinfo))
                    push!(w.blit_pools,bp)
                    cmd = Ref{VkCommandBuffer}()
                    alloc = VkCommandBufferAllocateInfo(VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,C_NULL,bp,VK_COMMAND_BUFFER_LEVEL_PRIMARY,1)
                    checked(driver.allocate_commands(t.device,Ref(alloc),cmd),:vkAllocateCommandBuffers)
                    push!(w.blit_commands,cmd[])
                end
            end
        end
        if t.valid_bits > 0 && w.queries == C_NULL
            qcount = has_sem ? 4 : 2
            queries = VkQueryPoolCreateInfo(VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,C_NULL,0,VK_QUERY_TYPE_TIMESTAMP,qcount,0)
            w.queries = create_handle(VkQueryPool,driver.create_queries,t.device,Ref(queries))
        end
        w.extent,w.format,w.present_mode,w.recreate = extent,formats.output,present_mode,false
        w.swapchains += 1
        return :ready
    catch
        free_chain!(t.device,w,driver)
        if !has_wsi_semaphores(w) && hasproperty(driver,:destroy_semaphore)
            _destroy_handles!(t.device,w.acquire_semaphores,driver.destroy_semaphore)
            _destroy_handles!(t.device,w.blit_fences,driver.destroy_fence)
            _destroy_handles!(t.device,w.blit_pools,hasproperty(driver,:destroy_pool) ? driver.destroy_pool : nothing)
            empty!(w.blit_commands)
            empty!(w.blit_busy)
        end
        rethrow()
    end
end

"""
    color_range

Color aspect, base mip and array layer affected by presentation commands.
"""
const color_range = VkImageSubresourceRange(VK_IMAGE_ASPECT_COLOR_BIT,0,1,0,1)
"""
    color_layer

Single color image layer shared by the copy and the fitted blit.
"""
const color_layer = VkImageSubresourceLayers(VK_IMAGE_ASPECT_COLOR_BIT,0,0,1)

"""
    WINDOW_BLIT_DRIVER

Vulkan calls for recording the window transfer, waiting for completion and
offering the completed image to the swapchain.
"""
const WINDOW_BLIT_DRIVER = (;reset_pool=vkResetCommandPool,begin_command=vkBeginCommandBuffer,
    reset_queries=vkCmdResetQueryPool,timestamp=vkCmdWriteTimestamp,barrier=vkCmdPipelineBarrier,
    copy_image=vkCmdCopyBufferToImage,clear_image=vkCmdClearColorImage,blit_image=vkCmdBlitImage,
    end_command=vkEndCommandBuffer,reset_fences=vkResetFences,submit=vkQueueSubmit,
    wait_fences=vkWaitForFences,present=vkQueuePresentKHR,query_results=vkGetQueryPoolResults)

"""
    image_barrier(command,image,old,new,src_stage,src_access,dst_stage,dst_access,driver=WINDOW_BLIT_DRIVER)

Transition the complete color image and order earlier writes against its next access.
"""
function image_barrier(command,image,old,new,src_stage,src_access,dst_stage,dst_access,driver=WINDOW_BLIT_DRIVER)
    barrier = VkImageMemoryBarrier(VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,C_NULL,src_access,dst_access,old,new,
        VK_QUEUE_FAMILY_IGNORED,VK_QUEUE_FAMILY_IGNORED,image,color_range)
    driver.barrier(command,src_stage,dst_stage,0,0,C_NULL,0,C_NULL,1,Ref(barrier))
end

"""
    record_blit!(t,destination,driver=WINDOW_BLIT_DRIVER)

Record a device-side copy and fitted color-converting blit into one acquired swapchain image.
"""
function record_blit!(t,destination,driver=WINDOW_BLIT_DRIVER;
                      pool=t.pool,cmd=t.command,query_first=0)
    w = t.window
    transfer = VK_PIPELINE_STAGE_TRANSFER_BIT
    write,read = VK_ACCESS_TRANSFER_WRITE_BIT,VK_ACCESS_TRANSFER_READ_BIT
    dst,src = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL
    frame = Backend.fitted_rect(t.size,w.extent)
    checked(driver.reset_pool(t.device,pool,0),:vkResetCommandPool)
    info = VkCommandBufferBeginInfo(VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO,C_NULL,VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT,C_NULL)
    checked(driver.begin_command(cmd,Ref(info)),:vkBeginCommandBuffer)
    if w.queries != C_NULL
        driver.reset_queries(cmd,w.queries,query_first,2)
        driver.timestamp(cmd,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,w.queries,query_first)
    end
    memory_barrier(cmd,VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_ACCESS_SHADER_WRITE_BIT,transfer,read,driver)
    for image in (w.source,destination)
        image_barrier(cmd,image,VK_IMAGE_LAYOUT_UNDEFINED,dst,VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,0,transfer,write,driver)
    end
    origin = VkOffset3D(0,0,0)
    region = VkBufferImageCopy(0,0,0,color_layer,origin,VkExtent3D(t.size...,1))
    driver.copy_image(cmd,t.output[t.published].handle,w.source,dst,1,Ref(region))
    image_barrier(cmd,w.source,dst,src,transfer,write,transfer,read,driver)
    if (frame.width,frame.height) != w.extent
        black = VkClearColorValue(reinterpret(NTuple{16,UInt8},(0f0,0f0,0f0,1f0)))
        driver.clear_image(cmd,destination,dst,Ref(black),1,Ref(color_range))
        image_barrier(cmd,destination,dst,dst,transfer,write,transfer,write,driver)
    end
    target = (VkOffset3D(frame.x,frame.y,0),VkOffset3D(frame.x+frame.width,frame.y+frame.height,1))
    blit = VkImageBlit(color_layer,(origin,VkOffset3D(t.size...,1)),color_layer,target)
    driver.blit_image(cmd,w.source,src,destination,dst,1,Ref(blit),VK_FILTER_NEAREST)
    image_barrier(cmd,destination,dst,VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,transfer,write,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,0,driver)
    w.queries != C_NULL && driver.timestamp(cmd,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,w.queries,query_first+1)
    checked(driver.end_command(cmd),:vkEndCommandBuffer)
    return 4*frame.width*frame.height
end

"""
    finish_blit!(t,driver=WINDOW_BLIT_DRIVER; cmd=t.command, fence=t.window.fence, wait_semaphore=C_NULL, signal_semaphore=C_NULL, wait_cpu=true)

Submit the recorded transfer and wait on its completion fence when `wait_cpu` is true.
"""
function finish_blit!(t,driver=WINDOW_BLIT_DRIVER;
                      cmd=t.command,fence=t.window.fence,
                      wait_semaphore::VkSemaphore=C_NULL,
                      signal_semaphore::VkSemaphore=C_NULL,
                      wait_cpu::Bool=true)
    fence_ref = Ref(fence)
    checked(driver.reset_fences(t.device,1,fence_ref),:vkResetFences)
    command = Ref(cmd)
    wait_sem = Ref(wait_semaphore)
    sig_sem = Ref(signal_semaphore)
    wait_stage = Ref(UInt32(VK_PIPELINE_STAGE_TRANSFER_BIT))
    has_wait = wait_semaphore != C_NULL
    has_sig = signal_semaphore != C_NULL
    GC.@preserve command wait_sem sig_sem wait_stage begin
        info = VkSubmitInfo(VK_STRUCTURE_TYPE_SUBMIT_INFO,C_NULL,
            has_wait ? UInt32(1) : UInt32(0), has_wait ? Ptr{Ptr{Nothing}}(refptr(wait_sem)) : Ptr{Ptr{Nothing}}(C_NULL),
            has_wait ? refptr(wait_stage) : Ptr{UInt32}(C_NULL),
            UInt32(1),refptr(command),
            has_sig ? UInt32(1) : UInt32(0), has_sig ? Ptr{Ptr{Nothing}}(refptr(sig_sem)) : Ptr{Ptr{Nothing}}(C_NULL))
        checked(driver.submit(t.queue,1,Ref(info),fence_ref[]),:vkQueueSubmit)
    end
    wait_cpu && wait_fence_checked(t.device,fence_ref[],driver.wait_fences)
    return nothing
end

"""
    offer_image!(t,index,driver=WINDOW_BLIT_DRIVER; wait_semaphore=C_NULL)

Offer the acquired image after its transfer completes. Queue acceptance precedes compositor display.
"""
function offer_image!(t,index,driver=WINDOW_BLIT_DRIVER; wait_semaphore::VkSemaphore=C_NULL)
    chain = Ref(t.window.chain)
    wait_sem = Ref(wait_semaphore)
    has_wait = wait_semaphore != C_NULL
    GC.@preserve chain index wait_sem begin
        info = VkPresentInfoKHR(VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,C_NULL,
            has_wait ? UInt32(1) : UInt32(0), has_wait ? Ptr{Ptr{Nothing}}(refptr(wait_sem)) : Ptr{Ptr{Nothing}}(C_NULL),
            UInt32(1),refptr(chain),refptr(index),C_NULL)
        start = time_ns()
        result = driver.present(t.queue,Ref(info))
        t.window.queue_present_ns = time_ns()-start
        return result
    end
end

"""
    WINDOW_TRANSFER

Queue and host operations needed for one presentation of a completed frame.
Timestamp queries resolve after the submission code loads. Resolve the Linux
Wayland helpers only when the host requests a buffer scale.
"""
const WINDOW_TRANSFER = (;make_chain=make_chain!,reset_fences=vkResetFences,wait_fences=vkWaitForFences,
    record=record_blit!,finish=finish_blit!,ticks=(t,pool)->query_ticks(t,pool),offer=offer_image!,
    wl_version=surface->Vellum.WaylandSHM.wl_version(surface),
    wl_request=(surface,opcode,scale)->Vellum.WaylandSHM.wl_request(surface,opcode,scale))

"""
    present_window!(t,extent,scale; acquire_image=vkAcquireNextImageKHR, transfer=WINDOW_TRANSFER, acquire_timeout_ns=0)

Acquire, fit the published buffer on the GPU and handle FIFO swapchain lifecycle outcomes.
The default acquires without blocking. A positive `acquire_timeout_ns` lets the driver
wake the caller the moment the compositor releases an image, instead of the host polling
for one; an expired wait still returns `:busy`.
"""
function _harvest_blit_slot!(t,w,slot,wait_fences,blit_driver=WINDOW_BLIT_DRIVER)
    if w.blit_busy[slot]
        wait_fence_checked(t.device,w.blit_fences[slot],wait_fences)
        w.blit_busy[slot] = false
        if w.queries != C_NULL && w.blit_query_slot[slot] > 0
            qdriver = hasproperty(blit_driver,:query_results) ? blit_driver : QUEUE_SUBMISSION_DRIVER
            qoff = 2*(w.blit_query_slot[slot]-1)
            data = read_timestamp_queries(t,w.queries,2,qdriver;first=qoff)
            w.last_device_ns = elapsed_ns(t,(data[1],data[2]))
            w.blit_query_slot[slot] = 0
        end
    end
    return nothing
end

function present_window!(t,extent,scale; acquire_image=vkAcquireNextImageKHR,transfer=WINDOW_TRANSFER,
                         blit_driver=WINDOW_BLIT_DRIVER,acquire_timeout_ns=0)
    check_open(t)
    w = t.window
    isnothing(w) && throw(ArgumentError("Vulkan queue surface has no borrowed window"))
    w.failed && throw(ArgumentError("Vulkan presentation failed; close and reopen the surface"))
    if !isnothing(scale)
        w.host isa Backend.WaylandWindow || throw(ArgumentError("buffer_scale applies only to Wayland windows"))
        transfer.wl_version(w.host.surface) >= 3 || throw(ArgumentError("Wayland buffer scaling requires wl_surface version 3"))
    end
    if 0 in extent
        w.recreate = true
        return :suspended
    end
    (t.recording || t.pending !== nothing || t.published == 0) && return :busy
    acquired = false
    try
        if w.recreate || w.extent != extent
            status = transfer.make_chain(t,extent)
            status === :ready || return status
        elseif w.offered_frame == t.frames && (isnothing(scale) || scale == w.last_scale)
            return :unchanged
        end
        retire!(t,transfer.wait_fences)
        index = Ref{UInt32}()
        if has_wsi_semaphores(w)
            slot = w.blit_slot
            _harvest_blit_slot!(t,w,slot,transfer.wait_fences,blit_driver)
            acquire_sem = w.acquire_semaphores[slot]
            result = acquire_image(t.device,w.chain,UInt64(acquire_timeout_ns),acquire_sem,C_NULL,index)
            result in (VK_TIMEOUT,VK_NOT_READY) && return :busy
            if result == VK_ERROR_OUT_OF_DATE_KHR
                w.recreate = true
                return :resize
            end
            result == VK_SUBOPTIMAL_KHR || checked(result,:vkAcquireNextImageKHR)
            acquired = true
            w.recreate = result == VK_SUBOPTIMAL_KHR
            img_idx = Int(index[])+1
            render_sem = w.present_semaphores[img_idx]
            bytes = record_blit!(t,w.images[img_idx],blit_driver;
                pool=w.blit_pools[slot],cmd=w.blit_commands[slot],query_first=2*(slot-1))
            finish_blit!(t,blit_driver;cmd=w.blit_commands[slot],fence=w.blit_fences[slot],
                wait_semaphore=acquire_sem,signal_semaphore=render_sem,wait_cpu=false)
            w.blit_busy[slot] = true
            w.blit_query_slot[slot] = w.queries == C_NULL ? 0 : slot
            # wl_surface.set_buffer_scale becomes current with the WSI buffer commit.
            isnothing(scale) || transfer.wl_request(w.host.surface,8,Cint(scale))
            result = offer_image!(t,index,blit_driver;wait_semaphore=render_sem)
            w.blit_slot = slot == 1 ? 2 : 1
        else
            checked(transfer.reset_fences(t.device,1,Ref(w.fence)),:vkResetFences)
            result = acquire_image(t.device,w.chain,UInt64(acquire_timeout_ns),C_NULL,w.fence,index)
            result in (VK_TIMEOUT,VK_NOT_READY) && return :busy
            if result == VK_ERROR_OUT_OF_DATE_KHR
                w.recreate = true
                return :resize
            end
            result == VK_SUBOPTIMAL_KHR || checked(result,:vkAcquireNextImageKHR)
            acquired = true
            w.recreate = result == VK_SUBOPTIMAL_KHR
            wait_fence_checked(t.device,w.fence,transfer.wait_fences)
            bytes = transfer.record(t,w.images[Int(index[])+1])
            transfer.finish(t)
            ticks = transfer.ticks(t,w.queries)
            w.last_device_ns = elapsed_ns(t,ticks)
            # wl_surface.set_buffer_scale becomes current with the WSI buffer commit.
            isnothing(scale) || transfer.wl_request(w.host.surface,8,Cint(scale))
            result = transfer.offer(t,index)
        end
        if result == VK_ERROR_OUT_OF_DATE_KHR
            w.recreate = true
            return :resize
        end
        result == VK_SUBOPTIMAL_KHR || checked(result,:vkQueuePresentKHR)
        w.recreate |= result == VK_SUBOPTIMAL_KHR
        w.last_scale = scale
        w.offered_frame,w.revision = t.frames,t.revision
        w.accepted += 1
        w.transfer_bytes += bytes
        return :accepted
    catch err
        quarantine_device!(t, err)
        # After acquisition an error may leave an image owned by the application.
        w.failed = acquired || err isa VulkanLoss
        rethrow()
    end
end

"""
    window_stats(t)

Read window counters without accessing the presentation queue or the compositor.
"""
function window_stats(t)
    check_open(t)
    w = t.window
    isnothing(w) && throw(ArgumentError("Vulkan queue surface has no borrowed window"))
    if w.last_device_ns === nothing && !w.failed && w.queries != C_NULL && !isempty(w.blit_fences)
        last_slot = 3 - w.blit_slot
        _harvest_blit_slot!(t,w,last_slot,WINDOW_BLIT_DRIVER.wait_fences,WINDOW_BLIT_DRIVER)
    end
    return (;w.accepted,w.revision,w.swapchains,width=w.extent[1],height=w.extent[2],images=length(w.images),
        format=UInt32(w.format),w.transfer_bytes,w.queue_present_ns,gpu_ns=w.last_device_ns,present_mode=UInt32(w.present_mode))
end
