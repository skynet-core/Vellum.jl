"""Create a CPU-owned Skia image with the same lifetime API as a retained GPU page."""
function glx_test_page(skia)
    bytes = fill(UInt8(255),4*4*4)
    info = Ref(skia.sk_image_info_t(C_NULL,skia.SK_COLOR_TYPE_RGBA_8888,skia.SK_ALPHA_TYPE_PREMUL,4,4))
    storage = skia.sk_data_new_with_copy(bytes,Csize_t(length(bytes)))
    storage != C_NULL || error("could not allocate test page storage")
    try
        page = skia.sk_image_new_raster_data(info,storage,Csize_t(16))
        page != C_NULL || error("could not create test page")
        return page
    finally
        skia.sk_data_unref(storage)
    end
end

"""Exercise source-cache admission, failed reads, promotion and retirement without a GPU."""
function test_glx_cache_contract(ext)
    gl = Vellum.OpenGLBackend
    pages = gl.RasterPages
    t = ext.Target((8,8),C_NULL,192,3)
    t.texture_side = 16
    meta = Vellum.ImageMetadata(4,4;storage=:tiled)
    a,b,c,d = [pages.TileKey(Vellum.RasterReference(7,i,1,meta),0,0) for i in 1:4]
    try
        t.images[a] = glx_test_page(ext.S)
        t.resident_pages,t.resident_bytes = 1,64
        t.inactive[b] = ext.InactivePage(glx_test_page(ext.S),64,2)
        t.inactive[c] = ext.InactivePage(glx_test_page(ext.S),64,1)
        t.inactive_bytes = 128
        candidate = ext.PendingDraw(revision=UInt64(2))
        item = gl.DesktopSubmission(t,candidate,:recording)
        t.pending = item
        never_load() = error("resident page was read again")
        @test ext.resident_texture!(never_load,t,candidate,a,(4,4),Returns(false)) == t.images[a]
        @test ext.resident_texture!(never_load,t,candidate,c,(4,4),Returns(false)) == t.inactive[c].texture
        @test ext.resident_texture!(never_load,t,candidate,c,(4,4),Returns(false)) == t.inactive[c].texture
        @test candidate.source_bytes == 128 && candidate.reused_inactive_bytes == 64
        @test_throws "byte budget" ext.reserve_source_texture!(t,candidate,65,false)
        t.page_cache_slots = 2
        @test_throws "page slot budget" ext.reserve_source_texture!(t,candidate,64,true)
        t.page_cache_slots = 3
        @test_throws "injected source read failure" ext.resident_texture!(t,candidate,d,(4,4),Returns(false)) do
            error("injected source read failure")
        end
        @test !haskey(t.inactive,b) && t.inactive_bytes == 64
        @test haskey(t.inactive,c) && haskey(t.images,a)
        @test t.resident_pages == 1 && t.resident_bytes == 64
        @test candidate.uploaded_bytes == candidate.uploaded_pages == 0
        ext.discard!(item,:failed)
        @test t.pending === nothing && item.state === :failed && isempty(candidate.images)
        @test ext.advance!(item,UInt64(0)) === false
        @test ext.S.sk_image_get_width(t.images[a]) == ext.S.sk_image_get_width(t.inactive[c].texture) == 4

        next = ext.PendingDraw(revision=UInt64(3))
        retained = ext.resident_texture!(never_load,t,next,c,(4,4),Returns(false))
        ext.publish_textures!(t,next)
        @test t.images[c] == retained && !haskey(t.inactive,c)
        @test haskey(t.inactive,a) && t.inactive_bytes == 64
        @test t.resident_pages == 1 && t.resident_bytes == 64
        @test isempty(next.images)
        @test ext.S.sk_image_get_width(t.images[c]) == 4
    finally
        foreach(ext.S.sk_image_unref,values(t.images))
        foreach(page->ext.S.sk_image_unref(page.texture),values(t.inactive))
    end
end

"""Reject unavailable GLX targets and qualify texture and blur admission before device work."""
function test_glx_admission(ext)
    @test_throws "extent must be positive" ext.open_target((0,4),:auto)
    @test_throws "exceeds the GLX ABI" ext.open_target((Int64(typemax(Cint))+1,1),:auto)
    withenv("DISPLAY"=>nothing) do
        @test_throws "accessible X11 display" ext.open_target((4,4),:auto)
    end
    t = ext.Target((8,8),C_NULL,192,3)
    @test_throws "target is closed" ext.desktop_limits(t)
    @test ext.release!(t) === nothing
    owner = t.owner
    t.owner = owner+1
    @test_throws "another thread" ext.check_target(t)
    t.owner = owner
    t.vendor = "ATI Technologies"
    @test ext.match_device(t,0,:auto) === nothing
    @test ext.match_device(t,0,:amd)
    @test_throws "reports vendor" ext.match_device(t,0,:intel)
    t.texture_side = Int(typemax(Cint))
    @test_throws "exceeds addressable bytes" ext.source_texture_bytes(t,(t.texture_side,t.texture_side))
    t.texture_side = 16
    frame = drawing(size=(8,8)) do edit
        with_group(edit;effect=BoxBlur(2,3)) do group
            rectangle!(group,0,0,8,8;fill=Solid(1,0,0))
        end
    end
    filter = ext.desktop_filter_plan(frame,t)
    @test filter.halo == (2,3)
    @test filter.padded == (12,14)
    t.texture_side = 8
    @test_throws "exceeds the texture dimensions" ext.desktop_filter_plan(frame,t)
end

