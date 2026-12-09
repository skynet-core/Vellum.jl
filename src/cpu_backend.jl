"""
    CPUBackend

Rasterize portable frames into premultiplied RGBA8 surfaces on the CPU.
The renderer owns bounded scratch, text, and optional tiled-image caches.
"""
module CPUBackend

import ..Vellum
using ..Vellum: Frame, PreparedFrame, Transform2D, FillPath, StrokePath, ImageRegion,
    ClearRegion, CompositeGroup, ImageData, RasterReference, Solid, DrawingState, rectangle_path
import ..ImageTiles
import ..ImageStorage
using ..PortableGeometry: PreparedGeometry, lower_fill, contains,
    paint_color, inverse_transform

export Renderer, CPUSurface, Cancellation, cancel!, pixels, render_reference, scratch_usage, provider_usage

"""
    RGBA

Four normalized premultiplied channels in red, green, blue, alpha order.
"""
const RGBA = NTuple{4,Float64}
"""
    TRANSPARENT

Premultiplied transparent black used to initialize scratch pixels.
"""
const TRANSPARENT = (0.0,0.0,0.0,0.0)

"""
    Cancellation

One-shot cancellation shared between a render and its caller. The atomic
`requested` flag is safe to set from another task.
"""
mutable struct Cancellation
    requested::Threads.Atomic{Bool}
end
"""
    Cancellation()

Create an unset cancellation token.
"""
Cancellation() = Cancellation(Threads.Atomic{Bool}(false))
"""
    cancel!(token::Cancellation)

Set the token's cancellation flag and return `nothing`. Repeated calls
have the same effect.
"""
cancel!(token::Cancellation) = (token.requested[]=true; nothing)
"""
    RenderCancelled

Exception thrown at a checkpoint after cancellation is requested.
"""
const RenderCancelled=Vellum.PortableGeometry.RenderCancelled
"""
    check_cancel(token)

Throw `RenderCancelled` if a token has been cancelled. Accept `nothing`
for work with no cancellation token.
"""
check_cancel(token) = token !== nothing && token.requested[] ? throw(RenderCancelled()) : nothing

"""
    CPUSurface

CPU render target with owned image storage. The guard serializes drawing
and readback, and `valid` records whether the pixels can be read after a
failed or interrupted draw.
"""
mutable struct CPUSurface <: Vellum.Surface
    image::Vellum.Image
    valid::Threads.Atomic{Bool}
    guard::ReentrantLock
    history::Union{Nothing,Frame}
    history_owner::WeakRef
    history_config::NTuple{7,Int}
end
"""
    CPUSurface(image::Vellum.Image)

Wrap existing image storage as a valid, independently locked surface.
The caller transfers control of the mutable image to the surface.
"""
CPUSurface(image::Vellum.Image,valid::Threads.Atomic{Bool},guard::ReentrantLock) =
    CPUSurface(image,valid,guard,nothing,WeakRef(nothing),(0,0,0,0,0,0,0))
CPUSurface(image::Vellum.Image) = CPUSurface(image,Threads.Atomic{Bool}(true),ReentrantLock())
"""
    pixels(surface::CPUSurface)

Copy a completed surface while holding its render lock. The result owns its
pixels. Throw `ArgumentError` if an interrupted draw invalidated the surface.
"""
function pixels(surface::CPUSurface)
    lock(surface.guard) do
        surface.valid[] || throw(ArgumentError("surface invalid after interrupted rendering"))
        copy(surface.image)
    end
end

"""
    Vellum.readback(surface::CPUSurface)

Return a detached image of the completed CPU surface. Propagate an error for
an invalid surface.
"""
Vellum.readback(surface::CPUSurface) = pixels(surface)

"""
    Vellum.readback!(surface::CPUSurface, image::Vellum.Image)

Copy the completed CPU surface into `image`, reusing its storage instead of
allocating a new frame-sized buffer every presentation. The image extent must
match the surface. Propagate an error for an invalid surface.
"""
function Vellum.readback!(surface::CPUSurface,image::Vellum.Image)
    lock(surface.guard) do
        surface.valid[] || throw(ArgumentError("surface invalid after interrupted rendering"))
        (Int(image.width),Int(image.height)) == (Int(surface.image.width),Int(surface.image.height)) ||
            throw(ArgumentError("readback image extent does not match the surface"))
        copyto!(image.data,surface.image.data)
    end
    return image
end

"""
    Vellum._take_raster_image(surface::CPUSurface)

Transfer the image of a freshly rendered, exclusively owned CPU surface.
"""
Vellum._take_raster_image(surface::CPUSurface) = surface.image

"""
    CPUPaint

Premultiplied solid color or gradient coefficients for a lowered draw.
An empty stop table selects the solid color. Gradient positions use an
axis origin, direction and length in paint space, with a mapping from
physical canvas coordinates.
"""
struct CPUPaint
    color::RGBA
    stops::Vector{Tuple{Float64,RGBA}}
    start::Tuple{Float64,Float64}
    unit::Tuple{Float64,Float64}
    length::Float64
    mapping::Transform2D
end
"""
    premultiply(color)

Scale normalized RGB by alpha and preserve the normalized alpha channel.
"""
premultiply(color) = (color.channels[1]*color.channels[4],color.channels[2]*color.channels[4],
    color.channels[3]*color.channels[4],color.channels[4])
"""
    CPUPaint(geometry)

Compile the prepared geometry's solid or linear gradient paint for sampling.
Premultiply each stop and cache the gradient axis and coordinate mapping.
"""
function CPUPaint(geometry)
    paint=geometry.paint
    paint isa Solid && return CPUPaint(premultiply(paint.color),Tuple{Float64,RGBA}[],
        (0.0,0.0),(0.0,0.0),1.0,Transform2D())
    axis=(paint.stop[1]-paint.start[1],paint.stop[2]-paint.start[2])
    length=hypot(axis...)
    CPUPaint(TRANSPARENT,[(stop.position,premultiply(stop.color)) for stop in paint.stops],
        paint.start,(axis[1]/length,axis[2]/length),length,geometry.canvas_to_paint)
end
"""
    sample_paint(paint::CPUPaint, point)

Sample normalized premultiplied color at a physical point. Interpolate
between neighboring stops and extend the first and last colors.
"""
@inline function sample_paint(paint::CPUPaint,point)::RGBA
    isempty(paint.stops) && return paint.color
    q=Vellum.map_point(paint.mapping,point)
    t=clamp(((q[1]-paint.start[1])*paint.unit[1]+(q[2]-paint.start[2])*paint.unit[2])/paint.length,0,1)
    for index in eachindex(paint.stops)
        position,color=paint.stops[index]
        if position>t
            index==1 && return color
            previous,left=paint.stops[index-1]
            weight=(t-previous)/(position-previous)
            return ntuple(i -> left[i]*(1-weight)+color[i]*weight,4)
        end
    end
    last(paint.stops)[2]
end

"""
    Draw

One lowered operation in device space. `geometry` and `clips` control
coverage. `paint`, opacity and blend govern composition. A clear operation
removes coverage from the destination. An image operation also carries a
source rectangle in texel units, a physical-to-source map, and a filter.
"""
struct Draw
    geometry::PreparedGeometry
    paint::CPUPaint
    clips::Vector{PreparedGeometry}
    opacity::Float64
    blend::Symbol
    clear::Bool
    image::Union{Nothing,ImageData,RasterReference}
    mapping::Transform2D
    source::NTuple{4,Float64}
    sampling::Symbol
    rectangle::Union{Nothing,NTuple{4,Float64}}
    texel_bounds::NTuple{4,Int}
end

"""Recognize a single axis-aligned rectangle on the physical sample grid."""
function rectangle_bounds(geometry::PreparedGeometry)
    length(geometry.contours) == 1 || return nothing
    contour = only(geometry.contours)
    length(contour.points) == 4 || return nothing
    a,b,c,d = contour.points
    if (a[1] == b[1] && b[2] == c[2] && c[1] == d[1] && d[2] == a[2]) ||
       (a[2] == b[2] && b[1] == c[1] && c[2] == d[2] && d[1] == a[1])
        return contour.bounds
    end
    return nothing
end

"""Intersect a rectangular draw with its rectangular clips, if available."""
function Draw(geometry,paint,clips,opacity,blend,clear,image,mapping,source,sampling)
    rect = rectangle_bounds(geometry)
    for clip in clips
        isnothing(rect) && break
        other = rectangle_bounds(clip)
        rect = isnothing(other) ? nothing :
            (max(rect[1],other[1]),max(rect[2],other[2]),min(rect[3],other[3]),min(rect[4],other[4]))
    end
    texels = if image isa ImageData
        sx,sy,sw,sh = source
        (max(0,floor(Int,sx)),max(0,floor(Int,sy)),
         min(image.width-1,ceil(Int,sx+sw)-1),min(image.height-1,ceil(Int,sy+sh)-1))
    else
        (0,0,0,0)
    end
    return Draw(geometry,paint,clips,opacity,blend,clear,image,mapping,source,sampling,rect,texels)
end
"""
    Group

An isolated list of draws or nested groups. The two axis radii describe the
box filter's physical pixel support. Opacity and blend apply to the
completed group.
"""
struct Group
    children::Vector{Union{Draw,Group}}
    opacity::Float64
    blend::Symbol
    radius::NTuple{2,Int}
    bounds::Union{Nothing,NTuple{4,Float64}}
end

"""Bound an isolated group's output, including the halo of its box filter."""
function Group(children,opacity,blend,radius)
    bounds = nothing
    for child in children
        bounds = Vellum.union_bounds(bounds,child isa Group ? child.bounds : child.geometry.bounds)
    end
    return Group(children,opacity,blend,radius,Vellum.expand_bounds(bounds,radius...))
end
"""
    Node

An operation in the lowered CPU scene, either a draw or an isolated group.
"""
const Node = Union{Draw,Group}

"""A retained top-level node and the geometry budget charged for its lowered output."""
struct LoweredLayer
    source::Vellum.SemanticNode
    draw::Union{Nothing,Node}
    nodes::Int
    vertices::Int
end

"""
    RasterTile

An owned premultiplied pixel buffer and its last-use counter for eviction.
"""
mutable struct RasterTile
    buffer::ImageStorage.PixelBuffer
    used::UInt64
end
"""
    ProviderState

Raster resolver, work limits, reusable staging, and counters for one CPU
renderer. Cache keys include the exact raster revision and texel origin.
Output is private packed RGBA8 and colors hold floating-point samples.
Execution pins and per-revision bindings live for the active draw.

Cache, output, workspace and traffic charges are in bytes. Source and
sample counters count pixels read and covered sample positions. Active
leases count live conversions and the peak counters record high-water
marks. The renderer guard protects all mutable state, including reentrancy
and shutdown.
"""
mutable struct ProviderState
    registry::Union{Nothing,ImageTiles.AbstractRasterResolver}
    tile_size::Int
    cache_limit::Int
    workspace_limit::Int
    output_limit::Int
    source_limit::Int
    sample_limit::Int
    tiles::Dict{Tuple{RasterReference,Int,Int},RasterTile}
    output::Vector{UInt8}
    colors::Matrix{RGBA}
    execution::Union{Nothing,ImageTiles.AbstractRevisionLease}
    bindings::Dict{RasterReference,ImageTiles.AbstractRevisionLease}
    clock::UInt64
    hits::Int
    loads::Int
    evictions::Int
    copied::Int
    source_pixels::Int
    samples::Int
    admitted_source_pixels::Int
    admitted_samples::Int
    peak_cache::Int
    peak_workspace::Int
    peak_output::Int
    active_region_leases::Int
    peak_region_leases::Int
    peak_region_bytes::Int
    peak_conversion_bytes::Int
    committed_output_bytes::Int
    running::Bool
    closed::Bool
end
"""
    ProviderState(registry, tile, cache, workspace, output, source, samples)

Initialize empty tiled-source state. Budgets must be positive and addressable.
Throw `ArgumentError` for an invalid resolver or a cache smaller than one
RGBA8 tile.
"""
function ProviderState(registry,tile,cache,workspace,output,source,samples)
    registry===nothing || registry isa ImageTiles.AbstractRasterResolver || throw(ArgumentError("invalid raster registry"))
    all(x->x isa Integer && 0<x<=typemax(Int),(tile,cache,workspace,output,source,samples)) &&
        tile<=1024 || throw(ArgumentError("provider budgets must be positive and addressable"))
    BigInt(tile)^2*4<=cache || throw(ArgumentError("provider cache must hold one source tile"))
    ProviderState(registry,Int(tile),Int(cache),Int(workspace),Int(output),Int(source),Int(samples),
        Dict{Tuple{RasterReference,Int,Int},RasterTile}(),UInt8[],Matrix{RGBA}(undef,0,0),
        nothing,Dict{RasterReference,ImageTiles.AbstractRevisionLease}(),0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,false,false)
end

"""
    WorkCache

One work estimate for the current lowered plan. Match the render extent,
scratch capacities, sampling grid and coverage mode before reuse.
"""
struct WorkCache
    """
        dimensions

    Region dimensions, tile size, sample axis, and lengths of the estimator's scratch arrays.
    """
    dimensions::NTuple{7,Int}
    """
        reference

    Whether the direct sample coverage path is selected.
    """
    reference::Bool
    """
        report

    Private arbitrary-width estimate. Public usage queries copy it before returning.
    """
    report::NamedTuple{(:tiles,:vertices,:contours,:masks,:predicates,:traversal_units,
        :fallback_primitives,:commit_bytes,:reference),
        Tuple{BigInt,BigInt,BigInt,BigInt,BigInt,BigInt,BigInt,BigInt,Bool}}
