"""
    EGL_OPENGL_API

The EGL client API identifier for desktop OpenGL.
"""
const EGL_OPENGL_API = 0x30a2

"""
    egl_binding()

Read the host's current EGL handles without changing its bindings.
"""
function egl_binding()
    return EGLBinding(
        ccall((:eglGetCurrentDisplay,libEGL),Ptr{Cvoid},()),
        ccall((:eglGetCurrentSurface,libEGL),Ptr{Cvoid},(Cint,),0x3059),
        ccall((:eglGetCurrentSurface,libEGL),Ptr{Cvoid},(Cint,),0x305a),
        ccall((:eglGetCurrentContext,libEGL),Ptr{Cvoid},()))
end

"""
    egl_client_api()

Return the EGL client API selected on the current thread.
"""
egl_client_api() = ccall((:eglQueryAPI,libEGL),Cuint,())

"""
    make_egl_current(display,draw,read,context)

Set the current EGL binding and return the driver's success flag.
"""
make_egl_current(display,draw,read,context) =
    ccall((:eglMakeCurrent,libEGL),Cuint,(Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid},Ptr{Cvoid}),display,draw,read,context)

"""
    egl_error()

Read and clear the current thread's EGL error code.
"""
egl_error() = ccall((:eglGetError,libEGL),Cint,())

"""
    current_egl_binding(driver=CONTEXT_DRIVER)

Check the thread-local EGL API and require live draw and read surfaces.
"""
function current_egl_binding(driver=CONTEXT_DRIVER)
    driver.egl_client_api() == EGL_OPENGL_API ||
        throw(ArgumentError("bind the EGL desktop OpenGL API before opening or using a window target"))
    host = driver.egl_binding()
    all(!=(C_NULL),(host.display,host.draw,host.read,host.context)) ||
        throw(ArgumentError("an EGL OpenGL context with current draw and read surfaces is required"))
    return host
end

"""
    require_egl_window(t,driver=CONTEXT_DRIVER)

Check that the host's original context and both drawables are current on the
owner thread.
"""
function require_egl_window(t,driver=CONTEXT_DRIVER)
    check_thread(t)
    t.display != C_NULL || throw(ArgumentError("OpenGL target is closed"))
    window = t.window
    window !== nothing || throw(ArgumentError("OpenGL target does not borrow an EGL drawable"))
    current_egl_binding(driver) == window.host ||
        throw(ArgumentError("the original EGL OpenGL context and draw and read surfaces must be current"))
    return window
end

"""
    bind_egl(display,draw,read,context,driver=CONTEXT_DRIVER)

Bind the selected EGL context, reporting the EGL failure code on error.
"""
function bind_egl(display,draw,read,context,driver=CONTEXT_DRIVER)
    driver.make_egl_current(display,draw,read,context) != 0 || egl_failure("bind EGL context",driver)
    return nothing
end

"""
    egl_failure(operation,driver=CONTEXT_DRIVER)

Raise a driver error for the immediately preceding failed EGL call.
"""
function egl_failure(operation,driver=CONTEXT_DRIVER)
    status = driver.egl_error()
    error("could not $operation (EGL error 0x$(string(status;base=16)))")
end

"""
    with_egl_context(f,t,driver=CONTEXT_DRIVER)

Run with a private context on the borrowed drawable and restore the host
bindings.
"""
function with_egl_context(f,t,driver=CONTEXT_DRIVER)
    host = require_egl_window(t,driver).host
    bind_egl(host.display,host.draw,host.draw,t.context,driver)
    try
        return f()
    finally
        bind_egl(host.display,host.draw,host.read,host.context,driver)
    end
end

"""
    egl_surface_value(host, attribute, driver=EGL_QUERY_DRIVER)

Read an integer attribute from the host's draw surface. A failed query
reports the driver's EGL error.
"""
function egl_surface_value(host,attribute,driver=EGL_QUERY_DRIVER)
    value = Ref{Cint}()
    driver.query_surface(host.display,host.draw,attribute,value) != 0 ||
        egl_failure("query EGL drawable",driver.context)
    return Int(value[])
end

"""
    egl_config(host, driver=EGL_QUERY_DRIVER)

Find the framebuffer configuration whose ID matches the borrowed drawable.
Require exactly one non-null configuration.
"""
function egl_config(host,driver=EGL_QUERY_DRIVER)
    id = egl_surface_value(host,0x3028,driver)
    config = Ref{Ptr{Cvoid}}(C_NULL)
    count = Ref{Cint}()
    driver.choose_config(host.display,Cint[0x3028,id,0x3038],config,1,count) != 0 ||
        egl_failure("locate EGL drawable configuration",driver.context)
    count[] == 1 && config[] != C_NULL ||
        throw(ArgumentError("the EGL drawable's configuration is unavailable"))
    return config[]
