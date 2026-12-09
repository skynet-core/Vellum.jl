"""
    present_image(window, image, texture, fbo, extent; resolve=proc_address)

Upload top-left RGBA pixels and blit them upright into the current window's
back buffer. Restore the caller's draw framebuffer and rebind the default
read framebuffer, including when the upload framebuffer is incomplete.
"""
function present_image(window,image,texture,fbo,extent;resolve=proc_address)
    proc(name) = resolve(window,name)
    ccall(proc("glBindTexture"),Cvoid,(Cuint,Cuint),0x0de1,texture)
    ccall(proc("glTexParameteri"),Cvoid,(Cuint,Cuint,Cint),0x0de1,0x2801,0x2600)
    ccall(proc("glTexImage2D"),Cvoid,(Cuint,Cint,Cint,Cint,Cint,Cint,Cuint,Cuint,Ptr{UInt8}),
          0x0de1,0,0x8058,image.width,image.height,0,0x1908,0x1401,image.data)
    bind_framebuffer = proc("glBindFramebuffer")
    draw_binding = Ref{Cint}(0)
    ccall(proc("glGetIntegerv"),Cvoid,(Cuint,Ref{Cint}),0x8ca6,draw_binding)
    previous_draw = reinterpret(Cuint,draw_binding[])
    ccall(bind_framebuffer,Cvoid,(Cuint,Cuint),0x8ca8,fbo)
    try
        ccall(proc("glFramebufferTexture2D"),Cvoid,(Cuint,Cuint,Cuint,Cuint,Cint),
              0x8ca8,0x8ce0,0x0de1,texture,0)
        ccall(proc("glCheckFramebufferStatus"),Cuint,(Cuint,),0x8ca8) == 0x8cd5 ||
            error("tutorial window has an incomplete read framebuffer")
        if previous_draw != 0
            ccall(bind_framebuffer,Cvoid,(Cuint,Cuint),0x8ca9,0)
        end
        try
            ccall(proc("glBlitFramebuffer"),Cvoid,(Cint,Cint,Cint,Cint,Cint,Cint,Cint,Cint,Cuint,Cuint),
                  0,0,image.width,image.height,0,extent[2],extent[1],0,0x4000,0x2600)
        finally
            if previous_draw != 0
                ccall(bind_framebuffer,Cvoid,(Cuint,Cuint),0x8ca9,previous_draw)
            end
        end
    finally
        ccall(bind_framebuffer,Cvoid,(Cuint,Cuint),0x8ca8,0)
    end
    ccall(proc("glGetError"),Cuint,()) == 0 || error("could not present the tutorial frame")
end

"""
    egl_backing_size(window::Window; lookup=symbol, resolve=proc_address)

Read the current EGL drawable's physical size. On Wayland, GLFW can receive
the new window extent before EGL has allocated its matching back buffer.
Raise an error if the live drawable cannot be queried.
"""
function egl_backing_size(window::Window;lookup=symbol,resolve=proc_address)
    display = ccall(lookup(window.library,:glfwGetEGLDisplay),Ptr{Cvoid},())
    surface = ccall(lookup(window.library,:glfwGetEGLSurface),Ptr{Cvoid},(Ptr{Cvoid},),window.handle)
    query = resolve(window,"eglQuerySurface")
    width,height = Ref{Cint}(),Ref{Cint}()
    ccall(query,Cuint,(Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),display,surface,0x3057,width) != 0 &&
        ccall(query,Cuint,(Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),display,surface,0x3056,height) != 0 ||
        error("could not query the GLFW EGL drawable size")
    return Int(width[]),Int(height[])
end