"""
    glx_open_fixture(ext, failure)

Return a GLX driver substitute with deterministic native handles, live
configuration and vendor storage, and a log of released resources.
"""
function glx_open_fixture(ext,failure)
    display,config,context,interface,engine,target,draw_surface,texture =
        [Ptr{Cvoid}(UInt(id)) for id in 10:17]
    config_list = [config]
    vendor,renderer = "Fixture AMD", "Fixture raster renderer"
    released = Symbol[]
    current = Ref(false)
    drawable = Culong(2)
    with_current = function (body,t)
        @test t.context == context && t.drawable == drawable && !current[]
        failure === :bind && error("scripted GLX bind failed")
        current[] = true
        try
            return body()
        finally
            current[] = false
        end
    end
    read_integer = function (name,out)
        @test current[]
        if name == 0x0d3a
            out .= failure === :viewport ? (4,24) : (64,24)
        else
            out[] = name == 0x0d33 ? 48 : name == 0x84e8 ? 32 : 8
        end
        return nothing
    end
    gpu = (read_string=name->begin
                @test current[]
                failure === :vendor && return C_NULL
                return Cstring(pointer(name == 0x1f00 ? vendor : renderer))
            end,
           limits=t->ext.query_render_limits!(t,read_integer),
           make=handle->begin
                @test handle == interface && current[]
                failure === :engine ? C_NULL : engine
            end,
           unref=handle->(@test handle == interface && current[]; push!(released,:interface)))
    driver = (
        open_display=()->failure === :display ? C_NULL : display,
        default_screen=actual->(@test actual == display; 3),
        choose_config=(actual,screen,attributes,count)->begin
            @test actual == display && screen == 3
            @test attributes == Cint[0x8010,4,0x8011,1,5,0,8,8,9,8,10,8,11,8,13,8,0]
            count[] = failure === :empty_configs ? 0 : 1
            failure === :configs ? C_NULL : pointer(config_list)
        end,
        free_configs=configs->(@test configs == pointer(config_list); push!(released,:configs)),
        config_attribute=(actual,selected,key,limit)->begin
            @test actual == display && selected == config && key in (0x8016,0x8017)
            limit[] = key == 0x8016 ? (failure === :size ? 4 : 0) : 64
            failure === :config_limit ? 1 : 0
        end,
        create_context=(actual,selected)->begin
            @test actual == display && selected == config
            failure === :context ? C_NULL : context
        end,
        create_pbuffer=(actual,selected,attrs)->begin
            @test actual == display && selected == config
            @test attrs == Cint[0x8041,8,0x8040,6,0x801c,1,0]
            failure === :pbuffer ? Culong(0) : drawable
        end,
        query_drawable=(actual,buffer,key,result)->begin
            @test actual == display && buffer == drawable
            failure === :extent || (result[] = key == 0x801d ? 8 : 6)
        end,
        with_context=with_current,interface=()->failure === :interface ? C_NULL : interface,
        initialize_engine=(t,handle,check)->ext.initialize_engine!(t,handle,check,gpu),
        match_device=(t,screen,selector)->begin
            @test screen == 3 && current[]
            ext.match_vendor(t,failure === :selector ? :intel : selector)
        end,
        read_integer,
        wrap_target=(w,h,samples,stencil,info)->begin
            @test (w,h,samples,stencil) == (8,6,0,8) && current[]
            @test info[] === ext.S.gr_gl_framebufferinfo_t(0,0x8058,false)
            failure === :target ? C_NULL : target
        end,
        wrap_surface=t->begin
            @test t.target == target && t.engine == engine && current[]
            failure === :drawable_surface ? C_NULL : draw_surface
        end,
        make_surface=(surface,w,h)->begin
            @test surface == draw_surface && (w,h) == (8,6) && current[]
            failure === :texture ? C_NULL : texture
        end,
        unref_surface=surface->(@test surface == draw_surface && current[]; push!(released,:temporary_surface)),
        release_renderer=t->(@test current[] && t.engine == engine; push!(released,:renderer)),
        destroy_pbuffer=(actual,buffer)->(@test actual == display && buffer == drawable; push!(released,:pbuffer)),
        destroy_context=(actual,handle)->(@test actual == display && handle == context; push!(released,:context)),
        close_display=actual->(@test actual == display && !current[]; push!(released,:display)))
    return (;driver,released,config_list,vendor,renderer,texture)
end

"""
    test_glx_startup(ext)

Exercise successful acquisition and rollback at each native startup boundary.
Keep configuration storage reachable through every scripted native call.
"""
function test_glx_startup(ext)
    window = [:configs,:pbuffer,:context,:display]
    interface = [:configs,:interface,:pbuffer,:context,:display]
    ganesh = [:configs,:interface,:renderer,:pbuffer,:context,:display]
    fully_opened = [:configs,:interface,:temporary_surface,:renderer,:pbuffer,:context,:display]
    failures = (
        (:display,"accessible X11 display",Symbol[]),
        (:configs,"framebuffer configurations",[:display]),
        (:empty_configs,"no GLX RGBA8",[:configs,:display]),
        (:config_limit,"pbuffer limit",[:configs,:display]),
        (:size,"extent exceeds the GLX pbuffer limit",[:configs,:display]),
        (:context,"GLX context",[:configs,:display]),
        (:pbuffer,"create GLX pbuffer",[:configs,:context,:display]),
        (:extent,"allocate the requested GLX extent",window),
        (:bind,"scripted GLX bind failed",window),
        (:interface,"GL interface",window),
        (:vendor,"vendor string",interface),
        (:selector,"reports vendor",interface),
        (:viewport,"exceeds the device limits",interface),
        (:engine,"Skia GL context",interface),
        (:target,"GL render target",ganesh),
        (:drawable_surface,"GL drawing surface",ganesh),
        (:texture,"offscreen texture",fully_opened))
    for (stage,message,order) in failures
        fixture = glx_open_fixture(ext,stage)
        GC.@preserve fixture @test_throws message ext.open_target((8,6),:amd;fixture.driver)
        @test fixture.released == order
    end
    fixture = glx_open_fixture(ext,:none)
    GC.@preserve fixture begin
        t = ext.open_target((8,6),:amd;fixture.driver)
        @test ext.desktop_limits(t) == (extent=(32,24),max_texture_side=48)
        @test t.vendor == fixture.vendor && t.renderer == fixture.renderer
        @test t.surface == fixture.texture
        @test fixture.released == [:configs,:interface,:temporary_surface]
        ext.release!(t,fixture.driver)
        @test t.display == t.context == C_NULL && t.drawable == 0
        @test ext.release!(t,fixture.driver) === nothing
        @test fixture.released == fully_opened
    end
end

"""Record the GLX renderer attributes queried by the scripted C entry point."""
const TEST_GLX_DEVICE_KEYS = Cint[]
"""Select one renderer attribute to reject, or zero to return both PCI IDs."""
const TEST_GLX_DEVICE_FAILURE = Ref(Cint(0))

"""
    test_glx_device_integer(attribute, output)

Write the fixture's PCI vendor or renderer ID through the native GLX ABI.
"""
function test_glx_device_integer(attribute,output)
    push!(TEST_GLX_DEVICE_KEYS,attribute)
    attribute == TEST_GLX_DEVICE_FAILURE[] && return Cint(0)
    unsafe_store!(output,attribute == 0x8183 ? Cuint(0x1002) : Cuint(0x1234))
    return Cint(1)
end

