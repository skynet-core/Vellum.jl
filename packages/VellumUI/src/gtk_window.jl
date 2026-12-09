export run_gtk_window

import FileWatching

# GTK callbacks execute on the thread which owns the main context. Keep state
# alive until every controller and the toplevel have been destroyed.
const GTK_HOST_LIB = "libgtk-4.so.1"
const GTK_HOST_STATES = Dict{Ptr{Cvoid},Any}()
mutable struct GtkPanelHost
    panel::Any
    window::Ptr{Cvoid}
    area::Ptr{Cvoid}
    im::Ptr{Cvoid}
    position::Tuple{Float64,Float64}
    pixels::Vector{UInt8}
    width::Int
    height::Int
    closed::Bool
    failure::Any
    wake::Base.Event
    pressed::Set{Cuint}
end
function gtk_host_call(f, ptr)
    s = get(GTK_HOST_STATES,ptr,nothing)
    isnothing(s) && return nothing
    try
        task_local_storage(() -> f(s), :vellum_gtk_parent, s.window)
    catch err
        s.failure = CapturedException(err,catch_backtrace())
        s.closed = true
    end
    nothing
end
function gtk_host_close(w::Ptr{Cvoid}, ::Ptr{Cvoid})::Cint
    gtk_host_call(w) do s
        s.closed = true
        notify(s.wake)
    end
    return 1
end
function gtk_host_motion(c::Ptr{Cvoid}, x::Cdouble, y::Cdouble, ::Ptr{Cvoid})::Cvoid
    gtk_host_call(c) do s
        s.position = (x,y)
        pointer!(s.panel,:move,x,y)
    end
    nothing
end
function gtk_host_press(c::Ptr{Cvoid}, ::Cint, x::Cdouble, y::Cdouble, ::Ptr{Cvoid})::Cvoid
    gtk_host_call(c) do s
        s.position = (x,y)
        clear_link_return!(s.panel)
        task_local_storage(() -> pointer!(s.panel,:down,x,y), LINK_NATIVE_EVENT,Ref(true))
    end
    nothing
end
function gtk_host_release(c::Ptr{Cvoid}, ::Cint, x::Cdouble, y::Cdouble, ::Ptr{Cvoid})::Cvoid
    gtk_host_call(c) do s
        s.position = (x,y)
        task_local_storage(() -> pointer!(s.panel,:up,x,y), LINK_NATIVE_EVENT,Ref(true))
    end
    nothing
end
function gtk_host_scroll(c::Ptr{Cvoid}, ::Cdouble, dy::Cdouble, ::Ptr{Cvoid})::Cint
    gtk_host_call(c) do s
        scroll_wheel!(s.panel,s.position...,-dy)
    end
    return 1
end
const GTK_HOST_KEYS = Dict(0xff1b=>:escape,0xff0d=>:enter,0xff09=>:tab,0xff08=>:backspace,
    0xffff=>:delete,0xff51=>:left,0xff53=>:right,0xff54=>:down,0xff52=>:up,
    0xfe20=>:shift_tab,0xff55=>:page_up,0xff56=>:page_down,0xff50=>:home,0xff57=>:end,0x20=>:space)
function gtk_host_clipboard_done(clipboard::Ptr{Cvoid}, result::Ptr{Cvoid}, ::Ptr{Cvoid})::Cvoid
    text = ccall((:gdk_clipboard_read_text_finish,GTK_HOST_LIB),Ptr{UInt8},(Ptr{Cvoid},Ptr{Cvoid},Ptr{Ptr{Cvoid}}),clipboard,result,C_NULL)
    if text != C_NULL
        gtk_host_call(clipboard) do s
            (s.closed || s.panel.closed) && return
            value = unsafe_string(text)
            isvalid(value) && input_text!(s.panel,filter(c -> !iscntrl(c) && c ∉ ('\u2028','\u2029'),value))
        end
        ccall((:g_free,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),text)
    end
    nothing
end
function gtk_host_focus(w::Ptr{Cvoid}, ::Ptr{Cvoid}, ::Ptr{Cvoid})::Cvoid
    gtk_host_call(w) do s
        active = ccall((:gtk_window_is_active,GTK_HOST_LIB),Cint,(Ptr{Cvoid},),w) != 0
        if active
            s.im == C_NULL || ccall((:gtk_im_context_focus_in,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),s.im)
            restore_link_focus!(s.panel)
        else
            s.im == C_NULL || ccall((:gtk_im_context_focus_out,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),s.im)
            empty!(s.pressed)
            blur_window!(s.panel;preserve_link=true)
        end
    end
    nothing
