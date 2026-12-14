export run_window

"""Forward wakeups to the native window and the mounted panel's existing host hook."""
mutable struct PanelWindowWake{F}
    @atomic window::Union{Nothing,Vellum.GLHost.Window}
    @atomic muted::Bool
    const previous::F
end
PanelWindowWake(window,previous) = PanelWindowWake(window,false,previous)

"""Deliver one coalesced wake to the attached window and the original host."""
function (wake::PanelWindowWake)()
    if !(@atomic wake.muted)
        window = @atomic wake.window
        isnothing(window) || Vellum.GLHost.wake!(window)
    end
    isnothing(wake.previous) || wake.previous()
    return nothing
end

"""Install a wake signal for the life of a window and restore the panel's host on exit."""
function with_window_wake(f,panel)
    view = panel.view
    hook = lock(panel.canvas.lock) do
        require_open(panel)
        view.closed && throw(ArgumentError("the panel's view is closed"))
        view.wake isa PanelWindowWake && throw(ArgumentError("the panel already has a window"))
        hook = PanelWindowWake(nothing,view.wake)
        view.wake = hook
        view.wake_pending = false
        hook
    end
    try
        return f(hook)
    finally
        @atomic hook.window = nothing
        lock(panel.canvas.lock) do
            if view.wake === hook
                view.wake = hook.previous
                view.wake_pending = false
            end
        end
    end
end

"""GLFW key codes for the retained panel's traversal and editing commands."""
const PANEL_KEYS = Dict(32=>:space,256=>:escape,257=>:enter,258=>:tab,259=>:backspace,261=>:delete,
                        262=>:right,263=>:left,264=>:down,265=>:up,266=>:page_up,267=>:page_down,268=>:home,269=>:end,335=>:enter)

const WINDOW_COPIED_TEXT = :vellum_window_copied_text

"""Copy, cut or paste UTF-8 using the owning GLFW window's system clipboard."""
function clipboard_edit!(panel,window,command,copied)
    key = focused(panel)
    haskey(panel.editors,key) || return false
    H = Vellum.GLHost
    if command === :paste
        ptr = ccall(H.symbol(window.library,:glfwGetClipboardString),Ptr{UInt8},(Ptr{Cvoid},),window.handle)
        # A Wayland selection offer is asynchronous. A paste in this same
        # native batch can precede its acknowledgement from the compositor.
        if ptr == C_NULL
            value = copied[]
        else
            value = unsafe_string(ptr)
            copied[] = nothing
        end
        isnothing(value) && return false
        isvalid(value) || return false
        return input_text!(panel,filter(c -> !iscntrl(c) && c ∉ ('\u2028','\u2029'),value))
    end
    text = selected_text(panel,key)
    isempty(text) && return false
    query = H.symbol(window.library,:glfwGetError)
    ccall(query,Cint,(Ptr{Cstring},),C_NULL)
    ccall(H.symbol(window.library,:glfwSetClipboardString),Cvoid,(Ptr{Cvoid},Cstring),window.handle,text)
    iszero(ccall(query,Cint,(Ptr{Cstring},),C_NULL)) || return false
    copied[] = text
    # Flush the native selection request even when copying causes no redraw.
    H.wake!(window)
    return command === :cut && key!(panel,:delete)
end

"""Map physical GLFW shortcuts on the owner thread. Text entry uses committed character callbacks."""
function native_key!(panel,window,key,mods,copied)
    shift = !iszero(mods & 1)
    primary = Sys.isapple() ? 8 : 2
    # Leave AltGr and other modified chords to the platform text service.
    if (mods & 14) == primary
        key == 65 && return key!(panel,:select_all)
        key == 90 && return key!(panel,shift ? :redo : :undo)
        key == 89 && return key!(panel,:redo)
        key in (67,88,86) && return clipboard_edit!(panel,window,key == 67 ? :copy : key == 88 ? :cut : :paste,copied)
        return false
    end
    iszero(mods & 14) || return false
    command = get(PANEL_KEYS,key,nothing)
    isnothing(command) && return false
    if shift && command in (:tab,:left,:right,:home,:end)
        command = Symbol(:shift_,command)
    end
    return key!(panel,command)
