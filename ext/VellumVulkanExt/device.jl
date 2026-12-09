"""
    Buffer

One owned Vulkan buffer and its bound memory. `bytes` is the logical buffer
length and `allocation_bytes` is the allocation requested from the driver.
`mapped` is null for device-local storage and points to host-coherent memory
for a mapped buffer.
"""
struct Buffer
    handle::VkBuffer
    memory::VkDeviceMemory
    mapped::Ptr{UInt8}
    bytes::Int
    allocation_bytes::UInt64
end

"""
    EMPTY_BUFFER

A handle-free buffer used for storage slots that have yet to be acquired.
"""
const EMPTY_BUFFER = Buffer(C_NULL,C_NULL,C_NULL,0,0)
"""
    ATLAS_USAGE

Usage flags for atlas buffers that can be read by shaders, populated by
transfers, and copied when the atlas moves.
"""
const ATLAS_USAGE = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT|VK_BUFFER_USAGE_TRANSFER_DST_BIT|VK_BUFFER_USAGE_TRANSFER_SRC_BIT

"""
    QueuePassTiming

One recorded pipeline stage on a successfully published queue frame. Its
`gpu_ns` is elapsed device time in nanoseconds.
"""
const QueuePassTiming = @NamedTuple{stage::Symbol,gpu_ns::Float64}

"""Bound internal GPU fence waits so a hung compositor or device cannot wedge the owner thread forever."""
const DEFAULT_WAIT_TIMEOUT_NS = UInt64(10_000_000_000)

"""
    QueueSlot

One independent command, fence, descriptor set and host-visible staging/packet
slot for double-buffered GPU submission.
"""
Base.@kwdef mutable struct QueueSlot
    pool::VkCommandPool = C_NULL
    command::VkCommandBuffer = C_NULL
    fence::VkFence = C_NULL
    descriptor::VkDescriptorSet = C_NULL
    queries::VkQueryPool = C_NULL
    query_capacity::Int = 0
    plan::Buffer = EMPTY_BUFFER
    offsets::Buffer = EMPTY_BUFFER
    staging::Buffer = EMPTY_BUFFER
    bound_handles::NTuple{6,VkBuffer} = (C_NULL,C_NULL,C_NULL,C_NULL,C_NULL,C_NULL)
    in_flight::Bool = false
end

