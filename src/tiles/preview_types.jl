"""One cache-owned tile and the clock tick of its most recent access."""
mutable struct Entry
    buffer::S.PixelBuffer
    used::UInt64
end

"""
    CachedProvider{P}

Read-only image provider with a bounded tile cache keyed by source origin.
All cached tiles refer to one observed source revision. The cache owns its
tiles and borrows its source. Closing it drops both the tiles and the source
reference under `guard`. Payload limits and usage counters are in bytes.
"""
mutable struct CachedProvider{P<:S.AbstractImageProvider} <: S.AbstractImageProvider
    source::Union{Nothing,P}
    metadata::S.ImageMetadata
    tile_size::Int
    budget::Int
    tile_bytes::Int
    capacity::Int
    revision::UInt64
    entries::Dict{Tuple{Int,Int},Entry}
    clock::UInt64
    hits::Int
    misses::Int
    evictions::Int
    loads::Int
    peak_reserved::Int
    closed::Bool
    guard::ReentrantLock
end

"""
    Pyramid{P}

Lazy box-filtered reduction of a borrowed image provider. Cache at most two
level/revision pairs under the shared byte budget. Limit each source chunk,
working allocation and output lease independently. Mutating level state
requires `guard`. Closing the pyramid releases its caches and source reference.
"""
mutable struct Pyramid{P<:S.AbstractImageProvider}
    source::Union{Nothing,P}
    metadata::S.ImageMetadata
    tile_size::Int
    chunk_size::Int
    cache_bytes::Int
    workspace_bytes::Int
    output_bytes::Int
    max_source_pixels::Int
    levels::Dict{Tuple{Int,UInt64},Tuple{CachedProvider,UInt64}}
    clock::UInt64
    source_requests::Int
    source_pixels::Int
    workspace_peak::Int
    cache_peak::Int
    closed::Bool
    guard::ReentrantLock
end

"""
    ViewRequest

A viewport bound to one pyramid, source revision and selected reduction
level. `region` is a zero-based rectangle in level pixels. `scale` is the
number of source pixels per level pixel along either axis.
"""
struct ViewRequest
    owner::Pyramid
    revision::UInt64
    level::Int
    region::NTuple{4,Int}
    scale::Int128
end

"""
    LevelProvider{P}

Read-only view of one pyramid level and source revision. Its cancellation
callback applies to the current preparation request. Reject reads after
the source revision changes or the pyramid closes.
"""
mutable struct LevelProvider{P} <: S.AbstractImageProvider
    pyramid::P
    metadata::S.ImageMetadata
    level::Int
    revision::UInt64
    cancelled::Function
end

"""
    PreviewRequest

One admitted viewport and its coarse and refined views. Replacing the
request sets its atomic cancellation flag. Host time is in seconds and
the local submission timestamp is in nanoseconds.
"""
struct PreviewRequest
    ticket::UInt64
    refined::ViewRequest
    preview::ViewRequest
    cancelled::Threads.Atomic{Bool}
    host_time::Float64
    submitted_ns::UInt64
end

"""
    PreparedRegion

A coarse or refined result for one ticket and source view. Successful
results own a staging lease. Failures carry an error and no lease.
Close the result when its pixels have been consumed. Host time is in
seconds and local timestamps are in nanoseconds.
"""
struct PreparedRegion
    ticket::UInt64
    phase::Symbol
    view::ViewRequest
    pixels::Union{Nothing,S.PixelLease}
    error::Any
    host_time::Float64
    submitted_ns::UInt64
    completed_ns::UInt64
end
"""Release the staging lease, if the result owns one."""
Base.close(result::PreparedRegion)=(result.pixels===nothing || close(result.pixels);nothing)

"""
    Previewer{P}

Own one preparation task and borrow its pyramid. The pending, active and
ready slots and ticket generation are protected by `guard`. `changed`
uses the same lock to coordinate request admission and result collection.
Close the worker to join the task before releasing the pyramid.
"""
mutable struct Previewer{P}
    pyramid::P
    guard::ReentrantLock
    changed::Threads.Condition
    pending::Union{Nothing,PreviewRequest}
    active::Union{Nothing,PreviewRequest}
    ready::Union{Nothing,PreparedRegion}
    generation::UInt64
    closed::Bool
    task::Union{Nothing,Task}
    replaced::Int
    completed::Int
    discarded::Int
    pending_peak::Int
    active_peak::Int
    output_peak::Int
    working_bytes::Int
end

S.image_metadata(provider::CachedProvider) = provider.metadata
function S.storage_revision(provider::CachedProvider)
    lock(provider.guard) do
        provider.closed && throw(ArgumentError("tile cache is closed"))
        source_revision(provider.source)
    end
end

S.image_metadata(p::Pyramid)=p.metadata
function S.storage_revision(p::Pyramid)
    p.closed && throw(ArgumentError("pyramid is closed"))
    source_revision(p.source)
end
S.image_metadata(level::LevelProvider)=level.metadata
function S.storage_revision(level::LevelProvider)
    p=level.pyramid
    p.closed && throw(ArgumentError("pyramid is closed"))
    source_revision(p.source)==level.revision ||
        throw(ArgumentError("snapshot revision no longer available"))
    level.revision
end
