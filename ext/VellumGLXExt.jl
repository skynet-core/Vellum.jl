"""
    VellumGLXExt

First-party OpenGL renderer for private GLX targets and borrowed EGL drawables.
"""
module VellumGLXExt

import Libdl
import Vellum as V
import Skia as S
@static if Sys.islinux() || Sys.isfreebsd()
    # Resolve the same dispatch objects that the display toolkit opens by SONAME.
    @doc """
        libGLX

    GLX dispatch library used by the native window system.
    """ const libGLX = "libGLX.so.0"
    @doc """
        libGL

    OpenGL entry points for the bound GLX context.
    """ const libGL = "libGL.so.1"
    @doc """
        libEGL

    EGL dispatch library for saving and restoring external contexts.
    """ const libEGL = "libEGL.so.1"
    using Xorg_libX11_jll: libX11
end

"""
    TextureCache

Surface-owned GPU textures for immutable dense crops and tiled source pages.
"""
const TextureCache = Dict{V.OpenGLBackend.DesktopTextureKey,Ptr{S.sk_image_t}}

"""
    InactivePage

A retained tiled texture with its payload size and most recent completed draw.
"""
struct InactivePage
    texture::Ptr{S.sk_image_t}
    bytes::Int
    last_used::Int
end

"""
    InactivePages

Inactive GPU pages indexed by the same immutable keys as published textures.
"""
const InactivePages = Dict{V.OpenGLBackend.RasterPages.TileKey,InactivePage}

"""
    PendingDraw

Unpublished texture references and a framebuffer snapshot guarded by one fence.
`images` borrows entries from the published and inactive caches and owns newly
uploaded entries. The byte and page counters track each distinct reference.
"""
Base.@kwdef mutable struct PendingDraw
    revision::UInt64
    images::TextureCache = TextureCache()
    snapshot::Ptr{S.sk_image_t} = C_NULL
    fence::Ptr{Cvoid} = C_NULL
    uploaded_bytes::Int = 0
    uploaded_pages::Int = 0
    pages::Int = 0
    source_bytes::Int = 0
    crop_bytes::Int = 0
    reused_inactive_bytes::Int = 0
    reused_inactive_pages::Int = 0
    eviction_order::Union{Nothing,Vector{V.OpenGLBackend.RasterPages.TileKey}} = nothing
end

"""
    EGLBinding

Host EGL handles captured when opening a window target. The host owns every handle.
"""
struct EGLBinding
    display::Ptr{Cvoid}
    draw::Ptr{Cvoid}
    read::Ptr{Cvoid}
    context::Ptr{Cvoid}
end

"""
    EGLWindow

Borrowed binding, framebuffer configuration and statistics of successful back-buffer draws.
"""
mutable struct EGLWindow
    host::EGLBinding
    config::Ptr{Cvoid}
    extent::Tuple{Int,Int}
    frame::Int
    draws::UInt64
    revision::UInt64
    transfer_bytes::UInt64
    enqueue_ns::UInt64
end

const PATH_CACHE_LIMIT = 2048

"""Cached zero-origin Skia path parameterized by the linear 2x2 device transform."""
struct CachedSkPath
    path_obj::Any
    a::Float64
    b::Float64
    c::Float64
    d::Float64
    winding::Symbol
    stroke::Any
    sk_path::Ptr{S.sk_path_t}
    bounds::Union{Nothing,NTuple{4,Float64}}
end

"""
    Target

Owned OpenGL and Skia objects. A null display marks a closed target.
The published `images` and `inactive` caches own disjoint texture references.
"""
mutable struct Target
    size::Tuple{Int,Int}
    owner::Int
    display::Ptr{Cvoid}
    drawable::Culong
    context::Ptr{Cvoid}
    engine::Ptr{S.gr_direct_context_t}
    target::Ptr{S.gr_backendrendertarget_t}
    surface::Ptr{S.sk_surface_t}
    vendor::String
    renderer::String
    frames::Int
    snapshot::Ptr{S.sk_image_t}
    images::TextureCache
    pending::Union{Nothing,V.OpenGLBackend.DesktopSubmission}
    uploaded_bytes::Int
    committed_upload_bytes::Int
    revision::UInt64
    window::Union{Nothing,EGLWindow}
    extent::Tuple{Int,Int}
    texture_side::Int
    source_cache_bytes::Int
    page_cache_slots::Int
    resident_bytes::Int
    resident_pages::Int
    inactive::InactivePages
    inactive_bytes::Int
    text_cache::V._CapturedTextCache
    node_cache::Dict{UInt64,Any}
    """Last frame whose pixels the recording surface fully holds; `nothing`
    forces a full redraw. Invalidated whenever the surface no longer matches."""
    last_frame::Union{Nothing,V.Frame}
    """Move hint of the last recorded frame; anchors the next translation."""
    last_move::Union{Nothing,V.FrameMove}
    """Count of frames whose moved window was translated instead of re-recorded."""
    move_blits::Int
    """Content-keyed captured text outlines shared across moved/rebuilt runs."""
    outline_cache::Dict{UInt64,Any}
    """Zero-origin compiled Skia path cache keyed by geometry + linear 2x2 transform."""
    path_cache::Dict{UInt64,CachedSkPath}
    """Scratch Skia CTM storage for preserving clips while translating cached paths."""
    scratch_matrix::Base.RefValue{S.sk_matrix_t}
    """Reusable linear-gradient staging buffers."""
    grad_points::Vector{S.sk_point_t}
    grad_colors::Vector{UInt32}
    grad_positions::Vector{Cfloat}
end

"""
    Target(size, display, source_cache_bytes, page_cache_slots; window=nothing, extent=(Int(typemax(Cint)),Int(typemax(Cint))))

Start with a display handle and no owned GPU objects.
"""
function Target(size,display,source_cache_bytes,page_cache_slots;window=nothing,
                extent=(Int(typemax(Cint)),Int(typemax(Cint))))
    return Target(size,Threads.threadid(),display,0,C_NULL,C_NULL,C_NULL,C_NULL,
                  "","",0,C_NULL,TextureCache(),nothing,0,0,0,window,extent,0,
                  source_cache_bytes,page_cache_slots,0,0,InactivePages(),0,
                  V._CapturedTextCache(32*1024*1024),Dict{UInt64,Any}(),nothing,nothing,0,
                  Dict{UInt64,Any}(),Dict{UInt64,CachedSkPath}(),
                  Ref(S.sk_matrix_t(1f0,0f0,0f0,0f0,1f0,0f0,0f0,0f0,1f0)),
                  S.sk_point_t[],UInt32[],Cfloat[])
end

"""
    checked(ptr, name)

Turn a failed driver allocation into a named error before dereferencing it.
"""
checked(ptr,name) = ptr == C_NULL ? error("OpenGL could not create $name") : ptr

"""
    check_thread(t)

Check that the current Julia thread owns the target.
"""
check_thread(t) = t.owner == Threads.threadid() || throw(ArgumentError("OpenGL target belongs to another thread"))

"""
    check_target(t)

Require a live target on its owner thread without making a context current.
"""
function check_target(t)
    check_thread(t)
    t.display != C_NULL || throw(ArgumentError("OpenGL target is closed"))
    return nothing
end

"""
    bind_glx(display, draw, read, context)

Make a GLX context current on its draw and read drawables.
"""
function bind_glx(display,draw,read,context)
    ccall((:glXMakeContextCurrent,libGLX),Cint,(Ptr{Cvoid},Culong,Culong,Ptr{Cvoid}),
          display,draw,read,context) != 0 || error("could not bind GLX context")
end

"""
    glx_binding()

Read the current GLX display, independent draw and read drawables, and context.
"""
function glx_binding()
    return (display=ccall((:glXGetCurrentDisplay,libGLX),Ptr{Cvoid},()),
        draw=ccall((:glXGetCurrentDrawable,libGLX),Culong,()),
        read=ccall((:glXGetCurrentReadDrawable,libGLX),Culong,()),
        context=ccall((:glXGetCurrentContext,libGLX),Ptr{Cvoid},()))
end

"""
    glx_proc(::Ptr{Cvoid}, name::Cstring)

Resolve a desktop OpenGL entry point from the current GLX context's dispatch
table. Report EGL-only requests as unavailable to the Skia assembler.
"""
function glx_proc(::Ptr{Cvoid},name::Cstring)
    startswith(unsafe_string(name),"gl") || return C_NULL
    return ccall((:glXGetProcAddress,libGLX),Ptr{Cvoid},(Cstring,),name)
end