"""
    Target

Own a Vulkan queue and its pipeline, buffers, and pending submission state.
Use device calls on `owner`. Output indices distinguish the last published
buffer from the pending candidate. Null native handles denote unacquired or
released objects. The optional window holds an exclusive lease on the host
surface during the target's lifetime.
"""
Base.@kwdef mutable struct Target
    size::NTuple{2,Int}
    source_pool::Symbol = :standard
    profile_passes::Bool = false
    owner::Int = Threads.threadid()
    window::Union{Nothing,WindowState} = nothing
    revision::UInt64 = 0
    instance::VkInstance = C_NULL
    device::VkDevice = C_NULL
    queue::VkQueue = C_NULL
    pool::VkCommandPool = C_NULL
    command::VkCommandBuffer = C_NULL
    fence::VkFence = C_NULL
    queries::VkQueryPool = C_NULL
    query_capacity::Int = 0
    set_layout::VkDescriptorSetLayout = C_NULL
    layout::VkPipelineLayout = C_NULL
    pipeline::VkPipeline = C_NULL
    descriptors::VkDescriptorPool = C_NULL
    descriptor::VkDescriptorSet = C_NULL
    memory_types::Vector{UInt32} = UInt32[]
    dispatch_extent::NTuple{2,Int} = (0,0)
    max_storage_bytes::UInt64 = 0
    storage_bindings::Int = 0
    plan::Buffer = EMPTY_BUFFER
    atlas::Buffer = EMPTY_BUFFER
    replacement_atlas::Buffer = EMPTY_BUFFER
    page_buffers::NTuple{2,Buffer} = (EMPTY_BUFFER,EMPTY_BUFFER)
    atlas_layout::Backend.QueueAtlas = Backend.QueueAtlas(
        source_pool === :standard ? Packed.RasterPages.page_capacity(size) : Packed.RasterPages.STREAM_SLOTS,
        zeros(Int,Backend.QUEUE_DENSE_SLOTS);streamed=source_pool !== :standard)
    offsets::Buffer = EMPTY_BUFFER
    output::NTuple{2,Buffer} = (EMPTY_BUFFER,EMPTY_BUFFER)
    staging::Buffer = EMPTY_BUFFER
    staging_peak::Int = 0
    renderer::String = ""
    pci::NTuple{2,UInt32} = (0,0)
    driver_version::UInt32 = 0
    family::UInt32 = 0
    valid_bits::UInt32 = 0
    period_ns::Float64 = 0
    ticks::Union{Nothing,NTuple{2,UInt64}} = nothing
    pass_timings::Union{Nothing,Vector{QueuePassTiming}} = nothing
    sources::Packed.RasterPages.Resident = Backend.empty_queue_sources()
    shapes::Packed.FrameCurves.ShapeCache = Packed.FrameCurves.EMPTY_SHAPES
    workspace::Packed.FrameCurves.Workspace = Packed.FrameCurves.Workspace()
    "Owner-thread scratch for per-submission descriptor, offset and copy arrays; never retained."
    desc_info::Vector{VkDescriptorBufferInfo} = VkDescriptorBufferInfo[]
    desc_writes::Vector{VkWriteDescriptorSet} = VkWriteDescriptorSet[]
    offset_words::Vector{UInt32} = UInt32[]
    carry_copies::Vector{VkBufferCopy} = VkBufferCopy[]
    shift_copies::Vector{VkBufferCopy} = VkBufferCopy[]
    upload_regions::Vector{Vector{VkBufferCopy}} = Vector{VkBufferCopy}[]
    text_cache::Vellum._CapturedTextCache = Vellum._CapturedTextCache(32*1024*1024)
    outline_cache::Dict{UInt64,Any} = Dict{UInt64,Any}()
    banks::Vector{UInt32} = zeros(UInt32,Backend.QUEUE_DENSE_SLOTS+atlas_layout.pages)
    published::Int = 0
    "Copy the published output and dispatch only the damage rect when this is true; custom programs keep full draws."
    scope_damage::Bool = true
    "Last frame whose pixels the published output buffer fully holds; `nothing` forces a full redraw."
    last_frame::Union{Nothing,Vellum.Frame} = nothing
    "Published frame's move hint; a rigid translation of it lets the next move carry pixels instead of re-dispatching them."
    last_move::Union{Nothing,Vellum.FrameMove} = nothing
    scoped_draws::Int = 0
    move_draws::Int = 0
    frames::Int = 0
    uploaded::Int = 0
    committed::Int = 0
    combined_uploads::Int = 0
    split_transfers::Int = 0
    transfer_waits::Int = 0
    atlas_copy_bytes::Int = 0
    submit_ns::UInt64 = 0
    recording::Bool = false
    in_flight::Bool = false
    pending::Union{Nothing,Backend.QueueSubmission} = nothing
    device_lost::Bool = false
    queue_slots::Union{Nothing,NTuple{2,QueueSlot}} = nothing
    active_slot::Int = 1
    bound_handles::NTuple{6,VkBuffer} = (C_NULL,C_NULL,C_NULL,C_NULL,C_NULL,C_NULL)
end

function _sync_slot!(t::Target, slot_idx::Int)
    slots = t.queue_slots
    slots === nothing && return nothing
    t.active_slot = slot_idx
    slot = slots[slot_idx]
    t.pool = slot.pool
    t.command = slot.command
    t.fence = slot.fence
    t.descriptor = slot.descriptor
    t.plan = slot.plan
    t.offsets = slot.offsets
    t.staging = slot.staging
    t.bound_handles = slot.bound_handles
    t.in_flight = any(s -> s.in_flight, slots)
    return slot
end

function _save_slot!(t::Target)
    slots = t.queue_slots
    slots === nothing && return nothing
    slot = slots[t.active_slot]
    slot.plan = t.plan
    slot.offsets = t.offsets
    slot.staging = t.staging
    slot.bound_handles = t.bound_handles
    t.in_flight = any(s -> s.in_flight, slots)
    return slot
end

"""
    VulkanLoss

The named Vulkan operation and result of a device or presentation surface loss.
"""
struct VulkanLoss <: Exception
    operation::Symbol
    result::VkResult
end

"""
    showerror(io::IO, err::VulkanLoss)

Write the operation and the driver result to `io`.
"""
Base.showerror(io::IO, err::VulkanLoss) = print(io, err.operation, " failed: ", err.result)

