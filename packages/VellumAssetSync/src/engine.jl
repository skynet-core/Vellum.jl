using .Wire: AssetService, AssetClient, AssetClientRequest, RasterAssetStore, AssetPublication,
    AssetBinding, VTRA_HEADER, asset_message_cap, write_asset_header, read_asset_header,
    asset_body, asset_get, asset_put, asset_bytes, asset_digest, check, binding_read, binding_write,
    store_open, asset_key, pin_asset, drain_asset_store, canonical_manifest, read_asset_tile,
    import_asset_tiles!

include("messages.jl")
include("server.jl")
include("client.jl")
