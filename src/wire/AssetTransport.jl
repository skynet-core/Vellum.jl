export AssetService, AssetClient, serve_asset!, asset_request!

include("AssetTransportTypes.jl")

"""Load the asset session implementation on first use of the Vellum 0.1 API."""
module LegacyAssetSyncEngine
import ..Wire
end

"""Selected asset transport implementation. Snapshot and bundle I/O leave it unloaded."""
const ASSET_SYNC_ENGINE = Ref{Union{Nothing,Module}}(nothing)

"""Serialize first-use loading and package registration for asset transport."""
const ASSET_SYNC_LOCK = ReentrantLock()

"""
    _register_asset_sync_engine!(engine)

Select the packaged implementation for new and existing asset sessions.
"""
function _register_asset_sync_engine!(engine::Module)
    lock(ASSET_SYNC_LOCK) do
        ASSET_SYNC_ENGINE[] = engine
    end
    nothing
end

"""
    _asset_sync_engine() -> Module

Return the selected implementation or load the compatibility source.
"""
function _asset_sync_engine()
    lock(ASSET_SYNC_LOCK) do
        if ASSET_SYNC_ENGINE[] === nothing
            source = joinpath(@__DIR__,"..","..","packages","VellumAssetSync","src","engine.jl")
            Base.include(LegacyAssetSyncEngine,source)
            ASSET_SYNC_ENGINE[] = LegacyAssetSyncEngine
        end
        ASSET_SYNC_ENGINE[]::Module
    end
end

"""
    _asset_sync_call(entry, args...; kwargs...)

Call an operation in the selected asset transport's current method world.
"""
function _asset_sync_call(entry::Symbol,args...;kwargs...)
    engine = _asset_sync_engine()
    Base.invokelatest(() -> getproperty(engine,entry)(args...;kwargs...))
end

"""
    AssetService(store; session, namespaces)

Reserve a service session in the store for a positive session identifier
and a bounded set of authorized namespaces. The service borrows the store
and owns its active transfer pins. Close it to drop those pins and release
its session quota.
"""
AssetService(s::RasterAssetStore;session::Integer,namespaces) =
    _asset_sync_call(:open_service,s;session,namespaces)

"""
    AssetClient(input, output; session)

Open a client for a positive service session identifier on caller-owned
streams. Use the same duplex stream for both arguments when appropriate.
Closing the client ends admission and leaves stream ownership with the caller.
"""
AssetClient(input::IO,output::IO;session::Integer) =
    _asset_sync_call(:open_client,input,output;session)

"""
    serve_asset!(service, input, output; cancelled=()->false)

Read one request, apply session and namespace checks, then flush its response.
The host supplies the streams, drives the request loop, and closes the service
on disconnect.
"""
function serve_asset!(service::AssetService,input::IO,output::IO;cancelled=()->false)
    _asset_sync_call(:serve_asset!,service,input,output;cancelled)
end

"""
    asset_request!(client, tag, body)

Send one bounded request and return its response tag and bytes. Transport
failure or an invalid response terminates the client session.
"""
asset_request!(client::AssetClient,tag,body) = _asset_sync_call(:asset_request!,client,tag,body)

"""
    import_asset!(store, client, binding; cancelled=()->false)

Import the exact raster revision and return a publication pin. Validate
the manifest and each tile before publication. Release the remote transfer
on success or cancellation while the session remains usable.
"""
function import_asset!(s::RasterAssetStore,client::AssetClient,b::AssetBinding;cancelled=()->false)
    _asset_sync_call(:import_asset!,s,client,b;cancelled)
end

Base.close(service::AssetService) = _asset_sync_call(:close_service,service)
Base.close(client::AssetClient) = _asset_sync_call(:close_client,client)

# Preserve the existing internal signatures throughout the migration.
asset_envelope(tag,session,request,body) = _asset_sync_call(:asset_envelope,tag,session,request,body)
read_asset_message(io;offline=false) = _asset_sync_call(:read_asset_message,io;offline)
asset_error(session,request,code) = _asset_sync_call(:asset_error,session,request,code)
service_admit(service,tag,session,request) = _asset_sync_call(:service_admit,service,tag,session,request)
service_finish(service,tag) = _asset_sync_call(:service_finish,service,tag)
service_response(service,tag,request,body,token;cancelled=()->false) =
    _asset_sync_call(:service_response,service,tag,request,body,token;cancelled)
start_asset_request!(client::AssetClient,tag,body) = _asset_sync_call(:start_asset_request!,client,tag,body)
complete_asset_request!(client::AssetClient,request) = _asset_sync_call(:complete_asset_request!,client,request)
