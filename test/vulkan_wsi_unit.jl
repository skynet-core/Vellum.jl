"""
    wsi_target(; host, valid_bits)

Create a published queue target with synthetic handles. No real Vulkan objects are owned.
"""
function wsi_target(; host=Backend.X11Window(Ptr{Cvoid}(UInt(0x1234)),1), valid_bits=8)
    w = Ext.WindowState(;host,surface=VkSurfaceKHR(UInt(0x81)),physical=VkPhysicalDevice(UInt(0x82)))
    return Ext.Target(size=(8,4),window=w,device=VkDevice(UInt(0x83)),queue=VkQueue(UInt(0x84)),
        published=1,frames=1,revision=6,valid_bits=valid_bits,period_ns=2,
        memory_types=[UInt32(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT),UInt32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)])
end

"""
    win32_surface_command(instance::VkInstance, data::Ptr{Ext.Win32SurfaceInfo},
                          allocator::Ptr{VkAllocationCallbacks}, result::Ptr{VkSurfaceKHR}) -> VkResult

Check the borrowed Win32 handles as a native Vulkan command would receive them.
Publish a synthetic surface only if the ABI fields match.
"""
function win32_surface_command(instance::VkInstance,data::Ptr{Ext.Win32SurfaceInfo},
                               allocator::Ptr{VkAllocationCallbacks},result::Ptr{VkSurfaceKHR})::VkResult
    info = unsafe_load(data)
    instance == VkInstance(UInt(0x10)) && allocator == C_NULL &&
        info.stype == VK_STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR && info.next == C_NULL &&
        iszero(info.flags) && UInt(info.instance) == 0x20 && UInt(info.handle) == 0x30 ||
        return VK_ERROR_INITIALIZATION_FAILED
    unsafe_store!(result,VkSurfaceKHR(UInt(0x40)))
    return VK_SUCCESS
end

"""
    check_win32_surface()

Verify Win32 admission and surface command dispatch without a live display.
"""
function check_win32_surface()
    window = Backend.Win32Window(Ptr{Cvoid}(UInt(0x20)),Ptr{Cvoid}(UInt(0x30)))
    @test_throws ArgumentError Backend.Win32Window(C_NULL,window.handle)
    @test_throws ArgumentError Backend.Win32Window(window.instance,C_NULL)
    @test_throws ArgumentError Backend.Win32Window(C_NULL)
    instance = VkInstance(UInt(0x10))
    @test_throws "no Win32 surface command" Ext.native_surface(instance,window,Returns(C_NULL))
    callback = @cfunction(win32_surface_command,VkResult,
        (VkInstance,Ptr{Ext.Win32SurfaceInfo},Ptr{VkAllocationCallbacks},Ptr{VkSurfaceKHR}))
    function resolve(_,name)
        @test name == "vkCreateWin32SurfaceKHR"
        return callback
    end
    @test Ext.native_surface(instance,window,resolve) == VkSurfaceKHR(UInt(0x40))
    @test_throws "vkCreateWin32SurfaceKHR failed" Ext.native_surface(C_NULL,window,resolve)
    if !Sys.iswindows()
        frame = snapshot(Canvas(size=(4,4)))
        @test_throws "a live Win32 window is required" Backend.window_surface(frame,Backend.QueueBackend(),window)
    end
end

"""
    wayland_surface_command(instance::VkInstance, data::Ptr{Ext.WaylandSurfaceInfo},
                            allocator::Ptr{VkAllocationCallbacks}, result::Ptr{VkSurfaceKHR}) -> VkResult

Check the five Wayland surface fields in ABI order, including the borrowed
display and surface. Write a handle only after validating the arguments.
"""
function wayland_surface_command(instance::VkInstance,data::Ptr{Ext.WaylandSurfaceInfo},
                                 allocator::Ptr{VkAllocationCallbacks},result::Ptr{VkSurfaceKHR})::VkResult
    info = unsafe_load(data)
    expected = (VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR,C_NULL,0,
                Ptr{Cvoid}(UInt(0x21)),Ptr{Cvoid}(UInt(0x31)))
    actual = ntuple(i -> getfield(info,i),5)
    instance == VkInstance(UInt(0x11)) && allocator == C_NULL && actual == expected ||
        return VK_ERROR_INITIALIZATION_FAILED
    unsafe_store!(result,VkSurfaceKHR(UInt(0x41)))
    return VK_SUCCESS
end

