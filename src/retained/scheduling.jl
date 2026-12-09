"""
    ViewIdentity()

Stable object identity unique to one view. Holds no owning view reference.
"""
mutable struct ViewIdentity
end

"""
    ViewWork(owner, sequence, generation, frame, time)

Immutable request with issuing owner and pinned immutable scene frame, elapsed host
seconds.
"""
struct ViewWork
    owner::ViewIdentity
    sequence::UInt64
    generation::UInt64
    frame::Frame
    time::Float64
end

"""
    CanvasView

Host-paced state with one in-flight, latest completed, and previously taken
ticket. The canvas lock also serializes worker completions with host requests.
"""
mutable struct CanvasView
    canvas::Canvas
    const owner::ViewIdentity
    generation::UInt64
    sequence::UInt64
    inflight::Union{Nothing,ViewWork}
    ready::Union{Nothing,ViewWork}
    presented::Union{Nothing,ViewWork}
    invalidated::Bool
    suspended::Bool
    closed::Bool
    continuous::Bool
    rate_limit::Union{Nothing,Float64}
    last_request::Float64
    last_clock::Float64
    wake::Any
    wake_pending::Bool
end

"""
    CanvasView(canvas, owner, generation, sequence, inflight, ready, presented, invalidated,
               suspended, closed, continuous, rate_limit, last_request, last_clock)

Construct existing positional scheduler state without a host wake callback.
"""
CanvasView(canvas,owner,generation,sequence,inflight,ready,presented,invalidated,suspended,
           closed,continuous,rate_limit,last_request,last_clock) =
    CanvasView(canvas,owner,generation,sequence,inflight,ready,presented,invalidated,suspended,
               closed,continuous,rate_limit,last_request,last_clock,nothing,false)

include("scheduling_api.jl")