"""
    with_blit_buffers(callback, window; resolve=proc_address)

Own the upload texture and read framebuffer for one window callback.
Report allocation failure before invoking the callback. Retire any names
acquired even if allocation or presentation fails.
"""
function with_blit_buffers(callback,window;resolve=proc_address)
    texture,fbo = Ref{Cuint}(0),Ref{Cuint}(0)
    delete_texture = resolve(window,"glDeleteTextures")
    delete_fbo = resolve(window,"glDeleteFramebuffers")
    try
        ccall(resolve(window,"glGenTextures"),Cvoid,(Cint,Ref{Cuint}),1,texture)
        texture[] != 0 || error("could not allocate the tutorial upload texture")
        ccall(resolve(window,"glGenFramebuffers"),Cvoid,(Cint,Ref{Cuint}),1,fbo)
        fbo[] != 0 || error("could not allocate the tutorial read framebuffer")
        return callback(texture[],fbo[])
    finally
        fbo[] == 0 || ccall(delete_fbo,Cvoid,(Cint,Ref{Cuint}),1,fbo)
        texture[] == 0 || ccall(delete_texture,Cvoid,(Cint,Ref{Cuint}),1,texture)
    end
end

"""Longest an offer blocks in the driver for a free swapchain image, in seconds. A 60 Hz
FIFO queue frees one within one refresh interval; the margin covers 30 Hz displays."""
const QUEUE_ACQUIRE_WAIT = 0.05
"""Bytes a window may allocate while collection is deferred before running a young collection when frame slack allows."""
const QUEUE_GC_BUDGET = 8 * 2^20
"""Maximum frame time, in nanoseconds, considered to leave enough vblank slack for a soft-budget young collection."""
const QUEUE_GC_SLACK_NS = 6_000_000
"""Quiet time, in nanoseconds, after the last submitted frame before deferred young garbage is collected."""
const QUEUE_GC_IDLE_NS = 400_000_000
"""Quiet time, in nanoseconds, required before an idle full sweep runs."""
const QUEUE_GC_FULL_IDLE_NS = 4_000_000_000
"""Minimum uncollected bytes before an idle wake-up or collection is scheduled."""
const QUEUE_GC_IDLE_FLOOR = 1 * 2^20

"""
    GCDeferral(budget)

Keep automatic garbage collection out of interactive frames for the entire lifetime of the
presenter. A collection inside `pointer!`, `prepare`, or `submit!` can freeze a frame; keeping
`GC.enable(false)` active across both gestures and brief pauses ensures automatic GC never
interrupts a frame. Young garbage is collected between `submit!` and the GPU fence wait past
`budget` bytes (overlapping GPU work, typically ~3–4 ms on full UI heaps), or once the window
has been quiet for `QUEUE_GC_IDLE_NS`. It never touches a collector somebody else disabled, and
`gc_release!` always restores automatic collection on window teardown.
"""
mutable struct GCDeferral
    budget::Int64
    active::Bool
    start_bytes::Int64
    last_submit::UInt64
    last_full_live::Int64
    timer::Union{Nothing,Timer}
end
GCDeferral(budget::Integer) = GCDeferral(budget,false,0,0,0,nothing)

"""Note a submitted frame: keep automatic GC off, and collect young garbage in the GPU shadow past `budget`."""
function gc_frame!(g::GCDeferral,now::Integer,frame_ns::Integer=0)
    g.budget > 0 || return nothing
    g.last_submit = now
    isnothing(g.timer) || (close(g.timer); g.timer = nothing)
    if !g.active
        # `GC.enable(false)` reports the previous state; if the collector was already off the
        # caller owns that choice and this window leaves it alone.
        GC.enable(false) || return nothing
        g.active,g.start_bytes = true,Base.gc_bytes()
    else
        allocated = Base.gc_bytes()-g.start_bytes
        if allocated > 2 * g.budget || (allocated > g.budget && frame_ns <= QUEUE_GC_SLACK_NS)
            GC.enable(true)
            try
                GC.gc(false)
            finally
                GC.enable(false)
            end
            g.start_bytes = Base.gc_bytes()
        end
    end
    return nothing
end

"""Restore automatic collection and cancel any pending idle wake-up."""
function gc_release!(g::GCDeferral)
    isnothing(g.timer) || close(g.timer)
    g.timer = nothing
    g.active && GC.enable(true)
    g.active = false
    return nothing
end

