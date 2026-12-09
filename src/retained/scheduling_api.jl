"""Load the shared view scheduler for the Vellum 0.1 entry points."""
module LegacyCanvasViewEngine
import ..Vellum
end

"""Selected host view scheduler. Drawing and replay leave it unloaded."""
const CANVAS_VIEW_ENGINE = Ref{Union{Nothing,Module}}(nothing)

"""Serialize loading and package registration for the canvas view scheduler."""
const CANVAS_VIEW_LOCK = ReentrantLock()

"""
    _register_canvas_view_engine!(engine)

Use the packaged scheduler for existing views and future work.
"""
function _register_canvas_view_engine!(engine::Module)
    lock(CANVAS_VIEW_LOCK) do
        CANVAS_VIEW_ENGINE[] = engine
    end
    nothing
end

"""
    _canvas_view_engine() -> Module

Return the selected scheduler or load the compatibility source.
"""
function _canvas_view_engine()
    lock(CANVAS_VIEW_LOCK) do
        if CANVAS_VIEW_ENGINE[] === nothing
            source = joinpath(@__DIR__,"..","..","packages","VellumCanvasViews","src","engine.jl")
            Base.include(LegacyCanvasViewEngine,source)
            CANVAS_VIEW_ENGINE[] = LegacyCanvasViewEngine
        end
        CANVAS_VIEW_ENGINE[]::Module
    end
end

"""
    _canvas_view_call(entry, args...; kwargs...)

Call the selected view scheduler in its current method world.
"""
function _canvas_view_call(entry::Symbol,args...;kwargs...)
    engine = _canvas_view_engine()
    # The compatibility engine can be included in this very call. Resolve the
    # new binding and invoke it in the latest world without boxing a closure.
    operation = Base.invokelatest(getproperty,engine,entry)
    return Base.invokelatest(operation,args...;kwargs...)
end

"""
    CanvasView(canvas; continuous=false, rate_limit=nothing, wake=nothing)

Schedule a host-owned view of a canvas. Request on change by default, or
continuously if requested. A supplied rate limit must be positive and
finite and is measured in requests per second. After the initial host pass,
`wake()` signals the host about invalidations, resumes and worker completions.
It may run on a worker thread and should post a nonblocking, latched event.
"""
CanvasView(canvas::Canvas;continuous::Bool=false,rate_limit=nothing,wake=nothing) =
    _canvas_view_call(:open_canvas_view,canvas;continuous,rate_limit,wake)

"""Check that the view is open, or throw `ModelError`."""
open_view(view::CanvasView) = _canvas_view_call(:open_view,view)

"""Invalidate ready work and advance the view generation."""
invalidate!(view::CanvasView) = _canvas_view_call(:invalidate!,view)

"""Invalidate the view and suspend admission of new work."""
suspend!(view::CanvasView) = _canvas_view_call(:suspend!,view)

"""Resume the view and request fresh work at the next host opportunity."""
resume!(view::CanvasView) = _canvas_view_call(:resume!,view)

"""Close the view and discard scheduler slots. The host owns its worker and surface."""
Base.close(view::CanvasView) = _canvas_view_call(:close_view,view)

"""
    request_work!(view, time; animate=nothing)

Return a ticket for a snapshot or `nothing` if no work is due. Pass a
nondecreasing finite clock in seconds. An optional `animate(edit,time)`
callback runs transactionally before taking the snapshot.
"""
request_work!(view::CanvasView,time::Real;animate=nothing) =
    _canvas_view_call(:request_work!,view,time;animate)

"""
    next_work_time(view, time)

Return the earliest absolute host time in seconds for a new request, or
`nothing` when the view can sleep until an event. Call after consuming
ready work and requesting any work due in the current host pass.
"""
next_work_time(view::CanvasView,time::Real) = _canvas_view_call(:next_work_time,view,time)

"""Return whether the ticket belongs to the view's current generation and canvas revision."""
valid_work(view::CanvasView,work::ViewWork) = _canvas_view_call(:valid_work,view,work)

"""
    complete!(view, work; success=true)

Acknowledge the exact in-flight ticket. Publish it when valid and successful.
Return false for failed, stale, foreign or duplicate completions.
"""
complete!(view::CanvasView,work::ViewWork;success::Bool=true) =
    _canvas_view_call(:complete!,view,work;success)

"""Invalidate work and leave its in-flight slot occupied until acknowledgment."""
cancel!(view::CanvasView) = _canvas_view_call(:cancel!,view)

"""Take the latest valid completed ticket for presentation, or return `nothing`."""
take_ready!(view::CanvasView) = _canvas_view_call(:take_ready!,view)
