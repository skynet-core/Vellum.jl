"""One replaceable source request and the status of the owner currently staging a draw."""
Base.@kwdef mutable struct QueueRequests
    const guard::ReentrantLock = ReentrantLock()
    number::UInt64 = 0
    canvas::UInt64 = 0
    revision::UInt64 = 0
    frame::Union{Nothing,Vellum.Frame} = nothing
    "Rigid-move hint submitted with the frame, or `nothing`; it describes `frame` relative to its predecessor."
    move::Union{Nothing,Vellum.FrameMove} = nothing
    state::Symbol = :idle
    active::Bool = false
end

"""A ticket for one requested frame. Withdrawal releases the frame from the queue."""
struct QueuePreparation
    requests::QueueRequests
    number::UInt64
end

"""
    request_frame!(requests::QueueRequests, frame::Vellum.Frame; move=nothing) -> QueuePreparation

Offer a frame from any Julia thread. The latest request replaces an older queued
or loading request. Repeated requests for the same in-progress canvas revision
return the same ticket. The owner stages the request when it calls `submit!`.
Keep the source publication or frame lease available until then. An optional `move`
([`FrameMove`](@ref)) travels with the frame, so a host that submits by ticket keeps the
rigid-move reuse that direct `submit!` calls have.
"""
function request_frame!(requests::QueueRequests,frame::Vellum.Frame;move::Union{Nothing,Vellum.FrameMove}=nothing)
    return lock(requests.guard) do
        requests.state === :closed && throw(ArgumentError("render queue is closed"))
        if frame.canvas == requests.canvas && requests.state in (:queued,:loading,:submitted)
            if frame.revision == requests.revision && requests.state !== :submitted
                return QueuePreparation(requests,requests.number)
            end
            frame.revision > requests.revision || throw(ArgumentError("expected a newer requested canvas revision"))
        end
        number = Base.checked_add(requests.number,UInt64(1))
        requests.number,requests.canvas,requests.revision = number,frame.canvas,frame.revision
        requests.frame,requests.move,requests.state = frame,move,:queued
        return QueuePreparation(requests,number)
    end
end

"""
    preparation_status(ticket::QueuePreparation) -> Symbol

Report `:queued`, `:loading`, `:submitted`, `:failed`, `:cancelled`,
`:superseded` or `:closed` without touching the device.
"""
function preparation_status(ticket::QueuePreparation)
    requests = ticket.requests
    return lock(requests.guard) do
        requests.state === :closed && return :closed
        return requests.number == ticket.number ? requests.state : :superseded
    end
end

"""
    cancel!(ticket::QueuePreparation)

Withdraw a queued or loading request from any Julia thread. A provider call
already in progress can finish. After acceptance, use the draw token to cancel.
"""
function Vellum.cancel!(ticket::QueuePreparation)
    requests = ticket.requests
    lock(requests.guard) do
        if requests.number == ticket.number && requests.state in (:queued,:loading)
            requests.frame,requests.state = nothing,:cancelled
        end
    end
    return nothing
end

"""Claim this ticket for owner-thread staging if the queue is idle."""
function claim_queue_request!(ticket,busy)
    requests = ticket.requests
    return lock(requests.guard) do
        state = requests.number == ticket.number ? requests.state : :superseded
        state === :loading && return nothing
        state === :queued || throw(ArgumentError("render preparation is $state"))
        (busy || requests.active) && return nothing
        requests.active,requests.state = true,:loading
        return requests.frame::Vellum.Frame
    end
end

"""
    request_move(ticket) -> Union{Nothing,FrameMove}

The move hint requested with the frame the owner is staging, or `nothing` once the ticket
is superseded or withdrawn.
"""
function request_move(ticket::QueuePreparation)
    requests = ticket.requests
    return lock(requests.guard) do
        requests.number == ticket.number ? requests.move : nothing
    end
end

"""Clear the owner's staging slot and consume a failed request if it is still current."""
function finish_queue_request!(ticket)
    requests = ticket.requests
    lock(requests.guard) do
        requests.active = false
        if requests.number == ticket.number && requests.state === :loading
            requests.frame,requests.state = nothing,:failed
        end
    end
    return nothing
end

"""Submit ordinary draw or transfer commands directly to the driver."""
accept_queue_request!(enqueue,::Nothing;final=true) = enqueue()

"""Serialize driver acceptance with withdrawal. Only a final draw consumes the request."""
function accept_queue_request!(enqueue,ticket::QueuePreparation;final=true)
    requests = ticket.requests
    lock(requests.guard) do
        requests.number == ticket.number && requests.state === :loading || throw(InterruptException())
        enqueue()
        if final
            requests.frame,requests.move,requests.state = nothing,nothing,:submitted
        end
    end
    return nothing
end

"""Report the latest request and staging activity. Source bytes are staged only during submission."""
function preparation_statistics(requests::QueueRequests)
    return lock(requests.guard) do
        return (;requests.revision,requests.state,running=requests.active,
                queued=requests.state === :queued,staged_bytes=0)
    end
end

"""Claim, prepare and stage a request on the device owner until a fence accepts it."""
function submit_queue_request!(submit,backend,ticket,busy)
    frame = claim_queue_request!(ticket,busy)
    frame === nothing && return nothing
    cancelled() = preparation_status(ticket) !== :loading
    try
        plan = Vellum.prepare(backend,frame)
        try
            RasterPages.check_cancelled(cancelled)
            return submit(plan,cancelled,ticket)
        finally
            close(plan)
        end
    catch error
        error isa InterruptException && cancelled() && return nothing
        rethrow()
    finally
        finish_queue_request!(ticket)
    end
end

"""Withdraw the remaining request once device teardown succeeds."""
function close_queue_requests!(requests::QueueRequests)
    lock(requests.guard) do
        requests.frame,requests.state = nothing,:closed
    end
    return nothing
end
