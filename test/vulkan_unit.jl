module VulkanUnitTests

using Test, Vellum
import VulkanCore
using VulkanCore.LibVulkan

const Backend = Vellum.VulkanBackend
const GL = Vellum.OpenGLBackend
const Ext = Backend.queue_extension()

"""Construct numeric Vulkan fixture fields, zeroing scalar and array fields that are absent."""
zero_field(::Type{T}) where T<:Number = zero(T)
zero_field(::Type{NTuple{N,T}}) where {N,T} = ntuple(_ -> zero_field(T),N)
fixture_fields(::Type{T};kwargs...) where T =
    T((haskey(kwargs,name) ? kwargs[name] : zero_field(fieldtype(T,name)) for name in fieldnames(T))...)

"""Supply typed physical-device properties without invoking an actual driver."""
function properties(name,kind,vendor,product;bindings=6,range=Backend.MAX_ATLAS_BYTES,
                    counts=(2048,2048,1),period=0.25f0,version=0)
    limits = fixture_fields(VkPhysicalDeviceLimits;
        maxPerStageResources=bindings,maxPerStageDescriptorStorageBuffers=bindings,
        maxDescriptorSetStorageBuffers=bindings,maxStorageBufferRange=range,
        maxComputeWorkGroupCount=counts,timestampPeriod=period)
    raw_name = codeunits(name)
    name_field = ntuple(i -> i <= length(raw_name) ? Cchar(raw_name[i]) : Cchar(0),256)
    return VkPhysicalDeviceProperties(0,version,vendor,product,kind,name_field,
        ntuple(_ -> UInt8(0),16),limits,fixture_fields(VkPhysicalDeviceSparseProperties))
end

"""Supply one count/query pair and record device enumeration retries and surface probes."""
function device_probe(available,catalog,surface;retry=false,present_result=VK_SUCCESS)
    enumeration = Symbol[]
    checks = Tuple{VkPhysicalDevice,Int}[]
    function enumerate(_,count,out)
        count[] = length(available)
        if out == C_NULL
            push!(enumeration,:count)
            return VK_SUCCESS
        end
        push!(enumeration,:devices)
        retry && Base.count(==(:devices),enumeration) == 1 && return VK_INCOMPLETE
        copyto!(out,available)
        return VK_SUCCESS
    end
    properties(device,out) = (out[] = catalog[device].properties)
    features(device,out) =
        (out[] = fixture_fields(VkPhysicalDeviceFeatures;shaderFloat64=UInt32(catalog[device].float64)))
    function families(device,count,out)
        values = catalog[device].families
        count[] = length(values)
        out == C_NULL || copyto!(out,values)
        return nothing
    end
    function present(device,index,seen_surface,supported)
        @test seen_surface == surface
        push!(checks,(device,Int(index)))
        supported[] = index in catalog[device].present
        return present_result
    end
    return (;probe=(;enumerate,properties,features,families,present),enumeration,checks)
end