end
function gtk_host_key(c::Ptr{Cvoid}, key::Cuint, ::Cuint, mods::Cuint, ::Ptr{Cvoid})::Cint
    handled = Ref(false)
    gtk_host_call(c) do s
        repeat = key in s.pressed
        push!(s.pressed,key)
        repeat && key in (0x20,0xff0d) && !haskey(s.panel.editors,focused(s.panel)) && return
        shift = !iszero(mods & 1)
        ctrl = !iszero(mods & 4)
        lower = ccall((:gdk_keyval_to_lower,GTK_HOST_LIB),Cuint,(Cuint,),key)
        if ctrl && lower in (UInt32('c'),UInt32('x'),UInt32('v'))
            clipboard = ccall((:gtk_widget_get_clipboard,GTK_HOST_LIB),Ptr{Cvoid},(Ptr{Cvoid},),s.area)
            if lower == UInt32('v')
                GTK_HOST_STATES[clipboard] = s
                ccall((:gdk_clipboard_read_text_async,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),clipboard,C_NULL,@cfunction(gtk_host_clipboard_done,Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid})),C_NULL)
            else
                selected = focused(s.panel)
                if haskey(s.panel.editors,selected)
                    value = selected_text(s.panel,selected)
                    if !isempty(value)
                        ccall((:gdk_clipboard_set_text,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Cstring),clipboard,value)
                        lower == UInt32('x') && key!(s.panel,:delete)
                    end
                end
            end
            handled[] = true
            return
        end
        command = ctrl ? get(Dict(UInt32('a')=>:select_all,UInt32('z')=>(shift ? :redo : :undo),UInt32('y')=>:redo),lower,nothing) : get(GTK_HOST_KEYS,key,nothing)
        if !isnothing(command)
            shift && command in (:tab,:left,:right,:home,:end) && (command = Symbol(:shift_,command))
            handled[] = task_local_storage(() -> key!(s.panel,command),LINK_NATIVE_EVENT,Ref(true))
        end
        if !handled[] && !ctrl && s.im != C_NULL
            event = ccall((:gtk_event_controller_get_current_event,GTK_HOST_LIB),Ptr{Cvoid},(Ptr{Cvoid},),c)
            event == C_NULL || (handled[] = ccall((:gtk_im_context_filter_keypress,GTK_HOST_LIB),Cint,(Ptr{Cvoid},Ptr{Cvoid}),s.im,event) != 0)
        end
    end
    return handled[] ? 1 : 0
end
function gtk_host_key_release(c::Ptr{Cvoid}, key::Cuint, ::Cuint, ::Cuint, ::Ptr{Cvoid})::Cvoid
    gtk_host_call(c) do s
        delete!(s.pressed,key)
        if s.im != C_NULL
            event = ccall((:gtk_event_controller_get_current_event,GTK_HOST_LIB),Ptr{Cvoid},(Ptr{Cvoid},),c)
            event == C_NULL || ccall((:gtk_im_context_filter_keypress,GTK_HOST_LIB),Cint,(Ptr{Cvoid},Ptr{Cvoid}),s.im,event)
        end
    end
    nothing
end
function gtk_host_commit(context::Ptr{Cvoid}, text::Cstring, ::Ptr{Cvoid})::Cvoid
    gtk_host_call(context) do s
        (s.closed || s.panel.closed) && return
        value = unsafe_string(text)
        isvalid(value) && input_text!(s.panel,filter(c -> !iscntrl(c) && c ∉ ('\u2028','\u2029'),value))
    end
    nothing
end

# GLib describes its current poll set and deadline. Julia watches those same
# descriptors without consuming them; GTK remains the sole dispatcher on the
# owner thread. This also lets Julia timers and other tasks run while idle.
struct GtkPollFD
    fd::Cint
    events::Cushort
    revents::Cushort
