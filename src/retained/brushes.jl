"""Edit a sparse paint layer with pressure-sensitive round strokes and checkpointed history."""
module Brushes

using ..Vellum: ImageTiles
using ..Vellum.ImageTiles: RgbaTile

export PointerSample, RoundBrush, PaintLayer, begin_stroke!, append_samples!,
       commit_stroke!, cancel_stroke!, undo!, redo!, paint_revision, paint_usage

"""Zero-based `(column, row)` key in the paint layer's tile grid."""
const TileKey = Tuple{Int,Int}

"""Immutable packed RGBA8 tile bytes, or `nothing` for a transparent tile."""
const PaintTile = Union{RgbaTile,Nothing}

"""
    PointerSample(x, y, time, pointer; pressure=nothing, tilt=nothing)

Normalize a pointer event into an owned sample. Positions are in logical
canvas units, `time` is in seconds, and `pointer` is an unsigned device-local
identity. `pressure` is in `[0, 1]`. `tilt` is an optional pair in `[-1, 1]`.
Reject nonfinite values, out-of-range pressure or tilt, and invalid IDs.
"""
struct PointerSample
    x::Float64
    y::Float64
    time::Float64
    pointer::UInt64
    pressure::Union{Nothing,Float64}
    tilt::Union{Nothing,Tuple{Float64,Float64}}

    function PointerSample(x::Real, y::Real, time::Real, pointer::Integer;
                           pressure::Union{Real,Nothing}=nothing,
                           tilt::Union{Tuple{Real,Real},Nothing}=nothing)
        px, py, clock = Float64.((x,y,time))
        all(isfinite,(px,py,clock)) && max(abs(px),abs(py)) <= 2.0^32 ||
            throw(ArgumentError("invalid canvas position or time"))
        !(pointer isa Bool) && 0 <= pointer <= typemax(UInt64) ||
            throw(ArgumentError("pointer must be an unsigned integer identity"))
        p = isnothing(pressure) ? nothing : Float64(pressure)
        (isnothing(p) || 0 <= p <= 1) || throw(ArgumentError("pressure must be in [0, 1]"))
        angles = isnothing(tilt) ? nothing : Float64.(tilt)
        (isnothing(angles) || all(angle -> -1 <= angle <= 1, angles)) ||
            throw(ArgumentError("tilt components must be in [-1, 1]"))
        return new(px,py,clock,UInt64(pointer),p,angles)
    end
end

"""
    RoundBrush(; diameter=24, color=(32,192,240), opacity=255, mode=:paint)

Configure a round brush. `diameter` is in canvas units and may be in `(0,256]`.
Pressure multiplies the diameter, with full pressure for a mouse. `color` is
straight sRGB encoded as three bytes, and `opacity` is a byte. The round recipe
preserves tilt in the input journal and gives it no effect on the pixels.
`:paint` uses source-over and `:erase` uses destination-out on the paint only.
Throw `ArgumentError` for invalid diameter, color, opacity, or mode.
"""
struct RoundBrush
    diameter::Float64
    color::NTuple{3,UInt8}
    opacity::UInt8
    mode::Symbol

    function RoundBrush(; diameter::Real=24, color::NTuple{3,Integer}=(32,192,240),
                        opacity::Integer=255, mode::Symbol=:paint)
        d = Float64(diameter)
        0 < d <= 256 && all(v -> 0 <= v <= 255, color) && 0 <= opacity <= 255 &&
            mode in (:paint,:erase) || throw(ArgumentError("invalid round brush settings"))
        return new(d,UInt8.(color),UInt8(opacity),mode)
    end
end

"""Committed before/after checkpoints of a single tile in one history entry."""
struct TilePatch
    key::TileKey
    before::PaintTile
    after::PaintTile
end

"""A retained stroke identity, ordered input events, brush recipe and changed tiles."""
struct StrokeCommand
    id::UInt64
    brush::RoundBrush
    samples::Vector{PointerSample}
    patches::Vector{TilePatch}
    charge::Int
end

"""An active tile's accumulated sample bits and latest immutable preview bytes."""
struct StrokeTile
    bits::Vector{UInt16}
    pixels::PaintTile
end

"""Private staged tile storage for one batch, discarded on a validation error."""
struct WorkTile
    bits::Vector{UInt16}
    pixels::Vector{UInt8}
end

"""A single in-progress stroke plus its ordered events and pending tile checkpoints."""
struct ActiveStroke
    id::UInt64
    brush::RoundBrush
    samples::Vector{PointerSample}
    tiles::Dict{TileKey,StrokeTile}
end

