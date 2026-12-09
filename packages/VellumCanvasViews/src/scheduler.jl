"""
    open_canvas_view(canvas; continuous=false, rate_limit=nothing, wake=nothing)

Create an independent on-change or continuous view. The host schedules the first pass.
"""
function open_canvas_view(canvas::Canvas; continuous::Bool=false, rate_limit=nothing, wake=nothing)
    limit = rate_limit === nothing ? nothing : logical(rate_limit)
    limit === nothing || limit > 0 || model_error(:invalid_input,"rate limit must be positive")
    return CanvasView(canvas, ViewIdentity(), 0, 0, nothing, nothing, nothing, true,
                      false, false, continuous, limit, -Inf, -Inf, wake, false)
end

"""
    require_open(view)

Check the open flag while holding the canvas lock.
"""
function require_open(view::CanvasView)
    view.closed && model_error(:invalid_state,"view is closed")
    return nothing
end

"""
    open_view(view)

Throw a ModelError for a closed view.
"""
open_view(view::CanvasView) = lock(() -> require_open(view), view.canvas.lock)

"""
    reserve_wake!(view)

Reserve one wake until the host next checks the view. Caller holds the canvas lock.
"""
function reserve_wake!(view::CanvasView)
    (view.suspended || view.wake_pending || view.wake === nothing) && return nothing
    view.wake_pending = true
    return view.wake
end

"""
    post_wake(view, callback)

Post the event after updating the view. A failed callback may be retried on the next change.
"""
function post_wake(view::CanvasView, callback)
    if callback !== nothing
        try
            callback()
        catch
            lock(view.canvas.lock) do
                view.wake_pending = false
            end
            rethrow()
        end
    end
    return nothing
end

"""
    mark_invalid!(view)

Advance the generation and discard any frame awaiting presentation under the canvas lock.
"""
function mark_invalid!(view::CanvasView)
    require_open(view)
    view.generation = next_revision(view.generation)
    view.invalidated = true
    view.ready = nothing
    return nothing
end

"""
    invalidate!(view)

Invalidate the current frame and signal an awake or sleeping host once.
"""
function invalidate!(view::CanvasView)
    callback = lock(view.canvas.lock) do
        mark_invalid!(view)
        reserve_wake!(view)
    end
    post_wake(view,callback)
end

"""
    suspend!(view)

Suspend new requests and invalidate. The host may disarm its deadline immediately.
"""
function suspend!(view::CanvasView)
    lock(view.canvas.lock) do
        mark_invalid!(view)
        view.suspended = true
        view.wake_pending = false
    end
    return nothing
end

"""
    resume!(view)

Resume admission of new work and wake the host to request a fresh frame.
"""
function resume!(view::CanvasView)
    callback = lock(view.canvas.lock) do
        mark_invalid!(view)
        view.suspended = false
        reserve_wake!(view)
    end
    post_wake(view,callback)
end

"""
    close_view(view)

Discard scheduler slots and release the host callback. The host owns worker and surface shutdown.
"""
function close_view(view::CanvasView)
    lock(view.canvas.lock) do
        view.closed = true
        view.inflight = view.ready = view.presented = nothing
        view.wake = nothing
        view.wake_pending = false
    end
    return nothing
end

"""
    checked_time(view, time)

Check the supplied host clock against the last request under the canvas lock.
"""
function checked_time(view::CanvasView, time::Real)
    require_open(view)
    now = logical(time)
    now >= view.last_clock || model_error(:invalid_input,"host clock moved backwards")
    return now
end

"""
    due_time(view, now)

Calculate the next admissible ticket time from the locked view and canvas.
"""
function due_time(view::CanvasView, now::Float64)
    (view.suspended || view.inflight !== nothing) && return nothing
    previous = view.ready === nothing ? view.presented : view.ready
    if !view.invalidated && !view.continuous && previous !== nothing &&
       previous.frame.revision == view.canvas.frame.revision
        return nothing
    end
    (view.rate_limit === nothing || view.last_request == -Inf) && return now
    earliest = max(nextfloat(view.last_request),view.last_request + 1 / view.rate_limit)
    return isfinite(earliest) ? max(now,earliest) : nothing
end

"""
    next_work_time(view, time)

Return the next time for new work, or nothing while settled, suspended or busy.
"""
function next_work_time(view::CanvasView, time::Real)
    lock(view.canvas.lock) do
        due_time(view,checked_time(view,time))
    end
end

"""
    request_work!(view, time; animate=nothing)

Admit at most one snapshot ticket. An optional animation edits the canvas transactionally.
"""
function request_work!(view::CanvasView, time::Real; animate=nothing)
    lock(view.canvas.lock) do
        now = checked_time(view,time)
        view.last_clock = now
        view.wake_pending = false
        due = due_time(view,now)
        (due === nothing || now < due) && return nothing
        animate === nothing || transaction!(edit -> animate(edit,now),view.canvas)
        (view.closed || view.suspended) && return nothing
        frame = view.canvas.frame
        sequence = next_revision(view.sequence)
        work = ViewWork(view.owner, sequence, view.generation, frame, now)
        view.inflight = work
        view.sequence,view.last_request,view.invalidated = sequence,now,false
        return work
    end
end

"""
    current_work(view, work)

Check ticket identity, generation and revision under the canvas lock.
"""
function current_work(view::CanvasView, work::ViewWork)
    frame = view.canvas.frame
    return work.owner === view.owner && !view.closed && !view.suspended &&
        work.generation == view.generation && frame.canvas === work.frame.canvas &&
        frame.revision == work.frame.revision
end

"""
    valid_work(view, work)

Return whether any issued ticket still matches the current view and revision.
"""
valid_work(view::CanvasView, work::ViewWork) = lock(() -> current_work(view,work), view.canvas.lock)

"""
    complete!(view, work; success=true)

Accept the exact in-flight ticket, then signal the host to present or retry it.
"""
function complete!(view::CanvasView, work::ViewWork; success::Bool=true)
    accepted,callback = lock(view.canvas.lock) do
        view.inflight === work || return (false,nothing)
        view.inflight = nothing
        valid = success && current_work(view,work)
        if valid
            view.ready = work
        else
            view.invalidated = !view.closed
        end
        return (valid,reserve_wake!(view))
    end
    post_wake(view,callback)
    return accepted
end

"""
    cancel!(view)

Invalidate and keep the in-flight slot until the worker acknowledges its ticket.
"""
cancel!(view::CanvasView) = invalidate!(view)

"""
    take_ready!(view)

Consume the latest valid ready ticket. The host owns presentation.
"""
function take_ready!(view::CanvasView)
    lock(view.canvas.lock) do
        require_open(view)
        view.wake_pending = false
        work = view.ready
        work === nothing && return nothing
        view.ready = nothing
        current_work(view,work) || return nothing
        view.presented = work
        return work
    end
end
