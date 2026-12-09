"""Script native GL and EGL commands without an open display."""
module GLFWFrameCommandTests

using Test, Vellum

"""Commands observed from the current single-threaded C fixture."""
const EVENTS = Tuple[]
"""Select an allocation, framebuffer, GL or EGL outcome for the fixture."""
const OUTCOME = Ref(:success)
"""The framebuffer bound to the fixture's draw target."""
const DRAW = Ref(Cuint(0))

"""Record a texture binding."""
bind_texture(target,texture) = (push!(EVENTS,(:bind_texture,target,texture)); nothing)
"""Record a texture parameter update."""
texture_parameter(target,key,value) = (push!(EVENTS,(:texture_parameter,target,key,value)); nothing)

"""
    upload(target, level, internal, width, height, border, format, element, address)

Copy the caller's packed pixels during the command's lifetime.
"""
function upload(target,level,internal,width,height,border,format,element,address)
    bytes = copy(unsafe_wrap(Vector{UInt8},address,4Int(width)*Int(height)))
    push!(EVENTS,(:upload,target,level,internal,width,height,border,format,element,bytes))
    return nothing
end

"""Return the fixture draw framebuffer and record the query."""
function integer(name,destination)
    push!(EVENTS,(:integer,name))
    unsafe_store!(destination,reinterpret(Cint,DRAW[]))
    return nothing
end

"""Record a framebuffer binding and update the draw state."""
function bind_framebuffer(target,name)
    push!(EVENTS,(:bind_framebuffer,target,name))
    target == 0x8ca9 && (DRAW[] = name)
    return nothing
end

"""Record the texture attachment to the read framebuffer."""
function attach(target,attachment,kind,texture,level)
    push!(EVENTS,(:attach,target,attachment,kind,texture,level))
    return nothing
end

"""Return the scripted completeness flag for the selected target."""
function framebuffer_status(target)
    push!(EVENTS,(:status,target))
    return OUTCOME[] === :incomplete ? Cuint(0x8cd6) : Cuint(0x8cd5)
end

"""Record both blit rectangles, the mask and sampler, and its draw target."""
function blit(sx,sy,sw,sh,dx,dy,dw,dh,mask,filter)
    push!(EVENTS,(:blit,(sx,sy,sw,sh),(dx,dy,dw,dh),mask,filter,DRAW[]))
    return nothing
end

"""Provide the simulated driver error after the blit."""
function gl_error()
    push!(EVENTS,(:error,))
    return OUTCOME[] === :gl_error ? Cuint(0x0502) : Cuint(0)
end

"""Return an allocated texture name or zero for failed creation."""
function generate_texture(count,destination)
    push!(EVENTS,(:generate_texture,count))
    unsafe_store!(destination,OUTCOME[] === :texture ? Cuint(0) : Cuint(89))
    return nothing
end

"""Return an allocated framebuffer name or zero for failed creation."""
function generate_framebuffer(count,destination)
    push!(EVENTS,(:generate_framebuffer,count))
    unsafe_store!(destination,OUTCOME[] === :framebuffer ? Cuint(0) : Cuint(91))
    return nothing
end

"""Record retirement of a texture name."""
delete_texture(count,ids) = (push!(EVENTS,(:delete_texture,count,unsafe_load(ids))); nothing)
"""Record retirement of a framebuffer name."""
delete_framebuffer(count,ids) = (push!(EVENTS,(:delete_framebuffer,count,unsafe_load(ids))); nothing)

"""Return the fixture EGL display."""
egl_display() = Ptr{Cvoid}(UInt(0x71))
"""Return the fixture EGL surface and record the GLFW window handle."""
egl_surface(window) = (push!(EVENTS,(:egl_surface,window)); Ptr{Cvoid}(UInt(0x73)))

"""Supply the drawable dimensions or fail the selected query."""
function egl_size(display,surface,attribute,output)
    push!(EVENTS,(:egl_query,display,surface,attribute))
    OUTCOME[] === (attribute == 0x3057 ? :width : :height) && return Cuint(0)
    unsafe_store!(output,attribute == 0x3057 ? Cint(48) : Cint(32))
    return Cuint(1)
end

