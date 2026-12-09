export cached, cache_stats, pyramid, view_request, prepare_region, pyramid_stats,
       Previewer, request!, take_ready!, cancel!, preview_stats

include("preview_types.jl")

"""Load the same preview implementation on demand for the Vellum 0.1 API."""
module LegacyPreviewEngine
import ..ImageTiles as Tiles
end

"""Selected preview implementation, loaded on first use or package initialization."""
const PREVIEW_ENGINE = Ref{Union{Nothing,Module}}(nothing)
"""Serialize inclusion and publication of the image preview implementation."""
const PREVIEW_ENGINE_LOCK = ReentrantLock()

"""
    register_preview_engine!(engine)

Use the packaged image preview engine for subsequent operations on the
shared cache, pyramid and preview worker types.
"""
function register_preview_engine!(engine::Module)
    lock(PREVIEW_ENGINE_LOCK) do
        PREVIEW_ENGINE[] = engine
    end
    nothing
end

"""
    preview_engine() -> Module

Return the selected engine. Load the compatibility implementation once
when an existing entry point is used before the optional package loads.
"""
function preview_engine()
    lock(PREVIEW_ENGINE_LOCK) do
        if PREVIEW_ENGINE[] === nothing
            source = joinpath(@__DIR__,"..","..","packages","VellumImagePreviews","src","engine.jl")
            Base.include(LegacyPreviewEngine,source)
            PREVIEW_ENGINE[] = LegacyPreviewEngine
        end
        PREVIEW_ENGINE[]::Module
    end
end

"""
    preview_call(entry, args...; kwargs...)

Forward an operation to the selected engine in its current method world.
"""
function preview_call(entry::Symbol,args...;kwargs...)
    engine = preview_engine()
    Base.invokelatest(() -> getproperty(engine,entry)(args...;kwargs...))
end

"""
    cached(source; tile_size=256, cache_bytes=16*1024^2)

Wrap an image provider in a bounded read-only tile cache. A PixelBuffer
that already fits one tile is returned unchanged. Sizes are in pixels
and bytes, respectively. Close the cache separately from its source.
"""
function cached(source::S.AbstractImageProvider;tile_size::Integer=256,cache_bytes::Integer=16*1024^2)
    preview_call(:cached,source;tile_size,cache_bytes)
end

"""
    cache_stats(cache::CachedProvider)

Report reserved and resident tile bytes, cache activity and source revision.
"""
cache_stats(cache::CachedProvider) = preview_call(:cache_stats,cache)

"""
    pyramid(source; tile_size=32, chunk_size=64, cache_bytes=1024^2,
            workspace_bytes=1024^2, output_bytes=256*1024,
            max_source_pixels=64*1024^2)

Prepare up to two cached reduction levels from an image provider. Sizes
are in pixels and memory budgets are in bytes. A PixelBuffer that fits
one tile is returned unchanged. Close the pyramid separately from its source.
"""
function pyramid(source::S.AbstractImageProvider;tile_size::Integer=32,chunk_size::Integer=64,
                 cache_bytes::Integer=1024^2,workspace_bytes::Integer=1024^2,
                 output_bytes::Integer=256*1024,max_source_pixels::Integer=64*1024^2)
    preview_call(:pyramid,source;tile_size,chunk_size,cache_bytes,workspace_bytes,output_bytes,max_source_pixels)
end

"""
    view_request(p, region; zoom=1, dpi=1, halo=0, level=nothing, revision)

Select a pyramid level and a zero-based region in that level. The input
region and halo are in source pixels. Zoom and DPI multiply to the number
of physical pixels per source pixel. The revision defaults to the source revision.
"""
function view_request(p::Pyramid,region;zoom=1,dpi=1,halo=0,level=nothing,revision=S.storage_revision(p))
    preview_call(:view_request,p,region;zoom,dpi,halo,level,revision)
end

"""
    prepare_region(p, view; cancelled=()->false)

Return an owned staging lease for a pyramid view. Close the lease after use.
Stale views, exceeded budgets and cancellation raise errors.
"""
function prepare_region(p::Pyramid,view::ViewRequest;cancelled=()->false)
    preview_call(:prepare_region,p,view;cancelled)