"""
    check_unix_surface_commands()

Verify instance routing, borrowed X11 and Wayland handles, and rejection of a
missing command or failed surface creation without a display.
"""
function check_unix_surface_commands()
    wayland = Backend.WaylandWindow(Ptr{Cvoid}(UInt(0x21)),Ptr{Cvoid}(UInt(0x31)))
    instance = VkInstance(UInt(0x11))
    callback = @cfunction(wayland_surface_command,VkResult,
        (VkInstance,Ptr{Ext.WaylandSurfaceInfo},Ptr{VkAllocationCallbacks},Ptr{VkSurfaceKHR}))
    resolve = function (_,name)
        @test name == "vkCreateWaylandSurfaceKHR"
        callback
    end
    @test Ext.surface_extension(wayland) == "VK_KHR_wayland_surface"
    @test Ext.native_surface(instance,wayland,resolve) == VkSurfaceKHR(UInt(0x41))
    @test_throws "no Wayland surface command" Ext.native_surface(instance,wayland,Returns(C_NULL))
    @test_throws "vkCreateWaylandSurfaceKHR failed" Ext.native_surface(C_NULL,wayland,resolve)

    if isdefined(VulkanCore.LibVulkan,:VkXlibSurfaceCreateInfoKHR)
        x11 = Backend.X11Window(Ptr{Cvoid}(UInt(0x22)),Culong(0x32))
        create_xlib = function (owner,data,allocator,result)
            info = data[]
            @test owner == instance && allocator == C_NULL
            @test info.sType == VK_STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR
            @test info.pNext == C_NULL && iszero(info.flags)
            @test info.dpy == x11.display && info.window == x11.xid
            result[] = VkSurfaceKHR(UInt(0x42))
            VK_SUCCESS
        end
        @test Ext.surface_extension(x11) == "VK_KHR_xlib_surface"
        @test Ext.native_surface(instance,x11,create_xlib) == VkSurfaceKHR(UInt(0x42))
        @test_throws Ext.VulkanLoss Ext.native_surface(instance,x11,Returns(VK_ERROR_SURFACE_LOST_KHR))
    end
end

"""
    check_window_command_recording()

Inspect the production command encoder and native queue argument assembly.
Validate timestamp placement, letterbox clears, ownership transitions and
early termination at failed command or fence operations.
"""
function check_window_command_recording()
    t = wsi_target()
    w = t.window
    t.pool = VkCommandPool(UInt(0x91))
    t.command = VkCommandBuffer(UInt(0x92))
    published = VkBuffer(UInt(0x93))
    t.output = (Ext.EMPTY_BUFFER,Ext.Buffer(published,C_NULL,Ptr{UInt8}(C_NULL),128,128))
    t.published = 2
    w.source = VkImage(UInt(0x94))
    w.chain = VkSwapchainKHR(UInt(0x95))
    w.fence = VkFence(UInt(0x96))
    destination = VkImage(UInt(0x97))
    events = Symbol[]
    barriers = Tuple[]
    timestamps = Tuple[]
    boxes = Tuple[]
    failure = Ref(:none)
    step = function (operation)
        push!(events,operation)
        return failure[] === operation ? VK_ERROR_DEVICE_LOST : VK_SUCCESS
    end
    driver = (;
        reset_pool=(device,pool,flags)->begin
            @test (device,pool,flags) == (t.device,t.pool,0)
            step(:reset_pool)
        end,
        begin_command=(command,info)->begin
            @test command == t.command && info[].pInheritanceInfo == C_NULL
            @test info[].sType == VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO
            @test info[].flags == VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT
            step(:begin_command)
        end,
        reset_queries=(command,pool,first,count)->begin
            @test (command,pool,first,count) == (t.command,w.queries,0,2)
            push!(events,:reset_queries)
        end,
        timestamp=(command,stage,pool,index)->begin
            @test command == t.command && pool == w.queries
            push!(timestamps,(stage,index))
            push!(events,:timestamp)
        end,
        barrier=(command,src,dst,flags,memory_count,memory_barriers,buffer_count,buffer_barriers,image_count,image_barriers)->begin
            @test command == t.command && flags == buffer_count == 0 && buffer_barriers == C_NULL
            if memory_count == 1
                @test image_count == 0 && image_barriers == C_NULL
                @test (src,dst) == (VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,VK_PIPELINE_STAGE_TRANSFER_BIT)
                @test memory_barriers[].srcAccessMask == VK_ACCESS_SHADER_WRITE_BIT
                @test memory_barriers[].dstAccessMask == VK_ACCESS_TRANSFER_READ_BIT
                push!(events,:memory)
            else
                @test memory_count == 0 && memory_barriers == C_NULL && image_count == 1
                b = image_barriers[]
                @test b.pNext == C_NULL && b.srcQueueFamilyIndex == b.dstQueueFamilyIndex == VK_QUEUE_FAMILY_IGNORED
                @test b.subresourceRange == Ext.color_range
                push!(barriers,(b.image,b.oldLayout,b.newLayout,src,dst,b.srcAccessMask,b.dstAccessMask))
                push!(events,:image)
            end
        end,
        copy_image=(command,buffer,image,layout,count,region)->begin
            @test (command,buffer,image,layout,count) == (t.command,published,w.source,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1)
            @test region[].bufferOffset == region[].bufferRowLength == region[].bufferImageHeight == 0
            @test region[].imageOffset == VkOffset3D(0,0,0)
            @test region[].imageExtent == VkExtent3D(t.size...,1)
            @test region[].imageSubresource == Ext.color_layer
            push!(events,:copy)
        end,
        clear_image=(command,image,layout,color,count,range)->begin
            @test (command,image,layout,count) == (t.command,destination,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1)
            @test range[] == Ext.color_range
            @test reinterpret(NTuple{4,Float32},getfield(color[],:data)) == (0f0,0f0,0f0,1f0)
            push!(events,:clear)
        end,
        blit_image=(command,source,src,dest,dst,count,box,filter)->begin
            @test (command,source,src,dest,dst,count,filter) ==
                (t.command,w.source,VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,destination,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,1,VK_FILTER_NEAREST)
            @test box[].srcSubresource == box[].dstSubresource == Ext.color_layer
            @test box[].srcOffsets == (VkOffset3D(0,0,0),VkOffset3D(t.size...,1))
            push!(boxes,box[].dstOffsets)
            push!(events,:blit)
        end,
        end_command=(command)->begin
            @test command == t.command
            step(:end_command)
        end,
        reset_fences=(device,count,fence)->begin
            @test (device,count,fence[]) == (t.device,1,w.fence)
            step(:reset_fences)
        end,
        submit=(queue,count,info,fence)->begin
            @test (queue,count,fence) == (t.queue,1,w.fence)
            @test info[].sType == VK_STRUCTURE_TYPE_SUBMIT_INFO && info[].pNext == C_NULL
            @test info[].waitSemaphoreCount == info[].signalSemaphoreCount == 0
            @test info[].commandBufferCount == 1 && unsafe_load(info[].pCommandBuffers) == t.command
            step(:submit)
        end,
        wait_fences=(device,count,fence,all,timeout)->begin
            @test (device,count,fence[],all,timeout) == (t.device,1,w.fence,1,Ext.DEFAULT_WAIT_TIMEOUT_NS)
            step(:wait_fences)
        end,
        present=(queue,info)->begin
            @test queue == t.queue && info[].sType == VK_STRUCTURE_TYPE_PRESENT_INFO_KHR
            @test info[].pNext == C_NULL && info[].waitSemaphoreCount == 0
            @test info[].swapchainCount == 1 && info[].pResults == C_NULL
            @test unsafe_load(info[].pSwapchains) == w.chain && unsafe_load(info[].pImageIndices) == 1
            step(:present)
        end)
    transfer,read,write = VK_PIPELINE_STAGE_TRANSFER_BIT,VK_ACCESS_TRANSFER_READ_BIT,VK_ACCESS_TRANSFER_WRITE_BIT
    beginning,ending = VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT
    undefined,dst,src,present = VK_IMAGE_LAYOUT_UNDEFINED,VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,VK_IMAGE_LAYOUT_PRESENT_SRC_KHR
    original = [(w.source,undefined,dst,beginning,transfer,0,write),
                (destination,undefined,dst,beginning,transfer,0,write),
                (w.source,dst,src,transfer,transfer,write,read)]
    final = (destination,dst,present,transfer,ending,write,0)

    w.extent = (32,20)
    w.queries = VkQueryPool(UInt(0x98))
    @test Ext.record_blit!(t,destination,driver) == 4*32*16
    @test events == [:reset_pool,:begin_command,:reset_queries,:timestamp,:memory,
                     :image,:image,:copy,:image,:clear,:image,:blit,:image,:timestamp,:end_command]
    @test timestamps == [(beginning,0),(ending,1)]
    @test barriers == [original...,(destination,dst,dst,transfer,transfer,write,write),final]
    @test only(boxes) == (VkOffset3D(0,2,0),VkOffset3D(32,18,1))

    foreach(empty!,(events,barriers,timestamps,boxes))
    w.extent,w.queries = (16,8),C_NULL
    @test Ext.record_blit!(t,destination,driver) == 4*16*8
    @test events == [:reset_pool,:begin_command,:memory,:image,:image,:copy,:image,:blit,:image,:end_command]
    @test barriers == [original...,final] && isempty(timestamps)
    @test only(boxes) == (VkOffset3D(0,0,0),VkOffset3D(16,8,1))

    for operation in (:reset_pool,:begin_command,:end_command)
        failure[] = operation
        empty!(events)
        @test_throws Ext.VulkanLoss Ext.record_blit!(t,destination,driver)
        @test last(events) === operation
    end
    for operation in (:reset_fences,:submit,:wait_fences)
        failure[] = operation
        empty!(events)
        @test_throws Ext.VulkanLoss Ext.finish_blit!(t,driver)
        @test last(events) === operation
    end
    failure[] = :none
    empty!(events)
    Ext.finish_blit!(t,driver)
    @test Ext.offer_image!(t,Ref(UInt32(1)),driver) == VK_SUCCESS
    @test events == [:reset_fences,:submit,:wait_fences,:present]
    @test w.queue_present_ns > 0
    failure[] = :present
    @test Ext.offer_image!(t,Ref(UInt32(1)),driver) == VK_ERROR_DEVICE_LOST
