"""
    VulkanBackend.QueueBackend(; device=:auto, raster_registry=nothing, source_pool=:standard, profile_passes=false)

Draw portable frames offscreen on an owned Vulkan compute queue without a display.
Install VulkanCore and Shaderc_jll in the application project. Select a Float64-capable
device automatically, by vendor (:amd, :intel, :nvidia), or by (vendor ID, product ID).
The vector profile supports 4096 commands, eight isolated group levels and targets up to 4096 × 4096 pixels, subject to device limits.
Supply a raster registry for immutable tiled sources.
Select `:streamed_8k` for up to 8,160 active tiled pages or `:streamed_layers`
for 10,240. Both reserve 16,320 device pages shared by the published and
candidate frames, with up to 2 MiB of mapped source staging.
Enable `profile_passes` to collect separate device timestamp intervals for source
copies, atlas relocation and each compute dispatch when the queue has timestamps.
"""
struct QueueBackend <: Vellum.Backend
    device::Union{Symbol,Tuple{UInt32,UInt32}}
    raster_registry::Union{Nothing,Vellum.ImageTiles.AbstractRasterResolver}
    source_pool::Symbol
    profile_passes::Bool
    """
        QueueBackend(; device=:auto, raster_registry=nothing, source_pool=:standard, profile_passes::Bool=false)

    Validate the device selector and source pool before storing the renderer options. No device opens until a target is allocated.
    """
    function QueueBackend(;device=:auto,raster_registry=nothing,source_pool=:standard,profile_passes::Bool=false)
        source_pool in (:standard,:streamed_8k,:streamed_layers) || throw(ArgumentError("invalid Vulkan source pool $source_pool"))
        device isa Symbol && device in (:auto,:amd,:intel,:nvidia) && return new(device,raster_registry,source_pool,profile_passes)
        if device isa Tuple && length(device)==2 && all(x -> x isa Integer && !(x isa Bool) && 0 <= x <= typemax(UInt32),device)
            return new(UInt32.(device),raster_registry,source_pool,profile_passes)
        end
        throw(ArgumentError("invalid Vulkan device selector $device"))
    end
end

"""
    OpenGLBackend.packet_limits(::QueueBackend)

Return the owned Vulkan packet limits for lowering a prepared portable frame.
"""
OpenGLBackend.packet_limits(::QueueBackend) = OpenGLBackend.FrameCurves.QUEUE_LIMITS

"""
    QueueSurface{T} <: Vellum.Surface

An owned Vulkan device and its submit resources. The two output buffers allow one published frame to survive a pending draw. The request queue has separate host-side ownership.
"""
struct QueueSurface{T} <: Vellum.Surface
    backend::QueueBackend
    native::T
    requests::QueueRequests
end

"""
    QueueSurface(backend, native)

Wrap an owned native target and attach an initially empty request queue.
"""
QueueSurface(backend,native) = QueueSurface(backend,native,QueueRequests())

"""
    QueueSubmission{T,C} <: Vellum.Submission

The owner-thread fence, unpublished frame and page mapping. Publish once on fence completion or discard the candidate after cancellation.
"""
mutable struct QueueSubmission{T,C} <: Vellum.Submission
    native::T
    candidate::Union{Nothing,C}
    state::Symbol
end

"""Cache for the loaded Vulkan queue extension; see `queue_extension`."""
const QUEUE_EXTENSION = Ref{Any}(nothing)
const QUEUE_ENTRY_LOCK = ReentrantLock()
const QUEUE_ENTRIES = IdDict{Symbol,Any}()