"""
    checked(result,operation)

Raise a driver error at the operation that returned it.
"""
function checked(result,operation)
    result in (VK_ERROR_DEVICE_LOST,VK_ERROR_SURFACE_LOST_KHR) && throw(VulkanLoss(operation,result))
    result == VK_SUCCESS || error(operation," failed: ",result)
    return nothing
end

function wait_fence_checked(device, fence, wait_fences, timeout::UInt64=DEFAULT_WAIT_TIMEOUT_NS)
    result = wait_fences(device,1,Ref(fence),1,timeout)
    result == VK_TIMEOUT && throw(VulkanLoss(:vkWaitForFences,VK_TIMEOUT))
    checked(result,:vkWaitForFences)
end

"""
    quarantine_device!(t, err)

Mark a lost device unavailable for further drawing. Fail its pending
submission and clear the candidate. Other driver outcomes leave the
published state available.
"""
function quarantine_device!(t, err)
    err isa VulkanLoss && err.result == VK_ERROR_DEVICE_LOST || return
    t.device_lost = true
    if t.pending !== nothing
        t.pending.state = :failed
        t.pending.candidate = nothing
        t.pending = nothing
    end
    return nothing
end

"""
    create_handle(::Type{T},create,args...) where T

Create a Vulkan object whose final two arguments are the allocator and output handle.
"""
function create_handle(::Type{T},create,args...) where T
    result = Ref{T}()
    checked(create(args...,C_NULL,result),nameof(create))
    return result[]
end

"""
    refptr(value::Ref{T}) where T

Return a pointer to a rooted, isbits C structure for a nested create-info.
"""
refptr(value::Ref{T}) where T = Base.unsafe_convert(Ptr{T},value)

"""
    device_name(properties)

Return a null-terminated Vulkan device name without exposing the fixed-size padding.
"""
device_name(properties) = String(UInt8[unsigned(c) for c in Iterators.takewhile(!iszero,properties.deviceName)])

"""
    storage_bindings(limits)

Return the tightest compute and descriptor set storage-buffer binding limit.
"""
storage_bindings(limits) = Int(min(limits.maxPerStageDescriptorStorageBuffers,
                                  limits.maxDescriptorSetStorageBuffers,limits.maxPerStageResources))

"""
    supports_streamed_sources(limits)

Check for six storage bindings and the byte range required by the streamed
atlas. The caller checks queue and Float64 support separately.
"""
supports_streamed_sources(limits) = storage_bindings(limits) >= 6 &&
                                    limits.maxStorageBufferRange >= Backend.MAX_ATLAS_BYTES

"""
    DEVICE_PROBE

Native entry points for device enumeration, queue-family properties and
presentation capabilities.
"""
const DEVICE_PROBE = (;enumerate=vkEnumeratePhysicalDevices,properties=vkGetPhysicalDeviceProperties,
    features=vkGetPhysicalDeviceFeatures,families=vkGetPhysicalDeviceQueueFamilyProperties,
    present=vkGetPhysicalDeviceSurfaceSupportKHR)

"""
    select_device(instance,selector,surface=C_NULL; streamed=false)

Select a physical device and queue family supporting the packet precision and source buffers.
"""
select_device(instance,selector,surface=C_NULL;streamed=false) =
    select_device(instance,selector,surface,DEVICE_PROBE;streamed)

