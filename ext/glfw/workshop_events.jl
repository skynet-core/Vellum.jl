"""Keys interpreted by the interactive drawing's portable action table."""
const WORKSHOP_KEYS = (32,256,257,258,262,263,340,344)

"""Logical input state at one native event boundary."""
const WorkshopSample = NamedTuple{(:position,:mouse,:keys,:focused,:size),
    Tuple{Tuple{Float64,Float64},Bool,Set{Int},Bool,Tuple{Int,Int}}}

"""Seed the event stream with input already held when the workshop opens."""
function workshop_sample(window)
    return WorkshopSample((cursor_position(window),mouse_button_state(window,0) != 0,
        Set(k for k in WORKSHOP_KEYS if key_state(window,k) != 0),H.window_focused(window),window_size(window)))
end

"""Pending input, expose damage and previous callbacks for one attached window."""
mutable struct WorkshopEvents
    window::Window
    last::WorkshopSample
    samples::Vector{WorkshopSample}
    native::Union{Nothing,Vector{Pair{Symbol,Tuple}}}
    refresh::Bool
    dispatching::Bool
    failure::Any
    previous::Dict{Symbol,Ptr{Cvoid}}
end

"""Map window handles to event streams without taking over GLFW's user pointer."""
const WORKSHOP_WINDOWS = Dict{Ptr{Cvoid},WorkshopEvents}()
"""Protect registration and lookup across windows in this GLFW provider."""
const WORKSHOP_WINDOWS_LOCK = ReentrantLock()

"""Queue changed input states in delivery order, sharing unchanged immutable snapshots."""
function workshop_change!(events,fields)
    sample = merge(events.last,fields)
    if sample != events.last
        events.last = sample
        push!(events.samples,sample)
    end
    return nothing
end

"""Record logical coordinates at the pointer event boundary."""
workshop_event!(e,::Val{:glfwSetCursorPosCallback},x,y) = workshop_change!(e,(position=(x,y),))
"""Retain both button edges when GLFW delivers them in the same dispatch."""
function workshop_event!(e,::Val{:glfwSetMouseButtonCallback},button,action,mods)
    button == 0 && workshop_change!(e,(mouse=action != 0,))
    return nothing
end
"""Track keys and modifiers without mutating previously queued input samples."""
function workshop_event!(e,::Val{:glfwSetKeyCallback},key,scancode,action,mods)
    if key in WORKSHOP_KEYS && action in (0,1)
        keys = copy(e.last.keys)
        action == 0 ? delete!(keys,key) : push!(keys,key)
        workshop_change!(e,(;keys))
    end
    return nothing
end
"""Record focus loss before processing any synthetic GLFW key releases."""
workshop_event!(e,::Val{:glfwSetWindowFocusCallback},focused) = workshop_change!(e,(focused=focused != 0,))
"""Retain logical dimensions for hit testing queued pointer positions across resizes."""
workshop_event!(e,::Val{:glfwSetWindowSizeCallback},w,h) = workshop_change!(e,(size=(Int(w),Int(h)),))
"""Mark the current presentation dirty when the native surface is exposed."""
workshop_event!(e,::Val{:glfwSetWindowRefreshCallback}) = (e.refresh = true)
"""Reevaluate held input when a framebuffer is suspended or restored at the same logical size."""
function workshop_event!(e,::Val{:glfwSetFramebufferSizeCallback},w,h)
    isempty(e.samples) && push!(e.samples,e.last)
    return nothing
end
"""Wake the owner to query GLFW's final close flag."""
workshop_event!(e,::Val{:glfwSetWindowCloseCallback}) = nothing

"""Capture an event without propagating Julia errors across C frames and return the previous handler."""
function workshop_callback(handle,kind::Val{K},args...) where {K}
    events = lock(WORKSHOP_WINDOWS_LOCK) do
        get(WORKSHOP_WINDOWS,handle,nothing)
    end
    isnothing(events) && return Ptr{Cvoid}(C_NULL)
    try
        if isnothing(events.native)
            workshop_event!(events,kind,args...)
        elseif K === :glfwSetWindowRefreshCallback
            events.refresh = true
        elseif K === :glfwSetCursorPosCallback && !isempty(events.native) &&
               events.native[end].first === :glfwSetCursorPosCallback
            events.native[end] = K => args
        else
            push!(events.native,K => args)
        end
    catch err
        events.failure = err
    end
    events.dispatching || H.wake!(events.window)
    return get(events.previous,K,Ptr{Cvoid}(C_NULL))