"""Exercise ordinary device admission against incomplete and unsupported Vulkan inventories."""
function check_device_selection()
    integrated,small,slow,no_queue,restricted = VkPhysicalDevice.(1:5)
    discrete = VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU
    family(flags,count,bits) = VkQueueFamilyProperties(flags,count,bits,VkExtent3D(1,1,1))
    compute,present = VK_QUEUE_COMPUTE_BIT,VK_QUEUE_GRAPHICS_BIT
    catalog = Dict(
        integrated => (;properties=properties("Integrated",VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU,0x8086,1),
            float64=true,families=[family(present,1,32),family(compute,1,48),family(compute|present,1,40)],present=(2,)),
        small => (;properties=properties("Discrete",discrete,0x1002,2;bindings=4),
            float64=true,families=[family(compute|present,1,64)],present=()),
        slow => (;properties=properties("No double precision",discrete,0x1002,3),
            float64=false,families=[family(compute,1,32)],present=()),
        no_queue => (;properties=properties("No idle compute queue",discrete,0x10de,4),
            float64=true,families=[family(compute,0,64)],present=()),
        restricted => (;properties=properties("Small storage range",discrete,0x1002,5;range=16),
            float64=true,families=[family(compute,1,32)],present=()),
    )
    instance,surface = VkInstance(UInt(0x31)),VkSurfaceKHR(UInt(0x32))
    available = [integrated,small,slow,no_queue]
    driver = device_probe(available,catalog,surface;retry=true)
    choice = Ext.select_device(instance,:auto,C_NULL,driver.probe)
    @test driver.enumeration == [:count,:devices,:count,:devices]
    @test choice.physical == small && choice.family == 0 && choice.bits == 64
    @test isempty(driver.checks)
    @test Ext.device_name(choice.props) == "Discrete"
    streamed = Ext.select_device(instance,:auto,C_NULL,driver.probe;streamed=true)
    @test streamed.physical == integrated && streamed.family == 1 && streamed.bits == 48
    @test Ext.select_device(instance,(0x1002,2),C_NULL,driver.probe).physical == small
    @test_throws "shaderFloat64" Ext.select_device(instance,(0x1002,3),C_NULL,driver.probe)
    @test_throws "four storage bindings" Ext.select_device(instance,:nvidia,C_NULL,driver.probe)
    @test_throws "six storage bindings" Ext.select_device(instance,:amd,C_NULL,driver.probe;streamed=true)
    shown = Ext.select_device(instance,:auto,surface,driver.probe)
    @test shown.physical == integrated && shown.family == 2 && shown.bits == 40
    @test driver.checks == [(integrated,2),(small,0)]
    push!(available,restricted)
    @test_throws "more than one Vulkan device" Ext.select_device(instance,:amd,C_NULL,driver.probe)
    @test Ext.select_device(instance,:auto,C_NULL,driver.probe;streamed=true).physical == integrated
    lost = device_probe([integrated],catalog,surface;present_result=VK_ERROR_SURFACE_LOST_KHR)
    @test_throws Ext.VulkanLoss Ext.select_device(instance,:auto,surface,lost.probe)
    empty!(available)
    @test_throws "no physical devices" Ext.select_device(instance,:auto,C_NULL,driver.probe)
end

"""Provide deterministic buffer driver events and one selected acquisition failure."""
function buffer_driver(bytes,events,failure)
    result(operation) = operation === failure ? VK_ERROR_OUT_OF_HOST_MEMORY : VK_SUCCESS
    handle,memory = VkBuffer(UInt(0x41)),VkDeviceMemory(UInt(0x42))
    function create(_,info,allocator,out)
        push!(events,:create)
        @test info[].size == length(bytes) && allocator == C_NULL
        failure === :create || (out[] = handle)
        return result(:create)
    end
    function requirements(_,buffer,out)
        push!(events,:requirements)
        @test buffer == handle
        out[] = VkMemoryRequirements(64,16,0x06)
    end
    function allocate(_,info,allocator,out)
        push!(events,(:allocate,Int(info[].memoryTypeIndex)))
        @test info[].allocationSize == 64 && allocator == C_NULL
        failure === :allocate || (out[] = memory)
        return result(:allocate)
    end
    function bind(_,buffer,allocation,offset)
        push!(events,:bind)
        @test buffer == handle && allocation == memory && offset == 0
        return result(:bind)
    end
    function map_buffer(_,allocation,offset,count,flags,out)
        push!(events,:map)
        @test allocation == memory && offset == 0 && count == length(bytes) && flags == 0
        failure === :map || (out[] = pointer(bytes))
        return result(:map)
    end
    function unmap(_,allocation)
        @test allocation == memory
        push!(events,:unmap)
    end
    function destroy(_,buffer,allocator)
        @test buffer == handle && allocator == C_NULL
        push!(events,:destroy)
    end
    function free(_,allocation,allocator)
        @test allocation == memory && allocator == C_NULL
        push!(events,:free)
    end
    return (;create,requirements,allocate,bind,map=map_buffer,unmap,destroy,free)
end