"""
    run(implementation)

Call the production upload and backing-size routines through C function
pointers. Verify argument values, output orientation, error cleanup and
the absence of buffer callbacks after allocation failure.
"""
function run(implementation)
    proc = Dict(
        "glBindTexture"=>@cfunction(bind_texture,Cvoid,(Cuint,Cuint)),
        "glTexParameteri"=>@cfunction(texture_parameter,Cvoid,(Cuint,Cuint,Cint)),
        "glTexImage2D"=>@cfunction(upload,Cvoid,(Cuint,Cint,Cint,Cint,Cint,Cint,Cuint,Cuint,Ptr{UInt8})),
        "glGetIntegerv"=>@cfunction(integer,Cvoid,(Cuint,Ptr{Cint})),
        "glBindFramebuffer"=>@cfunction(bind_framebuffer,Cvoid,(Cuint,Cuint)),
        "glFramebufferTexture2D"=>@cfunction(attach,Cvoid,(Cuint,Cuint,Cuint,Cuint,Cint)),
        "glCheckFramebufferStatus"=>@cfunction(framebuffer_status,Cuint,(Cuint,)),
        "glBlitFramebuffer"=>@cfunction(blit,Cvoid,(Cint,Cint,Cint,Cint,Cint,Cint,Cint,Cint,Cuint,Cuint)),
        "glGetError"=>@cfunction(gl_error,Cuint,()),
        "glGenTextures"=>@cfunction(generate_texture,Cvoid,(Cint,Ptr{Cuint})),
        "glGenFramebuffers"=>@cfunction(generate_framebuffer,Cvoid,(Cint,Ptr{Cuint})),
        "glDeleteTextures"=>@cfunction(delete_texture,Cvoid,(Cint,Ptr{Cuint})),
        "glDeleteFramebuffers"=>@cfunction(delete_framebuffer,Cvoid,(Cint,Ptr{Cuint})),
        "eglQuerySurface"=>@cfunction(egl_size,Cuint,(Ptr{Cvoid},Ptr{Cvoid},Cint,Ptr{Cint})),
    )
    resolve(_,name) = proc[name]
    window = Vellum.GLHost.Window(C_NULL,Ptr{Cvoid}(UInt(0x75)),false)
    image = Image(2,3)
    image.data .= 1:length(image.data)
    prefix = [
        (:bind_texture,0x0de1,89),
        (:texture_parameter,0x0de1,0x2801,0x2600),
        (:upload,0x0de1,0,0x8058,2,3,0,0x1908,0x1401,copy(image.data)),
        (:integer,0x8ca6),
        (:bind_framebuffer,0x8ca8,91),
        (:attach,0x8ca8,0x8ce0,0x0de1,89,0),
        (:status,0x8ca8),
    ]
    draw_call = (:blit,(0,0,2,3),(0,32,48,0),0x4000,0x2600,0)
    read_reset = (:bind_framebuffer,0x8ca8,0)
    for (outcome,initial,commands) in (
        (:success,0,[draw_call,read_reset,(:error,)]),
        (:success,53,[(:bind_framebuffer,0x8ca9,0),draw_call,(:bind_framebuffer,0x8ca9,53),read_reset,(:error,)]),
        (:incomplete,53,[read_reset]),
        (:gl_error,53,[(:bind_framebuffer,0x8ca9,0),draw_call,(:bind_framebuffer,0x8ca9,53),read_reset,(:error,)]),
    )
        empty!(EVENTS)
        OUTCOME[],DRAW[] = outcome,initial
        present() = implementation.present_image(window,image,Cuint(89),Cuint(91),(48,32);resolve)
        if outcome === :success
            @test present() === true
        else
            @test_throws ErrorException present()
        end
        @test DRAW[] == initial
        @test EVENTS == [prefix;commands]
    end

    for (outcome,message,commands) in (
        (:texture,"allocate the tutorial upload texture",[(:generate_texture,1)]),
        (:framebuffer,"allocate the tutorial read framebuffer",
            [(:generate_texture,1),(:generate_framebuffer,1),(:delete_texture,1,89)]),
        (:success,"fixture draw failure",
            [(:generate_texture,1),(:generate_framebuffer,1),(:callback,89,91),
             (:delete_framebuffer,1,91),(:delete_texture,1,89)]),
    )
        empty!(EVENTS)
        OUTCOME[] = outcome
        @test_throws message implementation.with_blit_buffers(window;resolve) do texture,framebuffer
            push!(EVENTS,(:callback,texture,framebuffer))
            error("fixture draw failure")
        end
        @test EVENTS == commands
    end
    symbols = Dict(:glfwGetEGLDisplay=>@cfunction(egl_display,Ptr{Cvoid},()),
                   :glfwGetEGLSurface=>@cfunction(egl_surface,Ptr{Cvoid},(Ptr{Cvoid},)))
    lookup(_,name) = symbols[name]
    for (outcome,queries) in ((:success,2),(:width,1),(:height,2))
        empty!(EVENTS)
        OUTCOME[] = outcome
        query() = implementation.egl_backing_size(window;lookup,resolve)
        if outcome === :success
            @test query() == (48,32)
        else
            @test_throws "could not query the GLFW EGL drawable size" query()
        end
        @test first(EVENTS) == (:egl_surface,window.handle)
        @test length(EVENTS) == queries+1
        for i in 1:queries
            @test EVENTS[1+i] == (:egl_query,Ptr{Cvoid}(UInt(0x71)),Ptr{Cvoid}(UInt(0x73)),(0x3057,0x3056)[i])
        end
    end
end

end
