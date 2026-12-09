"""
    VellumAssetSync

Serve and import immutable raster revisions over a host-owned connection.
The host chooses when to send scene snapshots and deltas and uses Vellum's
core codecs to validate them.
"""
module VellumAssetSync

import Vellum.Wire
using Vellum.Wire: AssetService, AssetClient, serve_asset!, asset_request!, import_asset!

export AssetService, AssetClient, serve_asset!, asset_request!, import_asset!

"""Transport request admission, response handling and revision import."""
module Engine
import ..Wire
include("engine.jl")
end

"""
    __init__()

Select the packaged request and import implementation for the shared session API.
"""
__init__() = Wire._register_asset_sync_engine!(Engine)

end