"""Check failed allocation unwind and bounded mapped writes with distinct resources."""
function check_buffer_lifecycle()
    coherent = UInt32(VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT|VK_MEMORY_PROPERTY_HOST_COHERENT_BIT)
    local_memory = UInt32(VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT)
    t = Ext.Target(size=(2,2),device=VkDevice(UInt(0x21)),max_storage_bytes=64,
                   memory_types=[coherent,coherent,local_memory])
    bytes = fill(UInt8(0x55),32)
    events = Any[]
    usage = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT
    driver = buffer_driver(bytes,events,:none)
    @test_throws "exceeds device range" Ext.alloc_buffer(t,65,usage,driver)
    @test isempty(events)
    for (failure,expected) in (
        (:create,[:create]),
        (:allocate,[:create,:requirements,(:allocate,1),:destroy]),
        (:bind,[:create,:requirements,(:allocate,1),:bind,:destroy,:free]),
        (:map,[:create,:requirements,(:allocate,1),:bind,:map,:destroy,:free]),
    )
        empty!(events)
        @test_throws "VK_ERROR_OUT_OF_HOST_MEMORY" Ext.alloc_buffer(t,32,usage,buffer_driver(bytes,events,failure);host=true)
        @test events == expected
    end
    empty!(events)
    memory_types = t.memory_types
    t.memory_types = [coherent,local_memory,local_memory]
    @test_throws "required memory type" Ext.alloc_buffer(t,32,usage,driver;host=true)
    @test events == [:create,:requirements,:destroy]
    t.memory_types = memory_types
    empty!(events)
    GC.@preserve bytes begin
        buffer = Ext.alloc_buffer(t,32,usage,driver;host=true)
        @test buffer.bytes == 32 && buffer.allocation_bytes == 64
        @test buffer.mapped == pointer(bytes)
        try
            @test_throws "mapped write exceeds" Ext.write_buffer!(buffer,31,UInt8[1,2])
            @test_throws "mapped write exceeds" Ext.write_buffer!(buffer,0,UInt8[1,2],1,2)
            @test all(==(0x55),bytes)
            Ext.write_buffer!(buffer,4,UInt8[1,2,3,4],1,2)
            @test bytes[5:6] == [2,3] && bytes[4] == bytes[7] == 0x55
        finally
            Ext.free_buffer(t.device,buffer,driver)
        end
    end
    @test events == [:create,:requirements,(:allocate,1),:bind,:map,:unmap,:destroy,:free]
    empty!(events)
    buffer = Ext.alloc_buffer(t,32,usage,driver)
    @test buffer.mapped == C_NULL
    Ext.free_buffer(t.device,buffer,driver)
    Ext.free_buffer(t.device,Ext.EMPTY_BUFFER,driver)
    @test events == [:create,:requirements,(:allocate,2),:bind,:destroy,:free]
end

"""Exercise command acceptance, including errors before and during queue submission."""
function check_queue_acceptance()
    t = Ext.Target(size=(2,2),command=VkCommandBuffer(UInt(0x61)),device=VkDevice(UInt(0x62)),
                   queue=VkQueue(UInt(0x63)),fence=VkFence(UInt(0x64)))
    events = Symbol[]
    failure = Ref(:end)
    function end_command(command)
        push!(events,:end)
        @test command == t.command
        return failure[] === :end ? VK_ERROR_OUT_OF_DEVICE_MEMORY : VK_SUCCESS
    end
    function reset_fences(device,count,fence)
        push!(events,:reset)
        @test device == t.device && count == 1 && fence[] == t.fence
        return failure[] === :reset ? VK_ERROR_OUT_OF_DEVICE_MEMORY : VK_SUCCESS
    end
    function submit(queue,count,info,fence)
        push!(events,:submit)
        @test queue == t.queue && count == 1 && fence == t.fence
        @test info[].commandBufferCount == 1 && unsafe_load(info[].pCommandBuffers) == t.command
        return failure[] === :submit ? VK_ERROR_OUT_OF_DEVICE_MEMORY : VK_SUCCESS
    end
    for (step,expected) in ((:end,[:end]),(:reset,[:end,:reset]),(:submit,[:end,:reset,:submit]))
        failure[] = step
        empty!(events)
        @test_throws "VK_ERROR_OUT_OF_DEVICE_MEMORY" Ext.enqueue_queue_commands!(t,submit,end_command,reset_fences)
        @test events == expected && !t.in_flight
    end
    failure[] = :none
    empty!(events)
    Ext.enqueue_queue_commands!(t,submit,end_command,reset_fences)
    @test events == [:end,:reset,:submit] && t.in_flight
    @test_throws "VK_ERROR_OUT_OF_DEVICE_MEMORY" Ext.retire!(t,Returns(VK_ERROR_OUT_OF_DEVICE_MEMORY))
    @test t.in_flight
    Ext.retire!(t,Returns(VK_SUCCESS))
    @test !t.in_flight