end

"""
    egl_config_value(window, attribute, driver=EGL_QUERY_DRIVER)

Read one numeric attribute from the borrowed drawable's configuration.
Report the EGL error when the configuration query fails.
"""
function egl_config_value(window,attribute,driver=EGL_QUERY_DRIVER)
    value = Ref{Cint}()
    driver.config_attribute(window.host.display,window.config,attribute,value) != 0 ||
        egl_failure("query EGL configuration",driver.context)
    return value[]
end

"""
    egl_proc(::Ptr{Cvoid},name::Cstring)

Resolve an OpenGL function through EGL's dispatch table.
"""
egl_proc(::Ptr{Cvoid},name::Cstring) = ccall((:eglGetProcAddress,libEGL),Ptr{Cvoid},(Cstring,),name)

"""
    egl_extension(name)

Resolve an EGL extension entry point without requiring an exported dispatch
symbol.
"""
egl_extension(name) = ccall((:eglGetProcAddress,libEGL),Ptr{Cvoid},(Cstring,),name)

"""
    match_egl_device(t, selector; extension=egl_extension, drm_root="/sys/class/drm")

Validate the requested vendor or exact PCI pair against the host EGL device.
An exact pair requires Linux EGL device queries and the DRM device's sysfs
identity. Prefer the render node and fall back to the primary node when needed.
"""
function match_egl_device(t,selector;extension=egl_extension,drm_root="/sys/class/drm")
    selector === :auto && return
    selector isa Symbol && return match_vendor(t,selector)
    query = extension("eglQueryDisplayAttribEXT")
    query_string = extension("eglQueryDeviceStringEXT")
    device = Ref{Int}()
    Sys.islinux() && query != C_NULL && query_string != C_NULL &&
        ccall(query,Cuint,(Ptr{Cvoid},Cint,Ref{Int}),t.display,0x322c,device) != 0 ||
        throw(ArgumentError("the EGL driver cannot identify its device by PCI ID"))
    for attribute in (0x3377,0x3233) # Prefer the DRM render node, then the primary node.
        node = ccall(query_string,Cstring,(Ptr{Cvoid},Cint),Ptr{Cvoid}(device[]),attribute)
        node == C_NULL && continue
        path = joinpath(drm_root,basename(unsafe_string(node)),"device")
        vendor,product = joinpath(path,"vendor"),joinpath(path,"device")
        isfile(vendor) && isfile(product) || continue
        ids = (V.OpenGLBackend.pci_id(vendor),V.OpenGLBackend.pci_id(product))
        ids == selector || throw(ArgumentError("the EGL OpenGL device does not match PCI selector $selector"))
        return
    end
    throw(ArgumentError("the EGL driver cannot identify its device by PCI ID"))
end

"""
    ASSEMBLE_GL_INTERFACE

LLVM call to Skia returning its one-pointer, nontrivial `sk_sp` through a C++
result slot.
"""
const ASSEMBLE_GL_INTERFACE = if Base.libllvm_version < v"17"
    """
    %fn = inttoptr i64 %0 to void ({i8*}*, i8*, i8*)*
    %out = inttoptr i64 %1 to {i8*}*
    %loader = inttoptr i64 %2 to i8*
    call void %fn({i8*}* sret({i8*}) %out, i8* null, i8* %loader)
    ret void
    """
else
    """
    %fn = inttoptr i64 %0 to ptr
    %out = inttoptr i64 %1 to ptr
    %loader = inttoptr i64 %2 to ptr
    call void %fn(ptr sret({ptr}) %out, ptr null, ptr %loader)
    ret void
    """
end

"""
    assemble_ganesh_interface(loader)

Create an owned Skia desktop GL interface using the bound context and native
procedure lookup callback. The caller releases the reference.
"""
function assemble_ganesh_interface(loader)
    handle = Libdl.dlopen(S.libskia)
    try
        assemble = Libdl.dlsym(handle,:_Z28GrGLMakeAssembledGLInterfacePvPFPFvvES_PKcE)
        result = Ref{Ptr{S.gr_glinterface_t}}(C_NULL)
        GC.@preserve result begin
            slot = Base.unsafe_convert(Ptr{Ptr{S.gr_glinterface_t}},result)
            Base.llvmcall(ASSEMBLE_GL_INTERFACE,Cvoid,Tuple{UInt64,UInt64,UInt64},
                          UInt64(UInt(assemble)),UInt64(UInt(slot)),UInt64(UInt(loader)))
        end
        # The single sk_sp reference transfers to the caller and is released by initialize_engine!.
        return result[]
    finally
        Libdl.dlclose(handle)
    end
