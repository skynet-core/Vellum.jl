"""
    gdk_render_frame(window::Ptr{Cvoid}, ::Ptr{Cvoid}, ::Ptr{Cvoid}) -> Cint

Redraw the retained frame at the GDK window's logical size. The native signal receives
one if handled or zero if the window has no drawable frame. Capture deferred failures
for the Julia caller before returning across the C callback boundary.
"""
function gdk_render_frame(window::Ptr{Cvoid},::Ptr{Cvoid},::Ptr{Cvoid})::Cint
    return gdk_expose!(window)
end

"""
    gdk_expose!(window::Ptr{Cvoid}, driver=GDK_WINDOW_DRIVER) -> Cint

Process one render signal. A failed draw records the exception on the
presenter for the Julia caller and leaves the callback safe to invoke again.
"""
function gdk_expose!(window::Ptr{Cvoid},driver=GDK_WINDOW_DRIVER)::Cint
    p = get(gdk_windows,window,nothing)
    isnothing(p) && return 0
    try
        !isnothing(p.plan) && isnothing(p.failure) || return 0
        extent = driver.extent(window)
        minimum(extent) > 0 || return 0
        driver.draw(p.surface,p.plan,extent)
    catch err
        p.failure = CapturedException(err,catch_backtrace())
    end
    return 1
end

"""
    GdkPresenter

Draw retained frames directly into a caller-owned GTK 4.14+ `GdkSurface*` on Linux.
Choose `:opengl` or `:vulkan`. Reserve the live window for this renderer and call
`present!(presenter, frame)` when the drawing changes. The host dispatches its
usual GTK events. Supply a revision resolver for tiled image resources.
Use a pointer from the same GTK runtime as the presenter.
Vellum handles expose and resize using the latest frame.
Call `close(presenter)` on the GTK main thread before destroying the window.
"""
mutable struct GdkPresenter{B<:Backend} <: Presenter
    window::Ptr{Cvoid}
    backend::B
    surface::VulkanBackend.DesktopSurface
    plan::Union{PreparedFrame{B},Nothing}
    pending_release::Union{PreparedFrame{B},Nothing}
    signal::Culong
    failure::Union{CapturedException,Nothing}
    """
        GdkPresenter(window::Ptr{Cvoid}, backend::B, surface::VulkanBackend.DesktopSurface) where B<:Backend

    Own a realized renderer without installing a GTK signal handler yet.
    """
    function GdkPresenter(window::Ptr{Cvoid},backend::B,surface::VulkanBackend.DesktopSurface) where B<:Backend
        return new{B}(window,backend,surface,nothing,nothing,0,nothing)
    end
end

"""
    gdk_windows

Map live GDK surface pointers to their owning Vellum presenters. The GTK main thread
registers one callback per surface and holds its Julia state until explicit close.
"""
const gdk_windows = Dict{Ptr{Cvoid},GdkPresenter}()

"""
    gdk_window_extent(window::Ptr{Cvoid}) -> Tuple{Int,Int}

Query the borrowed GDK surface's logical width and height.
"""
function gdk_window_extent(window::Ptr{Cvoid})
    width = ccall((:gdk_surface_get_width,VulkanBackend.GTK),Cint,(Ptr{Cvoid},),window)
    height = ccall((:gdk_surface_get_height,VulkanBackend.GTK),Cint,(Ptr{Cvoid},),window)
    return Int(width),Int(height)
end

"""
    connect_gdk_render(window::Ptr{Cvoid}) -> Culong

Connect the render signal to the Julia callback. GTK returns zero on failure.
"""
function connect_gdk_render(window::Ptr{Cvoid})
    callback = @cfunction(gdk_render_frame,Cint,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}))
    return ccall((:g_signal_connect_data,VulkanBackend.GTK),Culong,
        (Ptr{Cvoid},Cstring,Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Cint),window,"render",callback,C_NULL,C_NULL,0)
end

"""
    GDK_WINDOW_DRIVER

GTK operations used by the presenter on the main thread. The host retains
ownership of the surface while the Vellum renderer and signal are attached.
"""
const GDK_WINDOW_DRIVER = (
    destroyed=window -> ccall((:gdk_surface_is_destroyed,VulkanBackend.GTK),Cint,(Ptr{Cvoid},),window) != 0,
    mapped=window -> ccall((:gdk_surface_get_mapped,VulkanBackend.GTK),Cint,(Ptr{Cvoid},),window) != 0,
    queue=window -> ccall((:gdk_surface_queue_render,VulkanBackend.GTK),Cvoid,(Ptr{Cvoid},),window),
    extent=gdk_window_extent,connect=connect_gdk_render,
    disconnect=(window,signal) -> ccall((:g_signal_handler_disconnect,VulkanBackend.GTK),Cvoid,(Ptr{Cvoid},Culong),window,signal),
    open=(window,target,backend) -> VulkanBackend.with_gdk_context(
        () -> VulkanBackend.open_desktop_surface((1,1),window,target;backend)),
    draw=(surface,plan,extent) -> VulkanBackend.with_gdk_context(
        () -> VulkanBackend.draw_retained!(surface,plan,extent;to_window=true)))

"""
    GdkPresenter(window::Ptr{Cvoid}; target::Symbol, raster_registry=nothing)

Attach a renderer and a render handler to an application-owned GDK surface.
Open and close the presenter on the GTK main thread.
"""
function GdkPresenter(window::Ptr{Cvoid};target::Symbol,raster_registry=nothing)
    return open_gdk_presenter(window,target,raster_registry)
end