end

"""
    wsi_capabilities(; extent, max_images, usage, alpha)

Describe a window that allows either host-selected or compositor-fixed physical dimensions.
"""
function wsi_capabilities(;extent=VkExtent2D(typemax(UInt32),typemax(UInt32)),max_images=0,
                          usage=VK_IMAGE_USAGE_TRANSFER_DST_BIT,alpha=VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR)
    transform = VK_SURFACE_TRANSFORM_IDENTITY_BIT_KHR
    return VkSurfaceCapabilitiesKHR(2,max_images,extent,VkExtent2D(4,4),VkExtent2D(256,256),
                                    1,transform,transform,alpha,usage)
end

"""
    swapchain_fixture(t)

Track each acquired handle and provide typed selection, allocation and cleanup responses.
"""
function swapchain_fixture(t)
    events = Symbol[]
    live = Dict{Symbol,Ptr{Cvoid}}()
    failure = Ref(:none)
    capabilities = Ref(wsi_capabilities())
    color_space = VK_COLOR_SPACE_SRGB_NONLINEAR_KHR
    supported = [VkSurfaceFormatKHR(VK_FORMAT_B8G8R8A8_UNORM,color_space),
                 VkSurfaceFormatKHR(VK_FORMAT_R8G8B8A8_SRGB,color_space)]
    feature_bits = Dict(VK_FORMAT_R8G8B8A8_SRGB=>UInt32(VK_FORMAT_FEATURE_BLIT_DST_BIT|VK_FORMAT_FEATURE_BLIT_SRC_BIT))
    format_reads = Ref(0)
    caps(physical,surface,out) = begin
        @test (physical,surface) == (t.window.physical,t.window.surface)
        push!(events,:capabilities)
        out[] = capabilities[]
        VK_SUCCESS
    end
    function formats(_,_,count,out)
        count[] = length(supported)
        out == C_NULL && return VK_SUCCESS
        format_reads[] += 1
        format_reads[] == 1 && return VK_INCOMPLETE
        copyto!(out,supported)
        return VK_SUCCESS
    end
    function features(_,format,out)
        out[] = VkFormatProperties(0,get(feature_bits,format,0),0)
    end
    function wait_idle(queue)
        @test queue == t.queue
        push!(events,:idle)
        return failure[] === :idle ? VK_ERROR_DEVICE_LOST : VK_SUCCESS
    end
    function create(kind,handle,verify=Returns(nothing))
        return function(device,info,allocator,out)
            @test device == t.device && allocator == C_NULL
            push!(events,kind)
            failure[] === kind && return VK_ERROR_OUT_OF_DEVICE_MEMORY
            kind === :chain && failure[] === :out_of_date && return VK_ERROR_OUT_OF_DATE_KHR
            verify(info[])
            @test !haskey(live,kind)
            live[kind] = handle
            out[] = handle
            return VK_SUCCESS
        end
    end
    function destroy(kind,operation)
        return function(device,handle,allocator)
            @test device == t.device && allocator == C_NULL
            @test pop!(live,kind) == handle
            push!(events,operation)
        end
    end
    function chain_info(info)
        @test info.surface == t.window.surface
        @test info.presentMode == VK_PRESENT_MODE_FIFO_KHR && info.imageColorSpace == color_space
        @test info.imageUsage == VK_IMAGE_USAGE_TRANSFER_DST_BIT && info.oldSwapchain == C_NULL
        @test info.compositeAlpha == capabilities[].supportedCompositeAlpha
        limit = capabilities[].maxImageCount
        @test info.minImageCount == (iszero(limit) ? 3 : min(3,limit))
    end
    function image_info(info)
        @test (info.extent.width,info.extent.height,info.extent.depth) == (t.size...,1)
        @test info.usage == VK_IMAGE_USAGE_TRANSFER_SRC_BIT|VK_IMAGE_USAGE_TRANSFER_DST_BIT
    end
    images = VkImage.(UInt[0x85,0x86,0x87])
    function chain_images(device,chain,count,out)
        @test device == t.device && chain == live[:chain]
        failure[] === :images && return VK_ERROR_OUT_OF_DEVICE_MEMORY
        limit = capabilities[].maxImageCount
        available = iszero(limit) ? length(images) : Int(limit)
        if out == C_NULL
            count[] = available+1
        else
            count[] = available
            copyto!(out,1,images,1,available)
        end
        return VK_SUCCESS
    end
    function image_requirements(device,image,out)
        @test device == t.device && image == live[:source]
        out[] = VkMemoryRequirements(512,64,0b11)
    end
    function bind_image(device,image,memory,offset)
        @test device == t.device && image == live[:source] && memory == live[:memory] && offset == 0
        push!(events,:bind)
        return failure[] === :bind ? VK_ERROR_OUT_OF_DEVICE_MEMORY : VK_SUCCESS
    end
    driver = (;capabilities=caps,formats,format_properties=features,wait_idle,
        create_chain=create(:chain,VkSwapchainKHR(UInt(0x88)),chain_info),chain_images,
        create_image=create(:source,VkImage(UInt(0x89)),image_info),image_requirements,bind_image,
        allocate=create(:memory,VkDeviceMemory(UInt(0x8a)),info->(@test (info.allocationSize,info.memoryTypeIndex)==(512,1))),
        create_fence=create(:fence,VkFence(UInt(0x8b)),info->(@test iszero(info.flags))),
        create_queries=create(:queries,VkQueryPool(UInt(0x8c)),info->(@test info.queryCount==2)),
        destroy_chain=destroy(:chain,:destroy_chain),destroy_image=destroy(:source,:destroy_source),
        free_memory=destroy(:memory,:free_memory),destroy_queries=destroy(:queries,:destroy_queries),
        destroy_fence=destroy(:fence,:destroy_fence))
    return (;driver,events,live,failure,capabilities,supported,feature_bits,format_reads,images)
