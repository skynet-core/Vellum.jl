"""
    SCENE_LOAD_LOCK

Serialize loading the native indexed scene code for the shared Vulkan queue.
"""
const SCENE_LOAD_LOCK = ReentrantLock()

"""
    SCENE_LOADED

Track completion of the native scene source load under `SCENE_LOAD_LOCK`.
"""
const SCENE_LOADED = Ref(false)

"""
    load_scene_pipeline!()

Load the optional 3D Vulkan implementation once under the scene loading lock.
"""
function load_scene_pipeline!()
    lock(SCENE_LOAD_LOCK) do
        if !SCENE_LOADED[]
            directory = joinpath(pkgdir(Vellum),"packages","VellumScene3D","src","native")
            Base.include(@__MODULE__,joinpath(dirname(directory),"scene_kernel_lowering.jl"))
            Base.include(@__MODULE__,joinpath(dirname(directory),"pixel_kernel.jl"))
            Base.include(@__MODULE__,joinpath(dirname(directory),"face_kernel.jl"))
            Base.include(@__MODULE__,joinpath(directory,"scene_shader.jl"))
            Base.include(@__MODULE__,joinpath(directory,"scene.jl"))
            SCENE_LOADED[] = true
        end
    end
    return nothing
end

"""
    open_scene_target(backend, size, overlay, window)

Load the optional 3D Vulkan pipeline on first allocation and open the scene's
native storage. The ordinary 2D queue leaves this pipeline unloaded.
"""
function open_scene_target(backend,size,overlay,window,effect=nothing)
    load_scene_pipeline!()
    return Base.invokelatest(() -> open_native_scene_target(backend,size,overlay,window,effect))
end