end

"""Stage one real packed image in mapped memory without accepting a device transfer."""
function check_combined_staging()
    image = Image(2,2,UInt8[255,0,0,255,0,255,0,255,0,0,255,255,255,255,255,255])
    backend = Backend.QueueBackend()
    frame = drawing(size=(4,4)) do edit
        configure!(edit;sampling=:nearest)
        draw_image!(edit,resource!(edit,image),(0,0,2,2))
    end
    plan = prepare(backend,frame)
    try
        t = Ext.Target(size=(4,4),device=VkDevice(UInt(0x65)))
        packed = GL.pack_frame(plan,t.size,t.sources)
        layout = Backend.atlas_for_sources(t.atlas_layout,packed.assets.dense)
        bytes = fill(UInt8(0xaa),32)
        next_stage(args...) = error("combined upload unexpectedly requested a queue submission")
        GC.@preserve bytes begin
            t.staging = Ext.Buffer(VkBuffer(UInt(0x66)),C_NULL,pointer(bytes),length(bytes),64)
            buffers = (t.atlas,t.page_buffers...)
            overwritten = BitSet()
            @test_throws InterruptException Ext.stage_queue_uploads!(t,plan,packed.assets,buffers,
                layout,next_stage,Returns(true),nothing,overwritten)
            @test all(==(0xaa),bytes) && t.staging_peak == 0
            @test_throws InterruptException Ext.submit_draw!(t,plan;cancelled=Returns(true))
            @test !t.recording && !t.in_flight && t.pending === nothing
            staged = Ext.stage_queue_uploads!(t,plan,packed.assets,buffers,
                layout,next_stage,Returns(false),nothing,overwritten)
            @test staged.staged == 16 && staged.transferred == 0 && t.staging_peak == 16
            @test bytes[1:16] == image.data && all(==(0xaa),bytes[17:end])
            @test only(staged.regions[1]).srcOffset == 0
            @test only(staged.regions[1]).size == 16
            @test staged.banks[1] == 1 && iszero(t.banks[1])
            @test isempty(overwritten) && isempty(staged.writes)
            @test t.uploaded == 0 && !t.in_flight
            t.sources = packed.assets
            resident = Ext.stage_queue_uploads!(t,plan,packed.assets,buffers,
                layout,next_stage,Returns(false),nothing,overwritten)
            @test resident.staged == 0 && all(isempty,resident.regions)
        end
    finally
        close(plan)
    end
end