end

"""
    Renderer

Serialize CPU draws with a reentrant guard. Keep one prepared scene and
work estimate keyed by frame identity, physical extent and coverage mode.
Own pixel layers, coverage masks, crossing bins and a horizontal filter
buffer, plus captured text and provider state. The renderer's scratch
budget and peak counters measure array payload bytes.
"""
mutable struct Renderer <: Vellum.Backend
    tile_size::Int
    samples::Int
    max_depth::Int
    max_vertices::Int
    max_nodes::Int
    scratch::Vector{Matrix{RGBA}}
    mask::BitMatrix
    clip_mask::BitMatrix
    crossings::Vector{Int}
    guard::ReentrantLock
    cached_frame::Union{Nothing,Frame}
    cached_size::Tuple{Int,Int}
    cached_nodes::Vector{Node}
    cached_layers::Vector{LoweredLayer}
    cached_limits::NTuple{4,Int}
    horizontal::Matrix{RGBA}
    scratch_budget::Int
    reserved_bytes::Int
    peak_reserved_bytes::Int
    text_cache::Vellum._CapturedTextCache
    text_preparation_bytes::Int
    provider::ProviderState
    orientation::Vector{UInt64}
    work_bound::NamedTuple
    """
        work_cache

    Latest estimate for the current lowered plan, protected by `guard`.
    """
    work_cache::Union{Nothing,WorkCache}
    """Growable translation snapshot for incremental window moves, under `guard`."""
    move_snapshot::Vector{UInt8}
    """Skip set the cached lowering was built with; a different set rebuilds."""
    cached_skip::Union{Nothing,Vector{UInt64}}
    """Content-keyed captured text outlines reused across translated/rebuilt runs."""
    outline_cache::Dict{UInt64,Any}
    """Reusable per-region, per-band, and per-depth tile node filter scratch buffers."""
    region_nodes::Vector{Node}
    band_nodes::Vector{Node}
    tile_nodes::Vector{Vector{Node}}
end

"""
    scratch_payload(width, height, samples, depth, effect)

Return the scratch byte charge as a `BigInt`. The extent and sampling
are physical. Count all configured pixel layers, both masks, the crossing
row and the shared orientation workspace. Include the horizontal
intermediate when `effect` is true. Callers validate the extent and budget.
"""
function scratch_payload(width,height,samples,depth,effect)
    pixels=BigInt(width)*height
    pixels*32*(depth+1+Int(effect))+
        2*cld(pixels*samples^2,64)*8+BigInt(width)*samples*sizeof(Int)+
        Vellum.PortableGeometry.ORIENTATION_BYTES
end

"""
    scratch_usage(renderer::Renderer)

Return a snapshot of the reserved scratch payload, growth peak and last
admitted work bound. The payload measures array storage and the orientation
allowance. The returned work counters are independent of the renderer's cache.
"""
function scratch_usage(renderer::Renderer)
    lock(renderer.guard) do
        (;reserved_bytes=renderer.reserved_bytes,peak_reserved_bytes=renderer.peak_reserved_bytes,
           budget_bytes=renderer.scratch_budget,extent=size(renderer.scratch[1]),
           layers=length(renderer.scratch),horizontal_extent=size(renderer.horizontal),
           orientation_bytes=renderer.provider.closed ? 0 : Vellum.PortableGeometry.ORIENTATION_BYTES,
           work_bound=deepcopy(renderer.work_bound))
    end
end

"""
    Renderer(; tile_size, samples, max_depth, max_vertices, max_nodes,
             scratch_bytes, text_cache_bytes, text_preparation_bytes,
             raster_registry, provider_tile_size, provider_cache_bytes,
             provider_workspace_bytes, provider_output_bytes,
             provider_max_source_pixels, provider_max_samples)

Create a renderer with square physical tiles and `samples` points per
pixel axis. The depth, vertex and node limits bound lowered geometry.
The scratch and text limits measure payload bytes. Supply a raster registry
to enable external image revisions, then bound tile residency, staging,
output and the source and sample work for each draw. Invalid options and
insufficient initial scratch or cache budgets raise `ArgumentError`.
"""
function Renderer(;tile_size::Integer=32,samples::Integer=4,max_depth::Integer=8,
                  max_vertices::Integer=1_000_000,max_nodes::Integer=100_000,
                  scratch_bytes::Integer=32*1024*1024,text_cache_bytes::Integer=32*1024*1024,
                  text_preparation_bytes::Integer=128*1024*1024,
                  raster_registry=nothing,provider_tile_size::Integer=32,
                  provider_cache_bytes::Integer=16*1024*1024,
                  provider_workspace_bytes::Integer=8*1024*1024,
                  provider_output_bytes::Integer=64*1024*1024,
                  provider_max_source_pixels::Integer=min(Int128(256)*1024^3,typemax(Int)),
                  provider_max_samples::Integer=128*1024*1024)
    provider=ProviderState(raster_registry,provider_tile_size,provider_cache_bytes,
        provider_workspace_bytes,provider_output_bytes,provider_max_source_pixels,provider_max_samples)
    0 < text_cache_bytes <= typemax(Int) && 0 < text_preparation_bytes <= typemax(Int) ||
        throw(ArgumentError("invalid text cache budget"))
    1 <= tile_size <= 1024 && samples in (1,2,4,8) && 0 <= max_depth <= 64 &&
        0 < max_vertices <= typemax(Int) && 0 < max_nodes <= typemax(Int) &&
        0 < scratch_bytes <= typemax(Int) ||
        throw(ArgumentError("invalid CPU renderer limits"))
    needed=scratch_payload(tile_size,tile_size,samples,max_depth,false)
    needed <= scratch_bytes || throw(ArgumentError("CPU scratch budget exceeded"))
    scratch=[Matrix{RGBA}(undef,tile_size,tile_size) for _ in 0:max_depth]
    Renderer(tile_size,samples,max_depth,max_vertices,max_nodes,scratch,
        falses(tile_size*samples,tile_size*samples),falses(tile_size*samples,tile_size*samples),
        zeros(Int,tile_size*samples),ReentrantLock(),
        nothing,(0,0),Node[],LoweredLayer[],(0,0,0,0),Matrix{RGBA}(undef,0,0),scratch_bytes,Int(needed),Int(needed),
        Vellum._CapturedTextCache(Int(text_cache_bytes)),Int(text_preparation_bytes),provider,
        Vellum.PortableGeometry.orientation_workspace(),(;),nothing,UInt8[],nothing,
        Dict{UInt64,Any}(),Node[],Node[],[Node[] for _ in 0:max_depth])
end

"""
    text_cache_usage(renderer::Renderer)

Read the derived Julia text cache payload and budget in bytes, plus cache
entries and cumulative hits, misses and evictions. Deferred layouts count
toward the estimate.
"""
function text_cache_usage(renderer::Renderer)
    lock(renderer.guard) do
        cache=renderer.text_cache
        (;bytes=cache.bytes,budget=cache.budget,entries=length(cache.entries),
          hits=cache.hits,misses=cache.misses,evictions=cache.evictions)
    end
end

"""
    clear_text_cache!(renderer::Renderer)

Release the captured text cache entries and reset the counters while
preserving the configured byte budget.
"""
function clear_text_cache!(renderer::Renderer)
    lock(renderer.guard) do
        foreach(Vellum._releaseTextValue!,values(renderer.text_cache.entries))
        renderer.text_cache=Vellum._CapturedTextCache(renderer.text_cache.budget)
        empty!(renderer.outline_cache)
        nothing
    end
end

"""
    cpu_capabilities(with_raster_provider::Bool)

Return the supported CPU features and formats. Include external raster
features only when `with_raster_provider` is true.
"""
function cpu_capabilities(with_raster_provider::Bool)
    # Captured glyf outlines need no shaping provider; deferred preflight loads it.
    text = (:text,:text_captured_glyphs_v1,:text_single_face_ascii_v1,
        :text_single_face_unicode_v1,:text_ordered_fallback_v1,:text_features_v1)
    external=with_raster_provider ?
        (:image_provider_revision_v1,Symbol("image_storage.tiled"),:linear_srgb_image) : ()
    Vellum.Capabilities(features=(
        :fill_path,:stroke_path,:image,:clear,:group,:float64,:clip,:curve_paths,
        :gradient,:linear_sampling,:multiply,:effect_box_blur_v1,text...,external...),
        formats=isempty(external) ? (:rgba8,) : (:gray8,:rgb8,:bgr8,:rgba8,:bgra8))
end

"""
    Vellum.capabilities(renderer::Renderer)

Return the CPU features and pixel formats supported by the configured
provider profile.
"""
Vellum.capabilities(renderer::Renderer) = cpu_capabilities(renderer.provider.registry !== nothing)

"""
    Vellum.prepare_retention(renderer::Renderer, frame::Frame)

Pin exact external raster revisions for the life of a prepared frame.
Return `nothing` for an entirely in-memory frame. A closed renderer or
missing or unavailable registry raises `ModelError`.
"""
function Vellum.prepare_retention(renderer::Renderer,frame::Frame)
    lock(renderer.guard) do
        renderer.provider.closed && Vellum.model_error(:resource_unavailable,"CPU renderer is closed")
        any(r->r.payload isa RasterReference,frame.resources) || return nothing
        registry=renderer.provider.registry
        registry===nothing && Vellum.model_error(:resource_unavailable,"CPU renderer has no raster registry")
        ImageTiles.retain_frame(registry,frame)
    end
end
"""
    Vellum.make_surface(::Renderer, size)

Allocate a new CPU surface from a checked physical pixel extent.
"""
Vellum.make_surface(::Renderer,size) = CPUSurface(Vellum.newImage(Vellum.checked_dimensions(size...)...))

"""
    physical_radius(radius, pixels, logical)

Convert a nonnegative logical axis radius to an integer physical halo.
Round the exact rational scale upward. Invalid or unaddressable values
raise `ArgumentError`.
"""
function physical_radius(radius,pixels,logical)
    isfinite(radius) && radius>=0 && isfinite(logical) && logical>0 && pixels>0 ||
        throw(ArgumentError("box-blur radius and viewport must be finite and nonnegative/positive"))
    # Exact ceiling prevents positive underflow or multiplication rounding from losing support.
    value=Rational{BigInt}(radius)*pixels/Rational{BigInt}(logical)
    support=cld(numerator(value),denominator(value))
    support<=typemax(Int)÷4 ||
        throw(ArgumentError("box-blur radius/scale exceeds addressable CPU support"))
    Int(support)
end
"""
    halo_sum(a, b)

Add two nested physical supports using widened arithmetic. Reject sums
that exceed the addressable scratch profile.
"""
function halo_sum(a,b)
    result=Int128(a)+b
    result<=typemax(Int)÷4 || throw(ArgumentError("nested box-blur support exceeds CPU address limits"))
    Int(result)
end
"""
    nested_support(nodes)

Return the maximum horizontal and vertical filter support in physical
pixels along any path through the lowered scene.
"""
function nested_support(nodes)
    x=y=0
    for node in nodes
        if node isa Group
            child=nested_support(node.children)
            x=max(x,halo_sum(node.radius[1],child[1]))
            y=max(y,halo_sum(node.radius[2],child[2]))
        end
    end
    (x,y)
end

"""
    reserve_scratch!(renderer, support)

Grow the renderer's arrays for a tile and its two-axis halo. Charge the
old and new allocations during growth. Commit all replacement arrays
together after the budget and allocations succeed.
"""
function reserve_scratch!(renderer,support)
    width=renderer.tile_size+2*support[1]
    height=renderer.tile_size+2*support[2]
    effect=support!=(0,0)
    needed=scratch_payload(width,height,renderer.samples,renderer.max_depth,effect)
    needed<=renderer.scratch_budget ||
        throw(ArgumentError("CPU box-blur halo scratch exceeds scratch_bytes; reduce radius/tile/depth or raise the budget"))
    oldwidth,oldheight=size(renderer.scratch[1])
    if width<=oldwidth && height<=oldheight && (!effect || !isempty(renderer.horizontal))
        return nothing
    end
    peak=renderer.reserved_bytes+needed-Vellum.PortableGeometry.ORIENTATION_BYTES
    peak<=renderer.scratch_budget ||
        throw(ArgumentError("CPU halo scratch growth peak exceeds scratch_bytes; use a fresh renderer or raise the budget"))
    # Allocate transactionally; failed reservations preserve both destination and old cached plan.
    scratch=[Matrix{RGBA}(undef,width,height) for _ in 0:renderer.max_depth]
    horizontal=effect ? Matrix{RGBA}(undef,width,height) : Matrix{RGBA}(undef,0,0)
    mask=falses(width*renderer.samples,height*renderer.samples)
    clip_mask=falses(width*renderer.samples,height*renderer.samples)
    crossings=zeros(Int,width*renderer.samples)
    renderer.scratch=scratch
    renderer.horizontal=horizontal
    renderer.mask=mask
    renderer.clip_mask=clip_mask
    renderer.crossings=crossings
    renderer.reserved_bytes=Int(needed)
    renderer.peak_reserved_bytes=max(renderer.peak_reserved_bytes,Int(peak))
    nothing
