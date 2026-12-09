"""Raise ArgumentError if the caller is outside the backend's driver-owning thread."""
function require_owner(backend::SceneVulkan)
    Threads.threadid() == backend.owner || throw(ArgumentError("use the Vulkan scene on its owner thread"))
    return nothing
end

"""Resolve a required bridge entry point or raise ArgumentError before allocating native resources."""
function scene_call(library::Ptr{Cvoid}, name::Symbol)
    address = Libdl.dlsym_e(library,Symbol("vetra_vulkan_scene_",name))
    address != C_NULL || throw(ArgumentError("rebuild the Vulkan bridge with scene $name support"))
    return address
end

"""
    make_scene_surface(backend::SceneVulkan, (width, height); overlay=nothing)

Allocate two native framebuffer slots with color, depth, and object IDs.
An optional `SceneOverlay` with matching physical dimensions is uploaded
once and composed on the GPU for every completed scene.
Wrong-thread use, missing bridge symbols, or invalid dimensions throw.
Device and driver failures raise an error after releasing partial resources.
"""
make_scene_surface(backend::SceneVulkan,size;overlay::Union{Nothing,SceneOverlay}=nothing,effect=nothing) =
    open_surface(backend,size,overlay,nothing;effect)

"""
    window_surface(backend::SceneVulkan, size, window::WaylandWindow; overlay=nothing)

Open a scene target that borrows a live Wayland window. Call `submit!` and
`wait` for the first frame, then `VulkanBackend.present!` with the window's
physical extent. The host owns window events and keeps the native handles
alive until the target closes. Size, ownership, device, and exclusive
window borrowing errors propagate.
"""
function window_surface(backend::SceneVulkan,size,window::VulkanBackend.WaylandWindow;
                        overlay::Union{Nothing,SceneOverlay}=nothing,effect=nothing)
    return open_surface(backend,size,overlay,window;effect)
end

"""
    open_surface(backend::SceneVulkan, size, overlay, window; resolve=scene_call)

Validate the extent and native ABI before opening a plain or configured target.
The bridge resolver receives the loaded library and the operation name.
"""
function open_surface(backend::SceneVulkan,size,overlay,window;resolve=scene_call,effect=nothing)
    require_owner(backend)
    length(size) == 2 && all(n -> n isa Integer && 1 <= n <= MAX_EDGE,size) ||
        limit("scene target dimensions exceed limits")
    width,height = Int.(size)
    overlay === nothing || overlay.size == (width,height) || invalid("scene overlay does not match target dimensions")
    effect === nothing || effect.vulkan_glsl !== nothing || throw(ArgumentError("scene effect has no Vulkan implementation"))
    if isempty(backend.library)
        native = effect === nothing ? VulkanBackend.queue_call(:open_scene_target,backend,(width,height),overlay,window) :
                                      VulkanBackend.queue_call(:open_scene_target,backend,(width,height),overlay,window,effect)
        return QueueSceneSurface(backend,native)
    end
    effect === nothing || throw(ArgumentError("scene effects are unsupported by the legacy Vulkan bridge"))
    library = Libdl.dlopen(backend.library)
    try
        calls = NamedTuple{NATIVE_OPERATIONS}(map(name -> resolve(library,name),NATIVE_OPERATIONS))
        window_calls = window === nothing ? nothing :
            (present=resolve(library,:present),window_stats=resolve(library,:window_stats))
        if overlay === nothing && window === nothing
            handle = ccall(calls.open,Ptr{Cvoid},(UInt32,UInt32,UInt32,UInt32),
                           width,height,backend.vendor,backend.product)
        else
            display,surface = window === nothing ? (C_NULL,C_NULL) : (window.display,window.surface)
            coverage,annotations,count,background = overlay === nothing ? (C_NULL,C_NULL,0,0) :
                (overlay.coverage.bytes,overlay.annotations.bytes,width*height,overlay.background)
            open = resolve(library,:open_configured)
            handle = ccall(open,Ptr{Cvoid},
                (UInt32,UInt32,UInt32,UInt32,Ptr{Cvoid},Ptr{Cvoid},Ptr{UInt8},Ptr{UInt8},Csize_t,UInt32),
                width,height,backend.vendor,backend.product,display,surface,coverage,annotations,count,background)
        end
        handle != C_NULL || error("the requested Vulkan scene surface could not be opened")
        retained_mask = overlay === nothing ? nothing : overlay.coverage
        return VulkanTarget(backend,(width,height),library,calls,handle,window_calls,retained_mask,
                            Tuple{UInt32,Mesh,Color8}[],0,0,0,true)
    catch
        Libdl.dlclose(library)
        rethrow()
    end
end

"""Reject closed or failed surfaces and foreign-thread calls before entering the driver."""
function require_target(target::VulkanTarget)
    require_owner(target.backend)
    target.handle != C_NULL && target.healthy || stale("Vulkan scene surface is unavailable")
    return nothing
end