end

"""Cancel a captured pointer and clear editing focus after native focus loss."""
function blur_window!(panel;preserve_link=false)
    key = preserve_link && (panel.link_awaiting || panel.link_return === focused(panel)) ? panel.link_return : nothing
    pointer!(panel,:cancel,0,0)
    focus!(panel,nothing)
    panel.link_return = key
    panel.link_awaiting = !isnothing(key)
    return nothing
end

"""Clear an unfinished link return when the user starts another gesture."""
function clear_link_return!(panel::Panel)
    panel.link_return = nothing
    panel.link_awaiting = false
    return nothing
end
clear_link_return!(::Any) = nothing

"""Restore a link's focus when the native window regains focus."""
function restore_link_focus!(panel::Panel)
    key = panel.link_awaiting ? panel.link_return : nothing
    clear_link_return!(panel)
    if !isnothing(key) && !panel.closed && onpage(panel,panel.rows[key])
        focus!(panel,key)
    end
    return nothing
end

"""Deliver one batch of GLFW callbacks in native order using logical window coordinates."""
native_pointer!(panel,phase,x,y,mods) = pointer!(panel,phase,x,y)
native_cursor(::Any,x,y) = :arrow
input_panels(::Any,panel) = panel isa Panel ? Panel[panel] : Panel[]

function native_inputs!(panel,window,events,position)
    tls = task_local_storage()
    existing_copied = get(tls,WINDOW_COPIED_TEXT,nothing)
    copied = existing_copied isa Base.RefValue{Union{Nothing,String}} ? existing_copied : Ref{Union{String,Nothing}}(nothing)
    n = length(events)
    for (i,(kind,args)) in enumerate(events)
        if kind === :glfwSetCursorPosCallback
            i < n && events isa AbstractVector && events[i+1].first === :glfwSetCursorPosCallback && continue
            position[] = args
            pointer!(panel,:move,args...)
        elseif kind === :glfwSetMouseButtonCallback
            button,action,mods = args
            if button == 0
                iszero(action) || clear_link_return!(panel)
                had = haskey(tls,LINK_NATIVE_EVENT)
                prev = had ? tls[LINK_NATIVE_EVENT] : nothing
                tls[LINK_NATIVE_EVENT] = Ref(true)
                try
                    native_pointer!(panel,iszero(action) ? :up : :down,position[]...,mods)
                finally
                    had ? (tls[LINK_NATIVE_EVENT] = prev) : delete!(tls,LINK_NATIVE_EVENT)
                end
            end
        elseif kind === :glfwSetScrollCallback
            _,vertical = args
            scroll_wheel!(panel,position[]...,vertical)
        elseif kind === :glfwSetKeyCallback
            key,_,action,mods = args
            # Treat a held activation key as one press. Navigation and edits may repeat.
            if action == 1 || (action == 2 && key ∉ (32,257,335))
                action == 1 && clear_link_return!(panel)
                had = haskey(tls,LINK_NATIVE_EVENT)
                prev = had ? tls[LINK_NATIVE_EVENT] : nothing
                tls[LINK_NATIVE_EVENT] = Ref(true)
                try
                    native_key!(panel,window,key,mods,copied)
                finally
                    had ? (tls[LINK_NATIVE_EVENT] = prev) : delete!(tls,LINK_NATIVE_EVENT)
                end
            end
        elseif kind === :glfwSetCharCallback
            character = Char(only(args))
            if isvalid(character) && !iscntrl(character) && character ∉ ('\u2028','\u2029')
                input_text!(panel,string(character))
            end
        elseif kind === :glfwSetWindowFocusCallback
            if iszero(only(args))
                copied[] = nothing
                blur_window!(panel;preserve_link=true)
            else
                restore_link_focus!(panel)
            end
        elseif kind === :glfwSetWindowSizeCallback && minimum(args) > 0
            resize!(panel,args)
        end
    end
    return nothing
end

"""Record the active physical-to-logical pixel ratio when running on a desktop host window."""
set_pixel_scale!(input,window,logical) = nothing