end

"""Native callback setters and C parameter types following the GLFW window pointer."""
const WORKSHOP_CALLBACKS = (
    :glfwSetCursorPosCallback => (Cdouble,Cdouble),
    :glfwSetMouseButtonCallback => (Cint,Cint,Cint),
    :glfwSetKeyCallback => (Cint,Cint,Cint,Cint),
    :glfwSetCharCallback => (Cuint,),
    :glfwSetScrollCallback => (Cdouble,Cdouble),
    :glfwSetWindowFocusCallback => (Cint,),
    :glfwSetWindowSizeCallback => (Cint,Cint),
    :glfwSetFramebufferSizeCallback => (Cint,Cint),
    :glfwSetWindowRefreshCallback => (),
    :glfwSetWindowCloseCallback => (),
)

# Static C entry points also work on Julia targets without runtime closure trampolines.
for (setter,types) in WORKSHOP_CALLBACKS
    handler = Symbol(:workshop_callback_,setter)
    args = [Symbol(:arg,i) for i in eachindex(types)]
    tag = QuoteNode(setter)
    @eval begin
        """Forward one native GLFW callback to the active workshop and its prior handler."""
        function $handler(handle,$(args...))
            previous = workshop_callback(handle,Val($tag),$(args...))
            if previous != C_NULL
                ccall(previous,Cvoid,(Ptr{Cvoid},$(types...)),handle,$(args...))
            end
            return nothing
        end
        """Get the stable C entry point for this callback setter."""
        workshop_pointer(::Val{$tag}) = @cfunction($handler,Cvoid,(Ptr{Cvoid},$(types...)))
    end
end

"""Attach scoped callbacks and chain and restore the handlers of the window's owner."""
function with_workshop_callbacks(f,window; native=false)
    handle = H.require_open(window)
    first = workshop_sample(window)
    raw = native ? Pair{Symbol,Tuple}[] : nothing
    events = WorkshopEvents(window,first,[first],raw,false,false,nothing,Dict{Symbol,Ptr{Cvoid}}())
    setters = [(name,symbol(window.library,name),workshop_pointer(Val(name))) for (name,_) in WORKSHOP_CALLBACKS
               if native || name ∉ (:glfwSetCharCallback,:glfwSetScrollCallback)]
    lock(WORKSHOP_WINDOWS_LOCK) do
        haskey(WORKSHOP_WINDOWS,handle) && throw(ArgumentError("this window already has an interactive event loop"))
        WORKSHOP_WINDOWS[handle] = events
    end
    try
        for (name,setter,ours) in setters
            old = ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),handle,ours)
            events.previous[name] = old
        end
        return f(events)
    finally
        if !window.closed
            for (name,setter,ours) in Iterators.reverse(setters)
                haskey(events.previous,name) || continue
                current = ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),handle,events.previous[name])
                # Leave a newer handler installed by an embedder intact.
                current == ours || ccall(setter,Ptr{Cvoid},(Ptr{Cvoid},Ptr{Cvoid}),handle,current)
            end
        end
        lock(WORKSHOP_WINDOWS_LOCK) do
            delete!(WORKSHOP_WINDOWS,handle)
        end
    end
end

"""Watch the native display socket and check for input already buffered by a synchronous graphics call."""
function workshop_display(window,platform)
    if platform === :x11
        display = ccall(symbol(window.library,:glfwGetX11Display),Ptr{Cvoid},())
        display == C_NULL && error("GLFW returned no X11 display")
        fd = ccall((:XConnectionNumber,"libX11.so.6"),Cint,(Ptr{Cvoid},),display)
        # QueuedAlready inspects Xlib's queue without flushing or reading the socket.
        buffered = () -> ccall((:XEventsQueued,"libX11.so.6"),Cint,(Ptr{Cvoid},Cint),display,0) > 0
        flush_display = () -> (ccall((:XFlush,"libX11.so.6"),Cvoid,(Ptr{Cvoid},),display); nothing)
    else
        display = ccall(symbol(window.library,:glfwGetWaylandDisplay),Ptr{Cvoid},())
        display == C_NULL && error("GLFW returned no Wayland display")
        fd = ccall((:wl_display_get_fd,"libwayland-client.so.0"),Cint,(Ptr{Cvoid},),display)
        buffered = function ()
            # Prepare fails with EAGAIN when GLFW's default queue already has events.
            prepared = ccall((:wl_display_prepare_read,"libwayland-client.so.0"),Cint,(Ptr{Cvoid},),display)
            if prepared == 0
                ccall((:wl_display_cancel_read,"libwayland-client.so.0"),Cvoid,(Ptr{Cvoid},),display)
                return false
            end
            Base.Libc.errno() == Base.Libc.EAGAIN || error("could not prepare the Wayland display for reading")
            return true
        end
        flush_display = () -> (ccall((:wl_display_flush,"libwayland-client.so.0"),Cint,(Ptr{Cvoid},),display); nothing)
    end
    fd >= 0 || error("GLFW returned an invalid display descriptor for $platform")
    return Base.RawFD(fd),buffered,flush_display