"""
    queue_extension()

Load the optional raw Vulkan bindings and in-process shader compiler.
"""
function queue_extension()
    cached = QUEUE_EXTENSION[]
    isnothing(cached) || return cached
    Vellum._require_provider(Base.PkgId(Base.UUID("16167f82-ea26-5cba-b1de-ed6fd5e30a11"),"VulkanCore"))
    Vellum._require_provider(Base.PkgId(Base.UUID("6bef4a77-805f-5404-b838-981e48d6e429"),"Shaderc_jll"))
    ext = Base.get_extension(Vellum,:VellumVulkanExt)
    isnothing(ext) && error("Vellum's Vulkan queue extension failed to load")
    QUEUE_EXTENSION[] = ext
    return ext
end

function queue_entry(entry::Symbol)
    extension = queue_extension()
    lock(QUEUE_ENTRY_LOCK) do
        fn = get(QUEUE_ENTRIES, entry, nothing)
        if fn === nothing
            fn = Base.invokelatest(getproperty, extension, entry)
            QUEUE_ENTRIES[entry] = fn
        end
        return fn
    end
end

"""
    queue_call(entry, args...; kwargs...)

Load the optional Vulkan extension and invoke the chosen operation in its current method world.
"""
function queue_call(entry, args...; kwargs...)
    fn = queue_entry(entry)
    return isempty(kwargs) ? Base.invokelatest(fn, args...) : Base.invokelatest(fn, args...; kwargs...)
end


"""
    Vellum.capabilities(b::QueueBackend)

Report vector, captured-text and sampling support for the compact Vulkan compute pipeline.
"""
function Vellum.capabilities(b::QueueBackend)
    features = (:fill_path,:stroke_path,:curve_paths,:clear,:clip,:group,:multiply,:float64,:gradient,:effect_box_blur_v1,
                :text,:text_captured_glyphs_v1,:image,:linear_sampling)
    side = OpenGLBackend.FrameCurves.QUEUE_LIMITS.image_side
    isnothing(b.raster_registry) && return Vellum.Capabilities(;features,max_image_size=(side,side))
    pages = OpenGLBackend.RasterPages
    return Vellum.Capabilities(features=(features...,:image_provider_revision_v1,Symbol("image_storage.tiled"),:linear_srgb_image),
        formats=pages.PAGE_FORMATS,max_image_size=(pages.SOURCE_SIDE,pages.SOURCE_SIDE))
end

const QUEUE_MAX_EXTENT = OpenGLBackend.QUEUE_MAX_EXTENT

"""
    target_extent(::QueueBackend)

Return the maximum software profile extent in pixels without loading a graphics device.
"""
target_extent(::QueueBackend) = QUEUE_MAX_EXTENT

"""
    box_blur_radius(::QueueBackend)

Return the per-axis BoxBlur radius limit in physical pixels.
"""
box_blur_radius(::QueueBackend) = OpenGLBackend.BoxBlurPlan.MAX_RADIUS

"""
    Vellum.prepare_retention(b::QueueBackend, frame::Vellum.Frame)

Pin the external source revisions referenced by the frame. The prepared plan owns the returned retention.
"""
Vellum.prepare_retention(b::QueueBackend,frame::Vellum.Frame) =
    Vellum.prepare_retention(OpenGLBackend.DesktopBackend(raster_registry=b.raster_registry),frame)

"""
    Vellum.make_surface(b::QueueBackend,size)

Open an offscreen queue target on the current thread.
"""
function Vellum.make_surface(b::QueueBackend,size)
    dims = Vellum.checked_dimensions(size...)
    all(dims .<= target_extent(b)) || throw(ArgumentError("extent exceeds the Vulkan vector profile"))
    return QueueSurface(b,queue_call(:open_target,b.device,dims;source_pool=b.source_pool,profile_passes=b.profile_passes))
end

"""
    Vellum.submit!(b::QueueBackend,s::QueueSurface,plan::Vellum.PreparedFrame;move=nothing)

Queue one prepared draw. Its output becomes visible only when its fence is observed.
`move` optionally carries a [`FrameMove`](@ref) hint: a rigid opaque-window move
whose pixels are translated from the published output instead of re-dispatched.
"""
function Vellum.submit!(b::QueueBackend,s::QueueSurface,plan::Vellum.PreparedFrame;move=nothing)
    b === s.backend && b === plan.backend || throw(ArgumentError("foreign Vulkan queue plan or surface"))
    return queue_call(:submit_draw!,s.native,plan;move)