function apply_native_batch!(input,window,events,position,logical)
    with_native_input_batch(input) do
        set_pixel_scale!(input,window,logical)
        native_inputs!(input,window,events,position)
        resize!(input,logical)
    end
end

sync_present!(panel) = nothing
native_presentation(input,frame,target) = frame

"""Apply ordered host events and publish pending changes before requesting a frame."""
function with_native_input_batch(f,input)
    f()
    sync_present!(input)
end

"""Run the retained view on the shared GLFW event transport and present one valid ticket at a time."""
function present_panel(panel,host,window,present,before_swap,input=panel;target=nothing,hud=DebugHUD(),wake_hook=nothing)
    H = Vellum.GLHost
    view = panel.view
    cursors = H.CursorSet()
    panels = input_panels(input,panel)
    prior_clipboards = [p.clipboard for p in panels]
    copied = Ref{Union{String,Nothing}}(nothing)
    position = Ref(H.cursor_position(window))
    for p in panels
        if isnothing(p.clipboard)
            p.clipboard = text -> begin
                ccall(H.symbol(window.library,:glfwSetClipboardString),Cvoid,(Ptr{Cvoid},Cstring),window.handle,text)
                copied[] = text
                H.wake!(window)
            end
        end
    end
    pixels_shown = (0,0)
    initially_suspended = view.suspended
    suspended = initially_suspended
    queue_target = target === :vulkan_queue || target isa Vellum.VulkanBackend.QueueBackend
    unsettled = false
    precompile(apply_native_batch!,(typeof(input),typeof(window),Vector{Pair{Symbol,Tuple}},typeof(position),Tuple{Int,Int}))
    precompile(native_inputs!,(typeof(input),typeof(window),Vector{Pair{Symbol,Tuple}},typeof(position)))
    precompile(native_pointer!,(typeof(input),Symbol,Float64,Float64,Int))
    precompile(native_cursor,(typeof(input),Float64,Float64))
    precompile(H.set_cursor!,(typeof(window),H.CursorSet,Symbol))
    precompile(resize!,(typeof(input),Tuple{Int,Int}))
    attached = time_ns()
    origin = max(0.0,view.last_clock)
    clock() = origin + (time_ns()-attached)*1.0e-9
    function step(events,refresh,pixels,logical,hidden)
        panel.closed && return :close
        if hidden
            if !suspended
                VellumCanvasViews.suspend!(view)
                copied[] = nothing
                blur_window!(input)
                suspended = true
            end
            return nothing
        end
        if suspended
            position[] = H.cursor_position(window)
            VellumCanvasViews.resume!(view)
            suspended = false
        end
        started = clock()
        toggled_hud = false
        for (kind,args) in events
            if kind === :glfwSetKeyCallback && args[1] == 301 && args[3] == 1 && iszero(args[4] & 15)
                hud.enabled = !hud.enabled
                hud.text = ""
                hud.image = nothing
                hud.group = nothing
                toggled_hud = true
            elseif kind === :glfwSetWindowFocusCallback && iszero(only(args))
                copied[] = nothing
            end
        end
        work = nothing
        isnothing(wake_hook) || (@atomic wake_hook.muted = true)
        try
            apply_native_batch!(input,window,events,position,logical)
            H.set_cursor!(window,cursors,native_cursor(input,position[]...))
            if pixels != pixels_shown || refresh || toggled_hud
                VellumCanvasViews.invalidate!(view)
                pixels_shown = pixels
            end
            work = VellumCanvasViews.request_work!(view,clock())
            isnothing(work) || VellumCanvasViews.complete!(view,work)
        finally
            isnothing(wake_hook) || (@atomic wake_hook.muted = false)
        end
        ready = VellumCanvasViews.take_ready!(view)
        if !isnothing(ready)
            inspect = isnothing(before_swap) ? nothing : img -> before_swap(window,input,img)
            present_started = clock()
            pres = native_presentation(input,ready.frame,target)
            if queue_target && hud.enabled
                pres = hud_frame_overlay(pres,hud)
            end
            present(pres;before_swap=inspect)
            finished = clock()
            present_ms = (finished-present_started)*1e3
            unsettled = queue_target && isnothing(inspect) && H.queue_pending(window)
            hud.enabled && record_hud!(hud,finished,(finished-started)*1e3,present_ms)
        elseif unsettled || isempty(events)
            # A pipelined presenter may hold an undisplayed frame; show it when
            # no new work arrives so idle windows never lag the model.
            present(nothing;settle=true)
            unsettled = false
        end
        panel.closed && return :close
        now = clock()
        due = VellumCanvasViews.next_work_time(view,now)
        queue_pending = unsettled && queue_target
        isnothing(due) && return queue_pending ? 0.012 : nothing
        delay = max(0.0,due-now)
        return queue_pending ? min(delay,0.012) : delay
    end
    tls = task_local_storage()
    had_copied = haskey(tls,WINDOW_COPIED_TEXT)
    prev_copied = had_copied ? tls[WINDOW_COPIED_TEXT] : nothing
    tls[WINDOW_COPIED_TEXT] = copied
    try
        H.host_call(host,:drive_native_events,step,window)
    finally
        had_copied ? (tls[WINDOW_COPIED_TEXT] = prev_copied) : delete!(tls,WINDOW_COPIED_TEXT)
        for (p,prior) in zip(panels,prior_clipboards)
            p.clipboard = prior
        end
        window.closed || H.close!(cursors,window)
        # The caller retains the mounted model after the native window closes.
        if !panel.closed
            if initially_suspended && !suspended
                VellumCanvasViews.suspend!(view)
            elseif !initially_suspended && suspended
                VellumCanvasViews.resume!(view)
            end
            blur_window!(input)
        end
        input === panel || clear_link_return!(panel)
        clear_link_return!(input)
    end
    return nothing