"""
    glx_ganesh_interface(create=S.gr_glinterface_create_native_interface, assemble=assemble_ganesh_interface)

Create an owned Skia interface for the current GLX context. Assemble it using
GLX procedure lookup when the packaged native constructor returns null.
"""
function glx_ganesh_interface(create=S.gr_glinterface_create_native_interface,assemble=assemble_ganesh_interface)
    interface = create()
    interface != C_NULL && return interface
    return assemble(@cfunction(glx_proc,Ptr{Cvoid},(Ptr{Cvoid},Cstring)))
end

"""
    with_context(f, t, driver=CONTEXT_DRIVER)

Run with the target current and restore the caller's original bindings on every exit.
"""
function with_context(f,t,driver=CONTEXT_DRIVER)
    check_target(t)
    # Source callbacks may yield. GL binds to the OS thread for the entire draw.
    task = current_task()
    sticky = task.sticky
    task.sticky = true
    try
        return t.window === nothing ? with_glx_context(f,t,driver) : with_egl_context(f,t,driver)
    finally
        task.sticky = sticky
    end
end

"""
    with_glx_context(f, t, driver=CONTEXT_DRIVER)

Bind the private GLX context while preserving both GLX and EGL caller bindings.
"""
function with_glx_context(f,t,driver=CONTEXT_DRIVER)
    egl = driver.egl_binding()
    glx = driver.glx_binding()
    if egl.context != C_NULL
        driver.make_egl_current(egl.display,C_NULL,C_NULL,C_NULL) != 0 ||
            error("could not detach the host EGL context")
    end
    try
        driver.bind_glx(t.display,t.drawable,t.drawable,t.context)
        try
            return f()
        finally
            driver.bind_glx(glx.context == C_NULL ? t.display : glx.display,glx.draw,glx.read,glx.context)
        end
    finally
        if egl.context != C_NULL
            driver.make_egl_current(egl.display,egl.draw,egl.read,egl.context) != 0 ||
                error("could not restore the host EGL context")
        end
    end
end

"""
    match_vendor(t, selector)

Check the driver vendor reported by the bound context against a symbolic selector.
"""
function match_vendor(t,selector)
    vendor = lowercase(t.vendor)
    matches = selector === :amd ? (occursin("amd",vendor) || occursin("ati",vendor)) :
                                  occursin(String(selector),vendor)
    matches || throw(ArgumentError("the OpenGL device reports vendor $(t.vendor)"))
end

"""
    GLX_DEVICE_QUERIES

Native dispatch for querying the current renderer's exact PCI identity.
"""
const GLX_DEVICE_QUERIES = (extensions=(display,screen)->ccall(
    (:glXQueryExtensionsString,libGLX),Cstring,(Ptr{Cvoid},Cint),display,screen),
    lookup=name->ccall((:glXGetProcAddress,libGLX),Ptr{Cvoid},(Cstring,),name))

"""
    match_device(t, screen, selector, driver=GLX_DEVICE_QUERIES)

Check symbolic vendor selectors or query the driver's exact PCI IDs when available.
"""
function match_device(t,screen,selector,driver=GLX_DEVICE_QUERIES)
    selector === :auto && return
    selector isa Symbol && return match_vendor(t,selector)
    extensions = driver.extensions(t.display,screen)
    extensions != C_NULL && "GLX_MESA_query_renderer" in split(unsafe_string(extensions)) ||
        throw(ArgumentError("the X11 driver cannot identify its device by PCI ID"))
    query = checked(driver.lookup("glXQueryCurrentRendererIntegerMESA"),"GLX device query")
    for (key,expected) in zip((0x8183,0x8184),selector)
        value = Ref{Cuint}()
        ccall(query,Cint,(Cint,Ref{Cuint}),key,value) != 0 && value[] == expected ||
            throw(ArgumentError("the X11 OpenGL device does not match PCI selector $selector"))
    end
end

"""
    gl_integer(name, output)

Write an integer state query through the current GL dispatch. The caller
sizes the output for the selected state.
"""
gl_integer(name,output) = ccall((:glGetIntegerv,libGL),Cvoid,(Cuint,Ptr{Cint}),name,output)

"""
    query_render_limits!(t, read_integer=gl_integer)

Intersect drawable, texture, renderbuffer and viewport limits in pixels.
Reject an active extent larger than any applicable limit.
"""
function query_render_limits!(t,read_integer=gl_integer)
    texture,renderbuffer = Ref{Cint}(0),Ref{Cint}(0)
    viewport = Cint[0,0]
    read_integer(0x0d33,texture)
    read_integer(0x84e8,renderbuffer)
    read_integer(0x0d3a,viewport)
    t.texture_side = Int(texture[])
    t.extent = map((limit,view) -> Int(min(limit,view,texture[],renderbuffer[])),t.extent,Tuple(viewport))
    all(0 .< t.size .<= t.extent) || throw(ArgumentError("OpenGL render extent exceeds the device limits $(t.extent)"))
    return nothing
end

"""
    GL_ENGINE_DRIVER

Native identity, capability and Ganesh acquisition calls for a current context.
"""
const GL_ENGINE_DRIVER = (read_string=name->ccall((:glGetString,libGL),Cstring,(Cuint,),name),
    limits=query_render_limits!,make=S.gr_direct_context_make_gl,unref=S.gr_glinterface_unref)

"""
    initialize_engine!(t, interface, check_device, driver=GL_ENGINE_DRIVER)

Validate driver identity and limits before creating the Ganesh context.
Release the owned GL interface after startup or an error.
"""
function initialize_engine!(t,interface,check_device,driver=GL_ENGINE_DRIVER)
    checked(interface,"GL interface")
    try
        t.vendor = unsafe_string(checked(driver.read_string(0x1f00),"vendor string"))
        t.renderer = unsafe_string(checked(driver.read_string(0x1f01),"renderer string"))
        check_device()
        driver.limits(t)
        t.engine = checked(driver.make(interface),"Skia GL context")
    finally
        driver.unref(interface)
    end
    return nothing
end

"""
    open_target(size, device; source_cache_bytes=V.OpenGLBackend.DESKTOP_SOURCE_CACHE_BYTES, page_cache_slots=V.OpenGLBackend.RasterPages.STREAM_SLOTS, driver=GLX_OPEN_DRIVER)

Open an X11 pbuffer and a texture-backed Skia surface at the requested
physical extent. Release partial native allocations on startup failure.
"""
function open_target(size,device;source_cache_bytes=V.OpenGLBackend.DESKTOP_SOURCE_CACHE_BYTES,
                     page_cache_slots=V.OpenGLBackend.RasterPages.STREAM_SLOTS,driver=GLX_OPEN_DRIVER)
    width,height = size
    min(width,height) > 0 || throw(ArgumentError("OpenGL surface extent must be positive"))
    max(width,height) <= typemax(Cint) || throw(ArgumentError("OpenGL surface extent exceeds the GLX ABI"))
    t = Target(size,C_NULL,source_cache_bytes,page_cache_slots)
    display = driver.open_display()
    display != C_NULL || throw(ArgumentError("desktop OpenGL requires an accessible X11 display"))
    t.display = display
    try
        screen = driver.default_screen(display)
        # Pbuffer, RGBA rendering, single buffer, RGBA8, eight stencil bits.
        attributes = Cint[0x8010,4,0x8011,1,5,0,8,8,9,8,10,8,11,8,13,8,0]
        count = Ref{Cint}(0)
        configs = driver.choose_config(display,screen,attributes,count)
        checked(configs,"GLX framebuffer configurations")
        config = try
            count[] > 0 || error("no GLX RGBA8 pbuffer configuration")
            unsafe_load(configs)
        finally
            driver.free_configs(configs)
        end
        t.extent = map((0x8016,0x8017),size) do key,extent
            limit = Ref{Cint}(0)
            status = driver.config_attribute(display,config,key,limit)
            status == 0 || error("could not query the GLX pbuffer limit")
            limit[] > 0 && extent > limit[] && throw(ArgumentError("extent exceeds the GLX pbuffer limit"))
            return limit[] > 0 ? Int(limit[]) : Int(typemax(Cint))
        end
        t.context = checked(driver.create_context(display,config),"GLX context")
        t.drawable = driver.create_pbuffer(display,config,Cint[0x8041,width,0x8040,height,0x801c,1,0])
        t.drawable != 0 || error("could not create GLX pbuffer")
        # Some drivers report zero limits. GLX_LARGEST_PBUFFER permits a smaller
        # allocation in that case. Check its actual size before wrapping the target.
        for (key,expected) in zip((0x801d,0x801e),size)
            actual = Ref{Cuint}(0)
            driver.query_drawable(display,t.drawable,key,actual)
            actual[] == expected || throw(ArgumentError("driver could not allocate the requested GLX extent"))
        end
        driver.with_context(t) do
            driver.initialize_engine(t,driver.interface(),()->driver.match_device(t,screen,device))
            stencil = Ref{Cint}()
            driver.read_integer(0x0d57,stencil)
            info = Ref(S.gr_gl_framebufferinfo_t(0,0x8058,false))
            t.target = checked(driver.wrap_target(Cint(width),Cint(height),Cint(0),stencil[],info),"GL render target")
            drawable_surface = checked(driver.wrap_surface(t),"GL drawing surface")
            try
                # A texture-backed surface provides immutable GPU snapshots as the next draw begins.
                t.surface = checked(driver.make_surface(drawable_surface,Cint(width),Cint(height)),"offscreen texture")
            finally
                driver.unref_surface(drawable_surface)
            end
        end
        return t
    catch
        release!(t,driver)
        rethrow()
    end