end

"""
    check_swapchain_lifecycle()

Verify format preferences, capability negotiation, acquisition order and rollback at each allocation.
"""
function check_swapchain_lifecycle()
    t = wsi_target()
    w = t.window
    (;driver,events,live,failure,capabilities,supported,feature_bits,format_reads,images) = swapchain_fixture(t)
    extent = (32,20)
    srgb = VK_FORMAT_R8G8B8A8_SRGB
    space = only(unique(f.colorSpace for f in supported))
    @test Ext.window_formats(w,driver) == (;output=srgb,source=srgb,space)
    @test format_reads[] == 2
    feature_bits[VK_FORMAT_B8G8R8A8_UNORM] = UInt32(VK_FORMAT_FEATURE_BLIT_DST_BIT)
    @test Ext.window_formats(w,driver).output == srgb
    feature_bits[VK_FORMAT_R8G8B8A8_UNORM] = UInt32(VK_FORMAT_FEATURE_BLIT_SRC_BIT)
    @test Ext.window_formats(w,driver) == (;output=VK_FORMAT_B8G8R8A8_UNORM,source=VK_FORMAT_R8G8B8A8_UNORM,space)
    empty!(supported)
    @test_throws "empty Vulkan enumeration" Ext.window_formats(w,driver)
    push!(supported,VkSurfaceFormatKHR(VK_FORMAT_UNDEFINED,VK_COLOR_SPACE_DISPLAY_P3_NONLINEAR_EXT))
    @test_throws "no supported 8-bit sRGB blit formats" Ext.window_formats(w,driver)
    push!(supported,VkSurfaceFormatKHR(VK_FORMAT_UNDEFINED,space))
    @test Ext.window_formats(w,driver).output == VK_FORMAT_B8G8R8A8_UNORM

    capabilities[] = wsi_capabilities(extent=VkExtent2D(20,20))
    @test Ext.make_chain!(t,extent,driver) === :resize
    capabilities[] = wsi_capabilities()
    @test Ext.make_chain!(t,(3,20),driver) === :resize
    capabilities[] = wsi_capabilities(usage=VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT)
    @test_throws "transfer destinations" Ext.make_chain!(t,extent,driver)
    capabilities[] = wsi_capabilities(alpha=VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR)
    @test_throws "composite alpha" Ext.make_chain!(t,extent,driver)
    @test events == fill(:capabilities,4) && isempty(live)
    capabilities[] = wsi_capabilities(max_images=2,alpha=VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR)
    failure[] = :out_of_date
    @test Ext.make_chain!(t,extent,driver) === :resize
    @test w.recreate && w.swapchains == 0 && isempty(live)

    for (step,cleanup) in ((:chain,()),(:images,(:destroy_chain,)),(:source,(:destroy_chain,)),
                           (:memory,(:destroy_chain,:destroy_source)),(:bind,(:destroy_chain,:destroy_source,:free_memory)),
                           (:fence,(:destroy_chain,:destroy_source,:free_memory)),
                           (:queries,(:destroy_chain,:destroy_source,:free_memory)))
        failure[] = step
        empty!(events)
        @test_throws "VK_ERROR_OUT_OF_DEVICE_MEMORY" Ext.make_chain!(t,extent,driver)
        @test Tuple(events[findall(x->x in (:destroy_chain,:destroy_source,:free_memory),events)]) == cleanup
        @test w.chain == w.source == w.memory == C_NULL && isempty(w.images)
        @test w.extent == (0,0) && w.recreate && w.swapchains == 0 && w.queries == C_NULL
        @test Set(keys(live)) == (step === :queries ? Set((:fence,)) : Set{Symbol}())
    end
    failure[] = :none
    empty!(events)
    @test Ext.make_chain!(t,extent,driver) === :ready
    @test w.images == images[1:2] && w.extent == extent && w.swapchains == 1 && !w.recreate
    @test :fence ∉ events && :queries ∈ events
    fence,queries = w.fence,w.queries
    failure[] = :idle
    @test_throws Ext.VulkanLoss Ext.make_chain!(t,(40,24),driver)
    @test w.extent == extent && w.images == images[1:2] && w.swapchains == 1 && length(live) == 5
    failure[] = :none
    capabilities[] = wsi_capabilities()
    empty!(events)
    @test Ext.make_chain!(t,(40,24),driver) === :ready
    @test events[1:6] == [:capabilities,:idle,:destroy_chain,:destroy_source,:free_memory,:chain]
    @test (w.fence,w.queries) == (fence,queries) && w.swapchains == 2 && w.images == images
    empty!(events)
    Ext.free_window_device!(t,driver)
    Ext.free_window_device!(t,driver)
    @test events == [:destroy_chain,:destroy_source,:free_memory,:destroy_queries,:destroy_fence]
    @test isempty(live) && w.fence == w.queries == C_NULL

    # Verify MAILBOX preference when advertised and FIFO fallback otherwise, including VK_INCOMPLETE.
    for (advertised,expected) in (([VK_PRESENT_MODE_FIFO_KHR,VK_PRESENT_MODE_IMMEDIATE_KHR],VK_PRESENT_MODE_FIFO_KHR),
                                  ([VK_PRESENT_MODE_FIFO_KHR,VK_PRESENT_MODE_MAILBOX_KHR],VK_PRESENT_MODE_MAILBOX_KHR))
        mode_reads = Ref(0)
        mode_seen = Ref(VK_PRESENT_MODE_MAX_ENUM_KHR)
        function present_modes(_,_,count,out)
            count[] = length(advertised)
            out == C_NULL && return VK_SUCCESS
            mode_reads[] += 1
            mode_reads[] == 1 && return VK_INCOMPLETE
            copyto!(out,advertised)
            return VK_SUCCESS
        end
        function create_mode_chain(device,info,allocator,out)
            mode_seen[] = info[].presentMode
            live[:chain] = VkSwapchainKHR(UInt(0x88))
            out[] = live[:chain]
            return VK_SUCCESS
        end
        mode_driver = merge(driver,(;present_modes,create_chain=create_mode_chain))
        @test Ext.make_chain!(t,extent,mode_driver) === :ready
        @test mode_reads[] == 2 && mode_seen[] == expected
        @test Ext.window_stats(t).present_mode == UInt32(expected)
        Ext.free_window_device!(t,mode_driver)
        @test isempty(live)
    end