end

"""Set once the drag path is compiled in this process, by `warm_move_path!` or by a host that warmed it with its own scene."""
const MOVE_PATH_WARMED = Threads.Atomic{Bool}(false)

"""
    warm_move_path!(backend::QueueBackend; extent=(96,72))

Compile the title-bar-drag path before a user drags a window. The first moved frame otherwise
compiles damage bounds, the move mirror, strip dispatch and the packers inside one frame, which
freezes the interface for more than a second. This draws a small rigidly moving rectangle on a
private offscreen target, with and without static regions, so every method of the path is
compiled while nothing is waiting for a frame. It owns and closes its target, leaves the
backend's other surfaces untouched, and takes the owner thread like any submission. It runs once per
process: later calls return at once.
"""
function warm_move_path!(b::QueueBackend;extent::Tuple{Int,Int}=(96,72))
    # Compiled code is per process, so one warm-up serves every backend and window.
    Threads.atomic_cas!(MOVE_PATH_WARMED,false,true) && return nothing
    canvas = Vellum.Canvas(size=extent)
    moving = Ref{UInt64}()
    Vellum.transaction!(canvas) do e
        Vellum.rectangle!(e,0,0,extent...;fill=Vellum.Solid(0.2,0.2,0.2))
        moving[] = Vellum.rectangle!(e,20,20,30,24;fill=Vellum.Solid(1,0,0))
    end
    frames = Tuple{Vellum.Frame,NTuple{4,Float64}}[(Vellum.snapshot(canvas),(20.0,20.0,30.0,24.0))]
    for dx in (3.0,6.0,9.0)
        Vellum.transaction!(canvas) do e
            Vellum.remove_node!(e,moving[])
            moving[] = Vellum.rectangle!(e,20-dx,20,30,24;fill=Vellum.Solid(1,0,0))
        end
        push!(frames,(Vellum.snapshot(canvas),(20.0-dx,20.0,30.0,24.0)))
    end
    corner = (extent[1]-8.0,extent[2]-8.0,6.0,6.0)
    for statics in (Vector{NTuple{4,Float64}}(),[corner])
        surface = Vellum.make_surface(b,extent)
        try
            for (frame,bounds) in frames
                plan = Vellum.prepare(b,frame)
                try
                    wait(Vellum.submit!(b,surface,plan;move=Vellum.FrameMove((:drag,),bounds,statics));timeout=30)
                finally
                    close(plan)
                end
            end
        finally
            close(surface)
        end
    end
    return nothing
end

"""
    request_frame!(surface::QueueSurface, frame::Vellum.Frame; move=nothing)

Offer a replaceable frame from any Julia thread. The owning thread stages it when submitting the returned request.
An optional [`FrameMove`](@ref) hint lets the draw translate the published pixels of a rigidly moved
window instead of re-dispatching them, exactly as it does for a direct `submit!(...; move)`.
"""
request_frame!(surface::QueueSurface,frame::Vellum.Frame;move=nothing) = request_frame!(surface.requests,frame;move)

"""
    submit!(backend::QueueBackend, surface::QueueSurface, ticket::QueuePreparation)

On the Vulkan owner thread, stage a requested draw and return its fence. Return
`nothing` while another draw owns the queue or if the request is withdrawn during
staging. Trying to submit an already withdrawn, failed or consumed ticket raises
`ArgumentError`. Direct frame submissions keep their ordinary fence semantics.
"""
function Vellum.submit!(b::QueueBackend,s::QueueSurface,ticket::QueuePreparation)
    b === s.backend && ticket.requests === s.requests || throw(ArgumentError("foreign Vulkan preparation or surface"))
    return queue_call(:submit_request!,s.native,b,ticket)