end

"""
    egl_ganesh_interface()

Create an owned Skia desktop GL interface with EGL procedure lookup.
"""
egl_ganesh_interface() = assemble_ganesh_interface(@cfunction(egl_proc,Ptr{Cvoid},(Ptr{Cvoid},Cstring)))

"""
    EGL_FRAMEBUFFER_DRIVER

Skia operations for scoped wrappers around borrowed and private framebuffers.
"""
const EGL_FRAMEBUFFER_DRIVER = (;wrap_target=GLX_OPEN_DRIVER.wrap_target,
    wrap_surface=S.sk_surface_new_backend_render_target,unref_surface=GLX_OPEN_DRIVER.unref_surface,
    delete_target=S.gr_backendrendertarget_delete)

"""
    with_egl_render_target(f, t, extent, framebuffer, format, color, samples, stencil, driver=EGL_FRAMEBUFFER_DRIVER)

Wrap one framebuffer for a callback. Release the Skia surface and backend
wrapper on every exit.
"""
function with_egl_render_target(f,t,extent,framebuffer,format,color,samples,stencil,driver=EGL_FRAMEBUFFER_DRIVER)
    info = Ref(S.gr_gl_framebufferinfo_t(framebuffer,format,false))
    target = checked(driver.wrap_target(Cint(extent[1]),Cint(extent[2]),samples,stencil,info),
                     "EGL framebuffer wrapper")
    try
        surface = checked(driver.wrap_surface(t.engine,target,
            S.GR_SURFACE_ORIGIN_BOTTOM_LEFT,color,C_NULL,C_NULL),"EGL framebuffer surface")
        try
            return f(surface)
        finally
            driver.unref_surface(surface)
        end
    finally
        driver.delete_target(target)
    end
end

"""
    EGL_BOOTSTRAP_DRIVER

Create and retire the temporary GL renderbuffer and framebuffer that Skia
uses to allocate the retained offscreen texture.
"""
const EGL_BOOTSTRAP_DRIVER = (;framebuffer=EGL_FRAMEBUFFER_DRIVER,make_surface=GLX_OPEN_DRIVER.make_surface,
    generate_framebuffers=(count,ids)->ccall((:glGenFramebuffers,libGL),Cvoid,(Cint,Ref{Cuint}),count,ids),
    generate_renderbuffers=(count,ids)->ccall((:glGenRenderbuffers,libGL),Cvoid,(Cint,Ref{Cuint}),count,ids),
    bind_renderbuffer=(target,id)->ccall((:glBindRenderbuffer,libGL),Cvoid,(Cuint,Cuint),target,id),
    renderbuffer_storage=(target,format,w,h)->ccall((:glRenderbufferStorage,libGL),Cvoid,
        (Cuint,Cuint,Cint,Cint),target,format,w,h),
    bind_framebuffer=(target,id)->ccall((:glBindFramebuffer,libGL),Cvoid,(Cuint,Cuint),target,id),
    framebuffer_renderbuffer=(target,attachment,kind,id)->ccall((:glFramebufferRenderbuffer,libGL),Cvoid,
        (Cuint,Cuint,Cuint,Cuint),target,attachment,kind,id),
    framebuffer_status=target->ccall((:glCheckFramebufferStatus,libGL),Cuint,(Cuint,),target),
    delete_framebuffers=(count,ids)->ccall((:glDeleteFramebuffers,libGL),Cvoid,(Cint,Ref{Cuint}),count,ids),
    delete_renderbuffers=(count,ids)->ccall((:glDeleteRenderbuffers,libGL),Cvoid,(Cint,Ref{Cuint}),count,ids),
    reset=S.gr_direct_context_reset)