end

"""
    pyramid_stats(p::Pyramid)

Report current and peak cache bytes, workspace bounds and source work.
"""
pyramid_stats(p::Pyramid) = preview_call(:pyramid_stats,p)

"""
    Previewer(p::Pyramid)

Start one viewport preparation worker with one latest pending request
and one completion slot. Close the worker before closing its pyramid.
"""
Previewer(p::Pyramid) = preview_call(:previewer,p)

"""
    request!(worker, region; zoom=1, dpi=1, halo=0, revision,
             preview=true, replace=true, host_time=0)

Queue a viewport from the current source revision by default and return
its ticket. The viewport uses zero-based source pixels and host time is
in seconds. With `replace=false`, reject a busy queue without changing it.
"""
function request!(worker::Previewer,region;zoom=1,dpi=1,halo=0,revision=S.storage_revision(worker.pyramid),
                  preview::Bool=true,replace::Bool=true,host_time::Real=0)
    preview_call(:request!,worker,region;zoom,dpi,halo,revision,preview,replace,host_time)
end

"""
    take_ready!(worker; wait=false)

Take ownership of a completed result, or return `nothing` if none is
available. Close completed results to release their pixel leases.
"""
take_ready!(worker::Previewer;wait::Bool=false) = preview_call(:take_ready!,worker;wait)

"""
    cancel!(worker::Previewer)

Discard the worker's queued and ready work and request cancellation of
active preparation. The worker remains available for another request.
"""
cancel!(worker::Previewer) = preview_call(:cancel!,worker)

"""
    preview_stats(worker::Previewer)

Report worker activity, queue occupancy and staging bounds.
"""
preview_stats(worker::Previewer) = preview_call(:preview_stats,worker)

Base.close(cache::CachedProvider) = preview_call(:close_cache,cache)
Base.close(p::Pyramid) = preview_call(:close_pyramid,p)
Base.close(worker::Previewer) = preview_call(:close_previewer,worker)

function S.borrow_pixels(cache::CachedProvider,
                         region=(0,0,cache.metadata.width,cache.metadata.height);
                         access=:read,copy_policy=:forbid,budget_bytes=typemax(Int),
                         format=cache.metadata.format,alpha=cache.metadata.alpha,
                         color_space=cache.metadata.color_space,layout=:native,
                         revision=nothing,cancelled=()->false)
    preview_call(:borrow_cache,cache,region;access,copy_policy,budget_bytes,format,alpha,
                 color_space,layout,revision,cancelled)
end
function S.borrow_pixels(level::LevelProvider,region;access=:read,copy_policy=:forbid,
                         budget_bytes=typemax(Int),kwargs...)
    preview_call(:borrow_level,level,region;access,copy_policy,budget_bytes,kwargs...)
end

# Keep existing internal entry points during the package migration.
release_entries!(cache) = preview_call(:release_entries!,cache)
check_current(cache,source,revision,cancelled) = preview_call(:check_current,cache,source,revision,cancelled)
tile!(cache,source,region,revision,cancelled,budget) = preview_call(:tile!,cache,source,region,revision,cancelled,budget)
copy_intersection!(destination,tile,request,rectangle,cancelled) =
    preview_call(:copy_intersection!,destination,tile,request,rectangle,cancelled)
max_level(p) = preview_call(:max_level,p)
level_scale(level) = preview_call(:level_scale,level)
level_metadata(p,level) = preview_call(:level_metadata,p,level)
positive_pair(value,name) = preview_call(:positive_pair,value,name)
check_level(level) = preview_call(:check_level,level)
average_byte(sum::UInt64,count) = preview_call(:average_byte,sum,count)
accumulate_chunk!(sums,level,region,origin,factor,remaining) =
    preview_call(:accumulate_chunk!,sums,level,region,origin,factor,remaining)
validate_view(p,view) = preview_call(:validate_view,p,view)
release_ready!(worker) = preview_call(:release_ready!,worker)
current_request(worker,request) = preview_call(:current_request,worker,request)
publish!(worker,request,result) = preview_call(:publish!,worker,request,result)
preview_loop(worker) = preview_call(:preview_loop,worker)