end

"""
    drain_draws!(t, driver=DRAW_DRIVER)

Flush deferred Skia draws and wait for all commands on the current GL context.
"""
function drain_draws!(t,driver=DRAW_DRIVER)
    driver.submit(t.engine,false)
    driver.finish()
    return nothing
end

"""
    release_renderer!(t, driver=DRAW_DRIVER)

Release GPU allocations while the context is current.
"""
function release_path_cache!(t::Target)
    for entry in values(t.path_cache)
        entry.sk_path == C_NULL || S.sk_path_delete(entry.sk_path)
    end
    empty!(t.path_cache)
    return nothing
end

function release_renderer!(t,driver=DRAW_DRIVER)
    drain_draws!(t,driver)
    t.pending === nothing || discard!(t.pending,:cancelled,driver)
    foreach(S.sk_image_unref,values(t.images))
    empty!(t.images)
    foreach(page -> S.sk_image_unref(page.texture),values(t.inactive))
    empty!(t.inactive)
    t.resident_bytes = t.resident_pages = t.inactive_bytes = 0
    foreach(V._releaseTextValue!,values(t.text_cache.entries))
    t.text_cache = V._CapturedTextCache(t.text_cache.budget)
    empty!(t.node_cache)
    empty!(t.outline_cache)
    release_path_cache!(t)
    t.last_frame = nothing
    t.last_move = nothing
    t.snapshot == C_NULL || S.sk_image_unref(t.snapshot)
    t.snapshot = C_NULL
    t.surface == C_NULL || S.sk_surface_unref(t.surface)
    t.surface = C_NULL
    t.target == C_NULL || S.gr_backendrendertarget_delete(t.target)
    t.target = C_NULL
    driver.release_engine(t.engine)
    t.engine = C_NULL
    return nothing
end

"""
    desktop_limits(t)

Report the target's admitted dimensions and the bound device's texture size.
"""
function desktop_limits(t)
    check_target(t)
    return (;t.extent,max_texture_side=t.texture_side)
end

"""
    desktop_statistics(t)

Read completed-frame and source transfer diagnostics without polling the GPU.
"""
function desktop_statistics(t)
    check_target(t)
    return (;t.vendor,t.renderer,t.frames,t.uploaded_bytes,t.committed_upload_bytes,
            resident_images=length(t.images),pending=t.pending !== nothing,t.revision)
end

"""
    desktop_raster_statistics(t)

Read the byte and page counts of source textures without visiting a provider.
"""
function desktop_raster_statistics(t)
    check_target(t)
    return (uploaded_bytes=t.uploaded_bytes,resident_pages=t.resident_pages)
end

"""
    desktop_page_cache_statistics(t)

Read published and inactive cache pages and their independent page-count ceiling.
"""
function desktop_page_cache_statistics(t)
    check_target(t)
    active,inactive = t.resident_pages,length(t.inactive)
    return (;active,cached=active+inactive,inactive,capacity=t.page_cache_slots,retains_inactive=true)
end

"""
    desktop_source_cache_statistics(t)

Read the exact published texture payload and additional bytes held for the pending candidate.
"""
function desktop_source_cache_statistics(t)
    check_target(t)
    pending_bytes = t.pending === nothing ? 0 : t.pending.candidate.uploaded_bytes
    return (;t.resident_bytes,pending_bytes,capacity_bytes=t.source_cache_bytes,t.inactive_bytes)
end

"""
    release!(t, driver=GLX_OPEN_DRIVER)

Destroy device resources before releasing the drawable, context and display.
Accept partially opened targets and leave an active recording untouched.
"""
function release!(t,driver=GLX_OPEN_DRIVER)
    check_thread(t)
    t.display == C_NULL && return
    !isnothing(t.pending) && t.pending.state === :recording && throw(ArgumentError("OpenGL draw is recording"))
    t.engine == C_NULL || driver.with_context(()->driver.release_renderer(t),t)
    t.window === nothing || return release_egl!(t)
    t.drawable == 0 || driver.destroy_pbuffer(t.display,t.drawable)
    t.context == C_NULL || driver.destroy_context(t.display,t.context)
    driver.close_display(t.display)
    t.drawable = 0
    t.context = t.display = C_NULL
    return nothing
end

"""
    GLX_OPEN_DRIVER

Native X11, GLX and Skia operations used to acquire and release an owned
desktop pbuffer target.
"""
const GLX_OPEN_DRIVER = (
    open_display=()->ccall((:XOpenDisplay,libX11),Ptr{Cvoid},(Cstring,),C_NULL),
    default_screen=display->ccall((:XDefaultScreen,libX11),Cint,(Ptr{Cvoid},),display),
    choose_config=(display,screen,attrs,count)->ccall((:glXChooseFBConfig,libGLX),Ptr{Ptr{Cvoid}},
        (Ptr{Cvoid},Cint,Ptr{Cint},Ref{Cint}),display,screen,attrs,count),
    free_configs=configs->ccall((:XFree,libX11),Cint,(Ptr{Cvoid},),configs),
    config_attribute=(display,config,key,limit)->ccall((:glXGetFBConfigAttrib,libGLX),Cint,
        (Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),display,config,key,limit),
    create_context=(display,config)->ccall((:glXCreateNewContext,libGLX),Ptr{Cvoid},
        (Ptr{Cvoid},Ptr{Cvoid},Cint,Ptr{Cvoid},Cint),display,config,0x8014,C_NULL,1),
    create_pbuffer=(display,config,attrs)->ccall((:glXCreatePbuffer,libGLX),Culong,
        (Ptr{Cvoid},Ptr{Cvoid},Ptr{Cint}),display,config,attrs),
    query_drawable=(display,drawable,key,actual)->ccall((:glXQueryDrawable,libGLX),Cvoid,
        (Ptr{Cvoid},Culong,Cint,Ref{Cuint}),display,drawable,key,actual),
    with_context=with_context,initialize_engine=initialize_engine!,interface=glx_ganesh_interface,
    match_device=match_device,read_integer=gl_integer,wrap_target=S.gr_backendrendertarget_new_gl,
    wrap_surface=t->S.sk_surface_new_backend_render_target(t.engine,t.target,
        S.GR_SURFACE_ORIGIN_BOTTOM_LEFT,S.SK_COLOR_TYPE_RGBA_8888,C_NULL,C_NULL),
    make_surface=S.sk_surface_make_surface,unref_surface=S.sk_surface_unref,release_renderer=release_renderer!,
    destroy_pbuffer=(display,drawable)->ccall((:glXDestroyPbuffer,libGLX),Cvoid,(Ptr{Cvoid},Culong),display,drawable),
    destroy_context=(display,context)->ccall((:glXDestroyContext,libGLX),Cvoid,(Ptr{Cvoid},Ptr{Cvoid}),display,context),
    close_display=display->ccall((:XCloseDisplay,libX11),Cint,(Ptr{Cvoid},),display))

"""
    with_path(f, geom, node, requirement)

Build a device path in physical pixels and release it after the callback.
"""
function build_sk_path(geom,node,requirement)
    contours = V.OpenGLBackend.device_contours(geom,node,requirement)
    path = checked(S.sk_path_new(),"path")
    try
        rule = geom.winding === :evenodd ? S.SK_PATH_FILLTYPE_EVENODD : S.SK_PATH_FILLTYPE_WINDING
        S.sk_path_set_filltype(path,rule)
        for points in contours
            isempty(points) && continue
            p1 = points[1]
            S.sk_path_move_to(path,Cfloat(p1[1]),Cfloat(p1[2]))
            @inbounds for i in 2:length(points)
                pt = points[i]
                S.sk_path_line_to(path,Cfloat(pt[1]),Cfloat(pt[2]))
            end
            S.sk_path_close(path)
        end
        return path
    catch
        S.sk_path_delete(path)
        rethrow()
    end
end