end
function gtk_host_wait(s, seconds)
    context = ccall((:g_main_context_default,GTK_HOST_LIB),Ptr{Cvoid},())
    priority = Ref{Cint}(0)
    ccall((:g_main_context_prepare,GTK_HOST_LIB),Cint,(Ptr{Cvoid},Ref{Cint}),context,priority) != 0 && return
    timeout = Ref{Cint}(-1)
    n = ccall((:g_main_context_query,GTK_HOST_LIB),Cint,(Ptr{Cvoid},Cint,Ref{Cint},Ptr{GtkPollFD},Cint),context,priority[],timeout,C_NULL,0)
    fds = Vector{GtkPollFD}(undef,n)
    n = ccall((:g_main_context_query,GTK_HOST_LIB),Cint,(Ptr{Cvoid},Cint,Ref{Cint},Ptr{GtkPollFD},Cint),context,priority[],timeout,fds,n)
    n > length(fds) && return
    deadline = timeout[] < 0 ? nothing : Float64(timeout[])/1000
    !isnothing(seconds) && (deadline = isnothing(deadline) ? seconds : min(deadline,seconds))
    !isnothing(deadline) && deadline <= 0 && return
    watchers = FileWatching.FDWatcher[]
    observers = Task[]
    timer = nothing
    try
        for pollfd in @view fds[1:n]
            pollfd.fd < 0 && continue
            readable = !iszero(pollfd.events & 0x001)
            writable = !iszero(pollfd.events & 0x004)
            (readable || writable) || continue
            watcher = FileWatching.FDWatcher(RawFD(pollfd.fd),readable,writable)
            push!(watchers,watcher)
            push!(observers,@async try
                wait(watcher)
                notify(s.wake)
            catch
                # Closing the watcher cancels the pending wait.
            end)
        end
        isnothing(deadline) || (timer = Timer(_ -> notify(s.wake),deadline))
        wait(s.wake)
    finally
        isnothing(timer) || close(timer)
        foreach(close,watchers)
        foreach(wait,observers)
    end
    nothing
end

function gtk_host_draw(::Ptr{Cvoid}, cr::Ptr{Cvoid}, w::Cint, h::Cint, data::Ptr{Cvoid})::Cvoid
    gtk_host_call(data) do s
        isempty(s.pixels) && return
        GC.@preserve s begin
            surface = ccall((:cairo_image_surface_create_for_data,"libcairo.so.2"),Ptr{Cvoid},
                (Ptr{UInt8},Cint,Cint,Cint,Cint),s.pixels,0,s.width,s.height,4*s.width)
            ccall((:cairo_scale,"libcairo.so.2"),Cvoid,(Ptr{Cvoid},Cdouble,Cdouble),cr,w/s.width,h/s.height)
            ccall((:cairo_set_source_surface,"libcairo.so.2"),Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Cdouble,Cdouble),cr,surface,0,0)
            ccall((:cairo_paint,"libcairo.so.2"),Cvoid,(Ptr{Cvoid},),cr)
            ccall((:cairo_surface_destroy,"libcairo.so.2"),Cvoid,(Ptr{Cvoid},),surface)
        end
    end
    nothing
end
function gtk_host_connect(widget, signal, cb)
    ccall((:g_signal_connect_data,GTK_HOST_LIB),Culong,(Ptr{Cvoid},Cstring,Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Cint),widget,signal,cb,C_NULL,C_NULL,0) != 0 || error("GTK signal connection failed: $signal")
end

"""Run a retained panel in an application-owned GTK toplevel on the calling thread.
`target` selects CPU, OpenGL, or Vulkan presentation. GTK and the panel remain
owned by this call until the window closes.
"""
run_gtk_window(panel::Panel;kwargs...) = with_standalone_panel(() -> run_gtk_panel_window(panel;kwargs...),panel)

