"""
    StartupFixture

Track native handles acquired while opening a queue target. The driver can
fail a selected operation once, or reject an orderly device wait.
"""
Base.@kwdef mutable struct StartupFixture
    failure::Tuple{Symbol,Int} = (:none,0)
    wait_result::VkResult = VK_SUCCESS
    calls::Dict{Symbol,Int} = Dict{Symbol,Int}()
    live::Dict{UInt,Symbol} = Dict{UInt,Symbol}()
    next_handle::UInt = UInt(0x100)
    mapped::Set{UInt} = Set{UInt}()
    buffer_info::Vector{Tuple{UInt64,UInt32}} = Tuple{UInt64,UInt32}[]
    sizes::Dict{UInt,UInt64} = Dict{UInt,UInt64}()
    bindings::Dict{UInt,UInt} = Dict{UInt,UInt}()
    released::Vector{Symbol} = Symbol[]
    map_bytes::Vector{UInt8} = zeros(UInt8,GL.RECORD_BYTES)
end

"""
    reject_call!(s, name)

Record the call and return whether its occurrence matches the scripted failure.
"""
function reject_call!(s,name)
    count = s.calls[name] = get(s.calls,name,0)+1
    return s.failure == (name,count)
end

"""
    make_handle!(s, tag, out::Ref{T}) where T

Store an owned fixture handle in `out` on success. A scripted failed
allocation leaves the registry and the output unchanged.
"""
function make_handle!(s,tag,out::Ref{T}) where T
    reject_call!(s,tag) && return VK_ERROR_OUT_OF_HOST_MEMORY
    id = s.next_handle += 1
    s.live[id] = tag
    out[] = T(id)
    return VK_SUCCESS
end

"""
    drop_handle!(s, tag, handle)

Retire a handle once and record its expected resource type.
"""
function drop_handle!(s,tag,handle)
    @test pop!(s.live,UInt(handle)) === tag
    push!(s.released,tag)
    return nothing
end

"""
    startup_extensions(info)

Copy the extension names from a live native creation structure. The creator
keeps the array and its strings rooted during the call.
"""
startup_extensions(info) = [unsafe_string(unsafe_load(info.ppEnabledExtensionNames,i))
                            for i in 1:Int(info.enabledExtensionCount)]