end

"""
    check_window_lease()

Reject a second owner, release after partial startup and let an independent target claim the host again.
"""
function check_window_lease()
    host = Backend.X11Window(Ptr{Cvoid}(UInt(0x2345)),1)
    t = Ext.Target(size=(4,4),window=Ext.lease_window(host))
    try
        @test_throws "already has a Vulkan queue surface" Ext.lease_window(host)
        @test_throws "queue is closed" Ext.window_stats(t)
    finally
        Ext.release!(t)
    end
    @test Ext.release!(t) === nothing
    next = Ext.Target(size=(4,4),window=Ext.lease_window(host))
    try
        @test next.window.host === host
    finally
        Ext.release!(next)
    end
end

"""
    window_transfer_fixture(t,chain)

Script acquire, blit, present and Wayland scale results while tracking their call order.
"""
function window_transfer_fixture(t,chain)
    events = Symbol[]
    result = Ref(VK_SUCCESS)
    present_result = Ref(VK_SUCCESS)
    finish_failure = Ref(false)
    version = Ref(3)
    scales = Int[]
    w = t.window
    function reset_fences(device,count,fence)
        @test device == t.device && count == 1 && fence[] == w.fence
        push!(events,:reset)
        return VK_SUCCESS
    end
    function acquire(device,swapchain,timeout,semaphore,fence,index)
        @test device == t.device && swapchain == w.chain && timeout == 0
        @test semaphore == C_NULL && fence == w.fence
        push!(events,:acquire)
        index[] = 1
        return result[]
    end
    function wait_fences(device,count,fence,all,timeout)
        @test device == t.device && count == all == 1 && timeout == Ext.DEFAULT_WAIT_TIMEOUT_NS
        push!(events,fence[] == w.fence ? :wait_image : :retire_draw)
        return VK_SUCCESS
    end
    function record(target,image)
        @test target === t && image == chain.images[2]
        push!(events,:record)
        rect = Backend.fitted_rect(t.size,w.extent)
        return 4*rect.width*rect.height
    end
    function finish(target)
        @test target === t
        push!(events,:finish)
        finish_failure[] && error("injected blit fence failure")
    end
    function ticks(_,pool)
        @test pool == w.queries
        push!(events,:ticks)
        return (UInt64(253),UInt64(4))
    end
    function wl_request(surface,opcode,scale)
        @test surface == w.host.surface && opcode == 8 && scale isa Cint
        push!(scales,scale)
        push!(events,:scale)
    end
    function offer(_,index)
        @test index[] == 1
        push!(events,:present)
        return present_result[]
    end
    transfer = (;make_chain=(target,extent)->Ext.make_chain!(target,extent,chain.driver),
        reset_fences,wait_fences,record,finish,ticks,wl_version=(_->version[]),wl_request,offer)
    return (;transfer,acquire,events,result,present_result,finish_failure,version,scales)