function with_path(f,geom,node,requirement)
    path = build_sk_path(geom,node,requirement)
    try
        return f(path)
    finally
        S.sk_path_delete(path)
    end
end

@inline function path_obj_hash(path_obj)
    path_obj isa V.PathData && return path_obj._hash
    return hash(path_obj)
end

@inline same_path_obj(a, b) = (a === b || a == b)

@inline function translation_safe_bounds(bounds, tx::Float64, ty::Float64)
    (tx == 0.0 && ty == 0.0) && return true
    isfinite(tx) && isfinite(ty) || return false
    abs(Float64(Float32(tx)) - tx) <= 1/1024 && abs(Float64(Float32(ty)) - ty) <= 1/1024 || return false
    bounds === nothing && return true
    return max(abs(bounds[1]+tx), abs(bounds[3]+tx), abs(bounds[2]+ty), abs(bounds[4]+ty)) <= 16384.0
end

function cached_sk_path!(target::Target, path_obj, transform::V.Transform2D, winding::Symbol, stroke,
                         node::UInt64, requirement::Symbol)
    a,b,c,d,tx,ty = transform.coefficients
    key = UInt64(hash((a,b,c,d,winding,stroke,path_obj_hash(path_obj))))
    entry = get(target.path_cache, key, nothing)
    if entry !== nothing && entry.a == a && entry.b == b && entry.c == c && entry.d == d &&
       entry.winding === winding && entry.stroke == stroke && same_path_obj(entry.path_obj, path_obj)
        translation_safe_bounds(entry.bounds, tx, ty) || return nothing
        return entry.sk_path, tx, ty
    end
    linear = V.Transform2D(a,b,c,d,0.0,0.0)
    raw_path = path_obj isa NTuple{4,Float64} ? V.rectangle_path(path_obj...) : path_obj
    geom = V.OpenGLBackend.device_geometry(raw_path, linear, winding, stroke)
    # Build first so precision or invalid geometry throws cleanly before mutating cache.
    sk_path = build_sk_path(geom, node, requirement)
    if length(target.path_cache) >= PATH_CACHE_LIMIT
        release_path_cache!(target)
    elseif entry !== nothing
        S.sk_path_delete(entry.sk_path)
    end
    target.path_cache[key] = CachedSkPath(path_obj, a, b, c, d, winding, stroke, sk_path, geom.bounds)
    if !translation_safe_bounds(geom.bounds, tx, ty)
        return nothing
    end
    return sk_path, tx, ty
end

"""
    upload_texture(target, bytes, size, driver=DRAW_DRIVER)

Copy packed premultiplied RGBA8 texels to an owned Skia GPU texture in the bound context.
"""
function upload_texture(target,bytes,size,driver=DRAW_DRIVER)
    width,height = size
    info = Ref(S.sk_image_info_t(C_NULL,S.SK_COLOR_TYPE_RGBA_8888,S.SK_ALPHA_TYPE_PREMUL,width,height))
    data = GC.@preserve bytes checked(S.sk_data_new_with_copy(pointer(bytes),Csize_t(sizeof(bytes))),"image storage")
    raster = try
        checked(S.sk_image_new_raster_data(info,data,Csize_t(4width)),"source image")
    finally
        S.sk_data_unref(data)
    end
    try
        return checked(driver.texture(target.engine,raster,false,false),"resident texture")
    finally
        S.sk_image_unref(raster)
    end
end

"""
    evict_inactive_page!(t, candidate)

Choose the oldest page outside the completed and in-progress working sets.
"""
function evict_inactive_page!(t,candidate)
    if isnothing(candidate.eviction_order)
        candidate.eviction_order = sort!(collect(keys(t.inactive));by=key->t.inactive[key].last_used,rev=true)
    end
    order = candidate.eviction_order
    while !isempty(order)
        key = pop!(order)
        haskey(candidate.images,key) && continue
        page = pop!(t.inactive,key)
        S.sk_image_unref(page.texture)
        t.inactive_bytes -= page.bytes
        return nothing
    end
    error("OpenGL inactive page accounting is inconsistent")
end

"""
    reserve_source_texture!(t, candidate, bytes, is_page)

Admit a new texture against both budgets before reading its pixels.
"""
function reserve_source_texture!(t,candidate,bytes,is_page)
    protected_bytes = Int128(t.resident_bytes)+candidate.uploaded_bytes+bytes
    protected_pages = t.resident_pages+candidate.uploaded_pages+is_page
    protected_bytes+candidate.reused_inactive_bytes <= t.source_cache_bytes ||
        V.model_error(:resource_limit,"OpenGL source cache exceeds its byte budget")
    protected_pages+candidate.reused_inactive_pages <= t.page_cache_slots ||
        V.model_error(:resource_limit,"OpenGL source cache exceeds its page slot budget")
    while protected_bytes+t.inactive_bytes > t.source_cache_bytes ||
          protected_pages+length(t.inactive) > t.page_cache_slots
        evict_inactive_page!(t,candidate)
    end
    return nothing
end

"""
    resident_texture!(load, target, candidate, key, extent, cancelled, driver=DRAW_DRIVER)

Reuse a published or inactive texture, or upload the supplied bytes once for this candidate.
"""
function resident_texture!(load,target,candidate,key,extent,cancelled,driver=DRAW_DRIVER)
    return get!(candidate.images,key) do
        is_page = key isa V.OpenGLBackend.RasterPages.TileKey
        V.OpenGLBackend.reserve_desktop_page!(candidate,key,target.page_cache_slots)
        bytes_needed = source_texture_bytes(target,extent)
        if haskey(target.images,key)
            candidate.source_bytes += bytes_needed
            return target.images[key]
        end
        page = is_page ? get(target.inactive,key,nothing) : nothing
        if page !== nothing
            candidate.reused_inactive_pages += 1
            candidate.reused_inactive_bytes += page.bytes
            candidate.source_bytes += page.bytes
            return page.texture
        end
        reserve_source_texture!(target,candidate,bytes_needed,is_page)
        bytes = load()
        V.OpenGLBackend.RasterPages.check_cancelled(cancelled)
        sizeof(bytes) == bytes_needed || V.model_error(:invalid_input,"invalid OpenGL source texture payload size")
        texture = upload_texture(target,bytes,extent,driver)
        target.uploaded_bytes += bytes_needed
        candidate.uploaded_bytes += bytes_needed
        candidate.uploaded_pages += is_page
        candidate.source_bytes += bytes_needed
        return texture
    end
end

"""
    source_texture_bytes(t, extent)

Validate an RGBA8 texture against the device dimension before source access.
"""
function source_texture_bytes(t,extent)
    all(0 .< extent .<= t.texture_side) || V.model_error(:resource_limit,"OpenGL source crop exceeds the texture dimensions")
    bytes = 4 * Int128(extent[1]) * extent[2]
    bytes <= typemax(Int) || V.model_error(:resource_limit,"OpenGL source texture exceeds addressable bytes")
    return Int(bytes)
end

"""
    tiled_texture(target, candidate, p, retention, cancelled, driver=DRAW_DRIVER)

Draw cached source pages into one crop texture so linear interpolation crosses page boundaries.
"""
function tiled_texture(target,candidate,p,retention,cancelled,driver=DRAW_DRIVER)
    bytes = source_texture_bytes(target,p.size)
    Int128(candidate.crop_bytes)+bytes <= V.OpenGLBackend.DESKTOP_TILED_CROP_BYTES ||
        V.model_error(:resource_limit,"OpenGL tiled crop assembly exceeds its scratch budget")
    candidate.crop_bytes += bytes
    surface = checked(S.sk_surface_make_surface(target.surface,Cint(p.size[1]),Cint(p.size[2])),"tiled crop texture")
    try
        canvas = S.sk_surface_get_canvas(surface)
        S.sk_canvas_clear(canvas,UInt32(0))
        nearest = Ref(S.sk_sampling_options_t(0,false,S.sk_cubic_resampler_t(0,0),S.SK_FILTER_MODE_NEAREST,S.SK_MIPMAP_MODE_NONE))
        V.OpenGLBackend.visit_desktop_pages(retention,p;cancelled) do key,(x,y),load
            w,h = V.OpenGLBackend.RasterPages.dimensions(key)
            tex = resident_texture!(load,target,candidate,key,(w,h),cancelled,driver)
            src = Ref(S.sk_rect_t(0,0,w,h))
            dst = Ref(S.sk_rect_t(x,y,x+w,y+h))
            S.sk_canvas_draw_image_rect(canvas,tex,src,dst,nearest,C_NULL,S.SRC_RECT_CONSTRAINT_STRICT)
        end
        return checked(S.sk_surface_make_image_snapshot(surface),"tiled crop snapshot")
    finally
        S.sk_surface_unref(surface)
    end