"""
    test_glx_device_routing(ext)

Require a complete PCI match before accepting the native context. Verify
the Skia assembly callback is used only when the native constructor
returns a null interface.
"""
function test_glx_device_routing(ext)
    t = glx_context_fixture(ext).t
    t.vendor = "Mesa ATI Technology"
    PCI = (UInt32(0x1002),UInt32(0x1234))
    desktop = Vector{UInt8}(codeunits("GLX_ARB_create_context GLX_MESA_query_renderer\0"))
    absent = Vector{UInt8}(codeunits("GLX_MESA_query_renderer_extra\0"))
    selected = Ref(:desktop)
    calls = Symbol[]
    query = @cfunction(test_glx_device_integer,Cint,(Cint,Ptr{Cuint}))
    function extensions(display,screen)
        @test display == t.display && screen == 3
        push!(calls,:extensions)
        selected[] === :null_extensions && return Cstring(C_NULL)
        return Cstring(pointer(selected[] === :uncalled ? absent : desktop))
    end
    function lookup(name)
        @test name == "glXQueryCurrentRendererIntegerMESA"
        push!(calls,:lookup)
        return selected[] === :null_symbol ? C_NULL : query
    end
    driver = (;extensions,lookup)
    @test isnothing(ext.match_device(t,3,:auto,driver))
    @test ext.match_device(t,3,:amd,driver)
    @test_throws "reports vendor" ext.match_device(t,3,:nvidia,driver)
    @test isempty(calls)
    GC.@preserve desktop absent begin
        for stage in (:uncalled,:null_extensions)
            selected[] = stage
            empty!(calls)
            @test_throws "cannot identify its device by PCI ID" ext.match_device(t,3,PCI,driver)
            @test calls == [:extensions]
        end
        selected[] = :null_symbol
        @test_throws "GLX device query" ext.match_device(t,3,PCI,driver)
        selected[] = :desktop
        empty!(TEST_GLX_DEVICE_KEYS)
        TEST_GLX_DEVICE_FAILURE[] = 0
        @test isnothing(ext.match_device(t,3,PCI,driver))
        @test TEST_GLX_DEVICE_KEYS == [0x8183,0x8184]
        for (selector,fail,keys) in (
            ((0xffff,PCI[2]),0,[0x8183]),((PCI[1],0xffff),0,[0x8183,0x8184]),
            (PCI,0x8183,[0x8183]),(PCI,0x8184,[0x8183,0x8184]),
        )
            empty!(TEST_GLX_DEVICE_KEYS)
            TEST_GLX_DEVICE_FAILURE[] = fail
            @test_throws "does not match PCI selector" ext.match_device(t,3,selector,driver)
            @test TEST_GLX_DEVICE_KEYS == keys
        end
    end
    owned = Ptr{ext.S.gr_glinterface_t}(UInt(0x69))
    @test ext.glx_ganesh_interface(Returns(owned),_ -> error("unexpected assembly")) == owned
    @test ext.glx_ganesh_interface(Returns(C_NULL),loader -> begin
        @test loader != C_NULL
        @test ccall(loader,Ptr{Cvoid},(Ptr{Cvoid},Cstring),C_NULL,"eglQuerySurface") == C_NULL
        owned
    end) == owned
end

"""Script GLX and EGL context changes while retaining the caller's separate draw and read bindings."""
function glx_context_fixture(ext)
    pointer(id) = Ptr{Cvoid}(UInt(id))
    host_glx = (;display=pointer(0x20),draw=Culong(21),read=Culong(22),context=pointer(0x23))
    empty_glx = (;display=C_NULL,draw=Culong(0),read=Culong(0),context=C_NULL)
    host_egl = ext.EGLBinding(pointer(0x30),pointer(0x31),pointer(0x32),pointer(0x33))
    empty_egl = ext.EGLBinding(C_NULL,C_NULL,C_NULL,C_NULL)
    glx,egl = Ref(host_glx),Ref(empty_egl)
    api = Ref(ext.EGL_OPENGL_API)
    failure = Ref(:none)
    events = Tuple[]
    t = ext.Target((24,24),pointer(0x40),256*1024,128)
    t.drawable = Culong(41)
    t.context = pointer(0x42)
    function bind_glx(display,draw,read,context)
        push!(events,(:glx,display,draw,read,context))
        failure[] === :private_glx && context == t.context && error("private GLX binding failed")
        glx[] = context == C_NULL ? empty_glx : (;display,draw,read,context)
        return nothing
    end
    function make_egl_current(display,draw,read,context)
        push!(events,(:egl,display,draw,read,context))
        failure[] === :detach && context == C_NULL && return 0
        failure[] === :restore && context == host_egl.context && return 0
        failure[] === :private_egl && context != host_egl.context && return 0
        egl[] = context == C_NULL ? empty_egl : ext.EGLBinding(display,draw,read,context)
        return 1
    end
    driver = (;glx_binding=()->glx[],bind_glx,egl_binding=()->egl[],egl_client_api=()->api[],
        make_egl_current,egl_error=Returns(0x3009))
    return (;t,driver,glx,egl,host_glx,host_egl,empty_glx,empty_egl,api,failure,events)
end

"""Verify both host binding paths and restoration after rejection before or during the private callback."""
function test_glx_context_restoration(ext)
    (;t,driver,glx,egl,host_glx,host_egl,empty_glx,empty_egl,api,failure,events) = glx_context_fixture(ext)
    sticky = current_task().sticky
    result = ext.with_context(t,driver) do
        @test current_task().sticky && glx[].context == t.context
        @test glx[].draw == glx[].read == t.drawable
        return :drawn
    end
    @test result === :drawn && glx[] == host_glx && current_task().sticky == sticky
    @test last(events) == (:glx,host_glx.display,host_glx.draw,host_glx.read,host_glx.context)
    @test_throws "private draw failed" ext.with_context(t,driver) do
        error("private draw failed")
    end
    @test glx[] == host_glx && current_task().sticky == sticky

    glx[],egl[] = empty_glx,host_egl
    empty!(events)
    @test_throws "private draw failed" ext.with_context(t,driver) do
        @test glx[].context == t.context && egl[] == empty_egl
        error("private draw failed")
    end
    @test glx[] == empty_glx && egl[] == host_egl && current_task().sticky == sticky
    @test first(events) == (:egl,host_egl.display,C_NULL,C_NULL,C_NULL)
    @test last(events) == (:egl,host_egl.display,host_egl.draw,host_egl.read,host_egl.context)
    failure[] = :detach
    empty!(events)
    @test_throws "detach the host EGL context" ext.with_context(Returns(nothing),t,driver)
    @test length(events) == 1 && egl[] == host_egl
    failure[] = :private_glx
    empty!(events)
    @test_throws "private GLX binding failed" ext.with_context(Returns(nothing),t,driver)
    @test first.(events) == [:egl,:glx,:egl] && egl[] == host_egl
    failure[] = :restore
    @test_throws "restore the host EGL context" ext.with_context(Returns(nothing),t,driver)
    @test glx[] == empty_glx && egl[] == empty_egl && current_task().sticky == sticky

    failure[] = :none
    @test_throws "does not borrow an EGL drawable" ext.require_egl_window(t,driver)
    t.window = ext.EGLWindow(host_egl,C_NULL,(0,0),0,0,0,0,0)
    api[] = 0x30a0
    @test_throws "bind the EGL desktop OpenGL API" ext.current_egl_binding(driver)
    api[] = ext.EGL_OPENGL_API
    @test_throws "current draw and read surfaces" ext.current_egl_binding(driver)
    egl[] = ext.EGLBinding(host_egl.display,host_egl.draw,host_egl.draw,host_egl.context)
    @test_throws "original EGL OpenGL context" ext.with_context(Returns(nothing),t,driver)
    egl[] = host_egl
    failure[] = :private_egl
    @test_throws "EGL error 0x3009" ext.with_context(Returns(nothing),t,driver)
    failure[] = :none
    @test_throws "borrowed draw failed" ext.with_context(t,driver) do
        @test egl[].context == t.context && egl[].draw == egl[].read == host_egl.draw
        error("borrowed draw failed")
    end
    @test egl[] == host_egl && current_task().sticky == sticky