"""Make mapped CPU buffers act as unpublished and published output for fence unit tests."""
function check_publication()
    pixels = [repeat(UInt8[255,0,0,255],4),repeat(UInt8[0,0,255,255],4)]
    meta = Vellum.ImageMetadata(4,4;storage=:tiled)
    pages = GL.RasterPages
    active,inactive = [pages.TileKey(Vellum.RasterReference(7,i,1,meta),0,0) for i in 1:2]
    t = Ext.Target(size=(2,2),device=VkDevice(UInt(0x71)),published=1,revision=1,frames=1,
                   valid_bits=8,period_ns=2.0,ticks=(UInt64(253),UInt64(4)),dispatch_extent=(1024,1024))
    t.sources = pages.Resident(t.sources.dense,Dict(active=>0),Dict(active=>0,inactive=>1),UInt16[0,1],true)
    surface = Backend.QueueSurface(Backend.QueueBackend(),t)
    function pending()
        candidate = (;index=2,banks=copy(t.banks),layout=t.atlas_layout,
            assets=Backend.empty_queue_sources(),shapes=t.shapes,bytes=16,revision=UInt64(2),frame=nothing,
            move=nothing,overwritten=BitSet([1]))
        t.in_flight = true
        token = Backend.QueueSubmission(t,candidate,:pending)
        t.pending = token
        return token
    end
    GC.@preserve pixels begin
        t.output = Tuple(Ext.Buffer(C_NULL,C_NULL,pointer(bytes),length(bytes),64) for bytes in pixels)
        @test readback(surface).data == pixels[1]
        @test Backend.statistics(surface).gpu_ns == 14.0
        @test Backend.device_limits(surface).extent == (1024,1024)
        @test Backend.raster_statistics(surface).resident_pages == 1
        @test Backend.page_cache_statistics(surface).inactive == 1
        @test Backend.allocation_statistics(surface).allocated_buffer_bytes == 128
        @test Backend.upload_staging_statistics(surface).capacity_bytes == 0
        @test Backend.transfer_statistics(surface).gpu_ns == 14.0
        candidate = pending()
        for timeout in (-1,Inf,NaN,big(typemax(UInt64)))
            @test_throws ArgumentError wait(candidate;timeout)
        end
        @test candidate.state === :pending && t.pending === candidate
        @test !Ext.advance!(candidate,UInt64(0);wait_fences=Returns(VK_TIMEOUT))
        @test_throws "VK_ERROR_OUT_OF_DEVICE_MEMORY" Ext.advance!(candidate,UInt64(0);
            wait_fences=Returns(VK_ERROR_OUT_OF_DEVICE_MEMORY))
        @test candidate.state === :pending && t.pending === candidate && t.in_flight
        @test readback(surface).data == pixels[1]
        cancel!(candidate)
        @test candidate.state === :cancelled && t.pending === nothing && t.in_flight
        @test !haskey(t.sources.cached,inactive) && haskey(t.sources.pages,active)
        @test readback(surface).data == pixels[1]
        Ext.retire!(t,Returns(VK_SUCCESS))

        candidate = pending()
        @test Ext.advance!(candidate,UInt64(0);wait_fences=Returns(VK_SUCCESS))
        @test wait(candidate;timeout=0) === candidate
        @test completed(candidate) && t.frames == 2 && t.revision == 2
        @test readback(surface).data == pixels[2] && t.committed == 16
        candidate = pending()
        @test_throws Ext.VulkanLoss Ext.advance!(candidate,UInt64(0);wait_fences=Returns(VK_ERROR_DEVICE_LOST))
        @test candidate.state === :failed && candidate.candidate === nothing && t.pending === nothing
        @test_throws "device was lost" readback(surface)
    end
    t.device = C_NULL
    close(surface)
    @test_throws "queue is closed" readback(surface)
end

include("vulkan_wsi_unit.jl")
include("vulkan_device_unit.jl")
include("vulkan_submission_unit.jl")
include("vulkan_scene_unit.jl")
include("vulkan_facade_unit.jl")
include("queue_shader_lowering.jl")

@testset "Vulkan driver-independent admission and recovery" begin
    @testset "Julia draw kernel lowering and Shaderc compilation" DrawShaderTests.check_lowering(Ext)
    @testset "Device inventory" check_device_selection()
    @testset "Owned queue Julia interface" check_queue_facade()
    @testset "Frame move hint requests" check_request_move()
    @testset "Startup and device ownership" check_device_startup()
    @testset "Buffer rollback" check_buffer_lifecycle()
    @testset "Queue acceptance" check_queue_acceptance()
    @testset "Combined upload staging" check_combined_staging()
    @testset "Fence publication" check_publication()
    @testset "Draw recording and atlas publication" check_draw_submission()
    @testset "Split source transfers" check_split_submission()
    @testset "Double-buffered queue slots" check_double_buffered_slots()
    @testset "Window lease" check_window_lease()
    @testset "Swapchain allocation and rollback" check_swapchain_lifecycle()
    @testset "Win32 surface command" check_win32_surface()
    @testset "X11 and Wayland surface commands" check_unix_surface_commands()
    @testset "Window transfer command recording" check_window_command_recording()
    @testset "Window presentation" check_window_presentation()
    @testset "Window presentation semaphores" check_wsi_semaphores()
    @testset "Wayland scale commit" check_wayland_scale_submission()
    @testset "Indexed scene startup and fence publication" begin
        Ext.load_scene_pipeline!()
        Base.invokelatest(check_native_scene_publication)
    end
end

end