end

"""
    draw_image_node(canvas, node, frame, viewport, paint, target, candidate, retention, cancelled, driver=DRAW_DRIVER)

Draw a cropped image and reuse its GPU texture across placements and consecutive frames.
"""
function draw_image_node(canvas,node,frame,viewport,paint,target,candidate,retention,cancelled,driver=DRAW_DRIVER)
    p = V.OpenGLBackend.image_placement(node,frame,viewport)
    isnothing(p) && return
    a,b,c,d,x,y = V.OpenGLBackend.device_image_matrix(p,node.id)
    if !isnothing(p.mask)
        with_path(p.mask,node.id,:device_image_precision) do path
            S.sk_canvas_clip_path_with_operation(canvas,path,S.SK_CLIP_OP_INTERSECT,true)
        end
    end
    S.sk_canvas_concat(canvas,Ref(S.sk_matrix_t(a,c,x,b,d,y,0,0,1)))
    tiled = p.source isa V.RasterReference
    texture = if tiled
        tiled_texture(target,candidate,p,retention,cancelled,driver)
    else
        resident_texture!(target,candidate,(p.source,p.crop),p.size,cancelled,driver) do
            V._dense_crop(p.source,p.crop).data
        end
    end
    try
        S.sk_paint_set_shader(paint,C_NULL)
        S.sk_paint_set_color(paint,argb(V.Color(1,1,1),node.operation.state.opacity))
        filter = node.operation.state.sampling===:nearest ? S.SK_FILTER_MODE_NEAREST : S.SK_FILTER_MODE_LINEAR
        sampling = Ref(S.sk_sampling_options_t(0,false,S.sk_cubic_resampler_t(0,0),filter,S.SK_MIPMAP_MODE_NONE))
        rect = Ref(S.sk_rect_t(0,0,p.size...))
        S.sk_canvas_draw_image_rect(canvas,texture,rect,rect,sampling,paint,S.SRC_RECT_CONSTRAINT_STRICT)
    finally
        tiled && S.sk_image_unref(texture)
    end
end

"""
    argb(color, opacity)

Pack straight sRGB and drawing opacity for Skia.
"""
function argb(color,opacity)
    r,g,b,a = color.channels
    return round(UInt32,255a*opacity)<<24 | round(UInt32,255r)<<16 | round(UInt32,255g)<<8 | round(UInt32,255b)
end

"""
    desktop_blend(mode)

Set the Skia operation for a portable paint blend.
"""
desktop_blend(mode) = mode === :multiply ? S.SK_BLEND_MODE_MULTIPLY : S.SK_BLEND_MODE_SRCOVER

"""
    box_filter(radius)

Construct separable uniform convolutions over premultiplied channels with transparent borders.
"""
function box_filter(radius)
    filter = Ptr{S.sk_image_filter_t}(C_NULL)
    try
        for (x,y) in ((radius[1],0),(0,radius[2]))
            iszero(x+y) && continue
            width,height = 2x+1,2y+1
            weights = fill(Cfloat(1/(width*height)),width*height)
            next = checked(S.sk_imagefilter_new_matrix_convolution(Ref(S.sk_isize_t(width,height)),
                weights,1f0,0f0,Ref(S.sk_ipoint_t(x,y)),S.SK_TILE_DECAL,true,filter,C_NULL),"box filter pass")
            filter == C_NULL || S.sk_imagefilter_unref(filter)
            filter = next
        end
        result = filter
        filter = C_NULL
        return result
    finally
        filter == C_NULL || S.sk_imagefilter_unref(filter)
    end
end

"""
    save_group(canvas, op, paint, radius)

Open an isolated group with the group's filter, opacity and blend at restore time.
"""
function save_group(canvas,op,paint,radius)
    if op.blend === :source_over && radius == (0,0)
        S.sk_canvas_save_layer_alpha(canvas,C_NULL,round(UInt8,255op.opacity))
    else
        S.sk_paint_set_shader(paint,C_NULL)
        S.sk_paint_set_color(paint,argb(V.Color(1,1,1),op.opacity))
        S.sk_paint_set_blend_mode(paint,desktop_blend(op.blend))
        filter = box_filter(radius)
        try
            S.sk_paint_set_imagefilter(paint,filter)
            S.sk_canvas_save_layer(canvas,C_NULL,paint)
        finally
            S.sk_paint_set_imagefilter(paint,C_NULL)
            filter == C_NULL || S.sk_imagefilter_unref(filter)
        end
    end
    return nothing
end

function _apply_sk_clip!(canvas,target,clip,viewport,node_id)
    clip_transform = viewport*clip.transform
    cached = cached_sk_path!(target,clip.path,clip_transform,clip.winding,nothing,node_id,:device_clip_precision)
    if cached !== nothing
        sk_path,ctx,cty = cached
        if ctx != 0.0 || cty != 0.0
            S.sk_canvas_get_total_matrix(canvas,target.scratch_matrix)
            S.sk_canvas_translate(canvas,Cfloat(ctx),Cfloat(cty))
            try
                S.sk_canvas_clip_path_with_operation(canvas,sk_path,S.SK_CLIP_OP_INTERSECT,true)
            finally
                S.sk_canvas_set_matrix(canvas,target.scratch_matrix)
            end
        else
            S.sk_canvas_clip_path_with_operation(canvas,sk_path,S.SK_CLIP_OP_INTERSECT,true)
        end
    else
        geom = V.OpenGLBackend.device_geometry(clip.path,clip_transform,clip.winding)
        with_path(geom,node_id,:device_clip_precision) do path
            S.sk_canvas_clip_path_with_operation(canvas,path,S.SK_CLIP_OP_INTERSECT,true)
        end
    end
    return nothing
end

"""
    draw_node(canvas, node, viewport, paint, frame, target, candidate, retention, cancelled, radii, driver=DRAW_DRIVER)

Render one prepared semantic operation inside the current Skia canvas state.
"""
draw_node(canvas,node,viewport,paint,frame,target,candidate,retention,cancelled,radii,driver=DRAW_DRIVER) =
    _draw_node(canvas,node,viewport,paint,frame,target,candidate,retention,cancelled,radii,driver,viewport)

function _draw_node(canvas,node,viewport,paint,frame,target,candidate,retention,cancelled,radii,driver,root_viewport)
    V.OpenGLBackend.RasterPages.check_cancelled(cancelled)
    op = node.operation
    level = S.sk_canvas_get_save_count(canvas)
    try
        if op isa V.CompositeGroup
            save_group(canvas,op,paint,get(radii,node.id,(0,0)))
            for clip in op.clips
                _apply_sk_clip!(canvas,target,clip,viewport,node.id)
            end
            child_viewport = (op.offset[1] == 0.0 && op.offset[2] == 0.0) ? viewport :
                viewport * V.Transform2D(1.0,0.0,0.0,1.0,op.offset[1],op.offset[2])
            for child in op.nodes
                _draw_node(canvas,child,child_viewport,paint,frame,target,candidate,retention,cancelled,radii,driver,root_viewport)
            end
            return
        end
        S.sk_canvas_save(canvas)
        state = op.state
        for clip in state.clips
            _apply_sk_clip!(canvas,target,clip,viewport,node.id)
        end
        S.sk_paint_set_blend_mode(paint,op isa V.ClearRegion ? S.SK_BLEND_MODE_CLEAR : desktop_blend(state.blend))
        op isa V.ImageRegion && return draw_image_node(canvas,node,frame,viewport,paint,target,candidate,retention,cancelled,driver)
        stroke = op isa V.StrokePath
        brush = stroke ? state.stroke : state.fill
        op_transform = viewport*state.transform
        requirement = V.OpenGLBackend.outline_precision(op)
        cached_draw = if op isa V.TextRun
            text_path = V._content_text_path(op,frame,node.id,V.DOCUMENT_TEXT_COMMANDS,
                                               target.text_cache,target.outline_cache)
            cached_sk_path!(target,text_path,op_transform,:nonzero,nothing,node.id,requirement)
        elseif stroke
            cached_sk_path!(target,op.path,op_transform,:nonzero,state.stroke_style,node.id,requirement)
        elseif op isa V.ClearRegion
            cached_sk_path!(target,op.rectangle,op_transform,:nonzero,nothing,node.id,requirement)
        else
            cached_sk_path!(target,op.path,op_transform,op.winding,nothing,node.id,requirement)
        end
        tx_shift, ty_shift = cached_draw === nothing ? (0.0, 0.0) : (cached_draw[2], cached_draw[3])
        S.sk_paint_set_shader(paint,C_NULL)
        if op isa V.ClearRegion
            S.sk_paint_set_color(paint,0xff000000)
        elseif brush isa V.LinearGradient
            axis,positions = V.OpenGLBackend.device_gradient(brush,state,viewport,target.size,node.id,root_viewport)
            points = resize!(target.grad_points,2)
            points[1] = S.sk_point_t(Cfloat(axis[1][1] - tx_shift), Cfloat(axis[1][2] - ty_shift))
            points[2] = S.sk_point_t(Cfloat(axis[2][1] - tx_shift), Cfloat(axis[2][2] - ty_shift))
            n_stops = length(brush.stops)
            colors = resize!(target.grad_colors,n_stops)
            grad_pos = resize!(target.grad_positions,n_stops)
            @inbounds for si in 1:n_stops
                colors[si] = argb(brush.stops[si].color,1)
                grad_pos[si] = Cfloat(positions[si])
            end
            shader = checked(S.sk_shader_new_linear_gradient(points,colors,grad_pos,Cint(n_stops),S.SK_TILE_MODE_CLAMP,C_NULL),"gradient")
            try
                S.sk_paint_set_shader(paint,shader)
            finally
                S.sk_shader_unref(shader)
            end
            S.sk_paint_set_color(paint,argb(V.Color(1,1,1),state.opacity))
        else
            S.sk_paint_set_color(paint,argb(brush.color,state.opacity))
        end
        if cached_draw !== nothing
            sk_path, dtx, dty = cached_draw
            (dtx != 0.0 || dty != 0.0) && S.sk_canvas_translate(canvas,Cfloat(dtx),Cfloat(dty))
            S.sk_canvas_draw_path(canvas,sk_path,paint)
        else
            geom = V.OpenGLBackend.node_geometry(node,frame,viewport;
                text_cache=target.text_cache,node_cache=target.node_cache,outline_cache=target.outline_cache)
            with_path(path -> S.sk_canvas_draw_path(canvas,path,paint),geom,node.id,requirement)
        end
    finally
        S.sk_canvas_restore_to_count(canvas,level)
    end