end

"""
    test_egl_startup(ext)

Exercise borrowed EGL configuration and startup with scripted driver calls.
Check private-context cleanup while preserving the caller's binding.
"""
function test_egl_startup(ext)
    fixture = glx_context_fixture(ext)
    (;glx,egl,host_egl,empty_glx) = fixture
    glx[],egl[] = empty_glx,host_egl
    config,private = Ptr{Cvoid}(UInt(0x51)),Ptr{Cvoid}(UInt(0x53))
    stage = Ref(:none)
    calls = Symbol[]
    channel_bits = Ref((8,8,8,8))
    function query_surface(display,draw,attribute,value)
        @test (display,draw,attribute) == (host_egl.display,host_egl.draw,0x3028)
        push!(calls,:surface)
        value[] = 17
        return stage[] !== :surface
    end
    function choose_config(display,attributes,result,limit,count)
        @test display == host_egl.display && attributes == [0x3028,17,0x3038] && limit == 1
        push!(calls,:choose)
        result[] = stage[] === :null_config ? C_NULL : config
        count[] = stage[] === :no_config ? 0 : 1
        return stage[] !== :choose
    end
    function config_attribute(display,configuration,attr,value)
        @test (display,configuration) == (host_egl.display,config)
        i = findfirst(==(attr),(0x3024,0x3023,0x3022,0x3021))
        value[] = channel_bits[][i]
        return stage[] !== :attribute
    end
    function create_context(display,configuration,share,attributes)
        @test (display,configuration,share) == (host_egl.display,config,C_NULL)
        @test attributes == Cint[0x3098,3,0x30fb,3,0x30fd,1,0x3038]
        @test egl[] == host_egl
        push!(calls,:create)
        return stage[] === :create ? C_NULL : private
    end
    function start_renderer(t,device)
        @test t.context == private && device === :auto
        @test egl[] == ext.EGLBinding(host_egl.display,host_egl.draw,host_egl.draw,private)
        push!(calls,:bootstrap)
        stage[] === :bootstrap && error("test renderer initialization failed")
        return nothing
    end
    function destroy_context(display,context)
        @test (display,context) == (host_egl.display,private) && egl[] == host_egl
        push!(calls,:destroy)
        return stage[] !== :destroy
    end
    query = (;context=fixture.driver,query_surface,choose_config,config_attribute)
    release_target = t -> ext.release_egl!(t,driver)
    driver = (;query,create_context,start_renderer,destroy_context,release_target)
    open_window() = ext.open_egl_window((30,20),:auto;source_cache_bytes=1024,page_cache_slots=4,driver)

    for (failure,message,trace) in (
        (:surface,"query EGL drawable",[:surface]),
        (:choose,"locate EGL drawable configuration",[:surface,:choose]),
        (:null_config,"configuration is unavailable",[:surface,:choose]),
        (:no_config,"configuration is unavailable",[:surface,:choose]),
        (:create,"create private EGL OpenGL context",[:surface,:choose,:create]),
        (:bootstrap,"test renderer initialization failed",[:surface,:choose,:create,:bootstrap,:destroy]),
    )
        empty!(calls)
        stage[] = failure
        @test_throws message open_window()
        @test calls == trace && egl[] == host_egl
    end
    stage[] = :none
    fixture.failure[] = :private_egl
    empty!(calls)
    @test_throws "EGL error 0x3009" open_window()
    @test calls == [:surface,:choose,:create,:destroy] && egl[] == host_egl
    fixture.failure[] = :none

    target = open_window()
    @test target.window.host == host_egl && target.window.config == config
    @test target.size == (30,20) && target.page_cache_slots == 4 && egl[] == host_egl
    try
        for (channels,format,color) in (
            ((8,8,8,0),0x8058,ext.S.SK_COLOR_TYPE_RGBA_8888),
            ((8,8,8,8),0x8058,ext.S.SK_COLOR_TYPE_RGBA_8888),
            ((5,6,5,0),0x8d62,ext.S.SK_COLOR_TYPE_RGB_565),
            ((10,10,10,2),0x8059,ext.S.SK_COLOR_TYPE_RGBA_1010102),
        )
            channel_bits[] = channels
            @test ext.egl_framebuffer_format(target.window,query) == (format,color)
        end
        channel_bits[] = (16,16,16,16)
        @test_throws "unsupported EGL drawable color format" ext.egl_framebuffer_format(target.window,query)
        stage[] = :attribute
        @test_throws "query EGL configuration" ext.egl_framebuffer_format(target.window,query)
        stage[] = :destroy
        @test_throws "destroy private EGL context" ext.release_egl!(target,driver)
        @test target.display == host_egl.display && target.context == private
    finally
        stage[] = :none
        ext.release_egl!(target,driver)
    end
    @test target.display == target.context == C_NULL && egl[] == host_egl
end

const TEST_EGL_RENDER_NODE = Vector{UInt8}(codeunits("/dev/dri/renderD128\0"))
const TEST_EGL_PRIMARY_NODE = Vector{UInt8}(codeunits("/dev/dri/card0\0"))

"""Return the test device handle for the EGL display-device extension query."""
function test_egl_device_query(display,attribute,device)
    attribute == 0x322c || return Cuint(0)
    unsafe_store!(device,1)
    return Cuint(1)
end

"""Map the queried device attribute to the fixture's stable C string."""
function test_egl_device_path(device,attribute)
    device == Ptr{Cvoid}(UInt(1)) || return Cstring(C_NULL)
    attribute == 0x3377 && return Cstring(pointer(TEST_EGL_RENDER_NODE))
    attribute == 0x3233 && return Cstring(pointer(TEST_EGL_PRIMARY_NODE))
    return Cstring(C_NULL)
end

