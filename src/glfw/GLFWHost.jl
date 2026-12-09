"""
    GLHost

Open and present through an explicitly owned GLFW window. Resolve GLFW when
the application selects a provider or opens its first window.
"""
module GLHost

using Libdl
import ..Vellum

export Window, open_window, close!, with_window, proc_address, framebuffer_size,
       window_size, cursor_position, key_state, mouse_button_state, poll_events,
       swap_buffers, should_close, request_close!, wake!, backend, glfw_version, glfw_host

"""Owned, lazily-created standard cursors for a live GLFW window."""
mutable struct CursorSet
    cursors::Dict{Symbol,Ptr{Cvoid}}
    active::Symbol
end
CursorSet() = CursorSet(Dict{Symbol,Ptr{Cvoid}}(),:arrow)

"""Change the visible cursor, reusing native resources until the set is closed."""
function set_cursor!(w, cursors::CursorSet, shape::Symbol)
    shape in (:arrow,:ew,:ns,:nwse,:nesw) || throw(ArgumentError("unknown cursor shape"))
    shape===cursors.active && return nothing
    handle=require_open(w)
    cursor = if shape===:arrow
        C_NULL
    else
        get!(cursors.cursors,shape) do
            code=shape===:ew ? 0x00036005 : shape===:ns ? 0x00036006 : shape===:nwse ? 0x00036007 : 0x00036008
            candidate=ccall(symbol(w.library,:glfwCreateStandardCursor),Ptr{Cvoid},(Cint,),code)
            # GLFW 3.3 and some Wayland themes lack diagonal cursors.
            if candidate==C_NULL && shape in (:nwse,:nesw)
                candidate=ccall(symbol(w.library,:glfwCreateStandardCursor),Ptr{Cvoid},(Cint,),0x00036005)
            end
            candidate
        end
    end
    ccall(symbol(w.library,:glfwSetCursor),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),handle,cursor)
    cursors.active=shape
    return nothing
end

"""Release all cursors before their window and GLFW library are closed."""
function close!(cursors::CursorSet,w)
    handle=require_open(w)
    ccall(symbol(w.library,:glfwSetCursor),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),handle,C_NULL)
    for cursor in values(cursors.cursors)
        cursor==C_NULL || ccall(symbol(w.library,:glfwDestroyCursor),Cvoid,(Ptr{Cvoid},),cursor)
    end
    empty!(cursors.cursors);cursors.active=:arrow
    return nothing
end