end

"""
    desktop_filter_plan(frame, t)

Resolve physical filter widths and reserve the padded root and worst-case live group scratch.
"""
const EMPTY_RADII = Dict{UInt64,NTuple{2,Int}}()

function desktop_filter_plan(frame,t)
    gl = V.OpenGLBackend
    gl.BoxBlurPlan.has_effect(frame.nodes) || return (;radii=EMPTY_RADII,halo=(0,0),padded=t.size)
    radii = Dict{UInt64,NTuple{2,Int}}()
    halo = gl.BoxBlurPlan.queue_effects!(radii,frame.nodes,t.size,frame.size,gl.BoxBlurPlan.MAX_RADIUS,(0,0))
    padded = t.size .+ 2 .* halo
    if !isempty(radii)
        depth = gl.desktop_group_depth(frame.nodes)
        # One layer and up to two convolution intermediates per open group.
        payload = source_texture_bytes(t,padded)
        Int128(payload)*(1+3Int128(depth)) <= gl.DESKTOP_FILTER_BYTES ||
            V.model_error(:resource_limit,"OpenGL filter scratch exceeds its byte budget")
    end
    return (;radii,halo,padded)
end

"""
    copy_filtered_output!(t, working, halo)

Copy the visible part of the padded device image into the private output texture.
"""
function copy_filtered_output!(t,working,halo)
    image = checked(S.sk_surface_make_image_snapshot(working),"padded filter snapshot")
    try
        canvas = checked(S.sk_surface_get_canvas(t.surface),"filter output canvas")
        S.sk_canvas_clear(canvas,UInt32(0))
        x,y = halo
        w,h = t.size
        source = Ref(S.sk_rect_t(x,y,x+w,y+h))
        destination = Ref(S.sk_rect_t(0,0,w,h))
        nearest = Ref(S.sk_sampling_options_t(0,false,S.sk_cubic_resampler_t(0,0),
                      S.SK_FILTER_MODE_NEAREST,S.SK_MIPMAP_MODE_NONE))
        S.sk_canvas_draw_image_rect(canvas,image,source,destination,nearest,C_NULL,S.SRC_RECT_CONSTRAINT_STRICT)
    finally
        S.sk_image_unref(image)
    end
    return nothing
end

"""
    desktop_damage(t, frame) -> Union{Symbol,NTuple{4,Int}}

Damage between the last recorded frame and `frame` in physical pixels, or
`:full` when the surface cannot safely reuse its pixels and `:unchanged` when
both frames describe identical retained content.
"""
function desktop_damage(t,frame)
    previous = t.last_frame
    isnothing(previous) && return :full
    return V.CPUBackend.frame_damage(previous,frame,t.size,1)
end

"""Copy one physical rectangle of `image` onto the canvas at exact texels."""
function blit_rect!(canvas,image,src,dst)
    s = Ref(S.sk_rect_t(src[1],src[2],src[1]+src[3],src[2]+src[4]))
    d = Ref(S.sk_rect_t(dst[1],dst[2],dst[1]+dst[3],dst[2]+dst[4]))
    nearest = Ref(S.sk_sampling_options_t(0,false,S.sk_cubic_resampler_t(0,0),
                                          S.SK_FILTER_MODE_NEAREST,S.SK_MIPMAP_MODE_NONE))
    S.sk_canvas_draw_image_rect(canvas,image,s,d,nearest,C_NULL,S.SRC_RECT_CONSTRAINT_STRICT)
end

"""Nodes whose painted pixels live entirely inside the copied move rectangle, or paint nothing: the moved window's lowered geometry needs no re-recording for the strips."""
function move_skip_ids(frame,left,top,right,bottom,scale)
    skip = UInt64[]
    sx,sy = scale
    V.foreach_node(frame.nodes) do node
        op = node.operation
        if op isa V.CompositeGroup && isempty(op.nodes)
            push!(skip,node.id)
        else
            b = V.CPUBackend.painted_bounds(op)
            if !isnothing(b) && b[1]*sx >= left && b[2]*sy >= top && b[3]*sx <= right && b[4]*sy <= bottom
                push!(skip,node.id)
            end
        end
    end
    return skip
end

"""Rasterize one damage strip with the skipped sources omitted, as the CPU strip repair does."""
function rasterize_strip!(t,canvas,paint,frame,strip,skip,viewport,scale,candidate,retention,cancelled,radii,driver)
    x,y,w,h = strip
    rect = Ref(S.sk_rect_t(x,y,x+w,y+h))
    S.sk_canvas_save(canvas)
    try
        S.sk_canvas_clip_rect_with_operation(canvas,rect,S.SK_CLIP_OP_INTERSECT,false)
        S.sk_paint_set_antialias(paint,false)
        S.sk_paint_set_blend_mode(paint,S.SK_BLEND_MODE_CLEAR)
        S.sk_canvas_draw_rect(canvas,rect,paint)
        S.sk_paint_set_antialias(paint,true)
        sx,sy = scale
        V.foreach_node(frame.nodes) do node
            node.id in skip && return nothing
            op = node.operation
            if op isa V.ImageRegion
                draw_node(canvas,node,viewport,paint,frame,t,candidate,retention,cancelled,radii,driver)
                return nothing
            end
            b = V.CPUBackend.damage_node_bounds(node,scale)
            (!isnothing(b) && b[1]*sx < x+w && x < b[3]*sx && b[2]*sy < y+h && y < b[4]*sy) || return nothing
            draw_node(canvas,node,viewport,paint,frame,t,candidate,retention,cancelled,radii,driver)
            return nothing
        end
    finally
        S.sk_canvas_restore(canvas)
    end
end