"""
    select_device(instance,selector,surface,probe; streamed=false)

Apply the same device and queue admission rules to a supplied Vulkan probe.
"""
function select_device(instance,selector,surface,probe;streamed=false)
    count = Ref{UInt32}(0)
    devices = VkPhysicalDevice[]
    while true
        checked(probe.enumerate(instance,count,C_NULL),:vkEnumeratePhysicalDevices)
        count[] > 0 || throw(ArgumentError("Vulkan loader has no physical devices"))
        resize!(devices,count[])
        result = probe.enumerate(instance,count,devices)
        result == VK_INCOMPLETE && continue
        checked(result,:vkEnumeratePhysicalDevices)
        resize!(devices,count[])
        break
    end
    vendor = selector === :nvidia ? 0x10de : selector === :amd ? 0x1002 : selector === :intel ? 0x8086 : 0
    choices = NamedTuple[]
    for physical in devices
        props = Ref{VkPhysicalDeviceProperties}()
        probe.properties(physical,props)
        p = props[]
        selector isa Tuple && selector != (p.vendorID,p.deviceID) && continue
        vendor != 0 && p.vendorID != vendor && continue
        storage_bindings(p.limits) >= 4 || continue
        streamed && !supports_streamed_sources(p.limits) && continue
        features = Ref{VkPhysicalDeviceFeatures}()
        probe.features(physical,features)
        iszero(features[].shaderFloat64) && continue
        count[] = 0
        probe.families(physical,count,C_NULL)
        families = Vector{VkQueueFamilyProperties}(undef,count[])
        probe.families(physical,count,families)
        family = findfirst(eachindex(families)) do i
            f = families[i]
            f.queueCount > 0 && !iszero(f.queueFlags & VK_QUEUE_COMPUTE_BIT) || return false
            surface == C_NULL && return true
            iszero(f.queueFlags & VK_QUEUE_GRAPHICS_BIT) && return false
            supported = Ref{UInt32}(0)
            checked(probe.present(physical,i-1,surface,supported),:vkGetPhysicalDeviceSurfaceSupportKHR)
            return !iszero(supported[])
        end
        isnothing(family) && continue
        priority = p.deviceType == VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU ? 0 :
                   p.deviceType == VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU ? 1 : 2
        push!(choices,(;physical,props=p,family=UInt32(family-1),bits=families[family].timestampValidBits,priority))
    end
    if isempty(choices)
        requirements = streamed ? "shaderFloat64, six storage bindings and a 128 MiB storage range" :
                                  "shaderFloat64 and four storage bindings"
        throw(ArgumentError("no Vulkan compute queue with $requirements matches $selector"))
    end
    selector !== :auto && length(choices)>1 && throw(ArgumentError("more than one Vulkan device matches $selector"))
    return choices[argmin([choice.priority for choice in choices])]
end

"""
    DEVICE_OPEN_DRIVER

Native entry points for creating a Vulkan instance, borrowing a presentation
surface, selecting a queue family and opening the logical device.
"""
const DEVICE_OPEN_DRIVER = (;probe=DEVICE_PROBE,create_instance=vkCreateInstance,
    create_surface=native_surface,memory_properties=vkGetPhysicalDeviceMemoryProperties,
    create_device=vkCreateDevice,get_queue=vkGetDeviceQueue)

"""
    open_device!(t, selector, window, driver=DEVICE_OPEN_DRIVER)

Open the instance and logical device. When a native window is supplied,
reserve its lease and create a presentation surface. Record memory types,
dispatch limits, and timestamp capabilities for the selected queue family.
The caller releases acquired handles if opening fails.
"""
function open_device!(t,selector,window,driver=DEVICE_OPEN_DRIVER)
    names = isnothing(window) ? String[] : ["VK_KHR_surface",surface_extension(window)]
    pointers = Cstring[pointer(name) for name in names]
    GC.@preserve names pointers begin
        info = VkInstanceCreateInfo(VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,C_NULL,0,C_NULL,0,C_NULL,length(names),pointer(pointers))
        t.instance = create_handle(VkInstance,driver.create_instance,Ref(info))
    end
    if !isnothing(window)
        t.window = lease_window(window)
        t.window.surface = driver.create_surface(t.instance,window)
    end
    streamed = t.atlas_layout.streamed
    choice = select_device(t.instance,selector,isnothing(window) ? C_NULL : t.window.surface,driver.probe;streamed)
    !isnothing(window) && (t.window.physical = choice.physical)
    p = choice.props
    t.renderer,t.pci,t.driver_version = device_name(p),(p.vendorID,p.deviceID),p.driverVersion
    t.family,t.valid_bits,t.period_ns = choice.family,choice.bits,p.limits.timestampPeriod
    t.dispatch_extent = ntuple(i -> Int(min(8 * UInt64(p.limits.maxComputeWorkGroupCount[i]),typemax(Int))),2)
    t.max_storage_bytes = p.limits.maxStorageBufferRange
    t.storage_bindings = storage_bindings(p.limits)
    properties = Ref{VkPhysicalDeviceMemoryProperties}()
    driver.memory_properties(choice.physical,properties)
    t.memory_types = [properties[].memoryTypes[i].propertyFlags for i in 1:Int(properties[].memoryTypeCount)]
    priority = Float32[1]
    queues = [VkDeviceQueueCreateInfo(VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,C_NULL,0,t.family,1,pointer(priority))]
    features = Ref(VkPhysicalDeviceFeatures((UInt32(name === :shaderFloat64) for name in fieldnames(VkPhysicalDeviceFeatures))...))
    swapchain_extension = "VK_KHR_swapchain"
    extensions = isnothing(window) ? Cstring[] : Cstring[pointer(swapchain_extension)]
    GC.@preserve priority queues features extensions swapchain_extension begin
        info = VkDeviceCreateInfo(VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,C_NULL,0,1,pointer(queues),0,C_NULL,
            length(extensions),pointer(extensions),refptr(features))
        t.device = create_handle(VkDevice,driver.create_device,choice.physical,Ref(info))
    end
    queue = Ref{VkQueue}(C_NULL)
    driver.get_queue(t.device,t.family,0,queue)
    queue[] != C_NULL || error("Vulkan device did not return its requested queue")
    return t.queue = queue[]