"""
    test_egl_device_selection(ext)

Check symbolic vendor selection and exact PCI lookup against a private DRM
identity layout, including fallback from an absent render node.
"""
function test_egl_device_selection(ext)
    t = glx_context_fixture(ext).t
    t.vendor = "Mesa AMD"
    @test ext.match_egl_device(t,:auto) === nothing
    @test ext.match_egl_device(t,:amd) === true
    @test_throws "reports vendor" ext.match_egl_device(t,:intel)
    @test_throws "cannot identify its device" ext.match_egl_device(t,(0x1002,0x1234);extension=Returns(C_NULL))
    Sys.islinux() || return nothing
    query = @cfunction(test_egl_device_query,Cuint,(Ptr{Cvoid},Cint,Ptr{Int}))
    path = @cfunction(test_egl_device_path,Cstring,(Ptr{Cvoid},Cint))
    extension(name) = name == "eglQueryDisplayAttribEXT" ? query : path
    mktempdir() do drm_root
        function identify(node,product)
            device = mkpath(joinpath(drm_root,node,"device"))
            write(joinpath(device,"vendor"),"0x1002\n")
            write(joinpath(device,"device"),product*"\n")
        end
        match(selector) = ext.match_egl_device(t,selector;extension,drm_root)
        @test_throws "cannot identify its device" match((0x1002,0x1234))
        identify("card0","0x1234")
        @test match((0x1002,0x1234)) === nothing
        identify("renderD128","0xbeef")
        @test match((0x1002,0xbeef)) === nothing
        @test_throws "does not match PCI selector" match((0x1002,0x1234))
    end
end

"""
    test_egl_framebuffer_lifetime(ext)

Check the bootstrap GL commands and scoped Skia wrappers. Inject acquisition
failures and assert that only acquired Skia objects are released, with GL
names retired and the engine reset before the exception escapes.
"""
function test_egl_framebuffer_lifetime(ext)
    S = ext.S
    t = glx_context_fixture(ext).t
    t.engine = Ptr{S.gr_direct_context_t}(UInt(0x61))
    target = Ptr{S.gr_backendrendertarget_t}(UInt(0x63))
    surface = Ptr{S.sk_surface_t}(UInt(0x65))
    texture = Ptr{S.sk_surface_t}(UInt(0x67))
    calls = Symbol[]
    stage = Ref(:none)
    expected = Ref((extent=(1,1),framebuffer=23,format=0x8058,
                    color=S.SK_COLOR_TYPE_RGBA_8888,samples=0,stencil=0))
    function wrap_target(w,h,samples,stencil,info)
        value = info[]
        e = expected[]
        @test (w,h) == e.extent && (samples,stencil) == (e.samples,e.stencil)
        @test (getfield(value,1),getfield(value,2),getfield(value,3)) ==
              (e.framebuffer,e.format,false)
        push!(calls,:target)
        return stage[] === :target ? C_NULL : target
    end
    function wrap_surface(engine,handle,origin,color,space,props)
        @test (engine,handle,origin,color,space,props) ==
              (t.engine,target,S.GR_SURFACE_ORIGIN_BOTTOM_LEFT,expected[].color,C_NULL,C_NULL)
        push!(calls,:surface)
        return stage[] === :surface ? C_NULL : surface
    end
    function check_call(name,expected_args...)
        return function (args...)
            @test args == expected_args
            push!(calls,name)
            return nothing
        end
    end
    framebuffer = (;wrap_target,wrap_surface,
        unref_surface=check_call(:unref_surface,surface),delete_target=check_call(:delete_target,target))
    function generate(name,id,one,result)
        @test one == 1 && result[] == 0
        push!(calls,name)
        stage[] === name || (result[] = id)
        return nothing
    end
    function retire(name,id,generator,one,result)
        @test one == 1 && result[] == (stage[] === generator ? 0 : id)
        push!(calls,name)
        return nothing
    end
    function status(kind)
        @test kind == 0x8d40
        push!(calls,:status)
        return stage[] === :status ? 0x8cd6 : 0x8cd5
    end
    function make_surface(s,w,h)
        @test s == surface && (w,h) == t.size
        push!(calls,:texture)
        return stage[] === :texture ? C_NULL : texture
    end
    driver = (;framebuffer,make_surface,
        generate_framebuffers=(n,ids)->generate(:framebuffer,23,n,ids),
        generate_renderbuffers=(n,ids)->generate(:renderbuffer,29,n,ids),
        bind_renderbuffer=check_call(:bind_renderbuffer,0x8d41,29),
        renderbuffer_storage=check_call(:storage,0x8d41,0x8058,1,1),
        bind_framebuffer=check_call(:bind_framebuffer,0x8d40,23),
        framebuffer_renderbuffer=check_call(:attach,0x8d40,0x8ce0,0x8d41,29),
        framebuffer_status=status,
        delete_framebuffers=(n,ids)->retire(:delete_framebuffer,23,:framebuffer,n,ids),
        delete_renderbuffers=(n,ids)->retire(:delete_renderbuffer,29,:renderbuffer,n,ids),
        reset=check_call(:reset,t.engine))
    commands = [:framebuffer,:renderbuffer,:bind_renderbuffer,:storage,:bind_framebuffer,:attach,:status]
    teardown = [:delete_framebuffer,:delete_renderbuffer,:reset]
    for (failure,message,trace) in (
        (:framebuffer,"could not allocate a bootstrap framebuffer",commands[1:2]),
        (:renderbuffer,"could not allocate a bootstrap framebuffer",commands[1:2]),
        (:status,"bootstrap framebuffer is incomplete",commands),
        (:target,"EGL framebuffer wrapper",[commands;:target]),
        (:surface,"EGL framebuffer surface",[commands;:target;:surface;:delete_target]),
        (:texture,"EGL offscreen texture",[commands;:target;:surface;:texture;:unref_surface;:delete_target]),
    )
        empty!(calls)
        stage[] = failure
        @test_throws message ext.make_egl_offscreen(t,driver)
        @test calls == [trace;teardown] && t.surface == C_NULL
    end
    stage[] = :none
    empty!(calls)
    @test ext.make_egl_offscreen(t,driver) == texture && t.surface == C_NULL
    @test calls == [commands;:target;:surface;:texture;:unref_surface;:delete_target;teardown]

    t.window = ext.EGLWindow(glx_context_fixture(ext).host_egl,C_NULL,(0,0),0,0,0,0,0)
    expected[] = (extent=(48,24),framebuffer=0,format=0x8058,
                  color=S.SK_COLOR_TYPE_RGBA_8888,samples=4,stencil=8)
    attributes = Dict(0x3024=>8,0x3023=>8,0x3022=>8,0x3021=>8,0x3031=>4,0x3026=>8)
    query = (;config_attribute=(d,c,a,output)->(output[]=attributes[a];1))
    submit = check_call(:submit,t.engine,true)
    empty!(calls)
    @test_throws "fixture draw rejected" ext.with_egl_backbuffer(t,(48,24);query,framebuffer,submit) do actual
        @test actual == surface
        push!(calls,:draw)
        error("fixture draw rejected")
    end
    @test calls == [:target,:surface,:draw,:submit,:unref_surface,:delete_target]
end