"""Reclaim startup/warm-up garbage right after the first window frame before gestures begin."""
function gc_settle_startup!(g::GCDeferral,now::Integer)
    g.budget > 0 || return nothing
    gc_frame!(g,now)
    g.active || return nothing
    GC.enable(true)
    try
        GC.gc(true)
    finally
        GC.enable(false)
    end
    g.last_submit = now
    g.start_bytes = Base.gc_bytes()
    g.last_full_live = Base.gc_live_bytes()
    return nothing
end

"""
    gc_idle!(g, now, wake)

Collect deferred garbage once the window has been quiet long enough, keeping automatic GC
disabled while the window stays live so the next gesture's first frame is never interrupted.
If the window is already clean (`<= QUEUE_GC_IDLE_FLOOR` since the last collection), no wake-up
is scheduled.
"""
function gc_idle!(g::GCDeferral,now::Integer,wake)
    g.active || return nothing
    Base.gc_bytes() - g.start_bytes > QUEUE_GC_IDLE_FLOOR || return nothing
    quiet = now - g.last_submit
    if quiet >= QUEUE_GC_IDLE_NS
        isnothing(g.timer) || (close(g.timer); g.timer = nothing)
        live = Base.gc_live_bytes()
        full = quiet >= QUEUE_GC_FULL_IDLE_NS && live > g.last_full_live + 128 * 2^20
        GC.enable(true)
        try
            GC.gc(full)
        finally
            GC.enable(false)
        end
        g.start_bytes = Base.gc_bytes()
        full && (g.last_full_live = Base.gc_live_bytes())
    elseif isnothing(g.timer)
        g.timer = Timer(max(0.001,(QUEUE_GC_IDLE_NS-quiet)*1e-9)) do _
            g.timer = nothing
            wake()
        end
    end
    return nothing
end
"""Poll interval for a retry after an expired acquire or a resize, in seconds."""
const QUEUE_RETRY_POLL = 0.001

"""
    with_queue_window(provider::H.Provider, callback, backend, width, height, title, platform)

Open an unattached GLFW window and present compact Vulkan frames directly. Read
pixels only for an explicit inspection callback. Rebuild the raster target after
a physical resize and keep the host's window alive until the callback returns.
"""
function with_queue_window(provider::H.Provider,callback,backend,width,height,title,platform)
    return with_window(provider,width,height,title;platform,client_api=:none,libdecor=platform !== :wayland) do window
        with_queue_presenter(callback,window,backend)
    end
end

"""Vulkan `VK_PRESENT_MODE_MAILBOX_KHR` raw enum constant for checking non-blocking swapchain mode."""
const QUEUE_PRESENT_MODE_MAILBOX = UInt32(1)

@inline function queue_pipelined(surface,pipelined::Union{Nothing,Bool})
    isnothing(pipelined) || return pipelined
    surface isa Vellum.VulkanBackend.QueueSurface || return true
    return Vellum.VulkanBackend.window_statistics(surface).present_mode != QUEUE_PRESENT_MODE_MAILBOX
end