end

"""
    check_window_presentation()

Check busy, resize, suboptimal and error paths and verify the last published pixels survive surface loss.
"""
function check_window_presentation()
    t = wsi_target()
    w = t.window
    extent = (32,20)
    chain = swapchain_fixture(t)
    (;transfer,acquire,events,result,present_result,finish_failure) = window_transfer_fixture(t,chain)
    offer(dims=extent;scale=nothing) = Ext.present_window!(t,dims,scale;acquire_image=acquire,transfer)
    surface = Backend.QueueSurface(Backend.QueueBackend(),t)
    @test_throws "buffer_scale applies only to Wayland" offer(;scale=2)
    t.window = nothing
    @test_throws "no borrowed window" offer()
    @test_throws "no borrowed window" Backend.window_statistics(surface)
    t.window = w
    @test_throws "framebuffer extent outside representable range" present!(surface,(-1,1))
    @test_throws "framebuffer extent outside representable range" present!(surface,(Int64(typemax(Int32))+1,1))
    @test_throws "dividing the physical extent" present!(surface,(31,20);buffer_scale=2)
    @test present!(surface,(0,20)) === :suspended
    t.recording = true
    @test offer() === :busy
    t.recording = false
    t.pending = Backend.QueueSubmission(t,(;),:pending)
    @test offer() === :busy
    t.pending = nothing
    t.published = 0
    @test offer() === :busy
    t.published = 1
    @test isempty(events) && isempty(chain.events)
    @test Backend.window_statistics(surface).accepted == 0

    for status in (VK_NOT_READY,VK_TIMEOUT,VK_ERROR_OUT_OF_DATE_KHR)
        result[] = status
        empty!(events)
        @test offer() === (status == VK_ERROR_OUT_OF_DATE_KHR ? :resize : :busy)
        @test events == [:reset,:acquire]
        @test w.accepted == w.revision == w.transfer_bytes == 0 && !w.failed
    end
    @test w.recreate && w.swapchains == 1
    result[] = VK_SUBOPTIMAL_KHR
    t.fence = VkFence(UInt(0xaa))
    t.in_flight = true
    empty!(events)
    @test offer() === :accepted
    @test events == [:retire_draw,:reset,:acquire,:wait_image,:record,:finish,:ticks,:present]
    stats = Backend.window_statistics(surface)
    @test stats.accepted == 1 && stats.revision == 6 && stats.swapchains == 2
    @test (stats.width,stats.height,stats.images) == (32,20,3)
    @test stats.gpu_ns == 14.0 && stats.transfer_bytes == 4*32*16
    @test w.recreate && !t.in_flight

    result[] = VK_SUCCESS
    present_result[] = VK_ERROR_OUT_OF_DATE_KHR
    t.frames = 2
    t.revision = 7
    @test offer() === :resize
    @test w.recreate && w.accepted == 1 && w.revision == 6 && w.transfer_bytes == stats.transfer_bytes
    present_result[] = VK_SUBOPTIMAL_KHR
    @test offer() === :accepted
    @test w.recreate && w.accepted == 2 && w.revision == 7
    present_result[] = VK_SUCCESS
    @test offer() === :accepted
    @test !w.recreate && w.accepted == 3
    empty!(events)
    @test offer() === :unchanged
    @test isempty(events)

    t.frames = 3
    t.revision = 8
    finish_failure[] = true
    stats = Backend.window_statistics(surface)
    @test_throws "injected blit fence failure" offer()
    @test w.failed && !t.device_lost
    @test Backend.window_statistics(surface) == stats
    @test_throws "presentation failed" offer()
    pixels = repeat(UInt8[35,90,120,255],prod(t.size))
    GC.@preserve pixels begin
        t.output = (Ext.Buffer(C_NULL,C_NULL,pointer(pixels),length(pixels),length(pixels)),Ext.EMPTY_BUFFER)
        @test readback(surface).data == pixels
        # Reset the fixture to exercise surface and device loss independently of the failed blit.
        w.failed = false
        result[] = VK_ERROR_SURFACE_LOST_KHR
        @test_throws Ext.VulkanLoss offer()
        @test w.failed && !t.device_lost
        @test readback(surface).data == pixels
        w.failed = false
        result[] = VK_ERROR_DEVICE_LOST
        @test_throws Ext.VulkanLoss offer()
        @test w.failed && t.device_lost
        @test_throws "device was lost" readback(surface)
    end
    Ext.free_window_device!(t,chain.driver)
    @test isempty(chain.live)