"""
    PaintLayer(width, height; tile_size=64, max_tiles=4096, max_active_tiles=256,
               max_samples=4096, max_stamps_per_batch=16384,
               max_entries=64, history_bytes=256*1024^2)

Create a sparse premultiplied sRGB RGBA8 paint layer with independent committed
and preview states. Editing operations are serialized per layer. `max_tiles`
limits populated tiles, `max_active_tiles` limits scratch tiles per stroke,
`max_samples` limits its ordered samples, and `max_stamps_per_batch` bounds
resampling per event batch. History is limited by both entries and charged
checkpoint bytes. Invalid dimensions or limits throw `ArgumentError`.
Use `paint_revision` to publish the pixels separately from the artwork beneath
or above them. The layer itself owns no Canvas, provider registry or GPU object.
"""
mutable struct PaintLayer
    size::Tuple{Int,Int}
    tile_size::Int
    max_tiles::Int
    max_active_tiles::Int
    max_samples::Int
    max_stamps_per_batch::Int
    max_entries::Int
    history_bytes::Int
    guard::ReentrantLock
    committed::Dict{TileKey,RgbaTile}
    active::Union{Nothing,ActiveStroke}
    commands::Vector{StrokeCommand}
    cursor::Int
    charged_history::Int
    sequence::UInt64
    revision::UInt64

    function PaintLayer(width::Integer,height::Integer;tile_size::Integer=64,
                        max_tiles::Integer=4096,max_active_tiles::Integer=256,
                        max_samples::Integer=4096,max_stamps_per_batch::Integer=16384,
                        max_entries::Integer=64,history_bytes::Integer=256*1024^2)
        all(n -> 0 < n <= 2^24, (width,height)) && 1 <= tile_size <= 256 ||
            throw(ArgumentError("invalid paint dimensions or tile size"))
        all(n -> 0 < n <= typemax(Int), (max_tiles,max_active_tiles,max_samples,
            max_stamps_per_batch,max_entries,history_bytes)) ||
            throw(ArgumentError("paint limits must be positive and addressable"))
        return new((Int(width),Int(height)),Int(tile_size),Int(max_tiles),Int(max_active_tiles),
            Int(max_samples),Int(max_stamps_per_batch),Int(max_entries),Int(history_bytes),
            ReentrantLock(),Dict{TileKey,RgbaTile}(),nothing,StrokeCommand[],0,0,0,0)
    end
end

"""
    LegacyImplementation

Load the shared brush implementation on first use of a compatibility
operation. Use the existing `Brushes` types for both entry points.
"""
module LegacyImplementation
using ..Brushes: ImageTiles, RgbaTile, TileKey, PaintTile, PointerSample, RoundBrush,
                 TilePatch, StrokeCommand, StrokeTile, WorkTile, ActiveStroke, PaintLayer
end

"""
    COMPATIBILITY_LOCK

Serialize loading the compatibility operations across Julia tasks.
"""
const COMPATIBILITY_LOCK = ReentrantLock()

"""
    COMPATIBILITY_LOADED

Track whether the shared operation definitions finished loading. Read and
write the flag under `COMPATIBILITY_LOCK`.
"""
const COMPATIBILITY_LOADED = Ref(false)

"""
    compatibility_call(operation::Symbol, args...; kwargs...)

Load the shared brush implementation once and call the selected operation in
its current method world. Forward arguments and errors unchanged.
"""
function compatibility_call(operation::Symbol,args...;kwargs...)
    lock(COMPATIBILITY_LOCK) do
        if !COMPATIBILITY_LOADED[]
            Base.include(LegacyImplementation,
                joinpath(@__DIR__,"..","..","packages","VellumBrushes","src","operations.jl"))
            COMPATIBILITY_LOADED[] = true
        end
    end
    return Base.invokelatest(() -> getfield(LegacyImplementation,operation)(args...;kwargs...))
end

"""
    begin_stroke!(layer::PaintLayer, brush::RoundBrush, sample::PointerSample) -> UInt64

Start a live preview and return the stroke identity. An existing stroke or
exceeded budget raises `ArgumentError` before changing the layer.
"""
begin_stroke!(layer::PaintLayer,brush::RoundBrush,sample::PointerSample) =
    compatibility_call(:begin_stroke!,layer,brush,sample)

"""
    append_samples!(layer::PaintLayer, id::Integer, batch) -> Int

Append an ordered batch to the active stroke and return its touched tile
count. Invalid input or exhausted budgets reject the batch before publication.
"""
append_samples!(layer::PaintLayer,id::Integer,batch) =
    compatibility_call(:append_samples!,layer,id,batch)

"""
    commit_stroke!(layer::PaintLayer, id::Integer) -> NamedTuple

Publish the matching stroke and store its changed tile checkpoints in history.
Return its ID, changed tile count, evicted entries and discarded redo entries.
"""
commit_stroke!(layer::PaintLayer,id::Integer) = compatibility_call(:commit_stroke!,layer,id)

"""
    cancel_stroke!(layer::PaintLayer, id::Integer) -> Nothing

Discard the live preview and restore the committed appearance. A stale
stroke identity raises `ArgumentError`.
"""
cancel_stroke!(layer::PaintLayer,id::Integer) = compatibility_call(:cancel_stroke!,layer,id)

"""
    undo!(layer::PaintLayer) -> Union{UInt64,Nothing}

Restore the prior tile checkpoints. Return the undone stroke's identity or
`nothing` at the history boundary. Finish or cancel an active stroke first.
"""
undo!(layer::PaintLayer) = compatibility_call(:undo!,layer)

"""
    redo!(layer::PaintLayer) -> Union{UInt64,Nothing}

Restore the next tile checkpoints. Return the restored stroke's identity or
`nothing` at the history boundary. Finish or cancel an active stroke first.
"""
redo!(layer::PaintLayer) = compatibility_call(:redo!,layer)

"""
    paint_revision(layer::PaintLayer; preview=true, source_bytes=256*1024^2, max_region_bytes=1024^2)

Capture an owned immutable tiled revision of the layer, including the active
preview by default. Limits are in bytes and propagate from `ImageTiles`.
Close the result unless ownership passes to a raster registry.
"""
function paint_revision(layer::PaintLayer;preview::Bool=true,source_bytes::Integer=256*1024^2,
                        max_region_bytes::Integer=1024^2)
    return compatibility_call(:paint_revision,layer;preview,source_bytes,max_region_bytes)
end

"""
    paint_usage(layer::PaintLayer) -> NamedTuple

Read the paint revision, active stroke, tile counts and history usage under
the layer lock. History usage counts checkpoint payload and logical metadata.
"""
paint_usage(layer::PaintLayer) = compatibility_call(:paint_usage,layer)

end
