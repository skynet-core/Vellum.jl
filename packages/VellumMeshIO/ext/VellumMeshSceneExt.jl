"""Install mesh-to-scene operations when a caller loads the 3D renderer and mesh I/O."""
module VellumMeshSceneExt

using VellumMeshIO: ThreeMFAsset, GLTFAsset, PLYAsset, MeshAsset, MeshFace, MeshLimits, gltf_flatten, meshgeometry, triangulate, validate_asset
import VellumMeshIO: addmesh!
import Vellum
import VellumScene3D as S

"""Commit one indexed, flat-color mesh to the list of preview parts and recycle its scratch arrays."""
function finish_part!(parts, positions, triangles, indices, material)
    isempty(triangles) && return
    push!(parts,(S.Mesh(positions,triangles),material))
    empty!(positions)
    empty!(triangles)
    empty!(indices)
    return
end

"""Reject an over-budget preview while leaving the source available for headless conversion."""
function check_triangle_budget(required, available)
    required <= available || throw(Vellum.ModelError(:resource_limit,
        "preview needs at least $required triangles with $available available; select a renderer with a larger faces budget, simplify the preview, or export the source mesh directly"))
end

"""Convert supported geometry to bounded scene meshes in source order, keeping object and material boundaries."""
function scene_parts(asset, available_faces, available_instances, allow_loss)
    isempty(asset.faces) && throw(ArgumentError("a scene needs at least one face"))
    check_triangle_budget(sum(face -> length(face.corners)-2,asset.faces),available_faces)
    parts = Tuple{S.Mesh,S.Material}[]
    positions = NTuple{3,Float64}[]
    triangles = NTuple{3,Int}[]
    indices = Dict{Int,Int}()
    previous = first(asset.faces)
    material = preview_material(asset,previous)
    for face in asset.faces
        if !allow_loss && (face.smoothing != "off" || any(c -> c.normal != 0 || c.texcoord != 0,face.corners))
            throw(Vellum.ModelError(:unsupported,"flat scene preview omits smoothing, normals and UVs; pass allow_loss=true to preview geometry"))
        end
        if face.object != previous.object || face.groups != previous.groups || face.material != previous.material
            finish_part!(parts,positions,triangles,indices,material)
            material = preview_material(asset,face)
        end
        for corners in triangulate(asset,face)
            vertices = map(i -> face.corners[i].position,corners)
            new_vertices = count(v -> !haskey(indices,v),vertices)
            if length(positions)+new_vertices > Vellum.Scene3D.MAX_VERTICES ||
               length(triangles) == Vellum.Scene3D.MAX_FACES
                finish_part!(parts,positions,triangles,indices,material)
            end
            length(parts) < available_instances ||
                throw(Vellum.ModelError(:resource_limit,"preview needs more than $available_instances additional mesh instances; reduce material or object splits, simplify the preview, or export the source mesh directly"))
            triangle = map(vertices) do id
                get!(indices,id) do
                    push!(positions,asset.positions[id])
                    length(positions)
                end
            end
            push!(triangles,triangle)
        end
        previous = face
    end
    finish_part!(parts,positions,triangles,indices,material)
    return parts
end

"""Quantize named diffuse RGB to opaque sRGB preview channels. Unassigned faces use light gray."""
function preview_material(asset,face::MeshFace)
    isempty(face.material) && return S.Material(204,204,204)
    rgb = asset.materials[face.material]
    return S.Material((round(Int,255*c) for c in rgb)...)
end

"""
    addmesh!(canvas, backend, asset, camera_or_scene; allow_loss=false) -> Scene

Publish mesh resources in one canvas revision for a `SceneCPU` or `SceneVulkan`
preview. Supply a `Camera` to start a scene, or the scene from the current canvas
revision to append. A stale or foreign scene, unsupported attributes, and exceeded
geometry or registry budgets fail before publication. No device or surface is opened.

Contiguous faces sharing object, groups and material are triangulated in source
order and split to fit the renderer. Each resulting part receives the first
available positive picking ID. Existing instance IDs and prior snapshots remain
valid. The preview interprets diffuse RGB as sRGB, rounded to 8-bit channels.
Names and group labels stay on the source asset. Set `allow_loss=true` to preview
flat-colored geometry with authored smoothing, normals or texture coordinates.
"""
function addmesh!(canvas::Vellum.Canvas, backend::Union{S.SceneCPU,S.SceneVulkan}, asset::MeshAsset,
                  base::Union{S.Camera,S.Scene}; allow_loss::Bool=false)
    validate_asset(asset)
    return add_geometry!(_ -> asset,canvas,backend,base,allow_loss)