end

"""
    check_wayland_scale_submission()

Verify Wayland scale is emitted before present and that changing only scale reoffers the current frame.
"""
function check_wayland_scale_submission()
    host = Backend.WaylandWindow(Ptr{Cvoid}(UInt(0x3456)),Ptr{Cvoid}(UInt(0x4567)))
    t = wsi_target(;host)
    chain = swapchain_fixture(t)
    (;transfer,acquire,events,result,version,scales) = window_transfer_fixture(t,chain)
    offer(scale) = Ext.present_window!(t,(32,20),scale;acquire_image=acquire,transfer)
    version[] = 2
    @test_throws "wl_surface version 3" offer(2)
    @test isempty(scales) && isempty(events) && isempty(chain.events)
    version[] = 3
    result[] = VK_TIMEOUT
    @test offer(2) === :busy && isempty(scales)
    result[] = VK_SUCCESS
    @test offer(2) === :accepted
    @test events[end-2:end] == [:ticks,:scale,:present]
    @test scales == [2] && t.window.last_scale == 2
    empty!(events)
    @test offer(2) === :unchanged && isempty(events)
    @test offer(4) === :accepted
    @test scales == [2,4] && t.window.last_scale == 4 && t.window.swapchains == 1
    Ext.free_window_device!(t,chain.driver)
    @test isempty(chain.live)
end

