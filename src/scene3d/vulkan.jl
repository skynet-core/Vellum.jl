"""
    SceneVulkan(; device=:auto, faces=256)
    SceneVulkan(library, vendor, product; faces=256)

Select the owned Vulkan queue for an indexed scene, with a triangle limit
of 1–16,384. Selecting more than 512 triangles also enables up to 128 mesh
instances. Device selectors follow `VulkanBackend.QueueBackend`. The positional
constructor accepts an absolute legacy bridge path and PCI IDs, with up to 512 triangles.
The native loader and device open only when allocating a surface.
All driver calls belong to the backend's creating thread.
"""
struct SceneVulkan <: Backend
    library::String
    vendor::UInt32
    product::UInt32
    faces::Int
    owner::Int
    device::Union{Symbol,Tuple{UInt32,UInt32}}
    function SceneVulkan(;device=:auto,faces::Integer=256)
        selected = VulkanBackend.QueueBackend(;device).device
        1 <= faces <= MAX_FRAME_FACES || limit("invalid Vulkan triangle budget")
        return new("",0,0,Int(faces),Threads.threadid(),selected)
    end
    function SceneVulkan(library::AbstractString, vendor::Integer, product::Integer; faces::Integer=256)
        Sys.islinux() || throw(ArgumentError("the Vulkan scene adapter requires Linux"))
        isabspath(library) && isfile(library) || throw(ArgumentError("provide an absolute Vulkan bridge path"))
        0 < vendor <= typemax(UInt16) && 0 < product <= typemax(UInt16) ||
            throw(ArgumentError("invalid PCI device selector"))
        1 <= faces <= 512 || limit("invalid Vulkan triangle budget")
        selected = (UInt32(vendor),UInt32(product))
        return new(realpath(library),selected...,Int(faces),Threads.threadid(),selected)
    end
end

"""Report the Vulkan scene profile, color detachment, depth picking and target size."""
Vellum.capabilities(::SceneVulkan) = Capabilities(
    features=(Symbol("scene3d.opaque_triangles"),Symbol("scene3d.pick_id")),
    profiles=(:scene3d_vulkan,),max_image_size=(MAX_EDGE,MAX_EDGE))

"""
    SceneOverlay(mask::ImageData, annotations::ImageData; background=Material(17, 24, 39))

Freeze a physical viewport mask and a premultiplied sRGB8 annotation layer
for a Vulkan scene target. The mask contributes its alpha channel. The
renderer blends the clipped opaque scene over `background`, then places
the annotations above it. Both images must have the same dimensions
within the scene limit of 384 pixels per axis. A size mismatch or limit
violation raises `ModelError`. The overlay can be reused across targets.
"""
struct SceneOverlay
    size::NTuple{2,Int}
    coverage::FrozenBytes
    annotations::FrozenBytes
    background::UInt32
    function SceneOverlay(mask::ImageData, annotations::ImageData;
                          background::Material=Material(17,24,39))
        size = (mask.width,mask.height)
        size == (annotations.width,annotations.height) || invalid("scene overlay planes have different dimensions")
        all(n -> 1 <= n <= MAX_EDGE,size) || limit("scene overlay dimensions exceed limits")
        coverage = FrozenBytes(@view codeunits(mask.pixels.bytes)[4:4:end])
        r,g,b,a = UInt32.(background.color)
        return new(Int.(size),coverage,annotations.pixels,r | (g << 8) | (b << 16) | (a << 24))
    end
end

"""Native symbols negotiated together before creating a target."""
const NATIVE_OPERATIONS = (:open,:submit,:finish,:read,:pick,:stats,:close)

"""Function pointers whose library lifetime is pinned by the target."""
const VulkanCalls = NamedTuple{NATIVE_OPERATIONS,NTuple{7,Ptr{Cvoid}}}

"""Presentation call addresses pinned by a window target's loaded bridge."""
const SceneWindowCalls = NamedTuple{(:present,:window_stats),NTuple{2,Ptr{Cvoid}}}

"""One interleaved native vertex, with a Float32 position, opaque RGBA8 color, and UInt32 ID."""
struct VulkanVertex
    position::NTuple{3,Float32}
    color::Color8
    id::UInt32
end

"""An owner-thread Vulkan surface with a pending fence and two native publication slots."""
mutable struct VulkanTarget <: Surface
    backend::SceneVulkan
    size::NTuple{2,Int}
    library::Ptr{Cvoid}
    calls::VulkanCalls
    handle::Ptr{Cvoid}
    window_calls::Union{Nothing,SceneWindowCalls}
    coverage::Union{Nothing,FrozenBytes}
    mesh::Vector{Tuple{UInt32,Mesh,Color8}}
    sequence::UInt64
    pending::UInt64
    published::UInt64
    healthy::Bool
end

"""A Vulkan submission generation with its exact projection planes and measured CPU phases."""
mutable struct VulkanTicket <: Submission
    surface::VulkanTarget
    generation::UInt64
    revision::UInt64
    near::Float32
    far::Float32
    state::Symbol
    prepare_ns::UInt64
    submit_ns::UInt64
    complete_ns::UInt64
    gpu_ns::UInt64