end

"""
    allocate_memory(t,requirements,flags)

Allocate memory compatible with a Vulkan buffer or image and the required property flags.
"""
allocate_memory(t,requirements,flags) = allocate_memory(t,requirements,flags,vkAllocateMemory)

"""
    allocate_memory(t, requirements, flags, allocate)

Find the first allowed memory type that has all requested property flags,
then request the required byte size. The caller owns the returned allocation.
"""
function allocate_memory(t,requirements,flags,allocate)
    index = findfirst(eachindex(t.memory_types)) do i
        !iszero(requirements.memoryTypeBits & (UInt32(1)<<(i-1))) && (t.memory_types[i] & flags) == flags
    end
    isnothing(index) && throw(ArgumentError("Vulkan device lacks the required memory type"))
    info = VkMemoryAllocateInfo(VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,C_NULL,requirements.size,index-1)
    return create_handle(VkDeviceMemory,allocate,t.device,Ref(info))
end

"""
    BUFFER_DRIVER

Native buffer creation, memory acquisition, mapping and release operations.
"""
const BUFFER_DRIVER = (;create=vkCreateBuffer,requirements=vkGetBufferMemoryRequirements,
    allocate=vkAllocateMemory,bind=vkBindBufferMemory,map=vkMapMemory,
    unmap=vkUnmapMemory,destroy=vkDestroyBuffer,free=vkFreeMemory)

"""
    alloc_buffer(t,bytes,usage;host=false)

Allocate and bind a buffer. Map host-coherent buffers for the duration of the allocation.
"""
alloc_buffer(t,bytes,usage;host=false) = alloc_buffer(t,bytes,usage,BUFFER_DRIVER;host)

"""
    alloc_buffer(t, bytes, usage, driver; host=false)

Allocate and bind a buffer for the requested byte length and usage flags.
Map host-coherent memory when `host` is true. Release acquired handles and
propagate errors if a later step fails.
"""
function alloc_buffer(t,bytes,usage,driver;host=false)
    if !iszero(usage & VK_BUFFER_USAGE_STORAGE_BUFFER_BIT)
        0 < bytes <= t.max_storage_bytes || throw(ArgumentError("Vulkan storage buffer exceeds device range"))
    end
    info = VkBufferCreateInfo(VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,C_NULL,0,bytes,usage,VK_SHARING_MODE_EXCLUSIVE,0,C_NULL)
    handle = create_handle(VkBuffer,driver.create,t.device,Ref(info))
    memory = VkDeviceMemory(C_NULL)
    try
        requirements = Ref{VkMemoryRequirements}()
        driver.requirements(t.device,handle,requirements)
        flags = host ? VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT : UInt32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)
        memory = allocate_memory(t,requirements[],flags,driver.allocate)
        checked(driver.bind(t.device,handle,memory,0),:vkBindBufferMemory)
        mapped = Ref{Ptr{Cvoid}}(C_NULL)
        host && checked(driver.map(t.device,memory,0,bytes,0,mapped),:vkMapMemory)
        return Buffer(handle,memory,mapped[],bytes,requirements[].size)
    catch
        driver.destroy(t.device,handle,C_NULL)
        memory != C_NULL && driver.free(t.device,memory,C_NULL)
        rethrow()
    end
end