"""
    with_queue_presenter(callback, window, backend; open_surface=Vellum.VulkanBackend.window_surface, clock=time_ns, gc_budget=8388608, warm=true, pipelined=nothing)

Give `callback` a presenter that owns a queue surface for the lifetime of
the callback. Rebuild at a new physical extent, offer the latest rendered
frame and retry while the window is live. `clock` returns monotonic
nanoseconds. An inspection callback reads back at most once per frame offer.

`gc_budget` is the bytes a window may allocate with the collector deferred (see `GCDeferral`); zero
disables deferral. `warm` compiles the window-drag path on a private
offscreen target after the first frame is shown (default: only with the real window surface).
With `pipelined=nothing` (default), non-blocking `MAILBOX` swapchains finish and present each frame
immediately so interactive input never lags a frame behind or waits on a settle timer; FIFO swapchains
and test fixtures pipeline one frame ahead unless `before_swap` or `pipelined=false` is set, and need
one more offer or `present(nothing; settle=true)` to display the final submitted frame.
"""
function with_queue_presenter(callback,window,backend;
                              open_surface=Vellum.VulkanBackend.window_surface,clock=time_ns,
                              gc_budget=open_surface === Vellum.VulkanBackend.window_surface ? QUEUE_GC_BUDGET : 0,
                              warm=open_surface === Vellum.VulkanBackend.window_surface,
                              pipelined::Union{Nothing,Bool}=nothing)
    surface = nothing
    warmed = !warm
    dimensions = (0,0)
    pending = nothing
    deferral = GCDeferral(gc_budget)
    H.set_queue_pending!(window,false)

    """Record whether the queue presenter holds a submitted-but-unshown frame."""
    @inline function record_pending!(value)
        pending = value
        H.set_queue_pending!(window,!isnothing(value))
        return value
    end

    """Show the published surface at the current extent, retrying transient results."""
    function offer()
        first_wait = nothing
        while true
            extent = framebuffer_size(window)
            minimum(extent) > 0 || return nothing
            # Block in the driver until the compositor frees a swapchain image: the
            # wake-up then follows the display instead of a polling interval.
            outcome = Vellum.present!(surface,extent;wait=QUEUE_ACQUIRE_WAIT)
            outcome in (:accepted,:unchanged,:suspended) && return nothing
            now = clock()
            first_wait = something(first_wait,now)
            now-first_wait > 5_000_000_000 && error("Vulkan window presentation timed out with $outcome")
            # Only an expired acquire or a pending resize reaches here; keep events flowing.
            wait_events(window,QUEUE_RETRY_POLL)
            should_close(window) && return nothing
        end
    end

    """Wait for and show the submitted-but-undisplayed frame, if any."""
    function drain()
        token = pending
        isnothing(token) && return nothing
        record_pending!(nothing)
        Base.wait(token;timeout=300)
        return offer()
    end

    function present(frame;before_swap=nothing,settle=false)
        if settle
            # The UI is idle: show any frame the pipeline still holds.
            minimum(framebuffer_size(window)) > 0 || return nothing
            shown = drain()
            # Nothing is rendering and nothing arrived: this is the moment to collect.
            gc_idle!(deferral,clock(),() -> H.wake!(window))
            return shown
        end
        (frame,move) = Vellum.unwrap_move(frame)
        if !isnothing(before_swap)
            # Inspection demands synchronous single-frame presentation.
            isnothing(pending) || drain()
            first_wait = nothing
            rendered = false
            while !should_close(window)
                extent = framebuffer_size(window)
                minimum(extent) > 0 || return nothing
                limit = Vellum.VulkanBackend.target_extent(backend)
                fit = Vellum.VulkanBackend.fitted_rect(extent,limit)
                render_extent = all(extent .<= limit) ? extent : (fit.width,fit.height)
                if isnothing(surface) || dimensions != render_extent
                    isnothing(surface) || close(surface)
                    surface = nothing
                    surface = open_surface(frame,backend,window;size=render_extent)
                    dimensions = render_extent
                    rendered = true
                elseif !rendered
                    plan = Vellum.prepare(backend,frame)
                    try
                        Vellum.execute!(backend,surface,plan;move)
                    finally
                        close(plan)
                    end
                    rendered = true
                end
                if !isnothing(before_swap)
                    before_swap(Vellum.readback(surface))
                    before_swap = nothing
                end
                outcome = Vellum.present!(surface,extent;wait=QUEUE_ACQUIRE_WAIT)
                outcome in (:accepted,:unchanged,:suspended) && return nothing
                now = clock()
                first_wait = something(first_wait,now)
                now-first_wait > 5_000_000_000 && error("Vulkan window presentation timed out with $outcome")
                wait_events(window,QUEUE_RETRY_POLL)
            end
            return nothing
        end
        while !should_close(window)
            t_frame = clock()
            extent = framebuffer_size(window)
            minimum(extent) > 0 || return nothing
            limit = Vellum.VulkanBackend.target_extent(backend)
            fit = Vellum.VulkanBackend.fitted_rect(extent,limit)
            render_extent = all(extent .<= limit) ? extent : (fit.width,fit.height)
            if isnothing(surface) || dimensions != render_extent
                # A fresh surface holds no displayed frame: open_surface renders
                # this frame synchronously and this offer shows it. Work submitted
                # to the discarded surface is cancelled by close.
                isnothing(surface) || close(surface)
                surface = nothing
                record_pending!(nothing)
                surface = open_surface(frame,backend,window;size=render_extent)
                dimensions = render_extent
                offer()
                queue_pipelined(surface,pipelined)
                if !warmed
                    # The first frame is on screen. Compile the window-drag path now, while nothing
                    # waits for a frame, rather than inside the first drag. A failed warm-up only
                    # costs that first drag its compile time.
                    warmed = true
                    try
                        Vellum.VulkanBackend.warm_move_path!(backend)
                        Base.precompile(present,(Vellum.MoveFrame{Vellum.Frame},))
                        Base.precompile(Tuple{typeof(Core.kwcall),NamedTuple{(:before_swap,),Tuple{Nothing}},typeof(present),Vellum.MoveFrame{Vellum.Frame}})
                        Base.precompile(Tuple{typeof(Core.kwcall),NamedTuple{(:settle,),Tuple{Bool}},typeof(present),Nothing})
                    catch err
                        @debug "Vulkan drag-path warm-up skipped" exception=err
                    end
                    gc_settle_startup!(deferral,clock())
                else
                    gc_frame!(deferral,clock())
                end
                return nothing
            end
            # Prepare overlaps any pending FIFO fence tail. In pipelined FIFO mode, submit and
            # leave showing to the next offer/settle; in Mailbox (or pipelined=false) mode, finish
            # and present immediately so cursor drags show the latest frame with zero queued backlog.
            plan = Vellum.prepare(backend,frame)
            token = nothing
            try
                drain()
                token = Vellum.submit!(backend,surface,plan;move)
            finally
                close(plan)
            end
            if queue_pipelined(surface,pipelined)
                record_pending!(token)
                gc_frame!(deferral,clock(),clock()-t_frame)
            else
                # Run any budgeted young GC in the GPU's compute shadow before waiting on its fence.
                gc_frame!(deferral,clock(),clock()-t_frame)
                try
                    Base.wait(token;timeout=300)
                catch
                    Vellum.cancel!(token)
                    rethrow()
                end
                offer()
            end
            return nothing
        end
        return nothing
    end
    try
        return callback(window,present)
    finally
        H.clear_queue_pending!(window)
        gc_release!(deferral)
        isnothing(surface) || close(surface)
    end