"""
    test_egl_snapshot_commands(ext)

Check the command arguments for letterboxing a completed EGL snapshot.
"""
function test_egl_snapshot_commands(ext)
    S = ext.S
    t = glx_context_fixture(ext).t
    t.snapshot = Ptr{S.sk_image_t}(UInt(0x69))
    surface = Ptr{S.sk_surface_t}(UInt(0x6b))
    canvas = Ptr{S.sk_canvas_t}(UInt(0x6d))
    rect = Vellum.VulkanBackend.fitted_rect(t.size,(54,28))
    calls = Symbol[]
    function get_canvas(actual)
        @test actual == surface
        push!(calls,:canvas)
        return canvas
    end
    function clear(actual,color)
        @test actual == canvas && color == 0xff000000
        push!(calls,:clear)
        return nothing
    end
    function draw_image(actual,image,source,destination,sampling,paint,constraint)
        @test actual == canvas && image == t.snapshot && paint == C_NULL
        @test source[] == S.sk_rect_t(0,0,t.size...)
        @test destination[] == S.sk_rect_t(rect.x,rect.y,rect.x+rect.width,rect.y+rect.height)
        @test sampling[] == S.sk_sampling_options_t(0,false,S.sk_cubic_resampler_t(0,0),
                       S.SK_FILTER_MODE_LINEAR,S.SK_MIPMAP_MODE_NONE)
        @test constraint == S.SRC_RECT_CONSTRAINT_STRICT
        push!(calls,:image)
        return nothing
    end
    @test_throws "EGL window canvas" ext.present_egl_snapshot!(t,surface,rect,(;canvas=Returns(C_NULL),clear,draw_image))
    @test isempty(calls)
    @test ext.present_egl_snapshot!(t,surface,rect,(;canvas=get_canvas,clear,draw_image)) === nothing
    @test calls == [:canvas,:clear,:image]
end

"""Honor the host drawable's acknowledged extent across suspension, back-buffer failure and retry."""
function test_egl_presentation(ext)
    fixture = glx_context_fixture(ext)
    (;t,glx,egl,host_egl,empty_glx) = fixture
    context = fixture.driver
    glx[],egl[] = empty_glx,host_egl
    t.window = ext.EGLWindow(host_egl,C_NULL,(0,0),0,0,0,0,0)
    extent,changed = (48,24),(60,24)
    requests = Tuple{Int,Int}[]
    presented = Tuple[]
    code = Ref(UInt32(0))
    function drawable_extent(host)
        @test host == host_egl
        return isempty(requests) ? extent : popfirst!(requests)
    end
    function with_backbuffer(visit,target,actual)
        @test target === t && actual == extent
        @test egl[].context == t.context && egl[].draw == egl[].read == host_egl.draw
        visit(:test_backbuffer)
    end
    driver = (;context,drawable_extent,finish=()->(@test egl[] == host_egl),with_backbuffer,gl_error=()->code[])
    present = (target,buffer,rect)->begin
        @test buffer === :test_backbuffer && egl[].context == target.context
        push!(presented,(rect.x,rect.y,rect.width,rect.height))
    end
    draw(size;refresh=false) = ext.draw_egl_window!(t,size,refresh;present,driver)
    @test draw((0,24)) === :suspended
    @test draw(changed) === :transition
    @test_throws "no completed frame" draw(extent)
    t.snapshot = Ptr{ext.S.sk_image_t}(UInt(0x53))
    t.frames,t.revision = 1,7
    gl = Vellum.OpenGLBackend
    t.pending = gl.DesktopSubmission(t,ext.PendingDraw(revision=UInt64(8)),:pending)
    @test draw(extent) === :busy
    t.pending = nothing
    @test draw(extent) === :drawn && draw(extent) === :unchanged
    @test only(presented) == (12,0,24,24) && egl[] == host_egl
    saved = ext.egl_window_statistics(t,context)
    @test saved.draws == 1 && saved.revision == 7 && saved.transfer_bytes == 4prod(t.size)

    append!(requests,(extent,changed))
    @test draw(extent;refresh=true) === :transition
    @test ext.egl_window_statistics(t,context) == saved && length(presented) == 1
    append!(requests,(extent,extent,changed))
    @test draw(extent;refresh=true) === :transition
    @test ext.egl_window_statistics(t,context) == saved && length(presented) == 2
    code[] = 0x0502
    @test_throws "EGL window draw failed" draw(extent;refresh=true)
    @test ext.egl_window_statistics(t,context) == saved && egl[] == host_egl
    code[] = 0
    @test draw(extent) === :drawn && egl[] == host_egl
    stats = ext.egl_window_statistics(t,context)
    @test stats.draws == 2 && stats.transfer_bytes == 2saved.transfer_bytes
end