"""
    free_buffer(device,b)

Unmap a buffer and release its handle before freeing the bound memory.
"""
free_buffer(device,b) = free_buffer(device,b,BUFFER_DRIVER)

"""
    free_buffer(device, b, driver)

Release a mapping, buffer and memory in that order. Empty slots need no
driver calls.
"""
function free_buffer(device,b,driver)
    b.handle == C_NULL && return
    b.mapped != C_NULL && driver.unmap(device,b.memory)
    driver.destroy(device,b.handle,C_NULL)
    driver.free(device,b.memory,C_NULL)
end

"""
    PIPELINE_DRIVER

Vulkan entry points for creating compute descriptors, shader modules,
pipelines, command buffers, fences and query pools.
"""
const PIPELINE_DRIVER = (;create_set_layout=vkCreateDescriptorSetLayout,
    create_layout=vkCreatePipelineLayout,create_descriptors=vkCreateDescriptorPool,
    allocate_descriptors=vkAllocateDescriptorSets,compile=compile_program,
    create_shader=vkCreateShaderModule,destroy_shader=vkDestroyShaderModule,
    create_pipeline=vkCreateComputePipelines,create_pool=vkCreateCommandPool,
    allocate_commands=vkAllocateCommandBuffers,create_fence=vkCreateFence,
    create_queries=vkCreateQueryPool,destroy_queries=vkDestroyQueryPool)

"""
    setup_pipeline!(t, program, driver=PIPELINE_DRIVER)

Construct descriptors and command resources for the standard or streamed
compute pipeline. Release the temporary shader module even if pipeline
creation fails. The target owns all remaining handles.
"""
function setup_pipeline!(t,program,driver=PIPELINE_DRIVER)
    storage = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER
    count = t.atlas_layout.streamed ? 6 : 4
    bindings = [VkDescriptorSetLayoutBinding(i,storage,1,VK_SHADER_STAGE_COMPUTE_BIT,C_NULL) for i in 0:count-1]
    GC.@preserve bindings begin
        info = VkDescriptorSetLayoutCreateInfo(VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,C_NULL,0,length(bindings),pointer(bindings))
        t.set_layout = create_handle(VkDescriptorSetLayout,driver.create_set_layout,t.device,Ref(info))
    end
    layouts = [t.set_layout,t.set_layout]
    ranges = [VkPushConstantRange(VK_SHADER_STAGE_COMPUTE_BIT,0,sizeof(Backend.QueueKernel.DrawPass))]
    GC.@preserve layouts ranges begin
        info = VkPipelineLayoutCreateInfo(VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,C_NULL,0,1,pointer(layouts),1,pointer(ranges))
        t.layout = create_handle(VkPipelineLayout,driver.create_layout,t.device,Ref(info))
        sizes = [VkDescriptorPoolSize(storage,2count)]
        GC.@preserve sizes begin
            pool = VkDescriptorPoolCreateInfo(VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,C_NULL,0,2,1,pointer(sizes))
            t.descriptors = create_handle(VkDescriptorPool,driver.create_descriptors,t.device,Ref(pool))
        end
        allocate = VkDescriptorSetAllocateInfo(VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,C_NULL,t.descriptors,2,pointer(layouts))
        descriptors = Vector{VkDescriptorSet}(undef,2)
        checked(driver.allocate_descriptors(t.device,Ref(allocate),descriptors),:vkAllocateDescriptorSets)
        t.queue_slots = (QueueSlot(descriptor=descriptors[1]),QueueSlot(descriptor=descriptors[2]))
        t.descriptor = descriptors[1]
    end
    code = driver.compile(program)
    shader = GC.@preserve code begin
        info = VkShaderModuleCreateInfo(VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,C_NULL,0,sizeof(code),pointer(code))
        create_handle(VkShaderModule,driver.create_shader,t.device,Ref(info))
    end
    try
        entry = "main"
        GC.@preserve entry begin
            stage = VkPipelineShaderStageCreateInfo(VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO,C_NULL,0,
                VK_SHADER_STAGE_COMPUTE_BIT,shader,pointer(entry),C_NULL)
            info = VkComputePipelineCreateInfo(VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,C_NULL,0,stage,t.layout,C_NULL,-1)
            t.pipeline = create_handle(VkPipeline,driver.create_pipeline,t.device,C_NULL,1,Ref(info))
        end
    finally
        driver.destroy_shader(t.device,shader,C_NULL)
    end
    for si in 1:2
        slot = t.queue_slots[si]
        info = VkCommandPoolCreateInfo(VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,C_NULL,0,t.family)
        slot.pool = create_handle(VkCommandPool,driver.create_pool,t.device,Ref(info))
        cmd = Ref{VkCommandBuffer}()
        allocate = VkCommandBufferAllocateInfo(VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,C_NULL,slot.pool,VK_COMMAND_BUFFER_LEVEL_PRIMARY,1)
        checked(driver.allocate_commands(t.device,Ref(allocate),cmd),:vkAllocateCommandBuffers)
        slot.command = cmd[]
        fence = VkFenceCreateInfo(VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,C_NULL,0)
        slot.fence = create_handle(VkFence,driver.create_fence,t.device,Ref(fence))
    end
    _sync_slot!(t,1)
    if t.valid_bits>0
        reserve_draw_queries!(t,2,driver)
    end
