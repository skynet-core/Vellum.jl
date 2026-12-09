"""
    VellumCanvasViews

Schedule retained canvas snapshots at host cadence. The host owns
editor state, rendering, and presentation.
"""
module VellumCanvasViews

import Vellum
using Vellum: CanvasView, ViewWork, request_work!, next_work_time, valid_work, complete!, take_ready!,
    invalidate!, cancel!, suspend!, resume!

export CanvasView, ViewWork, request_work!, next_work_time, valid_work, complete!, take_ready!,
       invalidate!, cancel!, suspend!, resume!

"""Ticket admission, invalidation and completion policy."""
module Engine
import ..Vellum
include("engine.jl")
end

"""
    __init__()

Select the packaged scheduler for the stable canvas view types.
"""
__init__() = Vellum._register_canvas_view_engine!(Engine)

end