"""
    GLFW_TRUE

GLFW boolean true.
"""
const GLFW_TRUE = Cint(1)
"""
    GLFW_VISIBLE

GLFW window visibility hint.
"""
const GLFW_VISIBLE = Cint(0x00020004)
"""
    GLFW_DECORATED

GLFW window hint for compositor or client-side window decorations.
"""
const GLFW_DECORATED = Cint(0x00020005)
"""
    GLFW_CONTEXT_VERSION_MAJOR

GLFW context major-version hint.
"""
const GLFW_CONTEXT_VERSION_MAJOR = Cint(0x00022002)
"""
    GLFW_CONTEXT_VERSION_MINOR

GLFW context minor-version hint.
"""
const GLFW_CONTEXT_VERSION_MINOR = Cint(0x00022003)
"""
    GLFW_OPENGL_FORWARD_COMPAT

GLFW forward-compatible context hint.
"""
const GLFW_OPENGL_FORWARD_COMPAT = Cint(0x00022006)
"""
    GLFW_OPENGL_PROFILE

GLFW context profile hint.
"""
const GLFW_OPENGL_PROFILE = Cint(0x00022008)
"""
    GLFW_OPENGL_CORE_PROFILE

GLFW core profile value.
"""
const GLFW_OPENGL_CORE_PROFILE = Cint(0x00032001)
"""
    GLFW_CLIENT_API

GLFW window hint selecting the client graphics API.
"""
const GLFW_CLIENT_API = Cint(0x00022001)
"""
    GLFW_NO_API

A window without an OpenGL or OpenGL ES context.
"""
const GLFW_NO_API = Cint(0)
"""
    GLFW_PLATFORM

GLFW platform initialization hint.
"""
const GLFW_PLATFORM = Cint(0x00050003)
"""
    GLFW_ANY_PLATFORM

Ask GLFW to choose an available native window system at initialization.
"""
const GLFW_ANY_PLATFORM = Cint(0x00060000)
"""
    GLFW_PLATFORM_WIN32

GLFW platform value for native Win32 windows.
"""
const GLFW_PLATFORM_WIN32 = Cint(0x00060001)
"""
    GLFW_PLATFORM_WAYLAND

GLFW Wayland platform value.
"""
const GLFW_PLATFORM_WAYLAND = Cint(0x00060003)
"""
    GLFW_PLATFORM_X11

GLFW X11 platform value.
"""
const GLFW_PLATFORM_X11 = Cint(0x00060004)
"""
    GLFW_EXPLICIT_PLATFORMS

Window systems that callers can explicitly select through the GLFW host.
"""
const GLFW_EXPLICIT_PLATFORMS = (win32=GLFW_PLATFORM_WIN32,wayland=GLFW_PLATFORM_WAYLAND,x11=GLFW_PLATFORM_X11)
"""
    GLFW_WAYLAND_LIBDECOR

GLFW initialization hint controlling Wayland's libdecor plugin.
"""
const GLFW_WAYLAND_LIBDECOR = Cint(0x00053001)
"""
    GLFW_WAYLAND_PREFER_LIBDECOR

Ask the Wayland host to prefer the libdecor plugin.
"""
const GLFW_WAYLAND_PREFER_LIBDECOR = Cint(0x00038001)
"""
    GLFW_WAYLAND_DISABLE_LIBDECOR

Use GLFW's built-in Wayland decorations when the compositor needs them.
"""
const GLFW_WAYLAND_DISABLE_LIBDECOR = Cint(0x00038002)

"""
    Window

Own a live window handle and one library reference on the opening Julia
thread. Closing destroys the handle and releases the library reference.
"""
mutable struct Window
    library::Ptr{Cvoid}
    handle::Ptr{Cvoid}
    closed::Bool
    const owner::Int
    const wakeup::Base.Event
end

"""Attach a latched workshop wake signal to a native window owned by the specified Julia thread."""
Window(library,handle,closed,owner) = Window(library,handle,closed,owner,Base.Event(true))

"""
    Window(library, handle, closed)

Store GLFW handles owned by the calling thread. The caller transfers the
library reference and lifetime of an open window to the new object.
"""
Window(library,handle,closed) = Window(library,handle,closed,Threads.threadid())

"""
    Window(library::Ptr{Cvoid}, handle::Ptr{Cvoid}, closed::Bool)

Transfer already typed GLFW handles and the supplied lifetime state to a
window object owned by the calling thread.
"""
Window(library::Ptr{Cvoid},handle::Ptr{Cvoid},closed::Bool) =
    Window(library,handle,closed,Threads.threadid())

"""
    Provider

A selected GLFW host. `library_path` locates the native library and
`implementation` supplies the window and event-loop operations. A provider
owns no windows. Each opened window owns its own library reference.
"""
struct Provider
    library_path::String
    implementation::Module
end

"""
    SystemGLFW

Host implementation for a caller-provided library, evaluated on first use.
"""
module SystemGLFW
import ..GLHost as H
end

"""
    SYSTEM_HOST_LOCK

Serialize initialization of the host for caller-supplied libraries.
"""
const SYSTEM_HOST_LOCK = ReentrantLock()
"""
    SYSTEM_HOST_LOADED

Whether the system GLFW provider's source finished loading.
"""
const SYSTEM_HOST_LOADED = Ref(false)

"""
    system_host()

Return the shared host implementation for explicit library paths. Evaluate
its source once, with concurrent callers waiting for initialization.
"""
function system_host()
    return lock(SYSTEM_HOST_LOCK) do
        if !SYSTEM_HOST_LOADED[]
            Base.include(SystemGLFW,joinpath(@__DIR__,"..","..","ext","glfw","provider.jl"))
            SYSTEM_HOST_LOADED[] = true
        end
        SystemGLFW
    end