end

"""Dispatch pending native events and detach the batch before application callbacks can enqueue more."""
function collect_workshop_input(events)
    events.dispatching = true
    try
        poll_events(events.window)
    finally
        events.dispatching = false
    end
    isnothing(events.failure) || throw(events.failure)
    refresh = events.refresh
    events.refresh = false
    if !isnothing(events.native)
        batch = events.native
        isempty(batch) || (events.native = Pair{Symbol,Tuple}[])
        return batch,refresh
    end
    batch = events.samples
    if !isempty(batch)
        events.samples = WorkshopSample[]
    end
    return batch,refresh
end

"""Sleep cooperatively until a latched input, application wake or the current drawing deadline."""
function wait_workshop_signal(window,seconds)
    isnothing(seconds) && return wait(window.wakeup)
    seconds > 0 || return nothing
    timer = Timer(seconds) do _
        H.wake!(window)
    end
    try
        wait(window.wakeup)
    finally
        close(timer)
    end
    return nothing
end

"""Connect the display descriptor to Julia's scheduler while GLFW retains sole ownership of dispatch."""
function with_workshop_events(f,window;native=false)
    return with_workshop_callbacks(window;native) do events
        platform = H.backend(window)
        if !(platform in (:x11,:wayland))
            # Older GLFW, Win32 and Cocoa do not expose a display descriptor suitable
            # for this bridge. Preserve their cooperative timer service until they
            # have native message-loop adapters.
            function compatibility_wait(seconds,suspended)
                yield()
                delay = suspended ? 0.05 : 0.012
                isnothing(seconds) || (delay = min(delay,seconds))
                delay > 0 && wait_events(window,delay)
            end
            return f(() -> collect_workshop_input(events),compatibility_wait)
        end
        fd,buffered,flush_display = workshop_display(window,platform)
        watcher = FileWatching.FDWatcher(fd,true,false)
        drained = Base.Event(true)
        awaiting_dispatch = false
        observer = @async try
            while isopen(watcher)
                wait(watcher)
                isopen(watcher) || break
                awaiting_dispatch = true
                H.wake!(window)
                wait(drained)
            end
        catch err
            if isopen(watcher)
                events.failure = err
                H.wake!(window)
            end
        end
        function collect_ready()
            batch = collect_workshop_input(events)
            if awaiting_dispatch
                awaiting_dispatch = false
                notify(drained)
            end
            return batch
        end
        function await_work(seconds,suspended)
            flush_display()
            buffered() || wait_workshop_signal(window,seconds)
            return nothing
        end
        try
            return f(collect_ready,await_work)
        finally
            close(watcher)
            notify(drained)
            wait(observer)
        end
    end
end


"""Dispatch ordered input on the window owner and wait for the application's next deadline or signal.
The step receives the events, refresh flag, physical and logical sizes, and suspension state. Return
a delay in seconds, `nothing` to sleep indefinitely, or `:close` to leave the loop."""
function drive_window_events(step,window;on_poll=nothing,event_source=with_workshop_events)
    return event_source(window) do collect_events,await_work
        while !should_close(window)
            isnothing(on_poll) || on_poll()
            events,refresh = collect_events()
            should_close(window) && break
            pixels = framebuffer_size(window)
            logical = window_size(window)
            suspended = minimum(pixels) <= 0 || minimum(logical) <= 0
            delay = step(events,refresh,pixels,logical,suspended)
            (delay === :close || should_close(window)) && break
            await_work(delay,suspended)
        end
        return nothing
    end
end

"""Run a retained UI with the GLFW callbacks in native order, including committed Unicode characters."""
function drive_native_events(provider::H.Provider,step,window;on_poll=nothing)
    return drive_window_events(step,window;on_poll,event_source=(f,w)->with_workshop_events(f,w;native=true))
end