"""Pass through success flags. A driver failure retires the target; rejected work raises ModelError."""
function scene_status(target::VulkanTarget, status::Cint, operation)
    status == 0 && return nothing
    if status == 3
        target.healthy = false
        error("Vulkan scene $operation failed")
    end
    status == 4 && throw(ArgumentError("use the Vulkan scene on its native owner thread"))
    stale("Vulkan scene $operation is unavailable")
end

"""Pack resident vertices and zero-based indices. Draw larger IDs first to settle exact depth ties."""
function pack_mesh(objects)
    vertices = VulkanVertex[]
    indices = UInt32[]
    for (id,mesh,color) in sort!(copy(objects);by=first,rev=true)
        offset = length(vertices)
        for point in mesh.positions
            push!(vertices,VulkanVertex(map(Float32,point),color,id))
        end
        for triangle in mesh.triangles, index in triangle
            push!(indices,UInt32(offset+index-1))
        end
    end
    return vertices,indices
end

"""Pack a camera in shader order. Reject clip planes that coincide at shader precision."""
function native_camera(camera::Camera, size)
    values = map(Float32,Scenes.scene_camera(camera,size))
    values[19] < values[20] || invalid("Vulkan clip planes coincide at Float32 precision")
    return values
end

"""
    submit_scene!(backend::SceneVulkan, target, scene::Scene) -> VulkanTicket

Queue a hardware draw in a separate candidate slot. Reuse resident mesh
bytes when the resolved mesh, object IDs and colors match. Call `wait`
to publish and `cancel!` to discard. A foreign backend, stale resource,
occupied target or exceeded limit raises an error before publication.
"""
function submit_scene!(backend::SceneVulkan,target::VulkanTarget,scene::Scene)
    started = time_ns()
    target.backend === backend || invalid("foreign Vulkan scene backend")
    require_target(target)
    target.pending == 0 || stale("Vulkan scene already has a pending draw")
    target.sequence < typemax(UInt64) || limit("scene generation exhausted")
    camera, objects = resolve_scene(scene,backend.faces)
    lens = native_camera(camera,target.size)
    changed = objects != target.mesh
    vertices,indices = changed ? pack_mesh(objects) : (VulkanVertex[],UInt32[])
    prepared = time_ns()
    status = ccall(target.calls.submit,Cint,
        (Ptr{Cvoid},Ref{NTuple{20,Float32}},Ref{Color8},Ptr{VulkanVertex},Csize_t,Ptr{UInt32},Csize_t),
        target.handle,lens,scene.background,vertices,length(vertices),indices,length(indices))
    scene_status(target,status,"submission")
    changed && (target.mesh = objects)
    target.sequence += 1
    target.pending = target.sequence
    return VulkanTicket(target,target.pending,scene.assets.revision,lens[19],lens[20],:pending,
                        prepared-started,time_ns()-prepared,0,0)
end

"""Ordered keys for the fixed native statistics record."""
const VULKAN_STATS = (:renders,:mesh_upload_bytes,:color_read_bytes,:pick_read_bytes,
                      :allocated_bytes,:gpu_ns,:queue_submit_ns,:wait_ns)

"""Statistics keys for the configured target's extra immutable layer transfer."""
const VULKAN_OVERLAY_STATS = (VULKAN_STATS...,:overlay_upload_bytes)

"""Decode one fixed-length native counter record. An unavailable target or failed call raises."""
function scene_statistics(target::VulkanTarget,call::Ptr{Cvoid},::Val{Keys}) where Keys
    count = length(Keys)
    values = Ref{NTuple{count,UInt64}}()
    status = ccall(call,Cint,(Ptr{Cvoid},Ptr{Cvoid},Csize_t),target.handle,values,count)
    scene_status(target,status,"statistics")
    return NamedTuple{Keys}(values[])
end

"""
    vulkan_statistics(target) -> NamedTuple

Report completed publications, mesh and explicit readback bytes, native
allocation, GPU interval, queue-submit time and fence wait. Times are
nanoseconds. Use on the creating thread before closing the surface.
An overlay target also returns its cumulative `overlay_upload_bytes`.
"""
function vulkan_statistics(target::VulkanTarget)
    require_target(target)
    keys = target.coverage === nothing ? Val(VULKAN_STATS) : Val(VULKAN_OVERLAY_STATS)
    return scene_statistics(target,target.calls.stats,keys)
end

"""
    present_scene!(target::VulkanTarget, extent) -> Symbol

Offer the most recently published scene to its borrowed Wayland surface.
`extent` is the physical framebuffer size. The GPU fits the image to the
window with letterboxing. Returns `:accepted`, `:busy`, `:unchanged`,
`:resize` or `:suspended`. The host owns retries and event dispatch.
An accepted frame entered the queue. Invalid extent, ownership, closed
target or driver failures raise. This call does not read pixels back.
"""
function present_scene!(target::VulkanTarget,extent::Tuple{Integer,Integer})
    require_target(target)
    calls = target.window_calls
    calls === nothing && throw(ArgumentError("scene surface is not bound to a Wayland window"))
    all(0 .<= extent .<= VulkanBackend.MAX_WINDOW_EXTENT) ||
        throw(ArgumentError("Wayland framebuffer extent outside profile"))
    status = ccall(calls.present,Cint,(Ptr{Cvoid},UInt32,UInt32),target.handle,extent[1],extent[2])
    status == 1 && return :busy
    status == 5 && return :unchanged
    status == 6 && return :resize
    status == 7 && return :suspended
    scene_status(target,status,"presentation")
    return :accepted