end

"""
    glfw_host(; library=nothing)

Resolve a GLFW provider for [`open_window`](@ref), [`with_window`](@ref), or
the frame presenter. By default use `VELLUM_GLFW_LIBRARY` when set, otherwise
load the `GLFW_jll` extension from the application project. Pass a nonempty
library path to select it explicitly. The returned provider creates no window.
Missing dependency and library selection errors propagate.
"""
function glfw_host(;library::Union{Nothing,AbstractString}=nothing)
    if library !== nothing
        isempty(library) && throw(ArgumentError("the GLFW library path must be nonempty"))
        return Provider(String(library),system_host())
    end
    override = get(ENV,"VELLUM_GLFW_LIBRARY","")
    isempty(override) || return Provider(override,system_host())
    Vellum._require_provider(Base.PkgId(Base.UUID("0656b61e-2033-5cc2-a64a-77c0f6c09b89"),"GLFW_jll"))
    extension = Base.get_extension(Vellum,:VellumGLFWExt)
    extension === nothing && error("GLFW_jll loaded without VellumGLFWExt")
    return Base.invokelatest(() -> extension.provider())
end

"""
    host_call(provider, operation, args...; kwargs...)

Invoke a host operation in the current method world. A default host or an
explicit system library may have loaded the implementation during the call.
"""
function host_call(provider,operation,args...;kwargs...)
    host = provider === nothing ? glfw_host() : provider
    return Base.invokelatest(() -> getproperty(host.implementation,operation)(host,args...;kwargs...))
end

"""
    symbol(library::Ptr{Cvoid}, name::Symbol)

Resolve a GLFW symbol from a borrowed library handle, or throw if absent.
"""
function symbol(library::Ptr{Cvoid}, name::Symbol)
    p = Libdl.dlsym_e(library, name)
    p == C_NULL && error("GLFW symbol not found: $name")
    p
end

"""
    library_path()

Find GLFW lazily; throw if no override or library is available.
"""
function library_path()
    override = get(ENV, "VELLUM_GLFW_LIBRARY", "")
    isempty(override) || return override
    return glfw_host().library_path
end

"""
    glfw_version(library::Ptr{Cvoid})

Return the version of an already loaded GLFW library.
"""
function glfw_version(library::Ptr{Cvoid})
    major, minor, patch = Ref{Cint}(), Ref{Cint}(), Ref{Cint}()
    ccall(symbol(library, :glfwGetVersion), Cvoid,
          (Ref{Cint}, Ref{Cint}, Ref{Cint}), major, minor, patch)
    (Int(major[]), Int(minor[]), Int(patch[]))
end

"""
    glfw_version(w::Window)

Read the version tuple from the library held by a live window on its owner
thread. Invalid window state raises `ArgumentError`.
"""
function glfw_version(w::Window)
    require_open(w)
    return glfw_version(w.library)
end

"""
    open_window(width::Integer, height::Integer, title::AbstractString; visible::Bool=true, decorated::Bool=true, platform::Union{Nothing,Symbol}=nothing, client_api::Symbol=:opengl, libdecor::Bool=true, context_version::Tuple{Integer,Integer}=(3, 3))

Create a GLFW window. `client_api=:opengl` makes a core context of at least
`context_version` current on the calling thread. `:none` leaves it unattached.
With GLFW 3.4 or newer, choose `:wayland` or `:x11` on Linux and FreeBSD or
`:win32` on Windows. Use `decorated=false` for an app-
drawn border or a kiosk surface. For an explicit Wayland platform,
`libdecor=false` selects GLFW's built-in decoration fallback instead of a
libdecor plugin. The caller owns the window and must call `close!` on the same
thread. This adapter owns GLFW initialization globally. Use one GLFW owner at a
time.
"""
function open_window(width::Integer, height::Integer, title::AbstractString;
                     visible::Bool=true, decorated::Bool=true, platform::Union{Nothing,Symbol}=nothing, client_api::Symbol=:opengl,
                     libdecor::Bool=true, context_version::Tuple{Integer,Integer}=(3, 3))
    return open_window(nothing,width,height,title;visible,decorated,platform,client_api,libdecor,context_version)