"""Use real raster Skia recording and snapshots with a scripted GL context, texture and fence boundary."""
function test_glx_draw_publication(ext)
    fixture = glx_context_fixture(ext)
    (;t,glx,host_glx,events) = fixture
    context = fixture.driver
    gl,S,tiles = Vellum.OpenGLBackend,ext.S,Vellum.ImageTiles
    info = Ref(S.sk_image_info_t(C_NULL,S.SK_COLOR_TYPE_RGBA_8888,S.SK_ALPHA_TYPE_PREMUL,t.size...))
    t.surface = ext.checked(S.sk_surface_make_raster_n32_premul(info,C_NULL),"test raster surface")
    t.engine = Ptr{S.gr_direct_context_t}(UInt(0x45))
    t.texture_side = 256
    uploads,fail_upload,serial = Ref(0),Ref(0),Ref(UInt(0x50))
    fail_fence = Ref(false)
    fences = Set{Ptr{Cvoid}}()
    function texture(engine,raster,mipmaps,budgeted)
        @test engine == t.engine && glx[].context == t.context && !mipmaps && !budgeted
        uploads[] += 1
        return uploads[] == fail_upload[] ? C_NULL : S.sk_image_make_non_texture_image(raster)
    end
    function create_fence()
        @test glx[].context == t.context
        fail_fence[] && return C_NULL
        fence = Ptr{Cvoid}(serial[] += 1)
        push!(fences,fence)
        return fence
    end
    function delete_fence(fence)
        @test glx[].context == t.context && fence in fences
        delete!(fences,fence)
    end
    driver = (;context,texture,create_fence,delete_fence,wait_fence=Returns(0x911a),
        submit=(engine,sync)->(@test engine == t.engine && !sync && glx[].context == t.context),
        finish=()->push!(events,(:finish,)),flush=()->push!(events,(:flush,)),
        release_engine=engine->(@test engine == t.engine && glx[].context == t.context))
    side = gl.RasterPages.SIDE
    blue,yellow = UInt8[0,0,255,255],UInt8[255,255,0,255]
    chunks = [((i-1,0),tiles.RgbaTile(side,4,repeat(color,side*4))) for (i,color) in enumerate((blue,yellow))]
    source = tiles.OwnedTileRevision(2side,4,chunks;tile_size=side)
    registry = tiles.RasterRegistry(namespace=51,source_bytes=tiles.retained_bytes(source),
                                    max_assets=1,max_revisions=1,max_leases=8)
    descriptor,publication = tiles.publish_revision!(registry,source)
    backend = gl.DesktopBackend(;raster_registry=registry)
    surface = gl.DesktopSurface(backend,t)
    canvas = Canvas(;size=t.size)
    transaction!(canvas) do edit
        rectangle!(edit,0,0,t.size...;fill=Solid(1,0,0))
    end
    initial = snapshot(canvas)
    green = Image(2,2,repeat(UInt8[0,255,0,255],4))
    transaction!(canvas) do edit
        with_state(edit) do layer
            clip(layer,rectangle_path(0,0,4,6))
            configure!(layer;sampling=:nearest)
            draw_image!(layer,resource!(layer,green),(0,0,6,6))
        end
        draw_image!(edit,resource!(edit,:image,descriptor),(6,0,16,6))
        clear_region!(edit,(22,0,2,6))
        ramp = LinearGradient((0,8),(12,8),(GradientStop(0,Color(0,0,0)),GradientStop(1,Color(1,1,1))))
        rectangle!(edit,0,8,12,4;fill=ramp)
        with_group(edit;effect=BoxBlur(1,2)) do layer
            rectangle!(layer,14,17,5,5;fill=Solid(0,1,0))
        end
    end
    updated = snapshot(canvas)
    try
        @test_throws "no completed frame" ext.capture(t;driver)
        initial_plan = prepare(backend,initial)
        try
            token = ext.submit_frame!(t,initial_plan;driver)
            @test ext.advance!(token,UInt64(0);driver)
        finally
            close(initial_plan)
        end
        baseline = ext.capture(t;driver)
        @test all(==(rgbx(255,0,0,255)),baseline) && glx[] == host_glx
        plan = prepare(backend,updated)
        try
            fail_upload[] = 2
            @test_throws "resident texture" ext.submit_frame!(t,plan;driver)
            @test t.pending === nothing && isempty(t.images) && t.uploaded_bytes == 16
            @test t.revision == initial.revision && t.committed_upload_bytes == 0
            @test registry.leases == 2 && ext.capture(t;driver).data == baseline.data
            fail_fence[] = true
            @test_throws "draw fence" ext.submit_frame!(t,plan;driver)
            @test t.pending === nothing && isempty(fences) && t.frames == 1
            fail_fence[] = false

            token = ext.submit_frame!(t,plan;driver)
            @test_throws "pending submission" ext.submit_frame!(t,plan;driver)
            @test !ext.advance!(token,UInt64(0);driver,wait_sync=Returns(0x911b))
            @test ext.desktop_source_cache_statistics(t).pending_bytes == 16+2side*4*4
            @test ext.capture(t;driver).data == baseline.data
            ext.cancel_draw!(token;driver)
            ext.cancel_draw!(token;driver)
            @test token.state === :cancelled && isempty(fences) && t.revision == initial.revision

            token = ext.submit_frame!(t,plan;driver)
            @test_throws "fence wait failed" ext.advance!(token,UInt64(0);driver,wait_sync=Returns(0x911d))
            @test token.state === :failed && isempty(fences) && ext.capture(t;driver).data == baseline.data

            ticket = gl.request_frame!(surface,updated)
            token = ext.submit_desktop_request!(t,backend,ticket;driver)
            @test gl.preparation_status(ticket) === :submitted
            @test ext.advance!(token,UInt64(0);driver) && registry.leases == 2
            actual = ext.capture(t;driver)
            @test actual[2,2] == rgbx(0,255,0,255) && actual[2,5] == rgbx(255,0,0,255)
            @test actual[2,8] == rgbx(blue...) && actual[2,18] == rgbx(yellow...)
            @test iszero(actual[2,24].a) && actual[10,9].r > actual[10,2].r
            @test actual[17,17].g > 0 && actual[13,17].g == 0
            @test t.revision == updated.revision && t.frames == 2 && isempty(fences)
            @test ext.desktop_page_cache_statistics(t).active == 2
            @test ext.desktop_raster_statistics(t).uploaded_bytes == t.uploaded_bytes
            @test ext.desktop_statistics(t).committed_upload_bytes == 16+2side*4*4
            before = uploads[]
            closing = ext.submit_frame!(t,plan;driver)
            @test uploads[] == before && !isempty(fences)
            ext.with_context(t,context) do
                ext.release_renderer!(t,driver)
            end
            @test closing.state === :cancelled && isempty(fences) && t.pending === nothing
            @test t.snapshot == t.surface == t.engine == C_NULL && isempty(t.images)
            @test glx[] == host_glx && registry.leases == 2
        finally
            close(plan)
        end
        @test registry.leases == 1
    finally
        if t.engine != C_NULL
            ext.with_context(t,context) do
                ext.release_renderer!(t,driver)
            end
        end
        close(publication)
        close(registry)
    end
end

"""
    test_desktop_surface_contract(ext)

Exercise the public OpenGL wrapper using a synthetic target. Check device
and plan admission, read-only counters and release of the queued request.
"""
function test_desktop_surface_contract(ext)
    gl = Vellum.OpenGLBackend
    backend = gl.DesktopBackend(device=(0x1002,0x1234),source_cache_bytes=1024,page_cache_slots=4)
    foreign = gl.DesktopBackend(device=:intel)
    @test backend.device === (UInt16(0x1002),UInt16(0x1234))
    @test gl.bridge_device((0x1002,0x1234)) == backend.device
    @test_throws ArgumentError gl.DesktopBackend(source_cache_bytes=true)
    @test_throws ArgumentError gl.DesktopBackend(page_cache_slots=-1)
    frame = snapshot(Canvas(size=(12,8)))
    plan = prepare(backend,frame)
    other_plan = prepare(foreign,frame)
    native = ext.Target((12,8),Ptr{Cvoid}(UInt(0xa1)),1024,4;extent=(64,32))
    surface = gl.DesktopSurface(backend,native)
    other_surface = gl.DesktopSurface(foreign,native)
    try
        native.texture_side = 128
        native.vendor,native.renderer = "fixture vendor","fixture renderer"
        native.frames,native.revision = 2,5
        native.uploaded_bytes,native.committed_upload_bytes = 192,128
        native.resident_bytes,native.resident_pages = 128,2
        @test gl.target_extent(surface) == (64,32)
        @test gl.box_blur_radius(backend) > 0
        @test gl.device_limits(surface) == (extent=(64,32),max_texture_side=128)
        @test gl.statistics(surface) == (vendor="fixture vendor",renderer="fixture renderer",frames=2,
            uploaded_bytes=192,committed_upload_bytes=128,resident_images=0,pending=false,revision=UInt64(5))
        @test gl.raster_statistics(surface) == (uploaded_bytes=192,resident_pages=2)
        @test gl.page_cache_statistics(surface) == (active=2,cached=2,inactive=0,capacity=4,retains_inactive=true)
        @test gl.source_cache_statistics(surface) == (resident_bytes=128,pending_bytes=0,capacity_bytes=1024,inactive_bytes=0)
        @test_throws "does not borrow an EGL drawable" gl.window_statistics(surface)
        @test_throws "window extent outside profile" gl.draw_window!(surface,(-1,1))
        @test_throws "render extent outside window profile" gl.window_surface(frame,backend;size=(gl.MAX_WINDOW_EXTENT[1]+1,1))
        @test_throws ModelError make_surface(backend,(0,8))

        @test_throws "foreign OpenGL plan or surface" submit!(backend,surface,other_plan)
        @test_throws "foreign OpenGL plan or surface" submit!(backend,other_surface,plan)
        ticket = gl.request_frame!(surface,frame)
        @test gl.preparation_statistics(surface).queued
        @test_throws "foreign OpenGL preparation or surface" submit!(foreign,other_surface,ticket)
        @test gl.preparation_statistics(surface).state === :queued
        finished = gl.DesktopSubmission(native,nothing,:complete)
        discarded = gl.DesktopSubmission(native,nothing,:cancelled)
        @test completed(finished) && wait(finished) === finished
        @test !completed(discarded)
        @test_throws "OpenGL submission is cancelled" wait(discarded)
        @test isnothing(cancel!(discarded))
    finally
        # The fixture supplies counters only. There are no device objects to destroy.
        native.display = C_NULL
        close(surface)
        close(other_surface)
        close(plan)
        close(other_plan)
    end
    @test gl.preparation_statistics(surface).state === :closed
    @test_throws "OpenGL target is closed" readback(surface)