"""
    repair_translation_gl!(t,canvas,paint,frame,region,move,retention,cancelled,radii,driver)

Translate the previously rasterized window instead of re-recording it: copy the
damage/shift intersection straight from a snapshot, reuse background strips over
flat statics-free source pixels, and rasterize the remaining strips with the
moved window's lowered geometry skipped. Mirrors `CPUBackend.repair_translation!`.
Returns `false` when the intersection is empty and the caller must rasterize.
"""
function repair_translation_gl!(t,canvas,paint,frame,region,move,viewport,candidate,retention,cancelled,radii,driver)
    x,y,w,h = region
    sx,sy,sw,sh,dx,dy = first(move,6)
    statics = length(move) >= 7 ? move[7] : ()
    width,height = t.size
    left = max(x,sx+dx,dx)
    top = max(y,sy+dy,dy)
    right = min(x+w,sx+sw+dx,width+dx)
    bottom = min(y+h,sy+sh+dy,height+dy)
    (left >= right || top >= bottom) && return false
    strips = ((x,y,w,top-y),(x,bottom,w,y+h-bottom),(x,top,left-x,bottom-top),(right,top,x+w-right,bottom-top))
    r1 = r2 = r3 = r4 = false
    if !isempty(statics)
        @inline function can_reuse_strip(strip)
            strip[3] > 0 && strip[4] > 0 || return false
            ox,oy = strip[1]-dx,strip[2]-dy
            return ox >= 0 && oy >= 0 && ox+strip[3] <= width && oy+strip[4] <= height &&
                V.CPUBackend.rects_disjoint_from_statics((ox,oy,strip[3],strip[4]),strip,statics)
        end
        r1 = can_reuse_strip(strips[1])
        r2 = can_reuse_strip(strips[2])
        r3 = can_reuse_strip(strips[3])
        r4 = can_reuse_strip(strips[4])
    end
    reusable = (r1,r2,r3,r4)
    scale = (t.size[1]/frame.size[1],t.size[2]/frame.size[2])
    snapshot = checked(S.sk_surface_make_image_snapshot(t.surface),"move source")
    try
        blit_rect!(canvas,snapshot,(left-dx,top-dy,right-left,bottom-top),(left,top,right-left,bottom-top))
        skip = move_skip_ids(frame,left,top,right,bottom,scale)
        for i in eachindex(strips)
            strip = strips[i]
            (strip[3] > 0 && strip[4] > 0) || continue
            if reusable[i]
                blit_rect!(canvas,snapshot,(strip[1]-dx,strip[2]-dy,strip[3],strip[4]),strip)
            else
                rasterize_strip!(t,canvas,paint,frame,strip,skip,viewport,scale,candidate,retention,cancelled,radii,driver)
            end
        end
    finally
        S.sk_image_unref(snapshot)
    end
    return true
end

"""
    record_frame!(t, frame, candidate, retention, cancelled, driver=DRAW_DRIVER)

Draw into the private GPU surface and capture its contents before fence acceptance.
Existing snapshots remain readable even when a later source or draw raises.
Pixels outside the damage rectangle already hold identical content, so a scoped
recording is byte-identical to a full redraw.
"""
function record_frame!(t,frame,candidate,retention,cancelled,driver=DRAW_DRIVER;move=nothing)
    (;radii,halo,padded) = desktop_filter_plan(frame,t)
    working = isempty(radii) ? t.surface : checked(S.sk_surface_make_surface(t.surface,Cint(padded[1]),Cint(padded[2])),
                                                   "padded filter surface")
    try
        canvas = checked(S.sk_surface_get_canvas(working),"canvas")
        paint = checked(S.sk_paint_new(),"paint")
        try
            S.sk_paint_set_antialias(paint,true)
            working == t.surface || S.sk_canvas_translate(canvas,Cfloat(halo[1]),Cfloat(halo[2]))
            viewport = V.Transform2D(t.size[1]/frame.size[1],0,0,t.size[2]/frame.size[2],0,0)
            damage = isempty(radii) ? desktop_damage(t,frame) : :full
            move_scale = (t.size[1]/frame.size[1],t.size[2]/frame.size[2])
            if damage === :full
                S.sk_canvas_clear(canvas,UInt32(0))
                V.foreach_node(frame.nodes) do node
                    draw_node(canvas,node,viewport,paint,frame,t,candidate,retention,cancelled,radii,driver)
                end
            elseif damage isa NTuple{4,Int} && !isnothing(move) && !isnothing(t.last_move) &&
                   (mhint = begin
                        h = V.translation_hint(t.last_move,move,t.size,frame.size)
                        isnothing(h) ? nothing :
                        (h..., [(floor(Int,r[1]*move_scale[1]),floor(Int,r[2]*move_scale[2]),
                                 ceil(Int,(r[1]+r[3])*move_scale[1])-floor(Int,r[1]*move_scale[1]),
                                 ceil(Int,(r[2]+r[4])*move_scale[2])-floor(Int,r[2]*move_scale[2]))
                                for r in move.statics])
                    end; mhint !== nothing) &&
                   repair_translation_gl!(t,canvas,paint,frame,damage,mhint,viewport,candidate,retention,cancelled,radii,driver)
                # The moved window's pixels were translated from the snapshot;
                # only strips outside the copied rectangle were rasterized.
                t.move_blits += 1
            elseif damage !== :unchanged
                # Clear and re-record only the damage rectangle. Image regions
                # always record so page-cache accounting is unchanged; vector and
                # text nodes redraw only when their painted support intersects it.
                # save/restore pairs the clip: clip_rect modifies the current save
                # layer without pushing one, so an unpaired clip would leak onto
                # this surface's persistent canvas and corrupt later frames.
                left,top,w,h = damage
                rect = Ref(S.sk_rect_t(left,top,left+w,top+h))
                S.sk_canvas_save(canvas)
                try
                    S.sk_canvas_clip_rect_with_operation(canvas,rect,S.SK_CLIP_OP_INTERSECT,false)
                    S.sk_paint_set_antialias(paint,false)
                    S.sk_paint_set_blend_mode(paint,S.SK_BLEND_MODE_CLEAR)
                    S.sk_canvas_draw_rect(canvas,rect,paint)
                    S.sk_paint_set_antialias(paint,true)
                    sx,sy = t.size[1]/frame.size[1],t.size[2]/frame.size[2]
                    V.foreach_node(frame.nodes) do node
                        op = node.operation
                        if op isa V.ImageRegion
                            draw_node(canvas,node,viewport,paint,frame,t,candidate,retention,cancelled,radii,driver)
                            return nothing
                        end
                        b = V.CPUBackend.damage_node_bounds(node,(sx,sy))
                        (!isnothing(b) && b[1]*sx < left+w && left < b[3]*sx && b[2]*sy < top+h && top < b[4]*sy) || return nothing
                        draw_node(canvas,node,viewport,paint,frame,t,candidate,retention,cancelled,radii,driver)
                        return nothing
                    end
                finally
                    S.sk_canvas_restore(canvas)
                end
            end
        finally
            S.sk_paint_delete(paint)
        end
        working == t.surface || copy_filtered_output!(t,working,halo)
        candidate.snapshot = checked(S.sk_surface_make_image_snapshot(t.surface),"frame snapshot")
        driver.submit(t.engine,false)
        t.last_frame = frame
        t.last_move = move
    catch
        # A partially recorded surface cannot back the next damage comparison.
        t.last_frame = nothing
        t.last_move = nothing
        rethrow()
    finally
        working == t.surface || S.sk_surface_unref(working)
    end
end

"""
    publish_textures!(t, candidate)

Promote reused pages and retain retired tiled textures after the draw fence signals.
"""
function publish_textures!(t,candidate)
    pages = V.OpenGLBackend.RasterPages
    sizehint!(t.inactive,length(t.inactive)+t.resident_pages)
    if candidate.reused_inactive_pages > 0
        for key in keys(candidate.images)
            key isa pages.TileKey || continue
            pop!(t.inactive,key,nothing)
        end
        t.inactive_bytes -= candidate.reused_inactive_bytes
    end
    for (key,texture) in t.images
        haskey(candidate.images,key) && continue
        if key isa pages.TileKey
            bytes = 4prod(pages.dimensions(key))
            t.inactive[key] = InactivePage(texture,bytes,t.frames)
            t.inactive_bytes += bytes
        else
            S.sk_image_unref(texture)
        end
    end
    empty!(t.images)
    t.images,candidate.images = candidate.images,t.images
    t.resident_bytes,t.resident_pages = candidate.source_bytes,candidate.pages
    return nothing
end

"""
    discard!(item, state, driver=DRAW_DRIVER)

Release candidate resources with the context bound and put a pending token in its terminal state.
"""
function discard!(item,state,driver=DRAW_DRIVER)
    target,candidate = item.target,item.candidate
    for (key,texture) in candidate.images
        haskey(target.images,key) && continue
        key isa V.OpenGLBackend.RasterPages.TileKey && haskey(target.inactive,key) && continue
        S.sk_image_unref(texture)
    end
    empty!(candidate.images)
    candidate.eviction_order = nothing
    candidate.snapshot == C_NULL || S.sk_image_unref(candidate.snapshot)
    candidate.fence == C_NULL || driver.delete_fence(candidate.fence)
    candidate.snapshot = candidate.fence = C_NULL
    item.state = state
    target.pending = nothing
    return nothing
end

"""
    submit_frame!(t, plan; cancelled=Returns(false), request=nothing, driver=DRAW_DRIVER)

Queue one frame on its OpenGL device. An unsuccessful submission rolls back all candidate allocations.
"""
function submit_frame!(t,plan;cancelled=Returns(false),request=nothing,driver=DRAW_DRIVER,move=nothing)
    return V.OpenGLBackend.with_precision_fallback(plan) do candidate
        submit_native_frame!(t,candidate;cancelled,request,driver,move)
    end