end

"""
    open_window(provider::Union{Nothing,Provider}, width::Integer, height::Integer, title::AbstractString;
                visible=true, decorated=true, platform=nothing, client_api=:opengl, libdecor=true, context_version=(3, 3))

Validate the options and open an owned window using the selected GLFW provider.
Use `nothing` to resolve the provider from the application environment.
"""
function open_window(provider::Union{Nothing,Provider},width::Integer,height::Integer,title::AbstractString;
                     visible::Bool=true,decorated::Bool=true,platform::Union{Nothing,Symbol}=nothing,client_api::Symbol=:opengl,
                     libdecor::Bool=true,context_version::Tuple{Integer,Integer}=(3,3))
    0 < width <= typemax(Cint) && 0 < height <= typemax(Cint) ||
        throw(ArgumentError("window dimensions must be positive C integers"))
    occursin('\0', title) && throw(ArgumentError("title contains NUL"))
    platform === nothing || hasproperty(GLFW_EXPLICIT_PLATFORMS,platform) ||
        throw(ArgumentError("platform must be nothing, :wayland, :x11 or :win32"))
    platform in (:wayland,:x11) && !(Sys.islinux() || Sys.isfreebsd()) &&
        throw(ArgumentError("explicit X11 or Wayland selection requires Linux or FreeBSD"))
    platform === :win32 && !Sys.iswindows() &&
        throw(ArgumentError("explicit Win32 selection requires Windows"))
    client_api in (:opengl, :none) || throw(ArgumentError("client_api must be :opengl or :none"))
    libdecor || platform === :wayland || throw(ArgumentError("libdecor preference requires an explicit Wayland platform"))
    1 <= context_version[1] <= typemax(Cint) && 0 <= context_version[2] <= typemax(Cint) ||
        throw(ArgumentError("invalid OpenGL context version"))

    return host_call(provider,:create_window,width,height,title;
                     visible,decorated,platform,client_api,libdecor,context_version)
end

"""
    require_open(w::Window)

Return the native window pointer on its owner thread. A closed window or
access from another thread raises `ArgumentError`.
"""
function require_open(w::Window)
    w.closed && throw(ArgumentError("window is closed"))
    w.owner == Threads.threadid() || throw(ArgumentError("use the window on its owning thread"))
    w.handle
end

"""
    bind_context(library, window)

Make a GLFW context current on this thread, or detach it with `C_NULL`.
Raise an error when the current context differs from the requested context.
"""
function bind_context(library,window)
    ccall(symbol(library,:glfwMakeContextCurrent),Cvoid,(Ptr{Cvoid},),window)
    ccall(symbol(library,:glfwGetCurrentContext),Ptr{Cvoid},()) == window ||
        error("could not set the current GLFW context")
    return nothing
end

"""
    with_owner_thread(f)

Run a callback on the current Julia thread even when it yields. Restore the
task's original scheduling mode on return or failure.
"""
function with_owner_thread(f)
    task = current_task()
    sticky = task.sticky
    task.sticky = true
    try
        return f()
    finally
        task.sticky = sticky
    end
end

"""
    without_context(f, w::Window)

Detach the current GLFW context while calling `f()`. Restore the saved binding
on the window's owner thread when `f` returns or throws.
"""
function without_context(f,w::Window)
    require_open(w)
    return with_owner_thread() do
        previous = ccall(symbol(w.library,:glfwGetCurrentContext),Ptr{Cvoid},())
        bind_context(w.library,C_NULL)
        try
            return f()
        finally
            bind_context(w.library,previous)
        end
    end
end

"""
    close!(w::Window)

Destroy a live window and release its library on the owner thread. A second
close returns `nothing`.
"""
function close!(w::Window)
    w.closed && return nothing
    require_open(w)
    ccall(symbol(w.library, :glfwMakeContextCurrent), Cvoid, (Ptr{Cvoid},), C_NULL)
    ccall(symbol(w.library, :glfwDestroyWindow), Cvoid, (Ptr{Cvoid},), w.handle)
    ccall(symbol(w.library, :glfwTerminate), Cvoid, ())
    w.handle = C_NULL
    w.closed = true
    Libdl.dlclose(w.library)
    nothing
