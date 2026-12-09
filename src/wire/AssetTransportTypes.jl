"""An authorized server session with owned transfer pins and a data request slot."""
mutable struct AssetService
    store::RasterAssetStore
    session::UInt128
    namespaces::Set{UInt128}
    last_request::UInt64
    next_lease::UInt64
    leases::Dict{UInt64,AssetPublication}
    data_request::UInt64
    cancellation::Union{Nothing,Threads.Atomic{Bool}}
    control::Bool
    closed::Bool
    guard::ReentrantLock
end
"""One admitted client request and its response, if already received."""
mutable struct AssetClientRequest
    tag::Int
    response::Union{Nothing,Tuple{Int,Vector{UInt8}}}
end
"""An asset session over borrowed streams with separate admission and input locks."""
mutable struct AssetClient
    session::UInt128
    input::IO
    output::IO
    next_request::UInt64
    pending::Dict{UInt64,AssetClientRequest}
    closed::Bool
    guard::ReentrantLock
    input_guard::ReentrantLock
end