end

"""
    preparation_statistics(surface::QueueSurface)

Read the request revision, staging state and active worker flags without accessing the Vulkan device.
"""
preparation_statistics(surface::QueueSurface) = preparation_statistics(surface.requests)

"""
    Vellum.completed(t::QueueSubmission)

Poll the device fence and atomically publish the completed frame, sources and timestamps.
"""
Vellum.completed(t::QueueSubmission) = queue_call(:advance!,t,UInt64(0))

"""
    fence_timeout_ns(seconds::Real)

Convert a finite nonnegative wait budget in seconds to Vulkan nanoseconds.
Reject budgets outside the finite timeout range.
"""
function fence_timeout_ns(seconds::Real)
    nanoseconds = seconds * 1_000_000_000.0
    0 <= seconds && nanoseconds < typemax(UInt64) || throw(ArgumentError("invalid Vulkan timeout in seconds"))
    return floor(UInt64,nanoseconds)
end

"""
    Base.wait(t::QueueSubmission; timeout=1)

Wait up to `timeout` seconds for publication on the owner thread. The timeout
must be finite, nonnegative and representable in Vulkan nanoseconds. If the
fence has not signaled by the deadline, throw and leave the submission pending
so the caller can poll, wait again or cancel it.
"""
function Base.wait(t::QueueSubmission;timeout::Real=1)
    t.state in (:pending,:complete) || throw(ArgumentError("Vulkan submission is $(t.state)"))
    queue_call(:advance!,t,fence_timeout_ns(timeout)) || error("Vulkan fence timed out")
    return t
end

"""
    Vellum.cancel!(t::QueueSubmission)

Discard a pending candidate. Its submitted GPU work retires before the next use of the queue resources.
"""
Vellum.cancel!(t::QueueSubmission) = queue_call(:cancel_draw!,t)

"""
    Vellum.execute!(b::QueueBackend,s::QueueSurface,plan::Vellum.PreparedFrame)

Submit a draw, wait for the fence and return its surface.
"""
function Vellum.execute!(b::QueueBackend,s::QueueSurface,plan::Vellum.PreparedFrame;move=nothing)
    token = Vellum.submit!(b,s,plan;move)
    try
        queue_call(:advance!,token,typemax(UInt64)) || error("Vulkan draw did not finish")
    finally
        token.state === :pending && Vellum.cancel!(token)
    end
    return s
end

"""
    Vellum.readback(s::QueueSurface)

Copy the last published device output to an owned top-left premultiplied RGBA8 image.
"""
Vellum.readback(s::QueueSurface) = queue_call(:capture,s.native)

"""
    statistics(s::QueueSurface)

Report the physical device, completed frame and timing, and total and committed source transfers.
"""
statistics(s::QueueSurface) = queue_call(:device_statistics,s.native)

"""
    pass_timings(s::QueueSurface)

Return a copy of the completed frame's device intervals in nanoseconds, ordered
by command recording. Each entry gives the stage and its elapsed device time.
Uploads include submitted copies from mapped staging. The vertical filter stage
includes blending. Profiling inserts execution barriers at interval ends. Return
`nothing` before publication or when pass profiling or timestamps are unavailable.
"""
pass_timings(s::QueueSurface) = queue_call(:queue_pass_timings,s.native)

"""
    target_extent(s::QueueSurface)

Return the live queue's admitted width and height limit in physical pixels.
"""
target_extent(s::QueueSurface) = device_limits(s).extent

"""
    device_limits(s::QueueSurface)

Read dispatch and storage limits for the selected device without polling its fences.
"""
device_limits(s::QueueSurface) = queue_call(:queue_device_limits,s.native)

"""
    raster_statistics(s::QueueSurface)

Report transferred source bytes and the count of tiled pages in the completed frame.
"""
raster_statistics(s::QueueSurface) = queue_call(:queue_raster_statistics,s.native)