end

"""
    scene_window_statistics(target::VulkanTarget) -> NamedTuple

Report the latest accepted publication ordinal, current swapchain, copied
bytes and queue-present duration in nanoseconds. This reads
counters without waiting on the GPU. Offscreen, closed and wrong-thread
targets raise an error.
"""
function scene_window_statistics(target::VulkanTarget)
    require_target(target)
    calls = target.window_calls
    calls === nothing && throw(ArgumentError("scene surface is not bound to a Wayland window"))
    return scene_statistics(target,calls.window_stats,Val(VulkanBackend.WINDOW_KEYS))
end

"""Settle a Vulkan fence without losing its ticket on timeout. Publish only when requested."""
function finish(ticket::VulkanTicket, publish::Bool)
    target = ticket.surface
    require_target(target)
    ticket.state === :pending && target.pending == ticket.generation || stale("Vulkan scene ticket is unavailable")
    started = time_ns()
    status = ccall(target.calls.finish,Cint,(Ptr{Cvoid},UInt32),target.handle,publish)
    ticket.complete_ns = time_ns()-started
    status == 1 && error("Vulkan scene fence timed out")
    scene_status(target,status,"completion")
    target.pending = 0
    if publish
        target.published = ticket.generation
        ticket.state = :completed
        ticket.gpu_ns = vulkan_statistics(target).gpu_ns
    else
        ticket.state = :cancelled
    end
    return ticket
end

"""Wait for and publish the scene. Timeout leaves the pending ticket available for a retry."""
function wait_scene(ticket::VulkanTicket)
    require_owner(ticket.surface.backend)
    return ticket.state === :completed ? ticket : finish(ticket,true)
end

"""Whether this ticket completed successfully, even if another ticket later replaced its pixels."""
scene_completed(ticket::VulkanTicket) = ticket.state === :completed

"""Drain a pending render and leave the previously published image intact."""
function cancel_scene!(ticket::VulkanTicket)
    require_owner(ticket.surface.backend)
    ticket.state === :pending && finish(ticket,false)
    return nothing
end

"""Require this ticket's published slot and an idle queue before reading its native planes."""
function readable(ticket::VulkanTicket)
    target = ticket.surface
    require_target(target)
    ticket.state === :completed && ticket.generation == target.published && target.pending == 0 ||
        stale("Vulkan scene pixels require the current completed ticket and an idle target")
    return target
end

"""
    pick(ticket::VulkanTicket, x, y)

Read one object ID and one depth value from zero-based physical pixels.
Background, coordinates outside the target, and fully masked pixels
return `nothing`. Annotations do not intercept picking. The depth is in
camera-space units. Reading requires the current completed ticket and an
idle target on its owner thread. Driver errors propagate.
"""
function pick(ticket::VulkanTicket,x::Integer,y::Integer)
    target = readable(ticket)
    width,height = target.size
    0 <= x < width && 0 <= y < height || return nothing
    coverage = target.coverage
    coverage === nothing || coverage[Int(y)*width+Int(x)+1] != 0 || return nothing
    id, depth = Ref{UInt32}(), Ref{Float32}()
    status = ccall(target.calls.pick,Cint,(Ptr{Cvoid},UInt32,UInt32,Ref{UInt32},Ref{Float32}),
                   target.handle,x,y,id,depth)
    scene_status(target,status,"pick")
    iszero(id[]) && return nothing
    near,far = Float64(ticket.near),Float64(ticket.far)
    return (id=id[],depth=far*near/(near+Float64(depth[])*(far-near)))
end

"""Copy the completed (optionally composited) native RGBA plane to ImageData. Stale or busy targets raise."""
function detached_image(ticket::VulkanTicket)
    target = readable(ticket)
    pixels = Vector{UInt8}(undef,4*prod(target.size))
    status = ccall(target.calls.read,Cint,(Ptr{Cvoid},Ptr{UInt8},Csize_t),target.handle,pixels,length(pixels))
    scene_status(target,status,"color readback")
    return ImageData(Image(target.size...,pixels))
end

"""Measured preparation, host queue submission, fence wait and GPU execution in nanoseconds."""
timings(ticket::VulkanTicket) = (;ticket.prepare_ns,ticket.submit_ns,ticket.complete_ns,ticket.gpu_ns)

"""Retire the queue and release both slots on their owner thread. A timed-out close can be retried."""
function close_scene!(target::VulkanTarget)
    require_owner(target.backend)
    target.handle == C_NULL && return nothing
    status = ccall(target.calls.close,Cint,(Ptr{Cvoid},),target.handle)
    status == 1 && error("Vulkan scene close timed out")
    scene_status(target,status,"close")
    target.handle = C_NULL
    target.pending = target.published = 0
    target.coverage = target.window_calls = nothing
    empty!(target.mesh)
    Libdl.dlclose(target.library)
    target.library = C_NULL
    return nothing
end