end

"""
    lower_nodes(renderer, nodes, frame, viewport, target, depth, counts, preparation)

Lower paint order, clips, text and isolated groups onto the physical sample
grid for `target`. Update shared node and vertex counters for the caller's
recursion and reuse captured text via `preparation`. Propagate geometry,
capability and work budget failures.
"""
function lower_nodes(renderer,nodes,frame,viewport,target,depth,counts,preparation,group_clips::Tuple=(),root_viewport=viewport)
    depth <= renderer.max_depth || throw(ArgumentError("CPU group depth exceeded"))
    result=Node[]
    for node in nodes
        counts[1]+=1
        counts[1] <= renderer.max_nodes || throw(ArgumentError("CPU node budget exceeded"))
        op=node.operation
        if op isa CompositeGroup
            radius=op.effect===nothing ? (0,0) :
                (physical_radius(op.effect.radius_x,target[1],frame.size[1]),
                 physical_radius(op.effect.radius_y,target[2],frame.size[2]))
            next_clips = if isempty(op.clips)
                group_clips
            else
                a,b,c,d,_,_ = viewport.coefficients
                gscale = max(hypot(a,b)+hypot(c,d),1.0)
                gtol = 1/(256*gscale)
                lowered = ntuple(length(op.clips)) do ci
                    clip = op.clips[ci]
                    counts[1]+=1
                    counts[1] <= renderer.max_nodes || throw(ArgumentError("CPU clip budget exceeded"))
                    gclip = lower_fill(clip.path,Solid(0,0,0);transform=viewport*clip.transform,winding=clip.winding,
                        tolerance=gtol,max_vertices=renderer.max_vertices)
                    for contour in gclip.contours
                        vertices=length(contour.points)
                        vertices <= renderer.max_vertices-counts[2] ||
                            throw(ArgumentError("CPU total vertex budget exceeded"))
                        counts[2]+=vertices
                    end
                    gclip
                end
                (group_clips...,lowered...)
            end
            child_viewport = (op.offset[1] == 0.0 && op.offset[2] == 0.0) ? viewport :
                viewport * Vellum.Transform2D(1.0,0.0,0.0,1.0,op.offset[1],op.offset[2])
            push!(result,Group(lower_nodes(renderer,op.nodes,frame,child_viewport,target,depth+1,counts,preparation,next_clips,root_viewport),
                op.opacity,op.blend,radius))
            continue
        end
        if op isa Vellum.TextRun
            path=Vellum._content_text_path(op,frame,node.id,renderer.max_vertices,
                renderer.text_cache,renderer.outline_cache;preparation)
            counts[1]+=1
            counts[1] <= renderer.max_nodes || throw(ArgumentError("CPU node budget exceeded"))
            op=FillPath(path,op.state,:nonzero)
        end
        state=op.state
        op isa ImageRegion && (op.source[3]==0 || op.source[4]==0) && continue
        transform=viewport*state.transform
        # Lowering uses local tolerance; scale it to keep physical curve error bounded.
        a,b,c,d,_,_=transform.coefficients
        scale=max(hypot(a,b)+hypot(c,d),1.0)
        tolerance=1/(256*scale)
        options=(;tolerance,max_vertices=renderer.max_vertices)
        geometry = if op isa FillPath
            lower_fill(op.path,state.fill;transform,winding=op.winding,options...)
        elseif op isa StrokePath
            Vellum.PortableGeometry.lower_stroke(op.path,state.stroke,state.stroke_style;transform,options...)
        else
            rectangle=op isa ImageRegion ? op.destination : op.rectangle
            lower_fill(rectangle_path(rectangle...),Solid(0,0,0);transform,options...)
        end
        if geometry.paint isa Vellum.LinearGradient && geometry.paint.space === :canvas
            geometry=PreparedGeometry(geometry.contours,geometry.winding,geometry.union_pieces,
                geometry.paint,geometry.canvas_to_paint*inverse_transform(root_viewport),geometry.bounds)
        end
        clips=isempty(group_clips) ? PreparedGeometry[] : PreparedGeometry[group_clips...]
        for clip in state.clips
            counts[1]+=1
            counts[1] <= renderer.max_nodes || throw(ArgumentError("CPU clip budget exceeded"))
            push!(clips,lower_fill(clip.path,Solid(0,0,0);
                transform=viewport*clip.transform,winding=clip.winding,options...))
        end
        counts[1]+=geometry.paint isa Vellum.LinearGradient ? length(geometry.paint.stops) : 0
        counts[1] <= renderer.max_nodes || throw(ArgumentError("CPU paint stop budget exceeded"))
        for contour in geometry.contours
            vertices=length(contour.points)
            vertices <= renderer.max_vertices-counts[2] ||
                throw(ArgumentError("CPU total vertex budget exceeded"))
            counts[2]+=vertices
        end
        for ci in (length(group_clips)+1):length(clips)
            for contour in clips[ci].contours
                vertices=length(contour.points)
                vertices <= renderer.max_vertices-counts[2] ||
                    throw(ArgumentError("CPU total vertex budget exceeded"))
                counts[2]+=vertices
            end
        end
        image=op isa ImageRegion ? Vellum.resource(frame,op.image) : nothing
        image === nothing || image isa ImageData ||
            (image isa RasterReference && renderer.provider.registry!==nothing) ||
            throw(Vellum.CapabilityError(node.id,:cpu_image_provider))
        source=op isa ImageRegion ? op.source : (0.0,0.0,0.0,0.0)
        mapping=Transform2D()
        if op isa ImageRegion && op.destination[3]>0 && op.destination[4]>0
            x,y,w,h=op.destination
            sx,sy,sw,sh=source
            mapping=Transform2D(sw/w,0,0,sh/h,sx-x*sw/w,sy-y*sh/h)*inverse_transform(transform)
        end
        push!(result,Draw(geometry,CPUPaint(geometry),clips,state.opacity,state.blend,op isa ClearRegion,
            image,mapping,source,state.sampling))
    end
    result
end

"""
    cpu_plan(renderer, plan, size)

Return the lowered scene for a plan owned by the renderer and the given
physical extent. Replace the cached scene after lowering and scratch
admission succeed. The caller holds the renderer lock.
"""
function _lower_plan_node!(renderer,layers,nodes,counts,source,frame,viewport,size,preparation,skip_sources,reuse,idx::Int)
    skip_sources !== nothing && source.id in skip_sources && return idx
    if reuse
        while idx <= length(renderer.cached_layers) && renderer.cached_layers[idx].source.id < source.id
            idx += 1
        end
    end
    if reuse && idx <= length(renderer.cached_layers) && renderer.cached_layers[idx].source === source
        layer = renderer.cached_layers[idx]
        layer.nodes <= renderer.max_nodes-counts[1] || throw(ArgumentError("CPU node budget exceeded"))
        layer.vertices <= renderer.max_vertices-counts[2] || throw(ArgumentError("CPU total vertex budget exceeded"))
        counts[1] += layer.nodes
        counts[2] += layer.vertices
        idx += 1
    else
        n,v = counts
        draws = lower_nodes(renderer,(source,),frame,viewport,size,0,counts,preparation)
        layer = LoweredLayer(source,isempty(draws) ? nothing : only(draws),counts[1]-n,counts[2]-v)
    end
    push!(layers,layer)
    isnothing(layer.draw) || push!(nodes,layer.draw)
    return idx
end

function _lower_plan_tree!(renderer,layers,nodes,counts,tree::Union{Nothing,Vellum.SceneTree},
                           frame,viewport,size,preparation,skip_sources,reuse,idx::Int)::Int
    tree === nothing && return idx
    idx = _lower_plan_tree!(renderer,layers,nodes,counts,tree.left,frame,viewport,size,preparation,skip_sources,reuse,idx)
    idx = _lower_plan_node!(renderer,layers,nodes,counts,tree.node,frame,viewport,size,preparation,skip_sources,reuse,idx)
    return _lower_plan_tree!(renderer,layers,nodes,counts,tree.right,frame,viewport,size,preparation,skip_sources,reuse,idx)
end

function cpu_plan(renderer,plan,size;skip_sources=nothing)
    plan.backend === renderer || throw(ArgumentError("prepared frame belongs to another renderer"))
    limits = (renderer.max_nodes,renderer.max_vertices,renderer.max_depth,renderer.text_preparation_bytes)
    if renderer.cached_frame !== plan.frame || renderer.cached_size != size ||
       renderer.cached_limits != limits || renderer.cached_skip !== skip_sources
        width,height=plan.frame.size
        isfinite(width) && isfinite(height) && width>0 && height>0 ||
            throw(ArgumentError("CPU logical viewport must be finite and positive"))
        viewport=Transform2D(size[1]/width,0,0,size[2]/height)
        preparation=Vellum._TextPreparation(renderer.text_preparation_bytes)
        previous = renderer.cached_frame
        reuse = previous !== nothing && renderer.cached_limits == limits && renderer.cached_size == size &&
            previous.canvas == plan.frame.canvas && previous.size == plan.frame.size &&
            previous.resources === plan.frame.resources
        layers = LoweredLayer[]
        nodes = Node[]
        idx = 1
        counts = [0,0]
        if plan.frame.nodes isa Vellum.SceneNodes
            _lower_plan_tree!(renderer,layers,nodes,counts,plan.frame.nodes.root,plan.frame,viewport,size,preparation,skip_sources,reuse,idx)
        else
            for source in plan.frame.nodes
                idx = _lower_plan_node!(renderer,layers,nodes,counts,source,plan.frame,viewport,size,preparation,skip_sources,reuse,idx)
            end
        end
        reserve_scratch!(renderer,nested_support(nodes))
        renderer.work_cache=nothing
        renderer.cached_nodes=nodes
        renderer.cached_layers=layers
        renderer.cached_limits=limits
        renderer.cached_frame=plan.frame
        renderer.cached_size=size
        renderer.cached_skip=skip_sources
    end
    renderer.cached_nodes
end

"""
    coverage_work_bound(renderer, nodes, w, h, reference)

Estimate predicates, traversal and commit work for a physical region and
the selected coverage mode. The local `count_nodes(items)` traversal
accumulates group and geometry counts into the estimate. Use arbitrary-width
arithmetic throughout.
"""
function _count_work_nodes(items)::NTuple{4,Int128}
    vertices=Int128(0); contours=Int128(0); masks=Int128(0); groups=Int128(0)
    for node in items
        if node isa Group
            groups+=1
            cv,cc,cm,cg = _count_work_nodes(node.children)
            vertices+=cv; contours+=cc; masks+=cm; groups+=cg
        else
            for geometry in (node.geometry,node.clips...)
                masks+=1
                contours+=length(geometry.contours)
                for contour in geometry.contours
                    vertices+=length(contour.points)
                end
            end
        end
    end
    return vertices,contours,masks,groups
end

function coverage_work_bound(renderer,nodes,w,h,reference)
    vertices,contours,masks,groups = _count_work_nodes(nodes)
    hx,hy=nested_support(nodes)
    if max(Int128(w),Int128(h),Int128(hx),Int128(hy)) <= 1_000_000 && vertices <= 1_000_000_000
        columns=(Int128(renderer.tile_size)+2*Int128(hx))*renderer.samples
        rows=(Int128(renderer.tile_size)+2*Int128(hy))*renderer.samples
        tiles=cld(Int128(w),renderer.tile_size)*cld(Int128(h),renderer.tile_size)
        search=Int128(ndigits(columns;base=2))
        predicates=reference ? 2*rows*columns*vertices : rows*vertices*search
        traversals=reference ? 2*rows*columns*(vertices+contours+masks) :
            rows*(vertices*(search+4)+contours+
                  8*columns*(contours+masks)+2*Int128(length(renderer.crossings))*masks)+
            2*Int128(length(renderer.mask))*masks
        traversals+=Int128(length(renderer.scratch[1]))*(groups+1)
        big_tiles=BigInt(tiles)
        big_preds=BigInt(predicates)
        return (;tiles=big_tiles,vertices=BigInt(vertices),contours=BigInt(contours),masks=BigInt(masks),
          predicates=big_tiles*big_preds,traversal_units=big_tiles*BigInt(traversals),
          fallback_primitives=big_tiles*big_preds*Vellum.PortableGeometry.ORIENTATION_PRIMITIVE_BOUND,
          commit_bytes=BigInt(4)*w*h,reference)
    end
    big_vertices=BigInt(vertices); big_contours=BigInt(contours)
    big_masks=BigInt(masks); big_groups=BigInt(groups)
    columns=(BigInt(renderer.tile_size)+2hx)*renderer.samples
    rows=(BigInt(renderer.tile_size)+2hy)*renderer.samples
    tiles=cld(BigInt(w),renderer.tile_size)*cld(BigInt(h),renderer.tile_size)
    search=ndigits(columns;base=2) # ceil(log2(columns+1))
    predicates=reference ? 2rows*columns*big_vertices : rows*big_vertices*search
    traversals=reference ? 2rows*columns*(big_vertices+big_contours+big_masks) :
        rows*(big_vertices*(search+4)+big_contours+
              8columns*(big_contours+big_masks)+2BigInt(length(renderer.crossings))*big_masks)+
        2BigInt(length(renderer.mask))*big_masks
    traversals+=BigInt(length(renderer.scratch[1]))*(big_groups+1)
    (;tiles,vertices=big_vertices,contours=big_contours,masks=big_masks,
      predicates=tiles*predicates,traversal_units=tiles*traversals,
      fallback_primitives=tiles*predicates*Vellum.PortableGeometry.ORIENTATION_PRIMITIVE_BOUND,
      commit_bytes=BigInt(4)*w*h,reference)
