"""
    SceneCPU(; faces=256, sample_tests=12_000_000)

Construct the synchronous depth-tested CPU backend. Set an upper bound on
triangles (1–16,384) and raster sample tests (1–25,000,000) for each submission.
Selecting more than 512 triangles also enables up to 128 mesh instances.
Invalid limits or an exceeded bound raise `ModelError`.
"""
struct SceneCPU <: Backend
    faces::Int
    sample_tests::Int
    function SceneCPU(;faces::Integer=256,sample_tests::Integer=12_000_000)
        1<=faces<=MAX_FRAME_FACES && 1<=sample_tests<=25_000_000 || limit("invalid CPU rendering budget")
        new(Int(faces),Int(sample_tests))
    end
end

"""Report the CPU scene profile, picking support and maximum output size."""
Vellum.capabilities(::SceneCPU) = Capabilities(features=(Symbol("scene3d.opaque_triangles"),Symbol("scene3d.pick_id")),
    profiles=(:scene3d_cpu,),max_image_size=(MAX_EDGE,MAX_EDGE))

"""Resolved camera, mesh and material references for one bounded submission."""
struct Plan
    camera::Camera
    objects::Vector{Tuple{UInt32,Mesh,Color8}}
    background::Color8
    source_revision::UInt64
    sample_tests::Int
    effect::Union{Nothing,SceneEffect}
end

"""Resolve the exact camera and triangle resources for a bounded CPU or GPU submission."""
resolve_scene(scene::Scene, face_limit::Int) =
    scene_call(:resolve_scene, scene, face_limit)

"""Owned color, reciprocal depth and object-ID planes for one target slot."""
struct Planes
    rgba::Vector{UInt8}
    depth::Vector{Float64}
    ids::Vector{UInt32}
end

"""Allocate uninitialized RGBA, Float64 depth and UInt32 ID storage for the admitted pixel count."""
Planes(size::Int) = Planes(Vector{UInt8}(undef,4size),Vector{Float64}(undef,size),Vector{UInt32}(undef,size))

"""Reusable CPU scene surface with two plane sets, clipping scratch, and one pending reservation protected by its lock."""
mutable struct Target <: Surface
    size::Tuple{Int,Int}
    guard::ReentrantLock
    front::Union{Nothing,Planes}
    back::Union{Nothing,Planes}
    positions::Vector{Vec3}
    clip_a::Vector{Vec3}
    clip_b::Vector{Vec3}
    pending::Union{Nothing,Plan}
    sequence::UInt64
    generation::UInt64
    closed::Bool
    effect::Union{Nothing,SceneEffect}
    rendering::Bool
end

"""
    make_surface(backend::SceneCPU, size)

Allocate a reusable target for a positive integral `(width, height)` with
each edge at most 384 pixels. Invalid dimensions raise `ModelError`.
"""
Vellum.make_surface(backend::SceneCPU,size;effect::Union{Nothing,SceneEffect}=nothing) =
    scene_call(:make_scene_surface, backend, size; effect)

"""Submission token for a generation of a CPU target, with completion state and timings."""
mutable struct Ticket <: Submission
    target::Target
    camera::Camera
    generation::UInt64
    revision::UInt64
    state::Symbol
    prepare_ns::UInt64
    raster_ns::UInt64
    complete_ns::UInt64
end

"""
    submit!(backend::SceneCPU, target, scene::Scene) -> Ticket

Pin the resolved immutable scene in the target’s single pending slot. Call
`wait` to render and publish it. Resource validation, exceeded budgets,
closed targets and an occupied slot raise `ModelError`.
"""
Vellum.submit!(backend::SceneCPU,target::Target,scene::Scene) =
    scene_call(:submit_scene!, backend, target, scene)

"""
    wait(ticket::Ticket) -> Ticket

Render a pending ticket on the calling thread and publish the planes after
successful completion. Repeating the wait on a completed ticket is safe.
Cancellation, closure or an exceeded work budget raises `ModelError`.
A failed render preserves the previously published planes.
"""
Base.wait(ticket::Ticket) =
    scene_call(:wait_scene, ticket)

"""Return whether a CPU scene ticket successfully completed."""
Vellum.completed(ticket::Ticket) =
    scene_call(:scene_completed, ticket)

"""Release a pending scene reservation. Completed or already cancelled tickets are unchanged."""
Vellum.cancel!(ticket::Ticket) =
    scene_call(:cancel_scene!, ticket)

"""Release both plane sets and scratch, retiring any pending submission. Calling `close` again is safe."""
Base.close(target::Target) =
    scene_call(:close_scene!, target)

"""
    pick(ticket, x, y) -> Union{Nothing,NamedTuple}

Read the visible object ID and positive camera-space depth at a zero-based
physical pixel coordinate. Background and out-of-range pixels return
`nothing`. An unpublished or superseded ticket raises `ModelError`.
"""
pick(ticket::Ticket,x::Integer,y::Integer) =
    scene_call(:pick, ticket, x, y)

"""
    detached_image(ticket) -> ImageData

Copy completed RGBA pixels into an immutable 2D raster resource. The
capture outlives subsequent renders and target closure. An unpublished
or superseded ticket raises `ModelError`.
"""
detached_image(ticket::Ticket) =
    scene_call(:detached_image, ticket)

"""
    shade_image(shader, ticket) -> Image

Shade the visible surface of a completed CPU scene. For each covered pixel,
call `shader(world_position, object_id)` at the pixel center and use its
premultiplied `ColorRGBX` result. Background pixels are transparent. The
returned image owns its pixels and can be placed in any Vellum frame.
A closed, pending or superseded submission raises `ModelError`.
"""
shade_image(shader,ticket::Ticket) =
    scene_call(:shade_image, shader, ticket)

"""
    attach!(edit, image::ImageData, destination) -> UInt64

Record the detached image under the edit’s 2D transform, clip and sampling
settings, returning its node ID. `destination` is `(x, y, width, height)`.
Drawing transaction and resource errors propagate.
"""
attach!(edit,image::ImageData,destination) =
    scene_call(:attach!, edit, image, destination)

"""Return preparation, raster and inclusive wait durations in nanoseconds. Unrecorded phases are zero."""
timings(ticket::Ticket) =
    scene_call(:timings, ticket)

"""
    set_effect_params!(surface::Target, params) -> Nothing

Copy four UInt32-compatible integers for the next draw on this idle effect-enabled surface.
An outstanding render reservation keeps its current parameters. Invalid values and unavailable surfaces raise an error.
"""
set_effect_params!(surface::Target,params) = scene_call(:set_scene_effect_params!,surface,params)
