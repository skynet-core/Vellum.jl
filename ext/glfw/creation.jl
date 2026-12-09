"""
    glfw_failure(library, action)

Report an initialization or window creation error with GLFW's description
when the loaded library exposes `glfwGetError`.
"""
function glfw_failure(library,action)
    query = Libdl.dlsym_e(library,:glfwGetError)
    query == C_NULL && error(action)
    description = Ref{Cstring}(C_NULL)
    ccall(query,Cint,(Ref{Cstring},),description)
    description[] == C_NULL && error(action)
    error(action,": ",unsafe_string(description[]))
end

"""
    create_window(provider::H.Provider, width::Integer, height::Integer, title::AbstractString;
                  visible, decorated, platform, client_api, libdecor, context_version)

Create an owned GLFW window using validated options, then make the OpenGL
context current when requested. Destroy any partial window, terminate GLFW
and release the library handle if initialization fails. Restore the defaults
for explicit platform and libdecor hints after initializing GLFW.
"""
function create_window(provider::H.Provider,width::Integer,height::Integer,title::AbstractString;
                       visible,decorated,platform,client_api,libdecor,context_version)
    library = Libdl.dlopen(provider.library_path)
    initialized = false
    handle = Ptr{Cvoid}(C_NULL)
    try
        init_hint = C_NULL
        try
            if platform !== nothing
                glfw_version(library) >= (3, 4, 0) ||
                    error("explicit platform selection requires GLFW 3.4 or newer")
                init_hint = symbol(library, :glfwInitHint)
                value = getproperty(GLFW_EXPLICIT_PLATFORMS,platform)
                ccall(init_hint, Cvoid, (Cint, Cint), GLFW_PLATFORM, value)
                if platform === :wayland
                    decor = libdecor ? GLFW_WAYLAND_PREFER_LIBDECOR : GLFW_WAYLAND_DISABLE_LIBDECOR
                    ccall(init_hint, Cvoid, (Cint, Cint), GLFW_WAYLAND_LIBDECOR, decor)
                end
            end
            Vellum._configure_x11_locale!()
            ccall(symbol(library, :glfwInit), Cint, ()) == GLFW_TRUE ||
                glfw_failure(library,"glfwInit failed")
            initialized = true
        finally
            if init_hint != C_NULL
                ccall(init_hint, Cvoid, (Cint, Cint), GLFW_PLATFORM, GLFW_ANY_PLATFORM)
                if platform === :wayland
                    ccall(init_hint, Cvoid, (Cint, Cint), GLFW_WAYLAND_LIBDECOR, GLFW_WAYLAND_PREFER_LIBDECOR)
                end
            end
        end
        hint = symbol(library, :glfwWindowHint)
        ccall(hint,Cvoid,(Cint,Cint),GLFW_DECORATED,Cint(decorated))
        ccall(hint, Cvoid, (Cint, Cint), GLFW_VISIBLE, visible ? 1 : 0)
        if client_api === :opengl
            ccall(hint, Cvoid, (Cint, Cint), GLFW_CONTEXT_VERSION_MAJOR, context_version[1])
            ccall(hint, Cvoid, (Cint, Cint), GLFW_CONTEXT_VERSION_MINOR, context_version[2])
            ccall(hint, Cvoid, (Cint, Cint), GLFW_OPENGL_PROFILE, GLFW_OPENGL_CORE_PROFILE)
            if Sys.isapple()
                ccall(hint, Cvoid, (Cint, Cint), GLFW_OPENGL_FORWARD_COMPAT, 1)
            end
        else
            ccall(hint, Cvoid, (Cint, Cint), GLFW_CLIENT_API, GLFW_NO_API)
        end
        handle = ccall(symbol(library, :glfwCreateWindow), Ptr{Cvoid},
                       (Cint, Cint, Cstring, Ptr{Cvoid}, Ptr{Cvoid}),
                       width, height, title, C_NULL, C_NULL)
        handle == C_NULL && glfw_failure(library,"glfwCreateWindow failed")
        if client_api === :opengl
            H.bind_context(library,handle)
        end
        Window(library, handle, false)
    catch
        if handle != C_NULL
            ccall(symbol(library, :glfwDestroyWindow), Cvoid, (Ptr{Cvoid},), handle)
        end
        if initialized
            ccall(symbol(library, :glfwTerminate), Cvoid, ())
        end
        Libdl.dlclose(library)
        rethrow()
    end
end