end

"""
    coverage_work_candidate(renderer, nodes, w::Int, h::Int, reference::Bool)

Return the current plan's work estimate, or compute a new candidate when
the estimator's inputs differ. The caller holds the renderer lock and
passes its current prepared nodes. Retain the candidate after admission.
"""
function coverage_work_candidate(renderer,nodes,w::Int,h::Int,reference::Bool)
    dimensions=(w,h,renderer.tile_size,renderer.samples,length(renderer.crossings),
        length(renderer.mask),length(renderer.scratch[1]))
    cache=renderer.work_cache
    if cache !== nothing && cache.dimensions==dimensions && cache.reference==reference
        return cache
    end
    report=coverage_work_bound(renderer,nodes,w,h,reference)
    WorkCache(dimensions,reference,report)
end

"""
    composite(dst::RGBA, src::RGBA, blend)

Composite premultiplied samples with source-over or multiply. Return
normalized RGBA with source-over alpha.
"""
@inline function composite(dst::RGBA,src::RGBA,blend)
    alpha=src[4]+dst[4]*(1-src[4])
    blend === :source_over && return (
        src[1]+dst[1]*(1-src[4]),src[2]+dst[2]*(1-src[4]),
        src[3]+dst[3]*(1-src[4]),alpha)
    return ntuple(i -> i==4 ? alpha :
        src[i]*(1-dst[4])+dst[i]*(1-src[4])+src[i]*dst[i],4)
end

"""
    image_pixel(image, x, y)

Read a normalized texel from a dense image using its row stride. The sampler
has already clamped its zero-based coordinates to the source and image.
"""
@inline function image_pixel(image::ImageData,x,y)
    offset=y*image.row_stride+4*x
    ntuple(c -> image.pixels[offset+c]/255,4)
end
"""
    sample_image(draw, point)

Map a physical sample to the dense image's texel space. Apply nearest
or bilinear filtering with each tap clamped to the declared source.
"""
function sample_image(draw,point)::RGBA
    x,y=Vellum.map_point(draw.mapping,point)
    image = draw.image::ImageData
    l,t,r,b = draw.texel_bounds
    if draw.sampling === :nearest
        return image_pixel(image,clamp(floor(Int,x),l,r),clamp(floor(Int,y),t,b))
    end
    x-=0.5; y-=0.5
    ix,iy=floor(Int,x),floor(Int,y)
    wx,wy=x-ix,y-iy
    x1,x2 = clamp(ix,l,r),clamp(ix+1,l,r)
    y1,y2 = clamp(iy,t,b),clamp(iy+1,t,b)
    a1=image_pixel(image,x1,y1)
    a2=image_pixel(image,x2,y1)
    a3=image_pixel(image,x1,y2)
    a4=image_pixel(image,x2,y2)
    ntuple(i -> (a1[i]*(1-wx)+a2[i]*wx)*(1-wy)+(a3[i]*(1-wx)+a4[i]*wx)*wy,4)
end

"""
    clear_provider_cache!(renderer::Renderer)

Close resident tile buffers and empty the cache under the renderer lock
while retaining usage counters. An active render callback cannot clear it.
"""
function clear_provider_cache!(renderer::Renderer)
    lock(renderer.guard) do
        p=renderer.provider
        p.running && Vellum.model_error(:invalid_state,"cannot clear a CPU cache from an execution callback")
        foreach(t->close(t.buffer),values(p.tiles))
        empty!(p.tiles)
    end
    nothing
end
"""
    provider_usage(renderer::Renderer)

Snapshot current and peak payload bytes, work reservations, cache traffic
and active provider leases under the renderer lock. Cache reservations charge
full tile sizes. Resident bytes reflect the actual buffers, including edge
tiles. The committed count records bytes published to destinations.
"""
function provider_usage(renderer::Renderer)
    lock(renderer.guard) do
        p=renderer.provider
        (;cache_bytes=length(p.tiles)*p.tile_size^2*4,cache_entries=length(p.tiles),
          resident_cache_bytes=sum(t->ImageStorage.descriptor_extent(t.buffer.descriptor),values(p.tiles);init=0),
          peak_cache_bytes=p.peak_cache,cache_limit=p.cache_limit,
          output_bytes=length(p.output),peak_output_bytes=p.peak_output,output_limit=p.output_limit,
          color_bytes=length(p.colors)*32,peak_workspace_bytes=p.peak_workspace,
          workspace_limit=p.workspace_limit,source_pixels=p.source_pixels,samples=p.samples,
          admitted_source_pixels=p.admitted_source_pixels,admitted_samples=p.admitted_samples,
          source_limit=p.source_limit,sample_limit=p.sample_limit,
          hits=p.hits,loads=p.loads,evictions=p.evictions,copied_bytes=p.copied,
          active_region_leases=p.active_region_leases,peak_region_leases=p.peak_region_leases,
          peak_region_bytes=p.peak_region_bytes,peak_conversion_bytes=p.peak_conversion_bytes,
          source_staging_reservation=p.admitted_samples>0 ? p.tile_size^2*12 : 0,
          committed_output_bytes=p.committed_output_bytes,
          active_bindings=length(p.bindings),execution_active=p.execution!==nothing,running=p.running,closed=p.closed)
    end
end
"""
    Base.close(renderer::Renderer)

Release provider, derived text and orientation storage and invalidate the
cached plan. Existing surface pixels remain readable. Closing is
idempotent. A render callback cannot close its active renderer.
"""
function Base.close(renderer::Renderer)
    lock(renderer.guard) do
        renderer.provider.closed && return nothing
        renderer.provider.running && Vellum.model_error(:invalid_state,"cannot close a CPU renderer from an execution callback")
        renderer.provider.closed=true
        clear_provider_cache!(renderer)
        renderer.provider.output=UInt8[]
        renderer.provider.colors=Matrix{RGBA}(undef,0,0)
        renderer.orientation=UInt64[]
        renderer.reserved_bytes-=Vellum.PortableGeometry.ORIENTATION_BYTES
        renderer.work_bound=(;)
        renderer.work_cache=nothing
        renderer.cached_frame=nothing
        empty!(renderer.cached_nodes)
        empty!(renderer.cached_layers)
        clear_text_cache!(renderer)
    end
    nothing
end

"""
    begin_provider_execution!(renderer, plan)

Validate plan ownership and acquire independent execution pins plus one
binding per distinct external raster revision. Return whether the plan
uses external resources. The caller holds the guard and unwinds partial
acquisitions with `end_provider_execution!`.
"""
function begin_provider_execution!(renderer,plan)
    p=renderer.provider
    p.closed && Vellum.model_error(:resource_unavailable,"CPU renderer is closed")
    plan.backend===renderer || throw(ArgumentError("prepared frame belongs to another renderer"))
    external=any(r->r.payload isa RasterReference,plan.frame.resources)
    if external
        plan.retention isa ImageTiles.AbstractRevisionLease && ImageTiles.revision_resolver(plan.retention)===p.registry ||
            Vellum.model_error(:invalid_input,"CPU provider plan lacks its registry retention")
    else
        plan.retention===nothing || Vellum.model_error(:invalid_input,"unexpected CPU plan retention")
        return false
    end
    # This admission linearizes with plan close before geometry-cache access.
    p.execution=Vellum.execution_retention(plan)
    for record in plan.frame.resources
        d=record.payload
        d isa RasterReference || continue
        if !haskey(p.bindings,d)
            lease=ImageTiles.acquire_revision(p.execution,d)
            try
                p.bindings[d]=lease
            catch
                close(lease)
                rethrow()
            end
        end
    end
    true
end
"""
    end_provider_execution!(p)

Clear and close all per-draw bindings and the execution pin. Report
cleanup errors together after attempting every release.
"""
function end_provider_execution!(p)
    failures=Any[]
    for lease in values(p.bindings)
        try close(lease) catch error;push!(failures,error) end
    end
    empty!(p.bindings)
    execution=p.execution
    p.execution=nothing
    if execution!==nothing
        try close(execution) catch error;push!(failures,error) end
    end
    isempty(failures) || throw(CompositeException(failures))
    nothing
end
"""
    provider_samples_bound(nodes, w, h, samples)

Count the largest number of source sample positions exercised per output
tile. Include expanded group extents and both sample axes.
"""
function _provider_samples_int128(nodes,w::Int128,h::Int128,samples::Int128)::Int128
    total=Int128(0)
    for node in nodes
        if node isa Group
            total+=_provider_samples_int128(node.children,w+2*Int128(node.radius[1]),h+2*Int128(node.radius[2]),samples)
        elseif node.image isa RasterReference
            total+=w*h*(samples*samples)
        end
    end
    total
end

function provider_samples_bound(nodes,w,h,samples)
    if max(Int128(w),Int128(h)) <= 1_000_000 && Int128(samples) <= 16
        return BigInt(_provider_samples_int128(nodes,Int128(w),Int128(h),Int128(samples)))
    end
    total=BigInt(0)
    for node in nodes
        if node isa Group
            total+=provider_samples_bound(node.children,w+2*node.radius[1],h+2*node.radius[2],samples)
        elseif node.image isa RasterReference
            total+=BigInt(w)*h*samples^2
        end
    end
    total
end
"""
    reserve_provider!(renderer, nodes, w, h)

Admit worst-case source and sample work, private packed output, float
sample storage and one conversion. Grow buffers within their peak budgets
and reset per-draw work counters. Throw `ModelError(:resource_limit)`
before committing pixels if a reservation exceeds its budget.
"""
function reserve_provider!(renderer,nodes,w,h)
    p=renderer.provider
    # Cover every output tile's expanded group support, including edge tiles conservatively.
    support=nested_support(nodes)
    tw,th=renderer.tile_size+2*support[1],renderer.tile_size+2*support[2]
    tiles=BigInt(cld(w,renderer.tile_size))*cld(h,renderer.tile_size)
    samples=tiles*provider_samples_bound(nodes,renderer.tile_size,renderer.tile_size,renderer.samples)
    source=samples*4*p.tile_size^2
    samples<=p.sample_limit && source<=p.source_limit ||
        Vellum.model_error(:resource_limit,"CPU provider sample/source work reservation exceeded")
    output=BigInt(w)*h*4
    output<=p.output_limit || Vellum.model_error(:resource_limit,"CPU provider output budget exceeded")
    output_growth=output>length(p.output)
    output_peak=output_growth ? output+length(p.output) : BigInt(length(p.output))
    output_peak<=p.output_limit || Vellum.model_error(:resource_limit,"CPU provider output growth exceeds budget")
    cw,ch=tw*renderer.samples,th*renderer.samples
    color_growth=samples>0 && (cw>size(p.colors,1) || ch>size(p.colors,2))
    colors=BigInt(cw)*ch*32
    temporary=samples>0 ? BigInt(p.tile_size)^2*12 : BigInt(0)
    workspace=(color_growth ? colors+length(p.colors)*32 : BigInt(length(p.colors))*32)+temporary
    workspace<=p.workspace_limit || Vellum.model_error(:resource_limit,"CPU provider workspace/growth budget exceeded")
    new_output=output_growth ? Vector{UInt8}(undef,Int(output)) : p.output
    new_colors=color_growth ? Matrix{RGBA}(undef,cw,ch) : p.colors
    p.output=new_output
    p.colors=new_colors
    p.peak_output=max(p.peak_output,Int(output_peak))
    p.peak_workspace=max(p.peak_workspace,Int(workspace))
    p.admitted_samples=Int(samples);p.admitted_source_pixels=Int(source)
    p.source_pixels=0;p.samples=0
    nothing
end
"""
    checked_source_floor(value)

Round a finite mapped texel coordinate down to an addressable integer.
An unaddressable value raises `ArgumentError`.
"""
function checked_source_floor(value)
    isfinite(value) && typemin(Int)<value<typemax(Int) ||
        throw(ArgumentError("mapped raster coordinate is not addressable"))
    floor(Int,value)