end

"""
    with_blit_presenter(callback, window, backend, upload; open_surface, release_context, backing_size, clock)

Invoke the callback with a presenter that owns a fixed-size render surface.
Replace the surface on resize and close prepared frames after execution.
Run rendering and surface teardown with the window's context released.
`upload` receives pixel and extent data with the context restored.
When `backing_size` is supplied, advance the old EGL drawable at swap until
it reaches the current framebuffer extent. The inspection callback sees the
final pixels once per offer. `clock` returns monotonic nanoseconds.
"""
function with_blit_presenter(callback,window,backend,upload;
                             open_surface=Vellum.make_surface,release_context=without_context,
                             backing_size=nothing,clock=time_ns)
    surface = nothing
    dimensions = (0,0)
    previous = nothing
    # Reused full-frame readback storage; extent changes reallocate below.
    readback_image = nothing

    function draw_frame(frame,extent)
        image = release_context(window) do
            if dimensions != extent
                replacement = open_surface(backend,extent)
                try
                    isnothing(surface) || close(surface)
                catch
                    close(replacement)
                    rethrow()
                end
                surface,dimensions = replacement,extent
                previous = nothing
            end
            if backend isa Vellum.CPUBackend.Renderer && surface isa Vellum.CPUBackend.CPUSurface
                try
                    Vellum.CPUBackend.update_surface!(backend,surface,frame,previous)
                    previous = frame
                catch
                    previous = nothing
                    rethrow()
                end
                w,h = Int(surface.image.width),Int(surface.image.height)
                img = readback_image
                if isnothing(img) || img.width != w || img.height != h
                    img = Vellum.readback(surface)
                    readback_image = img
                else
                    Vellum.readback!(surface,img)
                end
                img
            else
                (frame,move) = Vellum.unwrap_move(frame)
                plan = Vellum.prepare(backend,frame)
                try
                    if backend isa Vellum.OpenGLBackend.DesktopBackend
                        Vellum.execute!(backend,surface,plan;move=move)
                    else
                        Vellum.execute!(backend,surface,plan)
                    end
                    if (surface isa Vellum.OpenGLBackend.DesktopSurface ||
                        surface isa Vellum.OpenGLBackend.NativeSurface) &&
                       !isnothing(readback_image) &&
                       dimensions == (readback_image.width,readback_image.height)
                        # Reuse the frame-sized readback storage: a fresh image
                        # per frame is a multi-megabyte old-generation object.
                        Vellum.readback!(surface,readback_image)
                        readback_image
                    else
                        readback_image = Vellum.readback(surface)
                    end
                finally
                    close(plan)
                end
            end
        end
        upload(image,extent)
        return image
    end

    function present(frame;before_swap=nothing,settle=false)
        # The synchronous blit presenter never holds an undisplayed frame.
        settle && return nothing
        should_close(window) && return nothing
        extent = framebuffer_size(window)
        minimum(extent)>0 || return nothing
        if backing_size !== nothing
            drawable = backing_size(window)
            started = clock()
            while drawable != extent
                should_close(window) && return nothing
                clock()-started > 5_000_000_000 && error("GLFW EGL drawable resize timed out")
                # Fill the old buffer before committing the swap that can resize it.
                minimum(drawable)>0 && draw_frame(frame,drawable)
                swap_buffers(window)
                extent = framebuffer_size(window)
                minimum(extent)>0 || return nothing
                next = backing_size(window)
                next == drawable && next != extent && wait_events(window,0.005)
                drawable = next
            end
        end
        image = draw_frame(frame,extent)
        isnothing(before_swap) || before_swap(image)
        swap_buffers(window)
        return nothing
    end

    try
        return callback(window,present)
    finally
        isnothing(surface) || release_context(() -> close(surface),window)
    end