end

"""
    TARGET_DRIVER

Native operations for opening and closing a queue target and its owned
device, buffer, pipeline, and window resources.
"""
const TARGET_DRIVER = (;device=DEVICE_OPEN_DRIVER,pipeline=PIPELINE_DRIVER,
    buffer=BUFFER_DRIVER,swapchain=SWAPCHAIN_DRIVER,
    wait_idle=vkDeviceWaitIdle,destroy_query_pool=vkDestroyQueryPool,
    destroy_fence=vkDestroyFence,destroy_pool=vkDestroyCommandPool,
    destroy_descriptors=vkDestroyDescriptorPool,destroy_pipeline=vkDestroyPipeline,
    destroy_layout=vkDestroyPipelineLayout,destroy_set_layout=vkDestroyDescriptorSetLayout,
    destroy_device=vkDestroyDevice,destroy_surface=vkDestroySurfaceKHR,destroy_instance=vkDestroyInstance)

"""
    open_target(selector, size; program=nothing, window=nothing, source_pool=:standard, profile_passes=false, driver=TARGET_DRIVER)

Open an independent device and double-buffered target. Startup only acquires
resources. A failed open releases them and returns the window lease before
propagating the error.
"""
function open_target(selector,size;program=nothing,window=nothing,source_pool=:standard,profile_passes=false,
                     driver=TARGET_DRIVER)
    t = Target(;size,source_pool,profile_passes,scope_damage=isnothing(program))
    try
        open_device!(t,selector,window,driver.device)
        all(size .<= t.dispatch_extent) || throw(ArgumentError("extent exceeds the Vulkan device dispatch limit"))
        setup_pipeline!(t,isnothing(program) ? draw_program(;t.atlas_layout.streamed) : program,driver.pipeline)
        storage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
        for s in t.queue_slots
            s.plan = alloc_buffer(t,Packed.RECORD_BYTES,storage,driver.buffer;host=true)
            s.offsets = alloc_buffer(t,sizeof(t.banks),storage,driver.buffer;host=true)
        end
        _sync_slot!(t,1)
        t.atlas = alloc_buffer(t,max(4,4t.atlas_layout.words),ATLAS_USAGE,driver.buffer)
        if t.atlas_layout.streamed
            for i in eachindex(t.page_buffers)
                buffer = alloc_buffer(t,4Backend.STREAM_BUFFER_WORDS,ATLAS_USAGE,driver.buffer)
                t.page_buffers = Base.setindex(t.page_buffers,buffer,i)
            end
        end
        output_usage = storage|VK_BUFFER_USAGE_TRANSFER_SRC_BIT|VK_BUFFER_USAGE_TRANSFER_DST_BIT
        t.output = (alloc_buffer(t,4prod(size),output_usage,driver.buffer;host=true),EMPTY_BUFFER)
        t.output = (t.output[1],alloc_buffer(t,4prod(size),output_usage,driver.buffer;host=true))
        return t
    catch
        release!(t,driver;drain=false)
        rethrow()
    end
end

"""
    check_open(t)

Require an open target on its creating thread.
"""
function check_open(t)
    t.owner == Threads.threadid() || throw(ArgumentError("Vulkan queue belongs to another thread"))
    t.device != C_NULL || throw(ArgumentError("Vulkan queue is closed"))
    t.device_lost && throw(ArgumentError("Vulkan device was lost; close and reopen the surface"))
end