end

"""
    with_window(f::Function, args...; kwargs...)

Open a window and call `f(window)` on its owning thread. Hold the task on
that thread across yields, close the window on exit, and restore the task's
original stickiness. Propagate errors from creation or the callback.
"""
function with_window(f::Function, args...; kwargs...)
    return with_owner_thread() do
        w = open_window(args...; kwargs...)
        try
            return f(w)
        finally
            close!(w)
        end
    end
end

"""
    proc_address(w::Window, name::AbstractString)

Resolve a GL entry point in the live context; throw if unavailable.
"""
function proc_address(w::Window, name::AbstractString)
    require_open(w)
    occursin('\0', name) && throw(ArgumentError("procedure name contains NUL"))
    p = ccall(symbol(w.library, :glfwGetProcAddress), Ptr{Cvoid}, (Cstring,), name)
    p == C_NULL && error("OpenGL procedure not available: $name")
    p
end

"""
    dimensions(w::Window, name::Symbol)

Query a pair of window dimensions from a live GLFW window.
"""
function dimensions(w::Window, name::Symbol)
    handle = require_open(w)
    x, y = Ref{Cint}(), Ref{Cint}()
    ccall(symbol(w.library, name), Cvoid,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), handle, x, y)
    (Int(x[]), Int(y[]))
end

"""
    framebuffer_size(w::Window)

Return the physical drawable extent, which may be zero.
"""
framebuffer_size(w::Window) = dimensions(w, :glfwGetFramebufferSize)
"""
    window_size(w::Window)

Return the window extent in logical coordinates.
"""
window_size(w::Window) = dimensions(w, :glfwGetWindowSize)

"""
    cursor_position(w::Window)

Return the cursor position in logical window coordinates.
"""
function cursor_position(w::Window)
    handle = require_open(w)
    x, y = Ref{Cdouble}(), Ref{Cdouble}()
    ccall(symbol(w.library, :glfwGetCursorPos), Cvoid,
          (Ptr{Cvoid}, Ref{Cdouble}, Ref{Cdouble}), handle, x, y)
    (Float64(x[]), Float64(y[]))
end

"""
    key_state(w::Window, key::Integer)

Return the GLFW state of a key in this live window.
"""
function key_state(w::Window, key::Integer)
    handle = require_open(w)
    Int(ccall(symbol(w.library, :glfwGetKey), Cint, (Ptr{Cvoid}, Cint), handle, key))
end

"""
    mouse_button_state(w::Window, button::Integer)

Return the GLFW state of a mouse button in this live window.
"""
function mouse_button_state(w::Window, button::Integer)
    handle = require_open(w)
    Int(ccall(symbol(w.library, :glfwGetMouseButton), Cint,
              (Ptr{Cvoid}, Cint), handle, button))
end

"""
    poll_events(w::Window)

Dispatch pending GLFW events on the window owner thread.
"""
function poll_events(w::Window)
    require_open(w)
    ccall(symbol(w.library, :glfwPollEvents), Cvoid, ())
    nothing
end

"""
    wait_events(w::Window, timeout::Union{Nothing,Real}=nothing)

Let GLFW dispatch host events on the window owner thread. Provide an optional
timeout in seconds that fits a finite, positive native double. Invalid timeouts
and closed windows raise `ArgumentError`.
"""
function wait_events(w::Window, timeout::Union{Nothing,Real}=nothing)
    require_open(w)
    if isnothing(timeout)
        ccall(symbol(w.library, :glfwWaitEvents), Cvoid, ())
    else
        duration = Cdouble(timeout)
        isfinite(duration) && duration > 0 || throw(ArgumentError("event wait needs a positive finite timeout"))
        ccall(symbol(w.library, :glfwWaitEventsTimeout), Cvoid, (Cdouble,), duration)
    end
    return nothing
end

"""
    swap_buffers(w::Window)

Swap the buffers of a live window on its context owner thread.
"""
function swap_buffers(w::Window)
    handle = require_open(w)
    ccall(symbol(w.library, :glfwSwapBuffers), Cvoid, (Ptr{Cvoid},), handle)
    nothing