"""Verify semaphore-chained swapchain acquisition, async blit, and pipelined slot reuse."""
function check_wsi_semaphores()
    t = wsi_target(;valid_bits=8)
    w = t.window
    base = swapchain_fixture(t)
    sem_id = Ref(UInt(0x200))
    pool_id = Ref(UInt(0x300))
    fence_id = Ref(UInt(0x400))
    live_sems = Set{VkSemaphore}()
    live_pools = Set{VkCommandPool}()
    live_fences = Set{VkFence}()
    sem_fail = Ref(:none)
    function create_semaphore(device,info,alloc,out)
        @test device == t.device && alloc == C_NULL && info[].sType == VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO
        sem_fail[] === :semaphore && return VK_ERROR_OUT_OF_DEVICE_MEMORY
        h = VkSemaphore(sem_id[] += 1)
        push!(live_sems,h)
        out[] = h
        return VK_SUCCESS
    end
    function destroy_semaphore(device,h,alloc)
        @test device == t.device && alloc == C_NULL
        @test pop!(live_sems,h) == h
    end
    function create_pool(device,info,alloc,out)
        @test device == t.device && alloc == C_NULL
        sem_fail[] === :blit_pool && return VK_ERROR_OUT_OF_DEVICE_MEMORY
        h = VkCommandPool(pool_id[] += 1)
        push!(live_pools,h)
        out[] = h
        return VK_SUCCESS
    end
    function destroy_pool(device,h,alloc)
        @test device == t.device && alloc == C_NULL
        @test pop!(live_pools,h) == h
    end
    function allocate_commands(device,info,out)
        @test device == t.device
        out[] = VkCommandBuffer(UInt(info[].commandPool) + 0x1000)
        return VK_SUCCESS
    end
    # Swapchain fixture permits 1 :fence before create_fence checks !haskey(live,:fence); track blit fences independently.
    orig_create_fence = base.driver.create_fence
    orig_destroy_fence = base.driver.destroy_fence
    function create_fence(device,info,alloc,out)
        w.fence == C_NULL && return orig_create_fence(device,info,alloc,out)
        sem_fail[] === :blit_fence && return VK_ERROR_OUT_OF_DEVICE_MEMORY
        h = VkFence(fence_id[] += 1)
        push!(live_fences,h)
        out[] = h
        return VK_SUCCESS
    end
    function destroy_fence(device,h,alloc)
        h in live_fences && return (@test pop!(live_fences,h) == h)
        return orig_destroy_fence(device,h,alloc)
    end
    function create_queries_4(device,info,alloc,out)
        @test info[].queryCount == 4
        h = VkQueryPool(UInt(0x8c))
        base.live[:queries] = h
        out[] = h
        return VK_SUCCESS
    end
    sem_driver = merge(base.driver,(;create_semaphore,destroy_semaphore,create_pool,destroy_pool,
        allocate_commands,create_fence,destroy_fence,create_queries=create_queries_4))

    sem_fail[] = :blit_fence
    @test_throws "VK_ERROR_OUT_OF_DEVICE_MEMORY" Ext.make_chain!(t,(32,20),sem_driver)
    @test isempty(live_sems) && isempty(live_pools) && isempty(live_fences)

    sem_fail[] = :none
    @test Ext.make_chain!(t,(32,20),sem_driver) === :ready
    @test length(w.present_semaphores) == 3 && length(w.acquire_semaphores) == 2
    @test length(w.blit_fences) == 2 && length(w.blit_pools) == 2 && length(w.blit_commands) == 2

    events = Symbol[]
    wait_fences_calls = VkFence[]
    submit_sems = Tuple{VkSemaphore,VkSemaphore,VkFence}[]
    present_sems = VkSemaphore[]
    function acquire(device,chain,timeout,sem,fence,idx)
        @test sem in w.acquire_semaphores && fence == C_NULL
        push!(events,:acquire)
        idx[] = UInt32((length(present_sems)) % 3)
        return VK_SUCCESS
    end
    transfer = (;
        make_chain=(tgt,ext)->Ext.make_chain!(tgt,ext,sem_driver),
        reset_fences=(d,c,f)->VK_SUCCESS,
        wait_fences=(d,c,f,all,to)->begin
            @test to == Ext.DEFAULT_WAIT_TIMEOUT_NS
            push!(events,:wait_fences)
            push!(wait_fences_calls,f[])
            VK_SUCCESS
        end,
        ticks=(tgt,p)->(UInt64(0),UInt64(0)),
        wl_version=_->3,wl_request=Returns(nothing))
    blit_driver = (;
        reset_pool=(d,p,fl)->(push!(events,:reset_pool); VK_SUCCESS),
        begin_command=(c,i)->VK_SUCCESS,
        reset_queries=Returns(nothing),timestamp=Returns(nothing),
        barrier=Returns(nothing),copy_image=Returns(nothing),clear_image=Returns(nothing),blit_image=Returns(nothing),
        end_command=Returns(VK_SUCCESS),
        reset_fences=(d,c,f)->VK_SUCCESS,
        submit=(q,c,info,f)->begin
            @test info[].waitSemaphoreCount == 1 && info[].signalSemaphoreCount == 1
            ws = unsafe_load(info[].pWaitSemaphores)
            ss = unsafe_load(info[].pSignalSemaphores)
            push!(submit_sems,(ws,ss,f))
            push!(events,:submit)
            VK_SUCCESS
        end,
        wait_fences=(d,c,f,all,to)->error("unexpected synchronous blit fence wait"),
        query_results=(d,p,first,cnt,bytes,out,stride,fl)->(@test first==0 && cnt==2; copyto!(out,[10,20]); VK_SUCCESS),
        present=(q,info)->begin
            @test info[].waitSemaphoreCount == 1
            push!(present_sems,unsafe_load(info[].pWaitSemaphores))
            push!(events,:present)
            VK_SUCCESS
        end)
    pixels = zeros(UInt8,4*prod(t.size))
    GC.@preserve pixels begin
        t.output = (Ext.Buffer(VkBuffer(UInt(0x501)),C_NULL,pointer(pixels),length(pixels),length(pixels)),Ext.EMPTY_BUFFER)
        for frame_i in 1:3
            t.frames = frame_i
            empty!(events)
            @test Ext.present_window!(t,(32,20),nothing;acquire_image=acquire,transfer,blit_driver) === :accepted
            if frame_i < 3
                @test events == [:acquire,:reset_pool,:submit,:present]
            else
                # Only when slot 1 wraps around on frame 3 do we wait on blit_fences[1].
                @test events == [:wait_fences,:acquire,:reset_pool,:submit,:present]
            end
        end
    end
    @test length(wait_fences_calls) == 1 && wait_fences_calls[1] == w.blit_fences[1]
    @test w.last_device_ns == 20.0
    @test submit_sems[1] == (w.acquire_semaphores[1],w.present_semaphores[1],w.blit_fences[1])
    @test submit_sems[2] == (w.acquire_semaphores[2],w.present_semaphores[2],w.blit_fences[2])
    @test submit_sems[3] == (w.acquire_semaphores[1],w.present_semaphores[3],w.blit_fences[1])
    @test present_sems == w.present_semaphores
    Ext.free_window_device!(t,sem_driver)
    @test isempty(live_sems) && isempty(live_pools) && isempty(live_fences) && isempty(base.live)
end