"""
    open_gdk_presenter(window::Ptr{Cvoid}, target, raster_registry, driver=GDK_WINDOW_DRIVER)

Claim a live GDK window and attach its renderer. Release the claim and
renderer if GTK rejects the signal handler.
"""
function open_gdk_presenter(window::Ptr{Cvoid},target,raster_registry,driver=GDK_WINDOW_DRIVER)
    window != C_NULL || throw(ArgumentError("a live GdkSurface pointer is required"))
    target in (:opengl,:vulkan) || throw(ArgumentError("expected :opengl or :vulkan"))
    Sys.islinux() || throw(ArgumentError("this GDK window provider requires Linux"))
    VulkanBackend.main_thread()
    haskey(gdk_windows,window) && throw(ArgumentError("window already has a Vellum presenter"))
    driver.destroyed(window) && throw(ArgumentError("GDK window is destroyed"))
    backend = VulkanBackend.DesktopBackend(;raster_registry)
    p = GdkPresenter(window,backend,driver.open(window,target,backend))
    try
        gdk_windows[window] = p
        p.signal = driver.connect(window)
        iszero(p.signal) && error("could not install the GDK render handler")
        return p
    catch
        close_gdk_presenter!(p,driver)
        rethrow()
    end
end

"""
    present!(p::GdkPresenter, frame::Frame) -> Symbol

Validate and retain the latest frame for the next GDK redraw. Returns `:queued`
when mapped, `:suspended` while hidden, or `:unchanged` for the same frame.
Multiple updates within one display interval coalesce. Device submission runs on
the GTK main loop and performs no CPU pixel readback. Call `presentation_statistics`
to inspect submission or a deferred render error. A different frame can retry.
"""
function present!(p::GdkPresenter,frame::Frame)
    return queue_gdk_frame!(p,frame)
end

"""
    queue_gdk_frame!(p::GdkPresenter, frame::Frame, driver=GDK_WINDOW_DRIVER)

Prepare the frame before replacing the last plan. Request a draw if the
window is mapped. Invalid frames leave the previous plan and error intact.
"""
function queue_gdk_frame!(p::GdkPresenter,frame::Frame,driver=GDK_WINDOW_DRIVER)
    VulkanBackend.check_open(p.surface)
    p.surface.drawing && throw(ArgumentError("GDK draw is recording"))
    driver.destroyed(p.window) && throw(ArgumentError("GDK window is destroyed"))
    release_gdk_pending_plan!(p)
    if !isnothing(p.plan) && p.plan.frame === frame
        isnothing(p.failure) || throw(p.failure)
        return :unchanged
    end
    replace_gdk_plan!(p,prepare(p.backend,frame))
    driver.mapped(p.window) || return :suspended
    driver.queue(p.window)
    return :queued
end

"""
    replace_gdk_plan!(p::GdkPresenter{B}, replacement::PreparedFrame{B}) where B

Release the old plan before publishing its replacement. A release failure
leaves the old plan available for retry. Keep the unused replacement on the
presenter if its release also fails.
"""
function replace_gdk_plan!(p::GdkPresenter{B},replacement::PreparedFrame{B}) where B
    try
        isnothing(p.plan) || close(p.plan)
    catch original
        try
            close(replacement)
        catch cleanup
            p.pending_release = replacement
            throw(CompositeException(Any[original,cleanup]))
        end
        rethrow()
    end
    p.plan = replacement
    p.failure = nothing
    return nothing
end

"""
    release_gdk_pending_plan!(p::GdkPresenter)

Retry releasing an unused plan before accepting another candidate or ending
the presenter's lifetime. Keep the plan if its release fails again.
"""
function release_gdk_pending_plan!(p::GdkPresenter)
    isnothing(p.pending_release) && return nothing
    close(p.pending_release)
    p.pending_release = nothing
    return nothing
end

"""
    presentation_statistics(p::GdkPresenter)

Return the native renderer type, submitted frame count, reused node count,
last submitted frame revision and logical window extent. A render failure
on the GTK frame clock is rethrown here with its original backtrace.
"""
function presentation_statistics(p::GdkPresenter)
    result = VulkanBackend.statistics(p.surface)
    isnothing(p.failure) || throw(p.failure)
    frame = p.surface.frame
    return (;result..., revision=isnothing(frame) ? nothing : frame.revision,
            size=isnothing(frame) ? nothing : p.surface.size)
end

"""
    close(p::GdkPresenter)

Release the renderer, retained plan, event handler and node cache on the GTK main
thread. Repeated close is safe. The host keeps ownership of its window.
"""
function Base.close(p::GdkPresenter)
    return close_gdk_presenter!(p)
end

"""
    close_gdk_presenter!(p::GdkPresenter, driver=GDK_WINDOW_DRIVER)

Detach a GTK signal, release the renderer and remove this window claim.
Retain an unreleased plan on the presenter so `close` can retry its cleanup.
"""
function close_gdk_presenter!(p::GdkPresenter,driver=GDK_WINDOW_DRIVER)
    VulkanBackend.main_thread()
    p.surface.drawing && throw(ArgumentError("GDK draw is recording"))
    if !iszero(p.signal)
        driver.disconnect(p.window,p.signal)
        p.signal = 0
    end
    if p.surface.renderer != C_NULL
        VulkanBackend.with_gdk_context(() -> close(p.surface))
    end
    get(gdk_windows,p.window,nothing) === p && delete!(gdk_windows,p.window)
    p.failure = nothing
    release_gdk_pending_plan!(p)
    isnothing(p.plan) || close(p.plan)
    p.plan = nothing
    return nothing
end
