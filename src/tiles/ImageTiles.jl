"""Tiled image access and revision management over the ImageStorage lease contract."""
module ImageTiles

import ..ImageStorage
const S = ImageStorage

export visible_tiles

struct TileRegions
    width::Int
    height::Int
    tile_size::Int
    first_x::Int
    last_x::Int
    first_y::Int
    last_y::Int
end
Base.IteratorSize(::Type{TileRegions}) = Base.SizeUnknown()
Base.eltype(::Type{TileRegions}) = NTuple{4,Int}
function Base.iterate(tiles::TileRegions, state=(tiles.first_x,tiles.first_y))
    state === nothing && return nothing
    tx,ty = state
    x,y = tx*tiles.tile_size,ty*tiles.tile_size
    region = (x,y,min(tiles.tile_size,tiles.width-x),min(tiles.tile_size,tiles.height-y))
    next = tx < tiles.last_x ? (tx+1,ty) :
           ty < tiles.last_y ? (tiles.first_x,ty+1) : nothing
    region,next
end

function checked_region(metadata, region)
    length(region) == 4 && all(v -> v isa Integer,region) ||
        throw(ArgumentError("region must contain four integer pixel coordinates"))
    x,y,w,h = region
    0 < w <= metadata.width && 0 < h <= metadata.height &&
        0 <= x <= metadata.width-w && 0 <= y <= metadata.height-h ||
        throw(ArgumentError("region outside image"))
    Tuple(Int.(region))
end

"""Lazy full-tile rectangles covering an integer source region and optional filter gutter."""
function visible_tiles(provider, region; tile_size::Integer=provider isa CachedProvider ? provider.tile_size : 256,
                       halo=0)
    0 < tile_size <= typemax(Int) || throw(ArgumentError("tile_size must be positive and addressable"))
    metadata = S.image_metadata(provider)
    x,y,w,h = checked_region(metadata,region)
    support = halo isa Integer ? (halo,halo) : halo
    support isa Tuple && length(support) == 2 && all(v -> v isa Integer && 0 <= v <= typemax(Int),support) ||
        throw(ArgumentError("halo must be a nonnegative integer or pair"))
    hx,hy = Int.(support)
    left,top = Int(max(0,Int128(x)-hx)),Int(max(0,Int128(y)-hy))
    right = Int(min(metadata.width,Int128(x)+w+hx))
    bottom = Int(min(metadata.height,Int128(y)+h+hy))
    t = Int(tile_size)
    TileRegions(metadata.width,metadata.height,t,div(left,t),div(right-1,t),div(top,t),div(bottom-1,t))
end

function source_revision(source)
    revision = S.storage_revision(source)
    revision isa Integer && 0 <= revision <= typemax(UInt64) ||
        throw(ArgumentError("tile providers require a nonnegative UInt64-addressable revision"))
    UInt64(revision)
end

include("Revisions.jl")
include("preview_api.jl")
include("P6Stream.jl")
include("LegacyOps.jl")

end