end

"""
    make_surface(backend::SceneVulkan, (width, height); overlay=nothing)

Allocate two native framebuffer slots with color, depth, and object IDs.
An optional `SceneOverlay` with matching physical dimensions is uploaded
once and composed on the GPU for every completed scene.
Wrong-thread use, missing bridge symbols, or invalid dimensions throw.
Device and driver failures raise an error after releasing partial resources.
"""
Vellum.make_surface(backend::SceneVulkan,size;overlay::Union{Nothing,SceneOverlay}=nothing,effect::Union{Nothing,SceneEffect}=nothing) =
    scene_call(:make_scene_surface, backend, size; overlay,effect)

"""
    window_surface(backend::SceneVulkan, size, window::WaylandWindow; overlay=nothing)

Open a scene target that borrows a live Wayland window. Call `submit!` and
`wait` for the first frame, then `VulkanBackend.present!` with the window's
physical extent. The host owns window events and keeps the native handles
alive until the target closes. Size, ownership, device, and exclusive
window borrowing errors propagate.
"""
window_surface(backend::SceneVulkan,size,window::VulkanBackend.WaylandWindow;
                        overlay::Union{Nothing,SceneOverlay}=nothing,effect::Union{Nothing,SceneEffect}=nothing) =
    scene_call(:window_surface, backend, size, window; overlay,effect)

"""
    submit!(backend::SceneVulkan, target, scene::Scene) -> VulkanTicket

Queue a hardware draw in a separate candidate slot. Reuse resident mesh
bytes when the resolved mesh, object IDs and colors match. Call `wait`
to publish and `cancel!` to discard. A foreign backend, stale resource,
occupied target or exceeded limit raises an error before publication.
"""
Vellum.submit!(backend::SceneVulkan,target::VulkanTarget,scene::Scene) =
    scene_call(:submit_scene!, backend, target, scene)

"""
    vulkan_statistics(target) -> NamedTuple

Report completed publications, mesh and explicit readback bytes, native
allocation, GPU interval, queue-submit time and fence wait. Times are
nanoseconds. Use on the creating thread before closing the surface.
An overlay target also returns its cumulative `overlay_upload_bytes`.
"""
vulkan_statistics(target::VulkanTarget) =
    scene_call(:vulkan_statistics, target)

"""
    VulkanBackend.present!(target::VulkanTarget, extent) -> Symbol

Offer the most recently published scene to its borrowed Wayland surface.
`extent` is the physical framebuffer size. The GPU fits the image to the
window with letterboxing. Returns `:accepted`, `:busy`, `:unchanged`,
`:resize` or `:suspended`. The host owns retries and event dispatch.
An accepted frame entered the queue. Invalid extent, ownership, closed
target or driver failures raise. This call does not read pixels back.
"""
VulkanBackend.present!(target::VulkanTarget,extent::Tuple{Integer,Integer}) =
    scene_call(:present_scene!, target, extent)

"""
    VulkanBackend.window_statistics(target::VulkanTarget) -> NamedTuple

Report the latest accepted publication ordinal, current swapchain, copied
bytes and queue-present duration in nanoseconds. This reads
counters without waiting on the GPU. Offscreen, closed and wrong-thread
targets raise an error.
"""
VulkanBackend.window_statistics(target::VulkanTarget) =
    scene_call(:scene_window_statistics, target)

"""Wait for and publish the scene. Timeout leaves the pending ticket available for a retry."""
Base.wait(ticket::VulkanTicket) =
    scene_call(:wait_scene, ticket)

"""Whether this ticket completed successfully, even if another ticket later replaced its pixels."""
Vellum.completed(ticket::VulkanTicket) =
    scene_call(:scene_completed, ticket)

"""Drain a pending render and leave the previously published image intact."""
Vellum.cancel!(ticket::VulkanTicket) =
    scene_call(:cancel_scene!, ticket)

"""
    pick(ticket::VulkanTicket, x, y)

Read one object ID and one depth value from zero-based physical pixels.
Background, coordinates outside the target, and fully masked pixels
return `nothing`. Annotations do not intercept picking. The depth is in
camera-space units. Reading requires the current completed ticket and an
idle target on its owner thread. Driver errors propagate.
"""
pick(ticket::VulkanTicket,x::Integer,y::Integer) =
    scene_call(:pick, ticket, x, y)

"""Copy the completed (optionally composited) native RGBA plane to ImageData. Stale or busy targets raise."""
detached_image(ticket::VulkanTicket) =
    scene_call(:detached_image, ticket)

"""Measured preparation, host queue submission, fence wait and GPU execution in nanoseconds."""
timings(ticket::VulkanTicket) =
    scene_call(:timings, ticket)

"""Retire the queue and release both slots on their owner thread. A timed-out close can be retried."""
Base.close(target::VulkanTarget) =
    scene_call(:close_scene!, target)