"""
    make_egl_offscreen(t, driver=EGL_BOOTSTRAP_DRIVER)

Bootstrap a texture-backed RGBA8 surface independently of the drawable's format
and extent.
"""
function make_egl_offscreen(t,driver=EGL_BOOTSTRAP_DRIVER)
    framebuffer,buffer = Ref{Cuint}(0),Ref{Cuint}(0)
    try
        driver.generate_framebuffers(1,framebuffer)
        driver.generate_renderbuffers(1,buffer)
        framebuffer[] != 0 && buffer[] != 0 || error("OpenGL could not allocate a bootstrap framebuffer")
        driver.bind_renderbuffer(0x8d41,buffer[])
        driver.renderbuffer_storage(0x8d41,0x8058,1,1)
        driver.bind_framebuffer(0x8d40,framebuffer[])
        driver.framebuffer_renderbuffer(0x8d40,0x8ce0,0x8d41,buffer[])
        driver.framebuffer_status(0x8d40) == 0x8cd5 ||
            error("OpenGL RGBA8 bootstrap framebuffer is incomplete")
        return with_egl_render_target(t,(1,1),framebuffer[],0x8058,
                                      S.SK_COLOR_TYPE_RGBA_8888,Cint(0),Cint(0),driver.framebuffer) do surface
            checked(driver.make_surface(surface,Cint(t.size[1]),Cint(t.size[2])),"EGL offscreen texture")
        end
    finally
        driver.delete_framebuffers(1,framebuffer)
        driver.delete_renderbuffers(1,buffer)
        driver.reset(t.engine)
    end
end

"""
    start_egl_renderer!(target, device)

Initialize Skia and the retained offscreen surface while the private EGL
context is current. The target owns any resources allocated before failure.
"""
function start_egl_renderer!(target,device)
    initialize_engine!(target,egl_ganesh_interface(),()->match_egl_device(target,device))
    target.surface = make_egl_offscreen(target)
    return nothing
end

"""
    open_egl_window(size, device; source_cache_bytes, page_cache_slots, driver=EGL_OPEN_DRIVER)

Allocate a private renderer on the caller's desktop EGL display and drawable.
Restore its original current binding on return. Release any private context
and partially initialized renderer when opening fails.
"""
function open_egl_window(size,device;source_cache_bytes=V.OpenGLBackend.DESKTOP_SOURCE_CACHE_BYTES,
                         page_cache_slots=V.OpenGLBackend.RasterPages.STREAM_SLOTS,driver=EGL_OPEN_DRIVER)
    host = current_egl_binding(driver.query.context)
    config = egl_config(host,driver.query)
    t = Target(size,host.display,source_cache_bytes,page_cache_slots;window=EGLWindow(host,config,(0,0),0,0,0,0,0),
               extent=V.OpenGLBackend.MAX_WINDOW_EXTENT)
    attributes = Cint[0x3098,3,0x30fb,3,0x30fd,1,0x3038] # OpenGL 3.3 core
    t.context = driver.create_context(host.display,config,C_NULL,attributes)
    t.context != C_NULL || egl_failure("create private EGL OpenGL context",driver.query.context)
    try
        with_context(t,driver.query.context) do
            driver.start_renderer(t,device)
        end
        return t
    catch
        driver.release_target(t)
        rethrow()
    end
end

"""
    release_egl!(t, driver=EGL_OPEN_DRIVER)

Destroy the private EGL context. The window retains its host handles. Keep
the target's handles available for retry when the driver reports failure.
"""
function release_egl!(t,driver=EGL_OPEN_DRIVER)
    driver.destroy_context(t.display,t.context) != 0 ||
        egl_failure("destroy private EGL context",driver.query.context)
    t.context = t.display = C_NULL
    return nothing
end

"""
    egl_framebuffer_format(window, driver=EGL_QUERY_DRIVER)

Map the host's normalized RGB(A) channel widths to the OpenGL framebuffer
format and Skia color type. Reject unsupported layouts before drawing.
"""
function egl_framebuffer_format(window,driver=EGL_QUERY_DRIVER)
    red,green,blue,alpha = map(key->egl_config_value(window,key,driver),(0x3024,0x3023,0x3022,0x3021))
    (red,green,blue) == (8,8,8) && alpha in (0,8) && return (0x8058,S.SK_COLOR_TYPE_RGBA_8888)
    (red,green,blue,alpha) == (5,6,5,0) && return (0x8d62,S.SK_COLOR_TYPE_RGB_565)
    (red,green,blue) == (10,10,10) && alpha in (0,2) && return (0x8059,S.SK_COLOR_TYPE_RGBA_1010102)
    throw(ArgumentError("unsupported EGL drawable color format ($red, $green, $blue, $alpha)"))
end