end

"""
    swap_interval!(w::Window, interval::Integer)

Set GLFW's swap interval for the current context. The supplied window must be
live and current on this thread. Invalid values or state throw.
"""
function swap_interval!(w::Window, interval::Integer)
    handle = require_open(w)
    0 <= interval <= typemax(Cint) || throw(ArgumentError("invalid nonnegative swap interval"))
    current = ccall(symbol(w.library,:glfwGetCurrentContext),Ptr{Cvoid},())
    current == handle || throw(ArgumentError("the window context must be current"))
    ccall(symbol(w.library,:glfwSwapInterval),Cvoid,(Cint,),interval)
    return nothing
end

"""
    should_close(w::Window)

Return whether the live window has been asked to close.
"""
function should_close(w::Window)
    handle = require_open(w)
    ccall(symbol(w.library, :glfwWindowShouldClose), Cint, (Ptr{Cvoid},), handle) != 0
end

"""
    window_focused(w::Window) -> Bool

Query keyboard focus while the native window is live on its owning thread.
"""
function window_focused(w::Window)
    handle = require_open(w)
    return ccall(symbol(w.library,:glfwGetWindowAttrib),Cint,(Ptr{Cvoid},Cint),handle,0x00020001) != 0
end

"""
    request_close!(w::Window)

Mark the live window for closure without destroying it.
"""
function request_close!(w::Window)
    handle = require_open(w)
    ccall(symbol(w.library, :glfwSetWindowShouldClose), Cvoid,
          (Ptr{Cvoid}, Cint), handle, GLFW_TRUE)
    return wake!(w)
end

"""
    wake!(w::Window)

Signal a running interactive workshop to check its state. Calls from any Julia
thread coalesce. The call touches no native window or graphics context.
"""
function wake!(w::Window)
    notify(w.wakeup)
    return nothing
end

"""
    backend(w::Window)

Return GLFW's selected platform, or `:unknown` on older GLFW.
"""
function backend(w::Window)
    require_open(w)
    glfw_version(w) >= (3, 4, 0) || return :unknown
    value = ccall(symbol(w.library, :glfwGetPlatform), Cint, ())
    value == GLFW_PLATFORM_WIN32 && return :win32
    value == GLFW_PLATFORM_WAYLAND && return :wayland
    value == GLFW_PLATFORM_X11 && return :x11
    :other
end

"""
    vulkan_window(w::Window)

Borrow the host's Win32, X11 or Wayland handles for a Vulkan window surface. The
host retains ownership of the window and display. Require a live window
created with `client_api=:none` and GLFW 3.4 or newer.
"""
function vulkan_window(w::Window)
    handle = require_open(w)
    api = ccall(symbol(w.library,:glfwGetWindowAttrib),Cint,(Ptr{Cvoid},Cint),handle,GLFW_CLIENT_API)
    api == GLFW_NO_API || throw(ArgumentError("open the Vulkan window with client_api=:none"))
    platform = backend(w)
    if platform === :wayland
        Vellum.VulkanBackend.WaylandWindow(ccall(symbol(w.library,:glfwGetWaylandDisplay),Ptr{Cvoid},()),
            ccall(symbol(w.library,:glfwGetWaylandWindow),Ptr{Cvoid},(Ptr{Cvoid},),handle))
    elseif platform === :x11
        Vellum.VulkanBackend.X11Window(ccall(symbol(w.library,:glfwGetX11Display),Ptr{Cvoid},()),
            ccall(symbol(w.library,:glfwGetX11Window),Culong,(Ptr{Cvoid},),handle))
    elseif platform === :win32
        hwnd = ccall(symbol(w.library,:glfwGetWin32Window),Ptr{Cvoid},(Ptr{Cvoid},),handle)
        Vellum.VulkanBackend.Win32Window(hwnd)
    else
        throw(ArgumentError("the Vulkan queue window provider requires GLFW 3.4 on Win32, X11 or Wayland"))
    end
end

include("frame_window.jl")
include("interactive_window.jl")

end
