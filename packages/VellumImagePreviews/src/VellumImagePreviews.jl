"""
    VellumImagePreviews

Prepare viewport pixels from tiled image providers with a bounded cache,
reduction levels and a cancellable preview worker.
"""
module VellumImagePreviews

import Vellum.ImageTiles as Tiles
using Vellum.ImageTiles: cached, cache_stats, pyramid, view_request, prepare_region,
                         pyramid_stats, Previewer, request!, take_ready!, cancel!, preview_stats

export cached, cache_stats, pyramid, view_request, prepare_region, pyramid_stats,
       Previewer, request!, take_ready!, cancel!, preview_stats

"""Image cache, pyramid and preview scheduling implementation."""
module Engine
import ..Tiles
include("engine.jl")
end

"""
    __init__()

Select the packaged preview implementation for the shared Vellum API.
Loading the package starts no preview workers.
"""
__init__() = Tiles.register_preview_engine!(Engine)

end