end

"""
    run_window(panel; title="Vellum UI", platform=nothing, target=:cpu, provider=nothing, before_swap=nothing)

Open a native GLFW window on the calling UI thread. Render the mounted panel with
the selected Vellum backend. Choose `:x11` or `:wayland` explicitly on supported
systems, or use the host default. A packaged host requires GLFW_jll in the
application environment. `provider=Vellum.GLHost.glfw_host(library=path)`
selects a caller-supplied GLFW library. Calling this function owns the window
until closed and leaves the panel available to its caller. The GLFW presenter
owns library initialization globally and supports one window owner at a time.

Each native character callback delivers committed Unicode to the focused field.
`before_swap(window, panel, image)` optionally inspects the rendered pixels.
Call `Vellum.GLHost.request_close!(window)` on its owning thread to exit.
"""
run_window(panel::Panel;kwargs...) = with_standalone_panel(() -> run_panel_window(panel,panel;kwargs...),panel)

"""Present a mounted panel and route native input to its owning document."""
function run_panel_window(panel,input;title="Vellum UI",platform=nothing,target=:cpu,provider=nothing,before_swap=nothing,hud=nothing)
    require_open(panel)
    host = isnothing(provider) ? Vellum.GLHost.glfw_host() : provider
    width,height = ceil.(Int,panel.size)
    tag = target === :vulkan_queue || target isa Vellum.VulkanBackend.QueueBackend ? "vulkan" :
          target === :opengl ? "opengl" : "cpu"
    hud_enabled = hud === nothing ? get(ENV,"VELLUM_DEBUG_HUD","0") == "1" : Bool(hud)
    debug_hud = DebugHUD(hud_enabled; tag)
    overlay = target === :vulkan_queue || target isa Vellum.VulkanBackend.QueueBackend ? nothing :
        img -> (debug_hud.enabled || return nothing; update_hud!(debug_hud); isnothing(debug_hud.image) || composite_hud!(img,debug_hud.image))
    with_window_wake(panel) do hook
        Vellum.GLHost.with_frame_window(host,width,height,title;platform,target,overlay) do window,present
            @atomic hook.window = window
            present_panel(panel,host,window,present,before_swap,input;target,hud=debug_hud,wake_hook=hook)
        end
    end
    return nothing
end