"""
    page_cache_statistics(s::QueueSurface)

Report active and cached page counts and capacity reserved for frame replacement.
"""
page_cache_statistics(s::QueueSurface) = queue_call(:queue_page_cache_statistics,s.native)

"""
    upload_staging_statistics(s::QueueSurface)

Report the mapped upload capacity, highest occupied byte count and number of
accepted source batches. Peak staging includes writes for failed candidates.
"""
upload_staging_statistics(s::QueueSurface) = queue_call(:queue_upload_staging_statistics,s.native)

"""
    transfer_statistics(s::QueueSurface)

Report cumulative source uploads and device atlas relocation bytes, completed
standalone transfer waits, host nanoseconds for the last accepted draw enqueue,
and elapsed device nanoseconds for the last completed frame when available.
"""
transfer_statistics(s::QueueSurface) = queue_call(:queue_transfer_statistics,s.native)

"""
    upload_staging_record(s::QueueSurface, ::Val{Words}) where Words

Return staging capacity and peak in bytes, then the number of source batches. A four-word record also includes transfer waits. Other sizes raise `ArgumentError`.
"""
function upload_staging_record(s::QueueSurface,::Val{Words}) where Words
    Words in (3,4) || throw(ArgumentError("unsupported Vulkan staging record size"))
    staging = upload_staging_statistics(s)
    values = UInt64.((staging.capacity_bytes,staging.peak_bytes,staging.source_batches))
    return Words == 3 ? values : (values...,UInt64(transfer_statistics(s).transfer_waits))
end

"""
    allocation_statistics(s::QueueSurface)

Report Vulkan buffer memory allocation and buffer payload sizes in bytes,
including a replacement atlas until its draw retires. Excludes driver metadata
and swapchain images, which the display driver owns.
"""
allocation_statistics(s::QueueSurface) = queue_call(:queue_allocation_statistics,s.native)

"""
    Base.close(s::QueueSurface)

Drain pending commands and release this surface's buffers, device and instance.
"""
function Base.close(s::QueueSurface)
    queue_call(:release!,s.native)
    return OpenGLBackend.close_queue_requests!(s.requests)
end

"""
    VulkanBackend.X11Window(display::Ptr{Cvoid}, xid::Integer)

Borrow a mapped Xlib window and its display connection. The host owns both handles,
dispatches events and keeps them alive until the Vellum surface closes.
"""
struct X11Window
    display::Ptr{Cvoid}
    xid::Culong
    """
        X11Window(display::Ptr{Cvoid}, xid::Integer)

    Borrow the non-null display and positive native window ID. The host owns both handles.
    """
    function X11Window(display::Ptr{Cvoid},xid::Integer)
        display != C_NULL && !(xid isa Bool) && 0 < xid <= typemax(Culong) ||
            throw(ArgumentError("a live Xlib display and window ID are required"))
        return new(display,xid)
    end
end

"""
    Win32Window

Borrow a Win32 window (`HWND`) and its application instance (`HINSTANCE`).
The one-argument form queries the instance on Windows. The host owns both
handles and dispatches messages. Open, present and close on the window's
message thread, and keep the window alive until the Vulkan surface closes.
"""
struct Win32Window
    instance::Ptr{Cvoid}
    handle::Ptr{Cvoid}

    """
        Win32Window(instance::Ptr{Cvoid}, handle::Ptr{Cvoid})

    Borrow the given `HINSTANCE` and `HWND`. Reject either null pointer.
    """
    function Win32Window(instance::Ptr{Cvoid},handle::Ptr{Cvoid})
        instance != C_NULL && handle != C_NULL || throw(ArgumentError("Win32 handles must be non-null"))
        return new(instance,handle)
    end
end