"""
    startup_driver(s; host=nothing, bindings=4, bits=48, groups=(100,80,1))

Validate native create arguments during a scripted open. Track dependencies
so teardown verifies buffer unmapping, pipeline children and the window lease.
"""
function startup_driver(s;host=nothing,bindings=4,bits=48,groups=(100,80,1))
    physical,surface_id = VkPhysicalDevice(UInt(2)),VkSurfaceKHR(UInt(3))
    props = properties("Fixture GPU",VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,0x8086,7;
                       counts=groups,version=19)
    families = VkQueueFamilyProperties[
        VkQueueFamilyProperties(UInt32(VK_QUEUE_TRANSFER_BIT),1,0,VkExtent3D(1,1,1)),
        VkQueueFamilyProperties(VK_QUEUE_COMPUTE_BIT|VK_QUEUE_GRAPHICS_BIT,1,bits,VkExtent3D(1,1,1))]
    inventory = device_probe([physical],Dict(physical => (;properties=props,float64=true,families,present=(1,))),surface_id)
    host_flags = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT
    device_flags = UInt32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)

    function create_instance(info,allocator,out)
        platform = if host isa Backend.Win32Window
            "VK_KHR_win32_surface"
        elseif host isa Backend.WaylandWindow
            "VK_KHR_wayland_surface"
        else
            "VK_KHR_xlib_surface"
        end
        @test startup_extensions(info[]) == (isnothing(host) ? String[] : ["VK_KHR_surface",platform])
        @test allocator == C_NULL
        return make_handle!(s,:instance,out)
    end
    function create_surface(instance,window)
        @test s.live[UInt(instance)] === :instance && window == host
        reject_call!(s,:surface) && throw(Ext.VulkanLoss(:create_surface,VK_ERROR_SURFACE_LOST_KHR))
        s.live[UInt(surface_id)] = :surface
        return surface_id
    end
    function memory_properties(handle,out)
        @test handle == physical
        types = ntuple(i -> VkMemoryType(i==1 ? device_flags : host_flags,0),32)
        heaps = ntuple(_ -> VkMemoryHeap(1024^3,0),16)
        out[] = VkPhysicalDeviceMemoryProperties(2,types,1,heaps)
    end
    function create_device(handle,info,allocator,out)
        @test handle == physical && allocator == C_NULL && info[].queueCreateInfoCount == 1
        @test startup_extensions(info[]) == (isnothing(host) ? String[] : ["VK_KHR_swapchain"])
        queue = unsafe_load(info[].pQueueCreateInfos)
        @test queue.queueFamilyIndex == 1 && queue.queueCount == 1 && unsafe_load(queue.pQueuePriorities) == 1f0
        features = unsafe_load(info[].pEnabledFeatures)
        @test features.shaderFloat64 == 1 && features.robustBufferAccess == 0
        return make_handle!(s,:device,out)
    end
    function get_queue(device,family,index,out)
        @test s.live[UInt(device)] === :device && family == 1 && index == 0
        reject_call!(s,:queue) || (out[] = VkQueue(UInt(4)))
        return nothing
    end
    device = (;probe=inventory.probe,create_instance,create_surface,memory_properties,create_device,get_queue)

    create(tag) = (device,info,allocator,out) -> begin
        @test s.live[UInt(device)] === :device && allocator == C_NULL
        make_handle!(s,tag,out)
    end
    destroy(tag) = (device,handle,allocator) -> begin
        @test s.live[UInt(device)] === :device && allocator == C_NULL
        drop_handle!(s,tag,handle)
    end
    function create_set_layout(device,info,allocator,out)
        @test info[].bindingCount == bindings
        for i in 1:bindings
            b = unsafe_load(info[].pBindings,i)
            @test (b.binding,b.descriptorType,b.descriptorCount,b.stageFlags) ==
                (i-1,VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,1,VK_SHADER_STAGE_COMPUTE_BIT)
        end
        return create(:set_layout)(device,info,allocator,out)
    end
    function create_layout(device,info,allocator,out)
        @test info[].setLayoutCount == info[].pushConstantRangeCount == 1
        @test s.live[UInt(unsafe_load(info[].pSetLayouts))] === :set_layout
        range = unsafe_load(info[].pPushConstantRanges)
        @test range.offset == 0 && range.size == sizeof(Backend.QueueKernel.DrawPass)
        return create(:layout)(device,info,allocator,out)
    end
    function create_descriptors(device,info,allocator,out)
        @test info[].maxSets == 2 && info[].poolSizeCount == 1
        pool = unsafe_load(info[].pPoolSizes)
        @test pool.type == VK_DESCRIPTOR_TYPE_STORAGE_BUFFER && pool.descriptorCount == 2*bindings
        return create(:descriptors)(device,info,allocator,out)
    end
    function allocate_descriptors(device,info,out)
        @test s.live[UInt(device)] === :device && s.live[UInt(info[].descriptorPool)] === :descriptors
        @test info[].descriptorSetCount == 2 && s.live[UInt(unsafe_load(info[].pSetLayouts))] === :set_layout
        reject_call!(s,:allocate_descriptors) && return VK_ERROR_OUT_OF_HOST_MEMORY
        for i in 1:2
            out[i] = VkDescriptorSet(UInt(4+i)) # Owned by descriptor pool.
        end
        return VK_SUCCESS
    end
    function compile(program)
        @test program isa String && occursin("void main",program)
        reject_call!(s,:compile) && error("fixture shader compilation failed")
        return UInt32[0x07230203]
    end
    function create_shader(device,info,allocator,out)
        @test info[].codeSize == sizeof(UInt32) && unsafe_load(info[].pCode) == 0x07230203
        return create(:shader)(device,info,allocator,out)
    end
    function create_pipeline(device,cache,count,info,allocator,out)
        @test cache == C_NULL && count == 1
        @test s.live[UInt(info[].layout)] === :layout && s.live[UInt(info[].stage._module)] === :shader
        @test info[].stage.stage == VK_SHADER_STAGE_COMPUTE_BIT && unsafe_string(info[].stage.pName) == "main"
        return create(:pipeline)(device,info,allocator,out)
    end
    function create_pool(device,info,allocator,out)
        @test info[].queueFamilyIndex == 1
        return create(:pool)(device,info,allocator,out)
    end
    function allocate_commands(device,info,out)
        @test s.live[UInt(device)] === :device && s.live[UInt(info[].commandPool)] === :pool
        @test info[].commandBufferCount == 1 && info[].level == VK_COMMAND_BUFFER_LEVEL_PRIMARY
        reject_call!(s,:allocate_commands) && return VK_ERROR_OUT_OF_HOST_MEMORY
        out[] = VkCommandBuffer(UInt(6)) # Owned by command pool.
        return VK_SUCCESS
    end
    function create_queries(device,info,allocator,out)
        @test info[].queryType == VK_QUERY_TYPE_TIMESTAMP && info[].queryCount == 2
        return create(:query_pool)(device,info,allocator,out)
    end
    pipeline = (;create_set_layout,create_layout,create_descriptors,allocate_descriptors,compile,create_shader,
        destroy_shader=destroy(:shader),create_pipeline,create_pool,allocate_commands,create_fence=create(:fence),
        create_queries,destroy_queries=destroy(:query_pool))

    function create_buffer(device,info,allocator,out)
        push!(s.buffer_info,(info[].size,info[].usage))
        status = create(:buffer)(device,info,allocator,out)
        status == VK_SUCCESS && (s.sizes[UInt(out[])] = info[].size)
        return status
    end
    requirements(_,handle,out) = (out[] = VkMemoryRequirements(s.sizes[UInt(handle)],16,0x03))
    function allocate(device,info,allocator,out)
        @test info[].memoryTypeIndex in (0,1)
        return create(:memory)(device,info,allocator,out)
    end
    function bind(device,handle,memory,offset)
        @test s.live[UInt(device)] === :device && s.live[UInt(handle)] === :buffer && offset == 0
        reject_call!(s,:bind_memory) && return VK_ERROR_OUT_OF_HOST_MEMORY
        s.bindings[UInt(handle)] = UInt(memory)
        return VK_SUCCESS
    end
    function map_buffer(device,memory,offset,bytes,flags,out)
        @test s.live[UInt(device)] === :device && offset == flags == 0 && bytes > 0
        @test bytes <= length(s.map_bytes)
        @test UInt(memory) in values(s.bindings)
        reject_call!(s,:map_memory) && return VK_ERROR_OUT_OF_HOST_MEMORY
        push!(s.mapped,UInt(memory))
        out[] = pointer(s.map_bytes)
        return VK_SUCCESS
    end
    function unmap(device,memory)
        @test s.live[UInt(device)] === :device && UInt(memory) in s.mapped
        delete!(s.mapped,UInt(memory))
        push!(s.released,:mapping)
        return nothing
    end
    function destroy_buffer(device,handle,allocator)
        @test !(get(s.bindings,UInt(handle),UInt(0)) in s.mapped)
        delete!(s.bindings,UInt(handle))
        delete!(s.sizes,UInt(handle))
        destroy(:buffer)(device,handle,allocator)
    end
    function free_memory(device,memory,allocator)
        @test !(UInt(memory) in values(s.bindings))
        destroy(:memory)(device,memory,allocator)
    end
    buffer = (;create=create_buffer,requirements,allocate,bind,map=map_buffer,unmap,
              destroy=destroy_buffer,free=free_memory)

    function wait_idle(device)
        @test s.live[UInt(device)] === :device
        reject_call!(s,:wait_idle)
        return s.wait_result
    end
    function destroy_device(device,allocator)
        @test allocator == C_NULL && all(kind -> kind in (:instance,:device,:surface),values(s.live))
        drop_handle!(s,:device,device)
    end
    function destroy_surface(instance,surface,allocator)
        @test s.live[UInt(instance)] === :instance && allocator == C_NULL
        @test !(:device in values(s.live))
        drop_handle!(s,:surface,surface)
    end
    function destroy_instance(instance,allocator)
        @test allocator == C_NULL && length(s.live) == 1
        drop_handle!(s,:instance,instance)
    end
    return (;device,pipeline,buffer,swapchain=NamedTuple(),wait_idle,destroy_query_pool=destroy(:query_pool),
            destroy_fence=destroy(:fence),destroy_pool=destroy(:pool),destroy_descriptors=destroy(:descriptors),
            destroy_pipeline=destroy(:pipeline),destroy_layout=destroy(:layout),destroy_set_layout=destroy(:set_layout),
            destroy_device,destroy_surface,destroy_instance)