end
"""
    provider_pixel!(renderer, d, x, y, source, token)

Read one premultiplied texel under the retained revision binding. Clamp
the zero-based coordinates to `source`, look up the exact tile and convert
new leases to RGBA8 within the source/cache budgets. Evict the
least-recently-used tile when needed. Close temporary leases before
returning normalized channels. Source, budget and cancellation errors
propagate.
"""
function provider_pixel!(renderer,d,x,y,source,token)::RGBA
    p=renderer.provider
    m=d.metadata
    sx,sy,sw,sh=source
    lx=sx<=0 ? 0 : checked_source_floor(sx)
    ly=sy<=0 ? 0 : checked_source_floor(sy)
    hx=sx+sw>=m.width ? Int(m.width-1) : ceil(Int,sx+sw)-1
    hy=sy+sh>=m.height ? Int(m.height-1) : ceil(Int,sy+sh)-1
    x=clamp(x,lx,hx);y=clamp(y,ly,hy)
    t=p.tile_size
    tx,ty=div(x,t)*t,div(y,t)*t
    key=(d,tx,ty)
    p.clock=Base.checked_add(p.clock,UInt64(1))
    tile=get(p.tiles,key,nothing)
    if tile===nothing
        check_cancel(token)
        width,height=min(t,Int(m.width)-tx),min(t,Int(m.height)-ty)
        pixels=width*height
        pixels<=p.source_limit-p.source_pixels ||
            Vellum.model_error(:resource_limit,"CPU provider source work exhausted")
        p.source_pixels+=pixels
        capacity=div(p.cache_limit,t*t*4)
        if length(p.tiles)==capacity
            oldest=first(keys(p.tiles))
            for (candidate,value) in p.tiles
                value.used<p.tiles[oldest].used && (oldest=candidate)
            end
            close(pop!(p.tiles,oldest).buffer)
            p.evictions=Base.checked_add(p.evictions,1)
        end
        # Region/source read-close finishes inside the retained revision adapter.
        raw=ImageStorage.borrow_pixels(p.bindings[d],(tx,ty,width,height);copy_policy=:allow,
                            budget_bytes=t*t*12,cancelled=()->(check_cancel(token);false))
        p.active_region_leases+=1
        p.peak_region_leases=max(p.peak_region_leases,p.active_region_leases)
        native_bytes=ImageStorage.descriptor_extent(raw.buffer.descriptor)
        p.peak_region_bytes=max(p.peak_region_bytes,native_bytes)
        p.peak_conversion_bytes=max(p.peak_conversion_bytes,native_bytes+pixels*4)
        converted=nothing
        try
            converted=ImageStorage.convert_buffer(raw.buffer;format=:rgba8,alpha=:premultiplied,
                                       color_space=:srgb,budget_bytes=t*t*4)
            p.copied=Base.checked_add(p.copied,Base.checked_add(raw.report.copied_bytes,converted.report.copied_bytes))
            check_cancel(token)
            tile=RasterTile(converted.buffer,p.clock)
            p.tiles[key]=tile
            converted=nothing
            p.loads=Base.checked_add(p.loads,1)
            p.peak_cache=max(p.peak_cache,length(p.tiles)*t*t*4)
        finally
            converted===nothing || close(converted.buffer)
            try close(raw) finally p.active_region_leases-=1 end
        end
    else
        p.hits=Base.checked_add(p.hits,1)
    end
    tile.used=p.clock
    buffer=tile.buffer
    offset=4*((y-ty)*buffer.descriptor.metadata.width+x-tx)
    bytes=buffer.owner.bytes::Vector{UInt8}
    ntuple(c->bytes[offset+c]/255,4)
end
"""
    provider_color!(renderer, draw, point, token)

Charge one physical sample position and filter the exact provider revision
using the draw's texel mapping and nearest or bilinear sampling.
"""
function provider_color!(renderer,draw,point,token)::RGBA
    p=renderer.provider
    p.samples<p.sample_limit || Vellum.model_error(:resource_limit,"CPU provider sample work exhausted")
    p.samples+=1
    x,y=Vellum.map_point(draw.mapping,point)
    if draw.sampling===:nearest
        return provider_pixel!(renderer,draw.image,checked_source_floor(x),checked_source_floor(y),draw.source,token)
    end
    x-=0.5;y-=0.5
    ix,iy=checked_source_floor(x),checked_source_floor(y)
    wx,wy=x-ix,y-iy
    a=provider_pixel!(renderer,draw.image,ix,iy,draw.source,token)
    b=provider_pixel!(renderer,draw.image,ix+1,iy,draw.source,token)
    c=provider_pixel!(renderer,draw.image,ix,iy+1,draw.source,token)
    d=provider_pixel!(renderer,draw.image,ix+1,iy+1,draw.source,token)
    ntuple(i->(a[i]*(1-wx)+b[i]*wx)*(1-wy)+(c[i]*(1-wx)+d[i]*wx)*wy,4)
end
"""
    sample_coordinate(origin, index, samples)

Return the physical center of the one-based subpixel sample measured from
the integer pixel origin. The dyadic offset and usual pixel coordinates are
exactly representable. Use a widened numerator for larger coordinates.
"""
@inline function sample_coordinate(origin,index,samples)
    if -(Int64(1)<<53) <= origin <= (Int64(1)<<53) && 1 <= index <= (Int64(1)<<52)
        return Float64(Int64(origin)) + (Float64(index)-0.5)/samples
    end
    numerator = Int128(origin)*(2*Int128(samples))+2*Int128(index)-1
    Float64(numerator)/(2*samples)
end
"""
    covered_sample(draw, point, workspace, token)

Check the draw and each clip at the physical point with the direct
containment predicate. Reuse the orientation workspace and check cancellation.
"""
function covered_sample(draw,point,workspace,token)
    contains(draw.geometry,point,workspace,token) || return false
    for clip in draw.clips
        contains(clip,point,workspace,token) || return false
    end
    true
end
"""
    provider_colors!(renderer, draw, x0, y0, w, h, reference, token)

Fill the sample workspace for covered points in a physical tile. Use
direct containment in reference mode and the prepared mask in scanline
mode. The caller has admitted the workspace and source work.
"""
function provider_colors!(renderer,draw,x0,y0,w,h,reference,token)
    samples=renderer.samples
    for row in 1:h*samples
        check_cancel(token)
        for column in 1:w*samples
            (column-1)%256==0 && check_cancel(token)
            point=(sample_coordinate(x0,column,samples),sample_coordinate(y0,row,samples))
            covered=reference ? covered_sample(draw,point,renderer.orientation,token) :
                renderer.mask[column,row]
            covered || continue
            renderer.provider.colors[column,row]=provider_color!(renderer,draw,point,token)
        end
    end
    nothing
end

"""
    crossing_column(a, b, y, x0, samples, columns, workspace=nothing, token=nothing)

Find the first one-based sample column on the accepted side of the
directed edge at physical ordinate `y`. Return `columns+1` beyond the row.
Use the exact orientation predicate with an optional scratch workspace
and cancellation token.
"""
function crossing_column(a,b,y,x0,samples,columns,workspace=nothing,token=nothing)
    lo,hi=1,columns+1
    upward=b[2]>a[2]
    while lo<hi
        check_cancel(token)
        middle=lo+(hi-lo)÷2
        x=sample_coordinate(x0,middle,samples)
        side=Vellum.PortableGeometry.orientation_sign(a,b,(x,y),workspace,token)
        if upward ? side<=0 : side>=0
            hi=middle
        else
            lo=middle+1
        end
    end
    lo
end

"""
    clear_mask!(mask, token)

Reset the coverage bit chunks and checkpoint cancellation every four chunks.
"""
function clear_mask!(mask,token)
    for i in eachindex(mask.chunks)
        (i-1)%4==0 && check_cancel(token)
        mask.chunks[i]=0
    end
end
"""
    clear_pixels!(pixels, token)

Fill the scratch pixels with transparent black and checkpoint cancellation
every 256 elements.
"""
function clear_pixels!(pixels,token)
    for i in eachindex(pixels)
        (i-1)%256==0 && check_cancel(token)
        pixels[i]=TRANSPARENT
    end
end
"""
    clear_columns!(bins, columns, token)

Clear the first `columns` entries. The caller admits this range against the
row capacity. Check cancellation every 256 writes and propagate
`RenderCancelled`; a later mask row clears its own active range again.
"""
function clear_columns!(bins,columns,token)
    for column in 1:columns
        (column-1)%256==0 && check_cancel(token)
        bins[column]=0
    end
end
"""
    sweep_crossings!(bins, mask, row, columns, rule, union_pieces, token)

Consume the signed crossing deltas for the active row. Replace the covered
samples using the fill rule, or OR the coverage of one union piece into
the mask. Check cancellation every 128 columns. The caller resets active
bins before retrying a cancelled row.
"""
function sweep_crossings!(bins,mask,row,columns,rule,union_pieces,token)
    winding=0
    for column in 1:columns
        (column-1)%128==0 && check_cancel(token)
        winding+=bins[column]
        bins[column]=0
        if union_pieces
            mask[column,row] |= winding!=0
        else
            mask[column,row]=rule === :nonzero ? winding!=0 : isodd(winding)
        end
    end
    return nothing
end
"""
    raster_mask!(renderer, mask, geometry, x0, y0, w, h, token=nothing)

Fill the reusable sample mask for the integer pixel tile at `(x0, y0)`.
Use half-open contour crossings and the geometry's winding or union rule.
The caller owns the renderer and admits an extent that fits its scratch.
Cancellation and predicate failures propagate. Each new row clears the
active crossing bins before use.
"""
function raster_mask!(renderer,mask,geometry,x0,y0,w,h,token=nothing)
    check_cancel(token)
    clear_mask!(mask,token)
    samples=renderer.samples
    rect = rectangle_bounds(geometry)
    if !isnothing(rect)
        l,t,r,b = rect
        first_col = samples_before(l,x0,samples,w*samples)+1
        last_col = samples_before(r,x0,samples,w*samples)
        first_row = samples_before(t,y0,samples,h*samples)+1
        last_row = samples_before(b,y0,samples,h*samples)
        if first_col <= last_col
            for row in first_row:last_row
                check_cancel(token)
                mask[first_col:last_col,row] .= true
            end
        end
        return nothing
    end
    for row in 1:h*samples
        check_cancel(token)
        y=sample_coordinate(y0,row,samples)
        columns=w*samples
        clear_columns!(renderer.crossings,columns,token)
        for contour in geometry.contours
            check_cancel(token)
            # Each closed crossing loop contributes zero winding outside its bounds.
            # A curved stroke may contain thousands of pieces outside this sample row.
            left,top,right,bottom = contour.bounds
            top <= y < bottom && left < x0+w && x0 < right || continue
            points=contour.points
            for i in eachindex(points)
                (i-1)%256==0 && check_cancel(token)
                a=points[i]; b=points[mod1(i+1,length(points))]
                if min(a[2],b[2])<=y<max(a[2],b[2])
                    column=crossing_column(a,b,y,x0,samples,columns,renderer.orientation,token)
                    if column<=columns
                        renderer.crossings[column]+=b[2]>a[2] ? 1 : -1
                    end
                end
            end
            # Union pieces must retain independent winding, even when opposite.
            geometry.union_pieces && sweep_crossings!(renderer.crossings,mask,row,columns,
                geometry.winding,true,token)
        end
        if !geometry.union_pieces
            # Signed bins and their prefix are bounded by the admitted segment count.
            sweep_crossings!(renderer.crossings,mask,row,columns,geometry.winding,false,token)
        end
    end
    nothing
end

"""
    reference_color(geometry, point)

Evaluate a prepared paint through the portable geometry reference path.
"""
reference_color(geometry,point)::RGBA = paint_color(geometry,point)

"""
    source_pixel(draw, x, y, samples, reference, mask, mx, my,
                 colors=nothing, workspace=nothing, token=nothing)

Return the opacity-adjusted premultiplied source color and coverage averaged
over the physical pixel's sample grid. Choose direct containment or the
prepared mask. Image draws use dense texels or previously staged provider
colors. Clears use the coverage fraction to remove destination color.
"""
@inline function _mask_hits(chunks::Vector{UInt64}, mstride::Int, row_mask::UInt64,
                            mx::Int, my::Int, samples::Int)
    hits = 0
    for sy in 0:samples-1
        bit = mx + (my + sy) * mstride
        @inbounds bits = chunks[(bit >>> 6) + 1] >>> (bit & 63)
        hits += count_ones(bits & row_mask)
    end
    return hits
end

@inline function _mask_any_hit(chunks::Vector{UInt64}, mstride::Int, row_mask::UInt64,
                               mx::Int, my::Int, samples::Int)
    for sy in 0:samples-1
        bit = mx + (my + sy) * mstride
        @inbounds bits = chunks[(bit >>> 6) + 1] >>> (bit & 63)
        (bits & row_mask) != 0 && return true
    end
    return false
end

function source_pixel(draw,x,y,samples,reference,mask,mx,my,colors=nothing,workspace=nothing,token=nothing)
    check_cancel(token)
    if draw.image === nothing && isempty(draw.paint.stops)
        hits=0
        if reference
            # The predicate oracle owns coverage. Use the same normalization for
            # constant paint so repeated floating-point sums cannot shift a byte tie.
            for sy in 1:samples,sx in 1:samples
                point=(sample_coordinate(x,sx,samples),sample_coordinate(y,sy,samples))
                hits+=covered_sample(draw,point,workspace,token)
            end
        else
            hits = _mask_hits(mask.chunks, size(mask, 1), (UInt64(1)<<samples)-1, mx, my, samples)
        end
        coverage=hits/(samples*samples)
        factor=coverage*draw.opacity
        color=draw.paint.color
        return (color[1]*factor,color[2]*factor,color[3]*factor,color[4]*factor),coverage
    end
    r=g=b=a=0.0
    hits=0
    if reference
        for sy in 1:samples, sx in 1:samples
            point=(sample_coordinate(x,sx,samples),sample_coordinate(y,sy,samples))
            covered_sample(draw,point,workspace,token) || continue
            hits+=1
            if !draw.clear
                color=(draw.image isa RasterReference ? colors[mx+sx,my+sy] :
                    draw.image !== nothing ? sample_image(draw,point) :
                    reference_color(draw.geometry,point))::RGBA
                r+=color[1];g+=color[2];b+=color[3];a+=color[4]
            end
        end
    else
        chunks = mask.chunks
        mstride = size(mask, 1)
        row_mask = (UInt64(1) << samples) - 1
        for sy in 1:samples
            bit = mx + (my + sy - 1) * mstride
            @inbounds bits = (chunks[(bit >>> 6) + 1] >>> (bit & 63)) & row_mask
            bits == 0 && continue
            py = sample_coordinate(y, sy, samples)
            while bits != 0
                sx = trailing_zeros(bits) + 1
                bits &= bits - 1
                hits += 1
                if !draw.clear
                    color = (draw.image isa RasterReference ? colors[mx+sx, my+sy] :
                        draw.image !== nothing ? sample_image(draw, (sample_coordinate(x, sx, samples), py)) :
                        sample_paint(draw.paint, (sample_coordinate(x, sx, samples), py)))::RGBA
                    r += color[1]; g += color[2]; b += color[3]; a += color[4]
                end
            end
        end
    end
    factor=draw.opacity/(samples*samples)
    return (r*factor,g*factor,b*factor,a*factor),hits/(samples*samples)
