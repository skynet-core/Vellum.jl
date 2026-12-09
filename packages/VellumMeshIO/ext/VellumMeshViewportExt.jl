module VellumMeshViewportExt

import Vellum
import VellumScene3D as S
import VellumMeshIO as M

mutable struct Viewport{B}
    backend::B
    camera::Union{Nothing,S.Camera}
    size::Tuple{Int,Int}
    surface::Union{Nothing,Vellum.Surface}
    ticket::Union{Nothing,Vellum.Submission}
    image::Union{Nothing,Vellum.ImageData}
end

function M.MeshTool(renderer::Union{S.SceneCPU,S.SceneVulkan}; camera::Union{Nothing,S.Camera}=nothing,
                    size::Tuple{Int,Int}=(256,192), limits::M.MeshLimits=M.MeshLimits())
    caps = Vellum.capabilities(renderer)
    Symbol("scene3d.opaque_triangles") in caps.features || throw(ArgumentError("renderer lacks opaque triangles"))
    all(>(0), size) && all(size .<= caps.max_image_size) || throw(ArgumentError("unsupported viewport dimensions"))
    viewport = Viewport(renderer, camera, size, nothing, nothing, nothing)
    return M.MeshTool(viewport, limits, nothing, nothing, false)
end

contains_geometry(asset::Union{M.MeshAsset,M.PLYAsset}) = !isempty(asset.faces)
contains_geometry(asset::M.GLTFAsset) = !isempty(get(asset.document,"meshes",()))
contains_geometry(asset::M.AbstractMeshAsset) = true

function M.viewport_commands(view::Viewport, asset)
    contains_geometry(asset) || return ()
    hasmethod(M.addmesh!,Tuple{Vellum.Canvas,typeof(view.backend),typeof(asset),S.Camera}) || return ()
    features = Vellum.capabilities(view.backend).features
    Symbol("scene3d.opaque_triangles") in features || return ()
    return !isnothing(view.ticket) && Symbol("scene3d.pick_id") in features ? (:preview,:pick) : (:preview,)
end

function M.clear_preview!(view::Viewport)
    isnothing(view.surface) || close(view.surface)
    view.surface = view.ticket = view.image = nothing
    return nothing
end

"""Fit a bounding sphere around the admitted preview geometry, accounting for the narrower viewport dimension."""
function fitted_camera(scene, size)
    meshes = (Vellum.resource(scene.assets, i.mesh) for i in scene.instances)
    vertices = Iterators.flatten(m.positions for m in meshes)
    lo,hi = extrema(p[1] for p in vertices)
    ymin,ymax = extrema(p[2] for p in vertices)
    zmin,zmax = extrema(p[3] for p in vertices)
    center = ((lo+hi)/2, (ymin+ymax)/2, (zmin+zmax)/2)
    radius = max(0.01,hypot(hi-lo,ymax-ymin,zmax-zmin)/2)
    half_angle = atan(tan(pi/6)*min(1,size[1]/size[2]))
    distance = 1.08radius / sin(half_angle)
    # A three-quarter view keeps triangles in any principal plane visible.
    direction = (0.5,0.4,1.0) ./ hypot(0.5,0.4,1.0)
    eye = center .+ distance .* direction
    return S.Camera(eye,center,(0,1,0);near=max(0.001,distance-1.05radius),far=distance+1.05radius)
end

function M.previewmesh!(tool::M.MeshTool{<:Viewport}; allow_loss::Bool=false, scene=nothing)
    M.require_command(tool,:preview)
    view = tool.viewport
    canvas = Vellum.Canvas(size=view.size)
    camera = isnothing(view.camera) ? S.Camera((0,0,3),(0,0,0),(0,1,0)) : view.camera
    asset = tool.asset
    if asset isa M.GLTFAsset
        prepared = M.addmesh!(canvas,view.backend,asset,camera;allow_loss,scene,limits=tool.limits)
    else
        isnothing(scene) || throw(ArgumentError("scene selection requires a glTF document"))
        options = asset isa M.MeshAsset ? (;) : (;limits=tool.limits)
        prepared = M.addmesh!(canvas,view.backend,asset,camera;allow_loss,options...)
    end
    if isnothing(view.camera)
        fitted = fitted_camera(prepared,view.size)
        ref = Vellum.transaction!(canvas) do edit
            ref = Vellum.revise_resource!(edit,prepared.camera,fitted)
            Vellum.release_resource!(edit,prepared.camera)
            ref
        end
        prepared = S.Scene(Vellum.snapshot(canvas),ref,prepared.instances)
    end
    surface = Vellum.make_surface(view.backend,view.size)
    try
        ticket = wait(Vellum.submit!(view.backend,surface,prepared))
        image = S.detached_image(ticket)
        M.clear_preview!(view)
        view.surface,view.ticket,view.image = surface,ticket,image
        tool.selection = nothing
        return image
    catch
        close(surface)
        rethrow()
    end
end

function M.pickmesh!(tool::M.MeshTool{<:Viewport},x::Integer,y::Integer)
    M.require_command(tool,:pick)
    return tool.selection = S.pick(tool.viewport.ticket,x,y)
end

end