end

"""
    submit_desktop_request!(t, backend, request; driver=DRAW_DRIVER)

Stage the latest frame on the OpenGL owner with cooperative source cancellation.
"""
function submit_desktop_request!(t,backend,request;driver=DRAW_DRIVER)
    check_target(t)
    return V.OpenGLBackend.submit_queue_request!(backend,request,t.pending !== nothing) do plan,cancelled,ticket
        submit_frame!(t,plan;cancelled,request=ticket,driver)
    end
end

"""
    submit_native_frame!(t, plan; cancelled, request, driver=DRAW_DRIVER)

Record an admitted native or raster retry candidate under the ordinary device fence.
"""
function submit_native_frame!(t,plan;cancelled,request,driver=DRAW_DRIVER,move=nothing)
    return with_context(t,driver.context) do
        V.OpenGLBackend.RasterPages.check_cancelled(cancelled)
        t.pending === nothing || throw(ArgumentError("OpenGL surface has a pending submission"))
        candidate = PendingDraw(;plan.frame.revision)
        item = V.OpenGLBackend.DesktopSubmission(t,candidate,:recording)
        retention = V.execution_retention(plan)
        t.pending = item
        try
            record_frame!(t,plan.frame,candidate,retention,cancelled,driver;move)
            V.OpenGLBackend.accept_queue_request!(request) do
                candidate.fence = checked(driver.create_fence(),"draw fence")
                driver.flush()
                item.state = :pending
            end
            return item
        catch
            drain_draws!(t,driver)
            discard!(item,:failed,driver)
            rethrow()
        finally
            V.close_retention(retention)
        end
    end
end

"""
    wait_draw_sync(fence, timeout)

Poll or wait on the current context's GL fence for up to `timeout` nanoseconds.
"""
wait_draw_sync(fence,timeout) = ccall((:glClientWaitSync,libGL),Cuint,(Ptr{Cvoid},Cuint,UInt64),fence,0,timeout)

"""
    advance!(item, timeout; driver=DRAW_DRIVER, wait_sync=driver.wait_fence)

Observe a GL fence, publishing its snapshot and texture cache together on completion.
"""
function advance!(item,timeout;driver=DRAW_DRIVER,wait_sync=driver.wait_fence)
    t = item.target
    check_thread(t)
    item.state === :pending || return item.state === :complete
    return with_context(t,driver.context) do
        t.pending === item || throw(ArgumentError("stale OpenGL submission"))
        candidate = item.candidate
        status = wait_sync(candidate.fence,timeout)
        status == 0x911b && return false # GL_TIMEOUT_EXPIRED
        if !(status in (0x911a,0x911c)) # GL_ALREADY_SIGNALED or GL_CONDITION_SATISFIED
            drain_draws!(t,driver)
            discard!(item,:failed,driver)
            error("OpenGL fence wait failed (status $status)")
        end
        publish_textures!(t,candidate)
        t.snapshot,candidate.snapshot = candidate.snapshot,t.snapshot
        t.frames += 1
        t.revision = candidate.revision
        t.committed_upload_bytes += candidate.uploaded_bytes
        discard!(item,:complete,driver)
        return true
    end
end

"""
    cancel_draw!(item; driver=DRAW_DRIVER)

Discard this draw without changing the published frame. Repeated cancellation is harmless.
"""
function cancel_draw!(item;driver=DRAW_DRIVER)
    t = item.target
    check_thread(t)
    item.state === :cancelled && return
    with_context(t,driver.context) do
        item.state === :pending && t.pending === item || throw(ArgumentError("OpenGL submission is $(item.state)"))
        drain_draws!(t,driver)
        discard!(item,:cancelled,driver)
    end
end

"""
    capture(t; driver=DRAW_DRIVER)

Copy the published GPU snapshot into an independently owned top-down RGBA8 image.
"""
function capture(t;driver=DRAW_DRIVER)
    return with_context(t,driver.context) do
        t.snapshot != C_NULL || throw(ArgumentError("OpenGL surface has no completed frame"))
        width,height = t.size
        image = V.Image(width,height)
        info = Ref(S.sk_image_info_t(C_NULL,S.SK_COLOR_TYPE_RGBA_8888,S.SK_ALPHA_TYPE_PREMUL,width,height))
        S.sk_image_read_pixels(t.snapshot,info,image.data,Csize_t(4width),Cint(0),Cint(0),
                               S.SK_IMAGE_CACHING_HINT_DISALLOW) || error("OpenGL snapshot readback failed")
        return image
    end
end

"""
    capture!(t, image; driver=DRAW_DRIVER)

Copy the published GPU snapshot into `image.data`, reusing its storage instead
of allocating a new frame-sized image every presentation.
"""
function capture!(t,image;driver=DRAW_DRIVER)
    return with_context(t,driver.context) do
        t.snapshot != C_NULL || throw(ArgumentError("OpenGL surface has no completed frame"))
        (Int(image.width),Int(image.height)) == t.size ||
            throw(ArgumentError("readback image extent does not match the surface"))
        length(image.data) == 4prod(t.size) ||
            throw(ArgumentError("readback image storage does not match the surface"))
        info = Ref(S.sk_image_info_t(C_NULL,S.SK_COLOR_TYPE_RGBA_8888,S.SK_ALPHA_TYPE_PREMUL,image.width,image.height))
        S.sk_image_read_pixels(t.snapshot,info,image.data,Csize_t(4image.width),Cint(0),Cint(0),
                               S.SK_IMAGE_CACHING_HINT_DISALLOW) || error("OpenGL snapshot readback failed")
        return image
    end
end

include("glx_egl_window.jl")

"""
    CONTEXT_DRIVER

Native context queries and binding operations for both desktop window paths.
"""
const CONTEXT_DRIVER = (;glx_binding,bind_glx,egl_binding,egl_client_api,make_egl_current,egl_error)

"""
    EGL_QUERY_DRIVER

Read drawable and configuration attributes from the borrowed EGL display.
Use the shared context driver to obtain the current EGL error when needed.
"""
const EGL_QUERY_DRIVER = (;context=CONTEXT_DRIVER,
    query_surface=(display,surface,attr,value)->ccall((:eglQuerySurface,libEGL),Cuint,
        (Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),display,surface,attr,value),
    choose_config=(display,attrs,configs,limit,count)->ccall((:eglChooseConfig,libEGL),Cuint,
        (Ptr{Cvoid},Ptr{Cint},Ref{Ptr{Cvoid}},Cint,Ref{Cint}),display,attrs,configs,limit,count),
    config_attribute=(display,config,attr,value)->ccall((:eglGetConfigAttrib,libEGL),Cuint,
        (Ptr{Cvoid},Ptr{Cvoid},Cint,Ref{Cint}),display,config,attr,value))

"""
    EGL_OPEN_DRIVER

Create, bootstrap and release Vellum's private renderer for a borrowed EGL
drawable. The host retains the EGL display, draw and read surfaces.
"""
const EGL_OPEN_DRIVER = (;query=EGL_QUERY_DRIVER,
    create_context=(display,config,share,attrs)->ccall((:eglCreateContext,libEGL),Ptr{Cvoid},
        (Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cint}),display,config,share,attrs),
    destroy_context=(display,context)->ccall((:eglDestroyContext,libEGL),Cuint,
        (Ptr{Cvoid},Ptr{Cvoid}),display,context),
    start_renderer=start_egl_renderer!,release_target=release!)

"""
    DRAW_DRIVER

Driver operations for a native draw. All path recording uses the shared Skia canvas.
"""
const DRAW_DRIVER = (;context=CONTEXT_DRIVER,texture=S.sk_image_texture_from_image,
    submit=S.gr_direct_context_flush_and_submit,release_engine=S.gr_direct_context_unref,
    finish=()->ccall((:glFinish,libGL),Cvoid,()),flush=()->ccall((:glFlush,libGL),Cvoid,()),
    create_fence=()->ccall((:glFenceSync,libGL),Ptr{Cvoid},(Cuint,Cuint),0x9117,0),
    delete_fence=fence->ccall((:glDeleteSync,libGL),Cvoid,(Ptr{Cvoid},),fence),wait_fence=wait_draw_sync)

"""
    EGL_WINDOW_DRIVER

Native drawable, framebuffer and context operations for one borrowed EGL presentation.
"""
const EGL_WINDOW_DRIVER = (;context=CONTEXT_DRIVER,drawable_extent=egl_drawable_extent,
    finish=DRAW_DRIVER.finish,with_backbuffer=with_egl_backbuffer,
    gl_error=()->ccall((:glGetError,libGL),Cuint,()))

end