end

"""
    blur_group!(renderer, target, child, node, w, h, token)

Filter the isolated group in `child` and composite its `w × h` physical
interior into `target`. The lowered plan reserves distinct scratch
layers, including the child's horizontal and vertical halo and the
reusable horizontal sums. The caller holds the renderer lock and supplies
the admitted extent. Sum each window in order, normalize once, and apply
the group's opacity and blend. Check cancellation before each row and
propagate `RenderCancelled`. Return `nothing`.
"""
function blur_group!(renderer, target, child, node, w, h, token)
    rx, ry = node.radius
    horizontal = renderer.horizontal
    # Scratch from the lowered plan includes every offset of both passes.
    # Fixed window order keeps tile and region results identical.
    for y in 1:(h + 2*ry)
        check_cancel(token)
        @inbounds for x in 1:w
            r = g = b = a = 0.0
            for offset in 0:(2*rx)
                color = child[x + offset, y]
                r += color[1]
                g += color[2]
                b += color[3]
                a += color[4]
            end
            horizontal[x, y] = (r, g, b, a)
        end
    end
    normalization = Float64(2*rx + 1) * Float64(2*ry + 1)
    for y in 1:h
        check_cancel(token)
        @inbounds for x in 1:w
            r = g = b = a = 0.0
            for offset in 0:(2*ry)
                color = horizontal[x, y + offset]
                r += color[1]
                g += color[2]
                b += color[3]
                a += color[4]
            end
            source = (r/normalization*node.opacity, g/normalization*node.opacity,
                      b/normalization*node.opacity, a/normalization*node.opacity)
            target[x, y] = composite(target[x, y], source, node.blend)
        end
    end
    return nothing
end

"""Count tile samples strictly before an edge, using the rasterizer's half-open fill rule."""
@inline function samples_before(edge,origin,samples,count)
    lo,hi = 0,count
    while lo < hi
        mid = lo + (hi-lo)÷2
        if sample_coordinate(origin,mid+1,samples) < edge
            lo = mid+1
        else
            hi = mid
        end
    end
    return lo
end

@inline function _draw_rect_partial!(target, x, y, cols, rows, inv_full, full_hits, color, opacity, clear, blend, opaque)
    hits = cols * rows
    if opaque && hits == full_hits
        @inbounds target[x+1,y+1] = color
    else
        coverage = hits * inv_full
        @inbounds dst = target[x+1,y+1]
        if clear
            inv_cov = 1 - coverage
            @inbounds target[x+1,y+1] = (dst[1]*inv_cov, dst[2]*inv_cov, dst[3]*inv_cov, dst[4]*inv_cov)
        else
            factor = coverage * opacity
            src = (color[1]*factor, color[2]*factor, color[3]*factor, color[4]*factor)
            @inbounds target[x+1,y+1] = composite(dst, src, blend)
        end
    end
    return nothing
end

"""Composite a solid axis-aligned rectangle using exact horizontal and vertical sample counts."""
function draw_rectangle!(target,draw,x0,y0,w,h,samples,token)
    l,t,r,b = draw.rectangle
    left = samples_before(l,x0,samples,w*samples)
    right = samples_before(r,x0,samples,w*samples)
    top = samples_before(t,y0,samples,h*samples)
    bottom = samples_before(b,y0,samples,h*samples)
    left < right && top < bottom || return
    color = draw.paint.color
    opacity = draw.opacity
    clear = draw.clear
    blend = draw.blend
    opaque = !clear && opacity == 1 && color[4] == 1 && blend === :source_over
    full_hits = samples * samples
    inv_full = 1.0 / full_hits
    min_x, max_x = fld(left, samples), cld(right, samples) - 1
    min_y, max_y = fld(top, samples), cld(bottom, samples) - 1
    full_x0, full_x1 = cld(left, samples), fld(right, samples) - 1
    full_y0, full_y1 = cld(top, samples), fld(bottom, samples) - 1
    has_interior_x = full_x0 <= full_x1
    full_src = (color[1]*opacity, color[2]*opacity, color[3]*opacity, color[4]*opacity)
    for y in min_y:max_y
        check_cancel(token)
        rows = min(bottom,(y+1)*samples) - max(top,y*samples)
        if has_interior_x && full_y0 <= y <= full_y1
            @inbounds for x in min_x:(full_x0 - 1)
                (x%256 == 0) && check_cancel(token)
                cols = min(right,(x+1)*samples) - max(left,x*samples)
                _draw_rect_partial!(target, x, y, cols, rows, inv_full, full_hits, color, opacity, clear, blend, opaque)
            end
            if opaque
                @inbounds for x in full_x0:full_x1
                    (x%256 == 0) && check_cancel(token)
                    target[x+1,y+1] = color
                end
            elseif clear
                @inbounds for x in full_x0:full_x1
                    (x%256 == 0) && check_cancel(token)
                    dst = target[x+1,y+1]
                    target[x+1,y+1] = (dst[1]*0.0, dst[2]*0.0, dst[3]*0.0, dst[4]*0.0)
                end
            else
                @inbounds for x in full_x0:full_x1
                    (x%256 == 0) && check_cancel(token)
                    target[x+1,y+1] = composite(target[x+1,y+1], full_src, blend)
                end
            end
            @inbounds for x in (full_x1 + 1):max_x
                (x%256 == 0) && check_cancel(token)
                cols = min(right,(x+1)*samples) - max(left,x*samples)
                _draw_rect_partial!(target, x, y, cols, rows, inv_full, full_hits, color, opacity, clear, blend, opaque)
            end
        else
            @inbounds for x in min_x:max_x
                (x%256 == 0) && check_cancel(token)
                cols = min(right,(x+1)*samples) - max(left,x*samples)
                _draw_rect_partial!(target, x, y, cols, rows, inv_full, full_hits, color, opacity, clear, blend, opaque)
            end
        end
    end
    return nothing
end

function _composite_masked_solid!(target, mask::BitMatrix, dx::Int, dy::Int, dw::Int, dh::Int,
                                  samples::Int, color::RGBA, opacity::Float64,
                                  clear::Bool, blend::Symbol, token)
    chunks = mask.chunks
    mstride = size(mask, 1)
    row_mask = (UInt64(1) << samples) - 1
    full_hits = samples * samples
    inv_full = 1.0 / full_hits
    opaque = !clear && opacity == 1 && color[4] == 1 && blend === :source_over
    full_src = (color[1]*opacity, color[2]*opacity, color[3]*opacity, color[4]*opacity)
    for y in 1:dh
        check_cancel(token)
        my = (y - 1) * samples
        @inbounds for x in 1:dw
            (x - 1) % 256 == 0 && check_cancel(token)
            mx = (x - 1) * samples
            hits = _mask_hits(chunks, mstride, row_mask, mx, my, samples)
            hits == 0 && continue
            if hits == full_hits
                if opaque
                    target[dx+x, dy+y] = color
                elseif clear
                    dst = target[dx+x, dy+y]
                    target[dx+x, dy+y] = (dst[1]*0.0, dst[2]*0.0, dst[3]*0.0, dst[4]*0.0)
                else
                    target[dx+x, dy+y] = composite(target[dx+x, dy+y], full_src, blend)
                end
            else
                coverage = hits * inv_full
                dst = target[dx+x, dy+y]
                if clear
                    inv_cov = 1 - coverage
                    target[dx+x, dy+y] = (dst[1]*inv_cov, dst[2]*inv_cov, dst[3]*inv_cov, dst[4]*inv_cov)
                else
                    factor = coverage * opacity
                    src = (color[1]*factor, color[2]*factor, color[3]*factor, color[4]*factor)
                    target[dx+x, dy+y] = composite(dst, src, blend)
                end
            end
        end
    end
    return nothing
end

function _composite_general_pixels!(target, node, ox, oy, dx::Int, dy::Int, dw::Int, dh::Int,
                                    samples::Int, reference::Bool, mask::BitMatrix,
                                    colors, orientation, token)
    chunks = mask.chunks
    mstride = size(mask, 1)
    row_mask = (UInt64(1) << samples) - 1
    for y in 1:dh
        check_cancel(token)
        my = (y - 1) * samples
        py = oy + y - 1
        for x in 1:dw
            (x - 1) % 256 == 0 && check_cancel(token)
            mx = (x - 1) * samples
            if !reference && !_mask_any_hit(chunks, mstride, row_mask, mx, my, samples)
                continue
            end
            src, coverage = source_pixel(node, ox + x - 1, py, samples, reference,
                mask, mx, my, colors, orientation, token)
            @inbounds dst = target[dx+x, dy+y]
            @inbounds target[dx+x, dy+y] = node.clear ?
                ntuple(i -> dst[i]*(1-coverage), 4) :
                composite(dst, src, node.blend)
        end
    end
    return nothing
end

@inline function _node_bounds(node::Node)
    return node isa Group ? node.bounds : node.geometry.bounds
end

function _filter_nodes_bounds!(out::Vector{Node}, nodes::Vector{Node},
                               left::Float64, top::Float64, right::Float64, bottom::Float64)
    empty!(out)
    for node in nodes
        bounds = _node_bounds(node)
        if !isnothing(bounds) && bounds[3] >= left && bounds[4] >= top &&
           bounds[1] <= right && bounds[2] <= bottom
            push!(out, node)
        end
    end
    return out
end

"""
    draw_tile!(renderer, nodes, x0, y0, w, h, depth, token, reference)

Composite the lowered scene into its scratch layer for the physical tile.
Descend into group layers with their filter halos. Use scanline masks or
direct sample predicates according to `reference`. The caller owns the
renderer lock, initializes the target and admits the required scratch.
"""
function draw_tile!(renderer,nodes,x0,y0,w,h,depth,token,reference)
    target=renderer.scratch[depth+1]
    samples = renderer.samples
    left,top = sample_coordinate(x0,1,samples),sample_coordinate(y0,1,samples)
    right,bottom = sample_coordinate(x0,w*samples,samples),sample_coordinate(y0,h*samples,samples)
    active = if !reference && depth + 1 <= length(renderer.tile_nodes) && length(nodes) >= 8
        _filter_nodes_bounds!(renderer.tile_nodes[depth+1], nodes, left, top, right, bottom)
    else
        nodes
    end
    start = 1
    if !reference && isnothing(renderer.provider.execution)
        # An opaque source-over fill covering every sample replaces all earlier layers
        # in this tile. Provider callbacks still observe their usual reads and failures.
        for i in reverse(eachindex(active))
            (i%256 == 0) && check_cancel(token)
            node = active[i]
            if node isa Draw && !isnothing(node.rectangle) && isnothing(node.image) &&
               isempty(node.paint.stops) && !node.clear && node.opacity == 1 &&
               node.paint.color[4] == 1 && node.blend === :source_over
                l,t,r,b = node.rectangle
                if l <= left && right < r && t <= top && bottom < b
                    start = i
                    break
                end
            end
        end
    end
    for i in start:length(active)
        node = active[i]
        check_cancel(token)
        bounds = _node_bounds(node)
        if !reference && (isnothing(bounds) || bounds[3]<left || bounds[4]<top ||
                          bounds[1]>right || bounds[2]>bottom)
            continue
        end
        if node isa Group
            child=renderer.scratch[depth+2]
            clear_pixels!(child,token)
            rx,ry=node.radius
            draw_tile!(renderer,node.children,x0-rx,y0-ry,w+2*rx,h+2*ry,depth+1,token,reference)
            if node.radius==(0,0)
                for y in 1:h,x in 1:w
                    ((y-1)*w+x-1)%256==0 && check_cancel(token)
                    src=ntuple(i -> child[x,y][i]*node.opacity,4)
                    target[x,y]=composite(target[x,y],src,node.blend)
                end
            else
                blur_group!(renderer,target,child,node,w,h,token)
            end
        else
            if !reference && !isnothing(node.rectangle) && isnothing(node.image) && isempty(node.paint.stops)
                draw_rectangle!(target,node,x0,y0,w,h,samples,token)
                continue
            end
            dx,dy,dw,dh = 0,0,w,h
            if !reference
                dx = floor(Int,clamp(bounds[1]-x0,0,w))
                dy = floor(Int,clamp(bounds[2]-y0,0,h))
                dw = ceil(Int,clamp(bounds[3]-x0,0,w))-dx
                dh = ceil(Int,clamp(bounds[4]-y0,0,h))-dy
                (dw > 0 && dh > 0) || continue
                raster_mask!(renderer,renderer.mask,node.geometry,x0+dx,y0+dy,dw,dh,token)
                for clip in node.clips
                    raster_mask!(renderer,renderer.clip_mask,clip,x0+dx,y0+dy,dw,dh,token)
                    for i in eachindex(renderer.mask.chunks)
                        (i-1)%4==0 && check_cancel(token)
                        renderer.mask.chunks[i]&=renderer.clip_mask.chunks[i]
                    end
                end
            end
            node.image isa RasterReference && provider_colors!(renderer,node,x0+dx,y0+dy,dw,dh,reference,token)
            if !reference && node.image === nothing && isempty(node.paint.stops)
                _composite_masked_solid!(target, renderer.mask, dx, dy, dw, dh, samples,
                    node.paint.color, node.opacity, node.clear, node.blend, token)
            elseif -(Int64(1)<<50) <= x0 <= (Int64(1)<<50) && -(Int64(1)<<50) <= y0 <= (Int64(1)<<50) &&
                   dw <= (Int64(1)<<40) && dh <= (Int64(1)<<40)
                _composite_general_pixels!(target, node, Int(x0) + dx, Int(y0) + dy, dx, dy, dw, dh,
                    samples, reference, renderer.mask, renderer.provider.colors, renderer.orientation, token)
            else
                _composite_general_pixels!(target, node, Int128(x0) + dx, Int128(y0) + dy, dx, dy, dw, dh,
                    samples, reference, renderer.mask, renderer.provider.colors, renderer.orientation, token)
            end
        end
    end
    nothing