"""
    release!(t, driver=TARGET_DRIVER; drain=true)

Drain submitted work and destroy the target's native handles in dependency
order. Failed startup can skip the device wait because it acquired resources
without submitting queue work. A failed device wait leaves the target open
for retry unless the device was lost.
"""
function release!(t,driver=TARGET_DRIVER;drain=true)
    t.owner == Threads.threadid() || throw(ArgumentError("Vulkan queue belongs to another thread"))
    t.recording && throw(ArgumentError("Vulkan draw is recording"))
    if t.device != C_NULL
        if drain
            status = driver.wait_idle(t.device)
            status in (VK_SUCCESS,VK_ERROR_DEVICE_LOST) || checked(status,:vkDeviceWaitIdle)
        end
        if t.pending !== nothing
            t.pending.state = :cancelled
            t.pending.candidate = nothing
            t.pending = nothing
        end
        !isnothing(t.window) && free_window_device!(t,driver.swapchain)
        slots = t.queue_slots
        if slots !== nothing
            for s in slots
                for buffer in (s.staging,s.offsets,s.plan)
                    free_buffer(t.device,buffer,driver.buffer)
                end
            end
            for buffer in (t.output...,t.replacement_atlas,t.atlas,t.page_buffers...)
                free_buffer(t.device,buffer,driver.buffer)
            end
            for s in slots
                s.queries != C_NULL && driver.destroy_query_pool(t.device,s.queries,C_NULL)
                s.fence != C_NULL && driver.destroy_fence(t.device,s.fence,C_NULL)
                s.pool != C_NULL && driver.destroy_pool(t.device,s.pool,C_NULL)
                s.in_flight = false
            end
            t.queries != C_NULL && driver.destroy_query_pool(t.device,t.queries,C_NULL)
            for (destroy,handle) in ((driver.destroy_descriptors,t.descriptors),(driver.destroy_pipeline,t.pipeline),
                    (driver.destroy_layout,t.layout),(driver.destroy_set_layout,t.set_layout))
                handle != C_NULL && destroy(t.device,handle,C_NULL)
            end
            t.queue_slots = nothing
        else
            for buffer in (t.staging,t.output...,t.replacement_atlas,t.atlas,t.page_buffers...,t.offsets,t.plan)
                free_buffer(t.device,buffer,driver.buffer)
            end
            for (destroy,handle) in ((driver.destroy_query_pool,t.queries),(driver.destroy_fence,t.fence),
                    (driver.destroy_pool,t.pool),(driver.destroy_descriptors,t.descriptors),(driver.destroy_pipeline,t.pipeline),
                    (driver.destroy_layout,t.layout),(driver.destroy_set_layout,t.set_layout))
                handle != C_NULL && destroy(t.device,handle,C_NULL)
            end
        end
        driver.destroy_device(t.device,C_NULL)
        t.device = t.queue = t.command = C_NULL
        t.pool = t.fence = t.queries = C_NULL
        t.query_capacity = 0
        t.pass_timings = nothing
        t.set_layout = t.layout = t.pipeline = t.descriptor = t.descriptors = C_NULL
        t.plan = t.offsets = t.atlas = t.replacement_atlas = t.staging = EMPTY_BUFFER
        t.output = t.page_buffers = (EMPTY_BUFFER,EMPTY_BUFFER)
        t.bound_handles = (C_NULL,C_NULL,C_NULL,C_NULL,C_NULL,C_NULL)
        t.active_slot = 1
        t.workspace = Packed.FrameCurves.Workspace()
        foreach(Vellum._releaseTextValue!,values(t.text_cache.entries))
        t.text_cache = Vellum._CapturedTextCache(t.text_cache.budget)
        empty!(t.outline_cache)
        t.last_frame = nothing
        t.last_move = nothing
        t.in_flight = false
    end
    if !isnothing(t.window)
        w = t.window
        w.surface != C_NULL && driver.destroy_surface(t.instance,w.surface,C_NULL)
        lock(window_lock) do
            delete!(leased_windows,w.host)
        end
        t.window = nothing
    end
    if t.instance != C_NULL
        driver.destroy_instance(t.instance,C_NULL)
        t.instance = C_NULL
    end
    t.sources = Packed.RasterPages.EMPTY
    t.shapes = Packed.FrameCurves.EMPTY_SHAPES
    return nothing
end