function run_gtk_panel_window(panel::Panel; title="Vellum UI", platform=nothing, target=:cpu)
    (Sys.islinux() || Sys.isfreebsd()) || throw(ArgumentError("GTK host requires Linux or FreeBSD"))
    platform in (nothing,:wayland,:x11) || throw(ArgumentError("expected :wayland or :x11"))
    target in (:cpu,:opengl,:vulkan,:vulkan_queue) || throw(ArgumentError("unsupported GTK renderer"))
    require_open(panel)
    Vellum._configure_x11_locale!()
    isnothing(platform) || ccall((:gdk_set_allowed_backends,GTK_HOST_LIB),Cvoid,(Cstring,),String(platform))
    initialized = ccall((:gtk_init_check,GTK_HOST_LIB),Cint,()) != 0
    display = ccall((:gdk_display_get_default,GTK_HOST_LIB),Ptr{Cvoid},())
    initialized && display != C_NULL || error("GTK initialization failed: could not open the $(isnothing(platform) ? "configured" : String(platform)) display")
    window = ccall((:gtk_window_new,GTK_HOST_LIB),Ptr{Cvoid},())
    area = ccall((:gtk_drawing_area_new,GTK_HOST_LIB),Ptr{Cvoid},())
    s = GtkPanelHost(panel,window,area,C_NULL,(0.0,0.0),UInt8[],0,0,false,nothing,Base.Event(true),Set{Cuint}())
    objects = Ptr{Cvoid}[window,area]
    presenter = nothing
    previous_wake = nothing
    hook_installed = false
    hook = nothing
    try
        GTK_HOST_STATES[window] = s
        GTK_HOST_STATES[area] = s
        ccall((:gtk_window_set_title,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Cstring),window,title)
        ccall((:gtk_window_set_default_size,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Cint,Cint),window,ceil(Int,panel.size[1]),ceil(Int,panel.size[2]))
        ccall((:gtk_widget_set_focusable,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Cint),area,1)
        ccall((:gtk_window_set_child,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),window,area)
        gtk_host_connect(window,"notify::is-active",@cfunction(gtk_host_focus,Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid})))
        gtk_host_connect(window,"close-request",@cfunction(gtk_host_close,Cint,(Ptr{Cvoid},Ptr{Cvoid})))
        motion = ccall((:gtk_event_controller_motion_new,GTK_HOST_LIB),Ptr{Cvoid},())
        click = ccall((:gtk_gesture_click_new,GTK_HOST_LIB),Ptr{Cvoid},())
        scroll = ccall((:gtk_event_controller_scroll_new,GTK_HOST_LIB),Ptr{Cvoid},(Cint,),3)
        keys = ccall((:gtk_event_controller_key_new,GTK_HOST_LIB),Ptr{Cvoid},())
        im = ccall((:gtk_im_multicontext_new,GTK_HOST_LIB),Ptr{Cvoid},())
        GTK_HOST_STATES[im] = s; push!(objects,im)
        s.im = im
        ccall((:gtk_im_context_set_client_widget,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),im,area)
        gtk_host_connect(im,"commit",@cfunction(gtk_host_commit,Cvoid,(Ptr{Cvoid},Cstring,Ptr{Cvoid})))
        for c in (motion,click,scroll,keys)
            GTK_HOST_STATES[c] = s; push!(objects,c)
            ccall((:gtk_widget_add_controller,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),area,c)
        end
        gtk_host_connect(motion,"motion",@cfunction(gtk_host_motion,Cvoid,(Ptr{Cvoid},Cdouble,Cdouble,Ptr{Cvoid})))
        gtk_host_connect(click,"pressed",@cfunction(gtk_host_press,Cvoid,(Ptr{Cvoid},Cint,Cdouble,Cdouble,Ptr{Cvoid})))
        gtk_host_connect(click,"released",@cfunction(gtk_host_release,Cvoid,(Ptr{Cvoid},Cint,Cdouble,Cdouble,Ptr{Cvoid})))
        gtk_host_connect(scroll,"scroll",@cfunction(gtk_host_scroll,Cint,(Ptr{Cvoid},Cdouble,Cdouble,Ptr{Cvoid})))
        gtk_host_connect(keys,"key-released",@cfunction(gtk_host_key_release,Cvoid,(Ptr{Cvoid},Cuint,Cuint,Cuint,Ptr{Cvoid})))
        gtk_host_connect(keys,"key-pressed",@cfunction(gtk_host_key,Cint,(Ptr{Cvoid},Cuint,Cuint,Cuint,Ptr{Cvoid})))
        ccall((:gtk_drawing_area_set_draw_func,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),area,@cfunction(gtk_host_draw,Cvoid,(Ptr{Cvoid},Ptr{Cvoid},Cint,Cint,Ptr{Cvoid})),area,C_NULL)
        ccall((:gtk_window_present,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),window)
        ccall((:gtk_widget_grab_focus,GTK_HOST_LIB),Cint,(Ptr{Cvoid},),area)
        if target === :vulkan
            surface = ccall((:gtk_native_get_surface,GTK_HOST_LIB),Ptr{Cvoid},(Ptr{Cvoid},),window)
            presenter = Vellum.GdkPresenter(surface;target=target === :opengl ? :opengl : :vulkan)
        end
        view = panel.view
        lock(panel.canvas.lock) do
            previous_wake = view.wake
            hook = () -> begin
                notify(s.wake)
                isnothing(previous_wake) || previous_wake()
            end
            view.wake = hook
            view.wake_pending = false
            hook_installed = true
        end
        origin = max(0.0,view.last_clock); started = time_ns()
        lastsize = (0,0)
        while !s.closed && !panel.closed
            while ccall((:g_main_context_iteration,GTK_HOST_LIB),Cint,(Ptr{Cvoid},Cint),C_NULL,0) != 0; end
            !isnothing(s.failure) && throw(s.failure)
            w = Int(ccall((:gtk_widget_get_width,GTK_HOST_LIB),Cint,(Ptr{Cvoid},),area))
            h = Int(ccall((:gtk_widget_get_height,GTK_HOST_LIB),Cint,(Ptr{Cvoid},),area))
            if w > 0 && h > 0
                if (w,h) != lastsize
                    resize!(panel,(w,h)); VellumCanvasViews.invalidate!(view); lastsize = (w,h)
                end
                now = origin + (time_ns()-started)*1e-9
                work = VellumCanvasViews.request_work!(view,now)
                isnothing(work) || VellumCanvasViews.complete!(view,work)
                ready = VellumCanvasViews.take_ready!(view)
                if !isnothing(ready)
                    if isnothing(presenter)
                        scale = max(1,Int(ccall((:gtk_widget_get_scale_factor,GTK_HOST_LIB),Cint,(Ptr{Cvoid},),area)))
                        img = Vellum.rasterize(ready.frame;target=target,size=(w*scale,h*scale))
                        s.width = img.width; s.height = img.height
                        s.pixels = similar(img.data)
                        for i in 1:4:length(img.data)
                            s.pixels[i] = img.data[i+2]; s.pixels[i+1] = img.data[i+1]
                            s.pixels[i+2] = img.data[i]; s.pixels[i+3] = img.data[i+3]
                        end
                        ccall((:gtk_widget_queue_draw,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),area)
                    else
                        Vellum.present!(presenter,ready.frame)
                    end
                end
            end
            now = origin + (time_ns()-started)*1e-9
            due = VellumCanvasViews.next_work_time(view,now)
            gtk_host_wait(s,isnothing(due) ? nothing : max(0.0,due-now))
        end
        !isnothing(s.failure) && throw(s.failure)
    finally
        if hook_installed
            lock(panel.canvas.lock) do
                if panel.view.wake === hook
                    panel.view.wake = previous_wake
                    panel.view.wake_pending = false
                end
            end
        end
        isnothing(presenter) || close(presenter)
        ccall((:gtk_window_destroy,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),window)
        s.im == C_NULL || ccall((:g_object_unref,GTK_HOST_LIB),Cvoid,(Ptr{Cvoid},),s.im)
        for (key,value) in collect(GTK_HOST_STATES)
            value === s && delete!(GTK_HOST_STATES,key)
        end
        panel.closed || blur_window!(panel)
    end
    nothing
end

"""
    gtk_modal_dialog(build; title="Dialog", dismissible=true)

Open a modal from a panel input callback running under `run_gtk_window`.
The calling panel's focused control is restored when the dialog closes. Use
`gtk_modal_dialog(build, dialog.window; ...)` for a nested GTK dialog.
"""
function gtk_modal_dialog(build; kwargs...)
    parent = get(task_local_storage(),:vellum_gtk_parent,C_NULL)
    host = get(GTK_HOST_STATES,parent,nothing)
    isnothing(host) && throw(ArgumentError("call gtk_modal_dialog from a run_gtk_window panel input callback"))
    key = focused(host.panel)
    try
        gtk_modal_dialog(build,parent;kwargs...)
    finally
        if !host.closed && !host.panel.closed && !isnothing(key) && haskey(host.panel.rows,key) && onpage(host.panel,host.panel.rows[key])
            focus!(host.panel,key)
        end
    end
end