end

"""
    with_frame_window(provider::H.Provider, callback, width, height, title; platform, target=:cpu)

Open an owned window and pass `callback(window, present)` a frame presenter. Call
`present(frame)` after model changes. The selected native backend renders at the actual
framebuffer extent. Select `:vulkan_queue` or pass a configured `VulkanBackend.QueueBackend()`
to present through a first-party Vulkan swapchain on either window system.
`before_swap(image)` optionally inspects the completed pixels while the window is
current. The optional `overlay(image)` adjusts the exact pixels each blit offer
uploads, before they reach the window; the Vulkan queue target ignores it because
it presents device pixels directly. A pipelined Vulkan queue presenter shows each
frame one offer later; `present(nothing; settle=true)` displays a frame it still
holds when the UI goes idle, and the synchronous blit presenters ignore it.
"""
function with_frame_window(provider::H.Provider,callback,width,height,title;platform,target=:cpu,overlay=nothing)
    target === :vulkan_queue && (target = Vellum.VulkanBackend.QueueBackend())
    target isa Vellum.VulkanBackend.QueueBackend && return with_queue_window(provider,callback,target,width,height,title,platform)
    backend = target===:cpu ? Vellum.CPUBackend.Renderer() : Vellum._drawing_native_backend(target,:auto)
    try
        with_window(provider,width,height,title;platform,libdecor=platform !== :wayland) do window
            backing_size = H.backend(window) === :wayland ? egl_backing_size : nothing
            with_blit_buffers(window) do texture,fbo
                base_upload(image,extent) = present_image(window,image,texture,fbo,extent)
                upload = isnothing(overlay) ? base_upload :
                    (image,extent) -> (overlay(image);base_upload(image,extent))
                return with_blit_presenter(callback,window,backend,upload;backing_size)
            end
        end
    finally
        target===:cpu && close(backend)
    end
end