"""
    with_egl_backbuffer(f, t, extent; query=EGL_QUERY_DRIVER, framebuffer=EGL_FRAMEBUFFER_DRIVER, submit=S.gr_direct_context_flush_and_submit)

Wrap the default framebuffer and drain its GPU work before releasing the
wrapper.
"""
function with_egl_backbuffer(f,t,extent;query=EGL_QUERY_DRIVER,framebuffer=EGL_FRAMEBUFFER_DRIVER,
                             submit=S.gr_direct_context_flush_and_submit)
    window = t.window
    format,color = egl_framebuffer_format(window,query)
    samples,stencil = map(key->egl_config_value(window,key,query),(0x3031,0x3026))
    return with_egl_render_target(t,extent,0,format,color,samples,stencil,framebuffer) do surface
        try
            return f(surface)
        finally
            submit(t.engine,true)
        end
    end
end

"""
    EGL_SNAPSHOT_DRIVER

Skia canvas operations for fitting one completed texture into a borrowed window.
"""
const EGL_SNAPSHOT_DRIVER = (;canvas=S.sk_surface_get_canvas,clear=S.sk_canvas_clear,draw_image=S.sk_canvas_draw_image_rect)

"""
    present_egl_snapshot!(t, surface, rect, driver=EGL_SNAPSHOT_DRIVER)

Draw the completed texture into the fitted region of the host's EGL
framebuffer.
"""
function present_egl_snapshot!(t,surface,rect,driver=EGL_SNAPSHOT_DRIVER)
    canvas = checked(driver.canvas(surface),"EGL window canvas")
    driver.clear(canvas,0xff000000)
    source = Ref(S.sk_rect_t(0,0,t.size...))
    destination = Ref(S.sk_rect_t(rect.x,rect.y,rect.x+rect.width,rect.y+rect.height))
    sampling = Ref(S.sk_sampling_options_t(0,false,S.sk_cubic_resampler_t(0,0),
                   S.SK_FILTER_MODE_LINEAR,S.SK_MIPMAP_MODE_NONE))
    driver.draw_image(canvas,t.snapshot,source,destination,sampling,C_NULL,S.SRC_RECT_CONSTRAINT_STRICT)
    return nothing
end

"""
    egl_drawable_extent(host)

Read the physical extent currently acknowledged by EGL.
"""
egl_drawable_extent(host) = map(key->egl_surface_value(host,key),(0x3057,0x3056))

"""
    draw_egl_window!(t,extent,refresh;present=present_egl_snapshot!,driver=EGL_WINDOW_DRIVER)

Draw the last published snapshot through a scoped wrapper at the acknowledged
extent.
"""
function draw_egl_window!(t,extent,refresh;present=present_egl_snapshot!,driver=EGL_WINDOW_DRIVER)
    window = require_egl_window(t,driver.context)
    if any(iszero,extent)
        window.frame = 0
        return :suspended
    end
    if extent != driver.drawable_extent(window.host)
        window.frame = 0
        return :transition
    end
    t.pending === nothing || return :busy
    t.snapshot != C_NULL || throw(ArgumentError("OpenGL surface has no completed frame"))
    !refresh && window.frame == t.frames && window.extent == extent && return :unchanged
    rect = V.VulkanBackend.fitted_rect(t.size,extent)
    # An interrupted draw may have overwritten part of the back buffer.
    window.frame = 0
    started = time_ns()
    # The host and private contexts do not share command queues. Finish prior
    # writes before drawing and complete the private draw before the host can swap.
    driver.finish()
    presented = with_context(t,driver.context) do
        extent == driver.drawable_extent(window.host) || return false
        driver.with_backbuffer(t,extent) do surface
            present(t,surface,rect)
        end
        status = driver.gl_error()
        iszero(status) || error("EGL window draw failed (OpenGL error 0x$(string(status;base=16)))")
        return true
    end
    presented && extent == driver.drawable_extent(window.host) || return :transition
    window.extent = extent
    window.frame = t.frames
    window.draws += 1
    window.revision = t.revision
    window.transfer_bytes += 4rect.width*rect.height
    window.enqueue_ns = time_ns()-started
    return :drawn
end

"""
    egl_window_statistics(t,driver=CONTEXT_DRIVER)

Describe successful back-buffer draws without submitting GPU work.
"""
function egl_window_statistics(t,driver=CONTEXT_DRIVER)
    window = require_egl_window(t,driver)
    width,height = window.extent
    return (;window.draws,window.revision,width=UInt64(width),height=UInt64(height),
            window.transfer_bytes,window.enqueue_ns,fence_tracked=false)
end
