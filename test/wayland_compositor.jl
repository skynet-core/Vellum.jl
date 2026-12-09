include("compositor_pixels.jl")
include("wayland.jl")

"""
    with_borrowed_shm(f, window)

Bind the `wl_shm` global on GLFW's existing connection, then give `f` a
presenter for the borrowed surface. Release the presenter before GLFW closes
the host handles.
"""
function with_borrowed_shm(f,window)
    W,H = Vellum.WaylandSHM,Vellum.GLHost
    host = H.vulkan_window(window)
    display = host.display
    registry = W.wl_request(display,1,C_NULL;interface=cglobal((:wl_registry_interface,libwayland_client)))
    registry != C_NULL || error("could not open the Wayland registry")
    globals = Dict{String,Tuple{UInt32,UInt32}}()
    listeners = [
        @cfunction(announce_global,Cvoid,(Ptr{Cvoid},Ptr{Cvoid},UInt32,Cstring,UInt32)),
        @cfunction(removed_global,Cvoid,(Ptr{Cvoid},Ptr{Cvoid},UInt32))]
    sync() = ccall((:wl_display_roundtrip,libwayland_client),Cint,(Ptr{Cvoid},),display)
    destroy(proxy) = ccall((:wl_proxy_destroy,libwayland_client),Cvoid,(Ptr{Cvoid},),proxy)
    try
        return GC.@preserve globals listeners begin
            status = ccall((:wl_proxy_add_listener,libwayland_client),Cint,
                (Ptr{Cvoid},Ptr{Ptr{Cvoid}},Ptr{Cvoid}),registry,listeners,pointer_from_objref(globals))
            status == 0 && sync() >= 0 || error("could not read the Wayland globals")
            shm = bind_global(registry,globals,"wl_shm",cglobal((:wl_shm_interface,libwayland_client)),1)
            shm != C_NULL || error("could not bind the Wayland shared-memory global")
            try
                presenter = W.Presenter(display,shm,host.surface;max_size=(320,200))
                try
                    f(presenter)
                finally
                    W.detach!(presenter)
                    close(presenter)
                    @test sync() >= 0
                end
            finally
                destroy(shm)
            end
        end
    finally
        destroy(registry)
    end
end

"""
    check_shared_memory_compositor(capture)

Offer two frames on a real Wayland surface and independently compare all
displayed pixels before and after an update with a small damage rectangle.
"""
function check_shared_memory_compositor(capture)
    W,H = Vellum.WaylandSHM,Vellum.GLHost
    extent = (320,200)
    first = Image(extent...)
    fill!(first,rgbx(17,64,97,255))
    second = copy(first)
    for y in 28:53, x in 101:159
        second[y,x] = rgbx(205,28,124,255)
    end
    damage = (100,27,59,26)
    first_source,second_source = CPUBackend.CPUSurface.((first,second))
    try
        H.with_window(extent...,"Vellum Wayland shared memory";
                      platform=:wayland,client_api=:none,libdecor=false,decorated=false) do window
            fullscreen_glfw!(window,extent)
            H.poll_events(window)
            with_borrowed_shm(window) do presenter
                @test present!(presenter,first_source,1) === :accepted
                @test timedwait(5;pollint=0.02) do
                    H.poll_events(window)
                    capture().data == first.data
                end === :ok
                @test present!(presenter,second_source,2;damage) === :accepted
                @test timedwait(5;pollint=0.02) do
                    H.poll_events(window)
                    capture().data == second.data
                end === :ok
                stats = W.statistics(presenter)
                @test (stats.damage_x,stats.damage_y,stats.damage_width,stats.damage_height) == damage
                @test (stats.width,stats.height,stats.revision,stats.commits) == (extent...,2,2)
            end
        end
    finally
        close(first_source)
        close(second_source)
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    @testset "Displayed Wayland SHM pixels" begin
        with_x11_capture(only(ARGS)) do capture,_,_
            check_shared_memory_compositor(capture)
        end
    end
end