"""
    Win32Window(handle::Ptr{Cvoid})

Query the instance of a live Win32 window. Invalid handles raise `ArgumentError`.
"""
function Win32Window(handle::Ptr{Cvoid})
    @static if Sys.iswindows()
        handle != C_NULL || throw(ArgumentError("a live Win32 window is required"))
        # GWLP_HINSTANCE. The 32-bit headers redirect GetWindowLongPtrW to GetWindowLongW.
        instance = @static if Sys.WORD_SIZE == 64
            ccall((:GetWindowLongPtrW,"user32"),Ptr{Cvoid},(Ptr{Cvoid},Cint),handle,-6)
        elseif Sys.ARCH === :i686
            ccall((:GetWindowLongW,"user32"),stdcall,Ptr{Cvoid},(Ptr{Cvoid},Cint),handle,-6)
        else
            ccall((:GetWindowLongW,"user32"),Ptr{Cvoid},(Ptr{Cvoid},Cint),handle,-6)
        end
        return Win32Window(instance,handle)
    else
        throw(ArgumentError("a live Win32 window is required"))
    end
end

"""
    QueueWindow

Native window handle types that the owned Vulkan queue can borrow.
"""
const QueueWindow = Union{WaylandWindow,X11Window,Win32Window}

"""
    check_queue_window(::Union{WaylandWindow,X11Window})

Raise `ArgumentError` if the host cannot borrow an X11 or Wayland window.
"""
function check_queue_window(::Union{WaylandWindow,X11Window})
    (Sys.islinux() || Sys.isfreebsd()) || throw(ArgumentError("Wayland and X11 Vulkan windows require Linux or FreeBSD"))
    return nothing
end

"""
    check_queue_window(window::Win32Window)

Require a live Win32 window and its message thread before invoking Vulkan WSI.
"""
function check_queue_window(window::Win32Window)
    actual = Win32Window(window.handle)
    @static if Sys.iswindows()
        actual.instance == window.instance || throw(ArgumentError("HINSTANCE does not own the Win32 window"))
        owner = @static if Sys.ARCH === :i686
            ccall((:GetWindowThreadProcessId,"user32"),stdcall,UInt32,(Ptr{Cvoid},Ptr{UInt32}),window.handle,C_NULL)
        else
            ccall((:GetWindowThreadProcessId,"user32"),UInt32,(Ptr{Cvoid},Ptr{UInt32}),window.handle,C_NULL)
        end
        thread = @static if Sys.ARCH === :i686
            ccall((:GetCurrentThreadId,"kernel32"),stdcall,UInt32,())
        else
            ccall((:GetCurrentThreadId,"kernel32"),UInt32,())
        end
        owner == thread || throw(ArgumentError("open the Vulkan surface on the Win32 message thread"))
    end
    return nothing
end

"""
    window_surface(frame::Vellum.Frame, b::QueueBackend, window::QueueWindow; size=frame.size)

Draw the initial frame on a graphics/compute queue that can present to the borrowed
Wayland, X11 or Win32 window. The host supplies physical framebuffer dimensions to
`present!` and owns event dispatch. Close the result before destroying the window.
"""
function window_surface(frame::Vellum.Frame,b::QueueBackend,window::QueueWindow;size=frame.size)
    check_queue_window(window)
    dims = Vellum.checked_dimensions(size...)
    all(dims .<= target_extent(b)) || throw(ArgumentError("extent exceeds the Vulkan vector profile"))
    plan = Vellum.prepare(b,frame)
    try
        native = queue_call(:open_target,b.device,dims;window,source_pool=b.source_pool,profile_passes=b.profile_passes)
        surface = QueueSurface(b,native)
        try
            return Vellum.execute!(b,surface,plan)
        catch
            close(surface)
            rethrow()
        end
    finally
        close(plan)
    end
end