end

"""
    test_desktop_filtered_fallback(; native=false)

Reject an unrepresentable image placement, then exercise the same fallback
with dense and tiled sources inside two filters. Check peak scratch and
provider admission at the exact budget boundary and compare every pixel.
With `native=true`, also pass the frame through a first-party GLX surface.
"""
function test_desktop_filtered_fallback(;native=false)
    gl,cpu,tiles = Vellum.OpenGLBackend,Vellum.CPUBackend,Vellum.ImageTiles
    source = Image(2,2)
    fill!(source,rgbx(88,120,156,255))
    registry = tiles.RasterRegistry(namespace=77,source_bytes=4096,max_assets=1,max_revisions=1,max_leases=12)
    authority = tiles.OwnedTileRevision(2,2,[((0,0),copy(source.data))];tile_size=2)
    tiled,pin = tiles.publish_revision!(registry,authority)
    target = (32,16)
    scratch = cpu.scratch_payload(8,8,4,2,false)+cpu.scratch_payload(16,16,4,2,true)-
        Vellum.PortableGeometry.ORIENTATION_BYTES
    bitmap = 4*prod(target)
    provider = bitmap+16*32^2+32*(16*4)^2+12*32^2
    try
        for image in (source,tiled)
            external = image isa Vellum.RasterReference
            resolver = external ? registry : nothing
            backend = gl.DesktopBackend(raster_registry=resolver)
            frame = drawing(size=(16,8)) do edit
                with_group(edit;effect=BoxBlur(1.25,0.5)) do child
                    with_group(child;effect=BoxBlur(0.5,1.25)) do inner
                        ref = external ? resource!(inner,:image,image) : resource!(inner,image)
                        configure!(inner;transform=Transform2D(2503,0,0,3,-5000+1/2048,1),sampling=:nearest)
                        draw_image!(inner,ref,(0,0,2,2))
                    end
                end
            end
            inner = only(only(frame.nodes).operation.nodes)
            node = only(inner.operation.nodes)
            viewport = Transform2D(2,0,0,2)
            capability = CapabilityError(node.id,:device_image_precision)
            bytes = Int(4*bitmap+scratch+(external ? provider : 0))
            @test gl.desktop_group_halo(frame.nodes,target,frame.size) == (4,4)
            renderer = cpu.Renderer(raster_registry=resolver)
            reference = try
                rasterize(frame;backend=renderer,size=target)
            finally
                close(renderer)
            end
            @test any(pixel -> pixel.a > 0,reference)

            admitted = tiles.registry_usage(registry).leases
            for (policy,result) in (
                (RenderPolicy(),:strict),
                (RenderPolicy(:allow_rasterization;raster_size=target,byte_budget=bytes-1),:limited),
                (RenderPolicy(:allow_rasterization;raster_size=target,byte_budget=bytes),:accepted))
                plan = prepare(backend,frame;policy)
                calls = Ref(0)
                function draw(candidate)
                    calls[] += 1
                    if candidate === plan
                        placement = gl.image_placement(node,frame,viewport)
                        gl.device_image_matrix(placement,node.id)
                    end
                    return rasterize(candidate.frame;size=target)
                end
                try
                    if result === :strict
                        @test_throws capability gl.with_precision_fallback(draw,plan)
                        @test calls[] == 1
                    elseif result === :limited
                        @test_throws ModelError(:resource_limit,"device raster fallback exceeds bitmap and scratch byte budget") gl.with_precision_fallback(draw,plan)
                        @test calls[] == 1
                    else
                        @test gl.with_precision_fallback(draw,plan).data == reference.data
                        @test calls[] == 2
                        if native
                            @test rasterize(frame;backend,policy,size=target).data == reference.data
                        end
                    end
                finally
                    close(plan)
                end
                @test tiles.registry_usage(registry).leases == admitted
            end
        end
    finally
        close(pin)
        close(registry)
    end
end

"""Load the headless-safe parts of the desktop provider and check their admission contracts."""
function test_glx_unit()
    ext = Vellum.OpenGLBackend.glx_extension()
    @testset "Desktop OpenGL admission and cache rollback" begin
        egl_query = "eglQueryString"
        GC.@preserve egl_query @test Base.invokelatest(() -> ext.glx_proc(C_NULL,Cstring(pointer(egl_query)))) == C_NULL
        Base.invokelatest(test_glx_admission,ext)
        Base.invokelatest(test_glx_startup,ext)
        Base.invokelatest(test_glx_device_routing,ext)
        Base.invokelatest(test_glx_cache_contract,ext)
        Base.invokelatest(test_glx_context_restoration,ext)
        Base.invokelatest(test_egl_startup,ext)
        Base.invokelatest(test_egl_device_selection,ext)
        Base.invokelatest(test_egl_framebuffer_lifetime,ext)
        Base.invokelatest(test_egl_snapshot_commands,ext)
        Base.invokelatest(test_egl_presentation,ext)
        Base.invokelatest(test_glx_draw_publication,ext)
        Base.invokelatest(test_desktop_surface_contract,ext)
        test_desktop_filtered_fallback()
    end
end