end

"""
    addmesh!(canvas, backend, asset::GLTFAsset, camera_or_scene; scene=nothing, allow_loss=false, limits=MeshLimits())

Flatten a selected glTF scene into opaque, pickable geometry using its world
transforms. `scene` is an optional one-based glTF scene index. Keep the
original document for full-fidelity export. Both renderers draw opaque geometry
with both sides visible. Use `allow_loss=true` for single-sided materials,
textures, lighting or other attributes the renderer cannot draw. The preview checks the expanded
triangle count against the remaining renderer budget before publication.
"""
function addmesh!(canvas::Vellum.Canvas,backend::Union{S.SceneCPU,S.SceneVulkan},asset::GLTFAsset,
                  base::Union{S.Camera,S.Scene};scene=nothing,allow_loss::Bool=false,limits::MeshLimits=MeshLimits())
    return add_geometry!(canvas,backend,base,allow_loss) do remaining
        admit(total) = check_triangle_budget(total,remaining)
        gltf_flatten(asset,scene,allow_loss,limits,admit;two_sided=true)
    end
end

"""Preview polygon scan geometry while retaining the original PLY vertex measurements on the document."""
function addmesh!(canvas::Vellum.Canvas, backend::Union{S.SceneCPU,S.SceneVulkan}, asset::PLYAsset,
                  base::Union{S.Camera,S.Scene}; allow_loss::Bool=false, limits::MeshLimits=MeshLimits())
    return add_geometry!(canvas,backend,base,allow_loss) do remaining
        check_triangle_budget(sum(face -> max(0,length(face)-2),asset.faces; init=0),remaining)
        meshgeometry(asset; allow_loss, limits)
    end
end

"""Preview one 3MF build in millimeters, admitting its expanded triangle count before flattening."""
function addmesh!(canvas::Vellum.Canvas,backend::Union{S.SceneCPU,S.SceneVulkan},asset::ThreeMFAsset,
                  base::Union{S.Camera,S.Scene};allow_loss::Bool=false,limits::MeshLimits=MeshLimits())
    return add_geometry!(canvas,backend,base,allow_loss) do remaining
        meshgeometry(asset;limits,admit=total->check_triangle_budget(total,remaining))
    end
end

"""Prepare geometry against the current revision before publishing its bounded meshes in one transaction."""
function add_geometry!(prepare,canvas,backend,base,allow_loss)
    return lock(canvas.lock) do
        frame = Vellum.snapshot(canvas)
        instances = S.Instance[]
        remaining = backend.faces
        background = S.Material(17,24,39)
        if base isa S.Scene
            base.assets === frame || throw(Vellum.ModelError(:invalid_state,"scene is stale or belongs to another canvas"))
            _,objects = Vellum.Scene3D.resolve_scene(base,backend.faces)
            for (_,mesh,_) in objects
                remaining -= length(mesh.triangles)
            end
            append!(instances,base.instances)
            background = S.Material(base.background[1:3]...)
        end
        instance_limit = Vellum.Scene3D.scene_instance_limit(backend.faces)
        parts = scene_parts(prepare(remaining),remaining,instance_limit-length(instances),allow_loss)
        occupied = Set(item.id for item in instances)
        camera = Vellum.transaction!(canvas) do edit
            camera_ref = base isa S.Camera ? Vellum.resource!(edit,:camera,base) : base.camera
            materials = Dict(r.payload.color => r.reference for r in frame.resources
                             if r.reference.kind === :material && r.payload isa S.Material)
            id = UInt32(1)
            for (mesh,material) in parts
                while id in occupied
                    id += UInt32(1)
                end
                ref = Vellum.resource!(edit,:mesh,mesh)
                color = get!(materials,material.color) do
                    Vellum.resource!(edit,:material,material)
                end
                push!(instances,S.Instance(id,ref,color))
                id += UInt32(1)
            end
            length(edit.resources) <= Vellum.Scene3D.MAX_RESOURCES ||
                throw(Vellum.ModelError(:resource_limit,"mesh exceeds scene resource budget"))
            return camera_ref
        end
        return S.Scene(Vellum.snapshot(canvas),camera,instances;background)
    end
end

end