end

"""
    draw_region!(renderer, nodes, x0, y0, w, h, destination, stride, ox, oy, token, reference)

Draw prepared `nodes` on the global pixel grid in the zero-based rectangle
`(x0, y0, w, h)`. Store premultiplied RGBA8 in `destination`, whose first
pixel is at `(ox, oy)` and whose row `stride` is in pixels.
The caller owns the renderer and validates the destination bounds and scratch
capacity. Drawing and cancellation errors propagate. Return `nothing`.
"""
function draw_region!(renderer, nodes, x0, y0, w, h, destination, stride, ox, oy, token, reference)
    samples = renderer.samples
    tile_size = renderer.tile_size
    region_list = if !reference && w > 0 && h > 0
        r_left = sample_coordinate(x0, 1, samples)
        r_top = sample_coordinate(y0, 1, samples)
        r_right = sample_coordinate(x0, w*samples, samples)
        r_bottom = sample_coordinate(y0, h*samples, samples)
        _filter_nodes_bounds!(renderer.region_nodes, nodes, r_left, r_top, r_right, r_bottom)
    else
        nodes
    end
    for ty in y0:tile_size:(y0 + h - 1)
        th = min(tile_size, y0 + h - ty)
        band_list = if !reference && w > 0 && h > 0
            b_top = sample_coordinate(ty, 1, samples)
            b_bottom = sample_coordinate(ty, th*samples, samples)
            _filter_nodes_bounds!(renderer.band_nodes, region_list, -Inf, b_top, Inf, b_bottom)
        else
            region_list
        end
        for tx in x0:tile_size:(x0 + w - 1)
            check_cancel(token)
            tw = min(tile_size, x0 + w - tx)
            clear_pixels!(renderer.scratch[1],token)
            draw_tile!(renderer,band_list,tx,ty,tw,th,0,token,reference)
            check_cancel(token)
            dx,dy = tx-ox,ty-oy
            scratch = renderer.scratch[1]
            @inbounds for y in 1:th,x in 1:tw
                ((y-1)*tw+x-1)%64==0 && check_cancel(token)
                color = scratch[x,y]
                offset = 4*((dy+y-1)*stride+dx+x-1)
                destination[offset+1] = round(UInt8,255*clamp(color[1],0,1))
                destination[offset+2] = round(UInt8,255*clamp(color[2],0,1))
                destination[offset+3] = round(UInt8,255*clamp(color[3],0,1))
                destination[offset+4] = round(UInt8,255*clamp(color[4],0,1))
            end
        end
    end
    return nothing
end

"""
    Vellum.execute!(renderer::Renderer, surface::CPUSurface, plan::PreparedFrame;
                    region=nothing, cancellation=nothing, reference=false, skip_sources=nothing)

Render synchronously and return the surface. `region` selects a zero-based
physical pixel rectangle `(x, y, width, height)` within the surface.
`skip_sources` names top-level source ids whose pixels the caller supplies
elsewhere (for example an opaque translation copy); their lowering is omitted
from this draw and a cached lowering built with a different set never reuses
it. Direct sample predicates can replace the scanline coverage path.
External raster work completes in private storage and publishes after
cleanup and a final cancellation checkpoint. A failed or interrupted
in-memory draw may invalidate the surface once writing starts, requiring
a successful full rerender. Errors propagate after releasing per-draw
provider pins.
"""
function Vellum.execute!(renderer::Renderer,surface::CPUSurface,plan::PreparedFrame;
                        region=nothing,cancellation=nothing,reference::Bool=false,skip_sources=nothing)
    lock(renderer.guard) do
        p=renderer.provider
        p.running && Vellum.model_error(:invalid_state,"reentrant CPU execution")
        p.running=true
        try
          lock(surface.guard) do
            # Any direct execute replaces or modifies pixels independently of
            # the incremental presenter's last-frame association.
            surface.history = nothing
            surface.history_owner = WeakRef(nothing)
            image=surface.image
            size=(Int(image.width),Int(image.height))
            external=false
            try
                external=begin_provider_execution!(renderer,plan)
                if external
                    length(image.data)==BigInt(size[1])*size[2]*4 ||
                        throw(ArgumentError("provider destination storage extent is invalid"))
                    image.data===renderer.provider.output &&
                        throw(ArgumentError("destination aliases private provider output"))
                end
                nodes=cpu_plan(renderer,plan,size;skip_sources)
                region === nothing || (region isa Tuple && length(region)==4) ||
                    throw(ArgumentError("render region must be a four-element tuple"))
                x0,y0,w,h=region === nothing ? (0,0,size...) : region
                all(v -> v isa Integer,(x0,y0,w,h)) && x0>=0 && y0>=0 && w>0 && h>0 &&
                    Int128(x0)+w<=size[1] && Int128(y0)+h<=size[2] ||
                    throw(ArgumentError("render region exceeds surface"))
                x0,y0,w,h=Int(x0),Int(y0),Int(w),Int(h)
                region === nothing || surface.valid[] ||
                    throw(ArgumentError("invalid surface requires a full rerender"))
                work=coverage_work_candidate(renderer,nodes,w,h,reference)
                check_cancel(cancellation)
                external ? reserve_provider!(renderer,nodes,w,h) : (surface.valid[]=false)
                renderer.work_cache=work
                renderer.work_bound=work.report
                destination=external ? p.output : image.data
                stride=external ? w : size[1]
                ox,oy=external ? (x0,y0) : (0,0)
                draw_region!(renderer,nodes,x0,y0,w,h,destination,stride,ox,oy,cancellation,reference)
                if external
                    committed=Base.checked_add(renderer.provider.committed_output_bytes,4*w*h)
                    end_provider_execution!(renderer.provider)
                    check_cancel(cancellation)
                    surface.valid[]=false
                    commit_provider!(image.data,renderer.provider.output,size[1],Int(x0),Int(y0),Int(w),Int(h))
                    renderer.provider.committed_output_bytes=committed
                end
                surface.valid[]=true
                surface
            finally
                p=renderer.provider
                (p.execution!==nothing || !isempty(p.bindings)) && end_provider_execution!(p)
            end
          end
        finally
            p.running=false
        end
    end
end

"""
    commit_provider!(destination, output, stride, x0, y0, w, h)

Copy a packed `w` by `h` rectangle of four-byte pixels into `destination`
at the zero-based pixel offset `(x0, y0)`. The destination `stride` is
measured in pixels. The synchronous commit returns `nothing`.

The caller validates the input length and destination bounds and ensures the
buffers are disjoint. This private method uses unchecked indexing.
"""
function commit_provider!(destination,output,stride,x0,y0,w,h)
    row_bytes=4*w
    @inbounds for row in 0:h-1
        copyto!(destination,4*((y0+row)*stride+x0)+1,output,row*row_bytes+1,row_bytes)
    end
    nothing
end

"""
    render_reference(frame::Frame; size=frame.size, kwargs...) -> CPUSurface

Render into a fresh surface using direct per-sample coverage predicates.
`size` gives the physical extent and remaining keywords configure the
temporary renderer. Release the plan and renderer before returning the
surface. Preparation and rendering errors propagate.
"""
function render_reference(frame::Frame;size=frame.size,kwargs...)
    renderer=Renderer(;kwargs...)
    plan=nothing
    try
        plan=Vellum.prepare(renderer,frame)
        surface=Vellum.make_surface(renderer,size)
        Vellum.execute!(renderer,surface,plan;reference=true)
    finally
        try
            plan===nothing || close(plan)
        finally
            close(renderer)
        end
    end
end

"""Bound changed text using its captured clips without changing model bounds."""
function damage_tree_bounds(tree::Nothing)::Union{Nothing,Vellum.SceneBounds}
    return nothing
end
function damage_tree_bounds(tree::Vellum.SceneTree)::Union{Nothing,Vellum.SceneBounds}
    return Vellum._cached_tree_damage_bounds(damage_operation_bounds, tree)
end

function damage_operation_bounds(operation)::Union{Nothing,Vellum.SceneBounds}
    if operation isa CompositeGroup
        return Vellum._cached_group_damage_bounds(damage_operation_bounds, operation)
    elseif operation isa Vellum.TextRun
        box = Vellum.ALL_BOUNDS
        clips = operation.state.clips
        for i in 1:length(clips)
            clip = clips[i]::Vellum.CapturedClip
            clipbox = Vellum.path_bounds(clip.path,clip.transform)
            isnothing(clipbox) && return nothing
            box = (max(box[1],clipbox[1]),max(box[2],clipbox[2]),
                   min(box[3],clipbox[3]),min(box[4],clipbox[4]))
            (box[1] <= box[3] && box[2] <= box[4]) || return nothing
        end
        return box
    end
    return Vellum.operation_bounds(operation)::Union{Nothing,Vellum.SceneBounds}
end

"""Include the same physical support padding used by retained damage."""
function damage_node_bounds(node,scale)
    padding = Vellum.physical_padding(scale)
    depth = Vellum.support_depth(node.operation)
    Vellum.expand_bounds(damage_operation_bounds(node.operation),padding[1]*depth,padding[2]*depth)
end

function painted_tree_bounds(tree::Nothing)::Union{Nothing,Vellum.SceneBounds}
    return nothing
end
function painted_tree_bounds(tree::Vellum.SceneTree)::Union{Nothing,Vellum.SceneBounds}
    return Vellum._cached_tree_painted_bounds(painted_bounds, tree)
end

"""Bounds the pixels an operation can actually paint, intersecting every leaf's
state clips. Filter effects make painted bounds untrustworthy and return
`nothing`. Incremental moves use this: a source whose painted bounds fit inside
the opaque copy rectangle contributes nothing to the rendered strips, so its
lowering can be skipped. Unlike damage support this adds no padding; clips
bound painted pixels exactly and clipped coverage cannot escape them."""
function painted_bounds(operation)::Union{Nothing,Vellum.SceneBounds}
    if operation isa CompositeGroup
        return Vellum._cached_group_painted_bounds(painted_bounds, operation)
    end
    box = damage_operation_bounds(operation)
    isnothing(box) && return nothing
    isdefined(operation,:state) || return box
    clips = operation.state.clips
    for i in 1:length(clips)
        clip = clips[i]::Vellum.CapturedClip
        clipbox = Vellum.path_bounds(clip.path,clip.transform)
        isnothing(clipbox) && return nothing
        box = (max(box[1],clipbox[1]),max(box[2],clipbox[2]),
               min(box[3],clipbox[3]),min(box[4],clipbox[4]))
        box[1] <= box[3] && box[2] <= box[4] || return nothing
    end
    return box
end

"""
    frame_damage(previous, frame, extent, tile_size)

Compare immutable sibling nodes from two revisions of one canvas. Return a
physical, tile-aligned damage rectangle, `:unchanged`, or `:full` when the
surface cannot safely reuse its pixels. Bounds include old and new coverage.
"""
const _DAMAGE_STACK_KEY = :vellum_damage_stacks

function _damage_stacks()
    tls = task_local_storage()
    pair = get(tls, _DAMAGE_STACK_KEY, nothing)
    if pair isa Tuple{Vector{Tuple{Vellum.SceneTree,Bool}},Vector{Tuple{Vellum.SceneTree,Bool}}}
        empty!(pair[1]); empty!(pair[2])
        return pair
    end
    pair = (Tuple{Vellum.SceneTree,Bool}[], Tuple{Vellum.SceneTree,Bool}[])
    tls[_DAMAGE_STACK_KEY] = pair
    return pair
end