"""
    fitted_rect(source,extent)

Fit positive pixel dimensions to a framebuffer. Center letterbox bars and
retain at least one destination pixel for very thin sources.
"""
function fitted_rect(source,extent)
    sw,sh = source
    dw,dh = extent
    if dw*sh <= dh*sw
        w,h = dw,max(1,round(Int,dw*sh/sw))
    else
        w,h = max(1,round(Int,dh*sw/sh)),dh
    end
    return (x=(dw-w)÷2,y=(dh-h)÷2,width=w,height=h)
end

"""
    window_buffer_scale(scale,extent)

Validate an optional explicit Wayland integer scale on Linux. Physical
dimensions must divide evenly into logical surface units before the commit.
Return `nothing` when the host manages its scale.
"""
function window_buffer_scale(scale,extent)
    isnothing(scale) && return nothing
    scale isa Integer && !(scale isa Bool) && 1 <= scale <= typemax(Cint) &&
        all(d -> iszero(rem(d,scale)),extent) || throw(ArgumentError("expected a positive integral Wayland buffer scale dividing the physical extent"))
    Sys.islinux() || throw(ArgumentError("explicit Wayland buffer scaling requires Linux"))
    return Int(scale)
end

"""
    present!(surface::QueueSurface, extent::Tuple{Integer,Integer}; buffer_scale=nothing, wait=0)

Present the completed frame to its borrowed window in physical pixels. The device
fits the frame inside the window with black bars. On Linux, pass an integer
`buffer_scale` to set a Wayland surface's logical-to-physical ratio at commit. Omit it when the host
manages its own scale or fractional viewport. An explicitly committed scale stays
on the borrowed surface until the host or a later presentation changes it. A zero extent returns `:suspended`;
pending draws and unavailable FIFO images return `:busy`. A positive `wait` in seconds
blocks inside the driver until the compositor releases a swapchain image or the budget expires,
so a host can wake exactly at the display's pace instead of polling. Retry `:resize` after
dispatching host events. A successful offer returns `:accepted` and repeats return
`:unchanged`. No pixel data crosses to Julia during presentation.
"""
function present!(s::QueueSurface,extent::Tuple{Integer,Integer};buffer_scale=nothing,wait::Real=0)
    0 <= wait <= 1 || throw(ArgumentError("present wait must be between 0 and 1 second"))
    all(0 .<= extent .<= typemax(Int32)) && Int128(extent[1])*extent[2] <= typemax(Int) ÷ 4 ||
        throw(ArgumentError("window framebuffer extent outside representable range"))
    scale = window_buffer_scale(buffer_scale,extent)
    return queue_call(:present_window!,s.native,Int.(extent),scale;acquire_timeout_ns=fence_timeout_ns(wait))
end

"""
    VulkanBackend.window_statistics(surface::QueueSurface)

Return accepted presentations, last offered frame revision, swapchain count and extent,
format, fitted transfer bytes and host time spent in the last queue-present call.
`gpu_ns` is the device timestamp duration of the last accepted image copy and blit
where queue timestamps are available.
"""
window_statistics(s::QueueSurface) = queue_call(:window_stats,s.native)

"""
    VulkanBackend.window_surface(frame, backend::QueueBackend, window::GLHost.Window; size=frame.size)

Attach a Vulkan drawing to a Vellum GLFW window opened with `client_api=:none`.
Select Wayland, X11 or Win32 at window creation. Vellum resolves the native handles for
the selected platform. Use `GLHost.framebuffer_size(window)` for presentation.
"""
function window_surface(frame::Vellum.Frame,b::QueueBackend,w::Vellum.GLHost.Window;size=frame.size)
    return window_surface(frame,b,glfw_native_window(w);size)
end

"""
    glfw_native_window(w::Vellum.GLHost.Window)

Resolve borrowed Vulkan platform handles for a live GLFW window with `client_api=:none`.
"""
function glfw_native_window(w::Vellum.GLHost.Window)
    return Vellum.GLHost.vulkan_window(w)
end