end

"""
    check_device_startup()

Exercise the production Vulkan lifecycle using owned fixture handles. Fail
each acquisition step, keep the last completed state on an unsuccessful
close, and verify that a surface lease can be acquired again.
"""
function check_device_startup()
    x11 = Backend.X11Window(Ptr{Cvoid}(UInt(0x20)),Culong(3))
    wayland = Backend.WaylandWindow(Ptr{Cvoid}(UInt(0x21)),Ptr{Cvoid}(UInt(0x22)))
    win32 = Backend.Win32Window(Ptr{Cvoid}(UInt(0x23)),Ptr{Cvoid}(UInt(0x24)))
    for (host,source_pool,bindings,bits) in ((nothing,:standard,4,0),(x11,:standard,4,48),
                                          (wayland,:streamed_8k,6,48),(win32,:standard,4,48))
        s = StartupFixture()
        driver = startup_driver(s;host,bindings,bits)
        t = Ext.open_target(:auto,(8,6);source_pool,window=host,driver)
        try
            @test t.dispatch_extent == (800,640) && t.valid_bits == bits && t.period_ns == 0.25
            @test t.storage_bindings == 6 && t.max_storage_bytes == Backend.MAX_ATLAS_BYTES
            @test t.renderer == "Fixture GPU" && t.pci == (0x8086,7) && t.driver_version == 19
            @test length(t.memory_types) == 2 && t.queue != C_NULL
            @test (t.query_capacity,t.queries != C_NULL) == (bits == 0 ? 0 : 2,bits > 0)
            @test (t.window === nothing) == isnothing(host)
            @test length(s.buffer_info) == (source_pool === :standard ? 7 : 9)
            @test last(s.buffer_info)[1] == 4*8*6
            # Output buffers are the damage-copy source and destination, and the
            # window blit source, so both transfer flags are unconditional.
            @test !iszero(last(s.buffer_info)[2]&VK_BUFFER_USAGE_TRANSFER_SRC_BIT)
            @test !iszero(last(s.buffer_info)[2]&VK_BUFFER_USAGE_TRANSFER_DST_BIT)
            @test count(==(:shader),s.released) == 1
            @test length(s.mapped) == 6
            t.owner = 0
            @test_throws "another thread" Ext.release!(t,driver)
            t.owner = Threads.threadid()
            t.recording = true
            @test_throws "draw is recording" Ext.release!(t,driver)
            t.recording = false
            pending = Backend.QueueSubmission(t,(;rev=1),:pending)
            t.pending = pending
            t.in_flight = true
            s.wait_result = VK_ERROR_OUT_OF_HOST_MEMORY
            owned = copy(s.live)
            @test_throws "vkDeviceWaitIdle failed" Ext.release!(t,driver)
            @test s.live == owned && t.pending === pending && pending.state === :pending
            s.wait_result = VK_ERROR_DEVICE_LOST
            @test Ext.release!(t,driver) === nothing
            @test pending.state === :cancelled && pending.candidate === nothing && t.pending === nothing
            @test !t.in_flight && t.window === nothing && t.instance == t.device == C_NULL
            @test isempty(s.live) && isempty(s.mapped) && isempty(s.bindings)
            @test Ext.release!(t,driver) === nothing
        finally
            t.owner = Threads.threadid()
            t.recording = false
            s.wait_result = VK_SUCCESS
            Ext.release!(t,driver)
        end
    end

    failures = ((:instance,1),(:surface,1),(:device,1),(:queue,1),(:set_layout,1),(:layout,1),
                (:descriptors,1),(:allocate_descriptors,1),(:compile,1),(:shader,1),(:pipeline,1),
                (:pool,1),(:allocate_commands,1),(:fence,1),(:pool,2),(:allocate_commands,2),(:fence,2),
                (:query_pool,1),(:buffer,1),(:memory,2),(:bind_memory,3),(:buffer,7),(:map_memory,6))
    for failure in failures
        s = StartupFixture(;failure,wait_result=VK_ERROR_OUT_OF_HOST_MEMORY)
        driver = startup_driver(s;host=wayland,bindings=6)
        message = failure[1] === :surface ? "VK_ERROR_SURFACE_LOST_KHR" :
                  failure[1] === :queue ? "did not return its requested queue" :
                  failure[1] === :compile ? "shader compilation failed" : "VK_ERROR_OUT_OF_HOST_MEMORY"
        @test_throws message Ext.open_target(:auto,(8,6);source_pool=:streamed_8k,window=wayland,driver)
        @test isempty(s.live) && isempty(s.mapped) && isempty(s.bindings)
        @test get(s.calls,:wait_idle,0) == 0
    end
    s = StartupFixture(wait_result=VK_ERROR_OUT_OF_HOST_MEMORY)
    driver = startup_driver(s;host=wayland,groups=(1,1,1))
    @test_throws "extent exceeds the Vulkan device dispatch limit" Ext.open_target(:auto,(16,8);window=wayland,driver)
    @test isempty(s.live) && get(s.calls,:wait_idle,0) == 0
    @test s.released == [:device,:surface,:instance]
    reopened = Ext.open_target(:auto,(8,8);window=wayland,driver)
    s.wait_result = VK_SUCCESS
    Ext.release!(reopened,driver)
    @test isempty(s.live) && !(wayland in Ext.leased_windows)
end