function _scene_tree_damage(r1::Union{Nothing,Vellum.SceneTree}, r2::Union{Nothing,Vellum.SceneTree}, scale)
    r1 === r2 && return nothing
    r1 === nothing && return damage_tree_bounds(r2)
    r2 === nothing && return damage_tree_bounds(r1)
    s1, s2 = _damage_stacks()
    push!(s1, (r1, false))
    push!(s2, (r2, false))
    box::Union{Nothing,Vellum.SceneBounds} = nothing
    try
        while !isempty(s1) || !isempty(s2)
            if !isempty(s1) && !isempty(s2)
                t1, exp1 = s1[end]
                t2, exp2 = s2[end]
                if !exp1 && !exp2
                    if t1 === t2
                        pop!(s1); pop!(s2)
                        continue
                    end
                    pop!(s1)
                    t1.right === nothing || push!(s1, (t1.right, false))
                    push!(s1, (t1, true))
                    t1.left === nothing || push!(s1, (t1.left, false))
                    pop!(s2)
                    t2.right === nothing || push!(s2, (t2.right, false))
                    push!(s2, (t2, true))
                    t2.left === nothing || push!(s2, (t2.left, false))
                    continue
                elseif !exp1
                    pop!(s1)
                    t1.right === nothing || push!(s1, (t1.right, false))
                    push!(s1, (t1, true))
                    t1.left === nothing || push!(s1, (t1.left, false))
                    continue
                elseif !exp2
                    pop!(s2)
                    t2.right === nothing || push!(s2, (t2.right, false))
                    push!(s2, (t2, true))
                    t2.left === nothing || push!(s2, (t2.left, false))
                    continue
                end
                old = t1.node
                new = t2.node
                if old.id < new.id
                    box = Vellum.union_bounds(box, damage_node_bounds(old, scale))
                    pop!(s1)
                elseif new.id < old.id
                    box = Vellum.union_bounds(box, damage_node_bounds(new, scale))
                    pop!(s2)
                else
                    if old !== new
                        box = Vellum.union_bounds(box, damage_node_bounds(old, scale))
                        box = Vellum.union_bounds(box, damage_node_bounds(new, scale))
                    end
                    pop!(s1); pop!(s2)
                end
            elseif !isempty(s1)
                t1, exp1 = pop!(s1)
                box = Vellum.union_bounds(box, exp1 ? damage_node_bounds(t1.node, scale) : damage_tree_bounds(t1))
            else
                t2, exp2 = pop!(s2)
                box = Vellum.union_bounds(box, exp2 ? damage_node_bounds(t2.node, scale) : damage_tree_bounds(t2))
            end
        end
    finally
        empty!(s1); empty!(s2)
    end
    return box
end

function frame_damage(previous,frame::Frame,extent::Tuple{Int,Int},tile_size::Int)
    previous isa Frame || return :full
    previous.canvas == frame.canvas && previous.size == frame.size &&
        previous.schema_version == frame.schema_version == 1 &&
        previous.resources === frame.resources || return :full
    any(r -> r.payload isa Union{Vellum.RasterReference,Vellum.SurfaceData},frame.resources) && return :full
    scale = (extent[1]/frame.size[1],extent[2]/frame.size[2])
    all(v -> isfinite(v) && v > 0,scale) || return :full
    box = if previous.nodes isa Vellum.SceneNodes && frame.nodes isa Vellum.SceneNodes
        previous.nodes.root === frame.nodes.root && return :unchanged
        _scene_tree_damage(previous.nodes.root, frame.nodes.root, scale)
    else
        old_state = iterate(previous.nodes)
        new_state = iterate(frame.nodes)
        old = old_state === nothing ? nothing : old_state[1]
        new = new_state === nothing ? nothing : new_state[1]
        b::Union{Nothing,Vellum.SceneBounds} = nothing
        while old !== nothing || new !== nothing
            if new === nothing || (old !== nothing && old.id < new.id)
                b = Vellum.union_bounds(b,damage_node_bounds(old,scale))
                old_state = iterate(previous.nodes,old_state[2])
                old = old_state === nothing ? nothing : old_state[1]
            elseif old === nothing || new.id < old.id
                b = Vellum.union_bounds(b,damage_node_bounds(new,scale))
                new_state = iterate(frame.nodes,new_state[2])
                new = new_state === nothing ? nothing : new_state[1]
            else
                if old !== new
                    b = Vellum.union_bounds(b,damage_node_bounds(old,scale))
                    b = Vellum.union_bounds(b,damage_node_bounds(new,scale))
                end
                old_state = iterate(previous.nodes,old_state[2])
                old = old_state === nothing ? nothing : old_state[1]
                new_state = iterate(frame.nodes,new_state[2])
                new = new_state === nothing ? nothing : new_state[1]
            end
        end
        b
    end
    box === nothing && return :unchanged
    all(isfinite,box) || return :full
    width,height = extent
    left = floor(Int,clamp(box[1]*scale[1],0,width))
    top = floor(Int,clamp(box[2]*scale[2],0,height))
    right = ceil(Int,clamp(box[3]*scale[1],0,width))
    bottom = ceil(Int,clamp(box[4]*scale[2],0,height))
    (left >= right || top >= bottom) && return :unchanged
    left = fld(left,tile_size)*tile_size
    top = fld(top,tile_size)*tile_size
    right = min(width,cld(right,tile_size)*tile_size)
    bottom = min(height,cld(bottom,tile_size)*tile_size)
    return (left,top,right-left,bottom-top)
end

"""
    update_surface!(renderer, surface, frame, previous=nothing)

Update a persistent CPU surface from its last successfully rendered frame.
The caller passes the last successful frame, or `nothing` to force a full render.
The surface verifies the renderer, configuration and last frame; independent
`execute!` calls invalidate that association. Direct mutation of surface image
storage is unsupported. Optional cancellation follows `execute!` semantics.
Reuse is limited to matching canvas, viewport, and resource tuples;
external resources and unbounded damage use a full render. Return the damage
rectangle, `:unchanged`, or `:full`. A failed draw invalidates the surface as
usual; the caller must discard its previous-frame association after failure.
"""
function update_surface!(renderer::Renderer,surface::CPUSurface,frame::Frame,previous=nothing;cancellation=nothing,opaque_move=nothing)
    lock(renderer.guard) do
        lock(surface.guard) do
            renderer.provider.closed && throw(ArgumentError("the CPU renderer is closed"))
            check_cancel(cancellation)
            config = (renderer.tile_size,renderer.samples,renderer.max_depth,renderer.max_vertices,renderer.max_nodes,
                      renderer.scratch_budget,renderer.text_preparation_bytes)
            owned = surface.history === previous && surface.history_owner.value === renderer && surface.history_config == config
            extent = (Int(surface.image.width),Int(surface.image.height))
            region = surface.valid[] && owned ? frame_damage(previous,frame,extent,renderer.tile_size) : :full
            if region === :unchanged
                check_cancel(cancellation)
                surface.history = frame
                return :unchanged
            end
            surface.history = nothing
            surface.history_owner = WeakRef(nothing)
            plan = Vellum.prepare(renderer,frame)
            try
                if region === :full || isnothing(opaque_move)
                    Vellum.execute!(renderer,surface,plan;region=region === :full ? nothing : region,cancellation)
                else
                    repair_translation!(renderer,surface,plan,region,opaque_move,cancellation)
                end
            finally
                close(plan)
            end
            surface.history = frame
            surface.history_owner = WeakRef(renderer)
            surface.history_config = config
            return region
        end
    end
end

"""True when no static rectangle intersects either rectangle."""
function rects_disjoint_from_statics(source,dest,statics)
    for r in statics
        ((dest[1] < r[1]+r[3] && r[1] < dest[1]+dest[3] &&
          dest[2] < r[2]+r[4] && r[2] < dest[2]+dest[4]) ||
         (source[1] < r[1]+r[3] && r[1] < source[1]+source[3] &&
          source[2] < r[2]+r[4] && r[2] < source[2]+source[4])) && return false
    end
    return true
end

"""Copy a translated opaque rectangle and repaint the surrounding damage. The move gives
the source extent and displacement in physical pixels of the previous successful frame.
An optional seventh move element lists static content rectangles in physical pixels; a
damage strip over only flat background can follow the rigid move by copying shifted
pixels instead of rasterizing them."""
function repair_translation!(renderer,surface,plan,region,move,cancellation)
    x,y,w,h = region
    sx,sy,sw,sh,dx,dy = first(move,6)
    statics = length(move) >= 7 ? move[7] : ()
    image = surface.image
    width,height = Int(image.width),Int(image.height)
    # Intersect in destination coordinates with damage and the available source pixels.
    left = max(x,sx+dx,dx)
    top = max(y,sy+dy,dy)
    right = min(x+w,sx+sw+dx,width+dx)
    bottom = min(y+h,sy+sh+dy,height+dy)
    if left >= right || top >= bottom
        return Vellum.execute!(renderer,surface,plan;region,cancellation)
    end
    try
        strips = ((x,y,w,top-y), (x,bottom,w,y+h-bottom),
                  (x,top,left-x,bottom-top), (right,top,x+w-right,bottom-top))
        r1 = r2 = r3 = r4 = false
        if !isempty(statics)
            s1,s2,s3,s4 = strips
            if s1[3] > 0 && s1[4] > 0
                ox,oy = s1[1]-dx,s1[2]-dy
                r1 = ox >= 0 && oy >= 0 && ox+s1[3] <= width && oy+s1[4] <= height &&
                    rects_disjoint_from_statics((ox,oy,s1[3],s1[4]),s1,statics)
            end
            if s2[3] > 0 && s2[4] > 0
                ox,oy = s2[1]-dx,s2[2]-dy
                r2 = ox >= 0 && oy >= 0 && ox+s2[3] <= width && oy+s2[4] <= height &&
                    rects_disjoint_from_statics((ox,oy,s2[3],s2[4]),s2,statics)
            end
            if s3[3] > 0 && s3[4] > 0
                ox,oy = s3[1]-dx,s3[2]-dy
                r3 = ox >= 0 && oy >= 0 && ox+s3[3] <= width && oy+s3[4] <= height &&
                    rects_disjoint_from_statics((ox,oy,s3[3],s3[4]),s3,statics)
            end
            if s4[3] > 0 && s4[4] > 0
                ox,oy = s4[1]-dx,s4[2]-dy
                r4 = ox >= 0 && oy >= 0 && ox+s4[3] <= width && oy+s4[4] <= height &&
                    rects_disjoint_from_statics((ox,oy,s4[3],s4[4]),s4,statics)
            end
        end
        reusable = (r1,r2,r3,r4)
        # Snapshot the damage and its shifted extent before any copy so every
        # strip source survives the opaque move below. Reuse the renderer's
        # growable buffer: drag frames would otherwise allocate megabytes each.
        reuse = r1 || r2 || r3 || r4
        ux = uy = uwc = 0
        if reuse
            ux = max(min(x,x-dx),0); uy = max(min(y,y-dy),0)
            uwc = min(max(x+w,x+w-dx),width)-ux
            uhc = min(max(y+h,y+h-dy),height)-uy
            snapshot = renderer.move_snapshot
            length(snapshot) < 4*uwc*uhc && resize!(snapshot,4*uwc*uhc)
            for row in 0:uhc-1
                copyto!(snapshot,4*(row*uwc)+1,image.data,
                       4*((uy+row)*width+ux)+1,4*uwc)
            end
        end
        # Each row copy handles horizontal overlap. Choose row order for vertical overlap.
        rows = dy > 0 ? (bottom-1:-1:top) : (top:bottom-1)
        for row in rows
            check_cancel(cancellation)
            dest = 4*(row*width+left)+1
            src = dest-4*(dy*width+dx)
            copyto!(image.data,dest,image.data,src,4*(right-left))
        end
        if reuse
            for i in eachindex(strips)
                reusable[i] || continue
                strip = strips[i]
                ox,oy = strip[1]-dx,strip[2]-dy
                for row in 0:strip[4]-1
                    check_cancel(cancellation)
                    copyto!(image.data,4*((strip[2]+row)*width+strip[1])+1,renderer.move_snapshot,
                           4*((oy+row-uy)*uwc+(ox-ux))+1,4*strip[3])
                end
            end
        end
        # Layers whose painted pixels fit entirely inside the copied rectangle
        # never contribute strip pixels; skipping their lowering avoids
        # re-tessellating the moved window's content on every drag frame.
        # Empty groups paint nothing anywhere and are always safe to skip.
        skip = nothing
        ids = UInt64[]
        sx,sy = width/plan.frame.size[1],height/plan.frame.size[2]
        Vellum.foreach_node(plan.frame.nodes) do source
            op = source.operation
            if op isa CompositeGroup && isempty(op.nodes)
                push!(ids,source.id)
            else
                # painted_bounds is logical while left..bottom are physical pixels.
                b = painted_bounds(op)
                if !isnothing(b) && b[1]*sx >= left && b[2]*sy >= top && b[3]*sx <= right && b[4]*sy <= bottom
                    push!(ids,source.id)
                end
            end
        end
        isempty(ids) || (skip = ids)
        for i in eachindex(strips)
            strip = strips[i]
            (strip[3] > 0 && strip[4] > 0 && !reusable[i]) || continue
            Vellum.execute!(renderer,surface,plan;region=strip,cancellation,skip_sources=skip)
        end
    catch
        surface.valid[] = false
        rethrow()
    end
end

end
