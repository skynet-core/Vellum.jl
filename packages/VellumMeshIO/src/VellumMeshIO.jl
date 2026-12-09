"""Headless mesh interchange and optional insertion into a Vellum 3D scene."""
module VellumMeshIO

using SHA: sha256
using Base64
import JSON
import LinearAlgebra

export MeshAsset, MeshFace, MeshCorner, MeshLimits, GLTFAsset, PLYAsset, meshgeometry, meshformats, readmesh, writemesh, addmesh!
export ThreeMFAsset, ThreeMFObject, ThreeMFItem
export MeshTool, meshcommands, importmesh!, exportmesh!, previewmesh!, pickmesh!, mount_mesh_editor

"""A format-owned mesh document that can be retained, edited and exported by a MeshTool."""
abstract type AbstractMeshAsset end

"""One polygon corner. Indices are one-based. Zero denotes an absent UV or normal."""
struct MeshCorner
    position::Int
    texcoord::Int
    normal::Int
    function MeshCorner(position::Integer, texcoord::Integer=0, normal::Integer=0)
        position > 0 && texcoord >= 0 && normal >= 0 || throw(ArgumentError("invalid mesh corner index"))
        return new(position, texcoord, normal)
    end
end

"""Polygon corners in winding order with their Wavefront object, groups, material and smoothing group."""
struct MeshFace
    corners::Vector{MeshCorner}
    object::String
    groups::Tuple{Vararg{String}}
    material::String
    smoothing::String
    function MeshFace(corners; object="", groups=(), material="", smoothing="off")
        length(corners) >= 3 || throw(ArgumentError("a polygon needs at least three corners"))
        names = groups isa Tuple{Vararg{String}} ? groups : Tuple(String(g) for g in groups)
        return new(collect(MeshCorner, corners), object, names, material, smoothing)
    end
end

"""
    MeshAsset(positions, faces; texcoords=[], normals=[], materials=Dict())

Own an editable polygon mesh independently of display budgets. Positions and normals
are finite XYZ triples, UVs are pairs and named materials store normalized diffuse RGB.
Coordinates retain their file units. Callers can scale positions before adding
unitless STL or OBJ geometry to a scene.
"""
struct MeshAsset <: AbstractMeshAsset
    positions::Vector{NTuple{3,Float64}}
    faces::Vector{MeshFace}
    texcoords::Vector{NTuple{2,Float64}}
    normals::Vector{NTuple{3,Float64}}
    materials::Dict{String,NTuple{3,Float64}}
    function MeshAsset(positions, faces; texcoords=(), normals=(), materials=Dict())
        asset = new(collect(NTuple{3,Float64}, positions), deepcopy(collect(MeshFace, faces)),
                    collect(NTuple{2,Float64}, texcoords), collect(NTuple{3,Float64}, normals),
                    Dict{String,NTuple{3,Float64}}(materials))
        return validate_asset(asset)
    end
end

"""Check attribute values, corner indices and material references before consuming an editable asset."""
function validate_asset(asset::MeshAsset)
    for attribute in (asset.positions, asset.texcoords, asset.normals)
        all(v -> all(isfinite, v), attribute) || throw(ArgumentError("nonfinite mesh attribute"))
    end
    for color in values(asset.materials)
        all(v -> 0 <= v <= 1, color) || throw(ArgumentError("diffuse material channels must be in [0, 1]"))
    end
    for face in asset.faces
        length(face.corners) >= 3 || throw(ArgumentError("a polygon needs at least three corners"))
        isempty(face.material) || haskey(asset.materials, face.material) ||
            throw(ArgumentError("unknown mesh material $(face.material)"))
        for c in face.corners
            1 <= c.position <= length(asset.positions) && 0 <= c.texcoord <= length(asset.texcoords) &&
                0 <= c.normal <= length(asset.normals) || throw(ArgumentError("mesh corner index out of bounds"))
        end
    end
    return asset
end

"""
    MeshLimits(; max_bytes, max_vertices, max_faces, max_corners, max_face_corners, max_decoded_bytes)

Bound total encoded bytes (including sidecars), entries per vertex attribute, face
count, total polygon corners and corners per polygon when importing a document.
For glTF, `max_decoded_bytes` also bounds the combined storage of accessors
expanded to their dense component types, including sparse and implicit zero data.
"""
struct MeshLimits
    max_bytes::Int
    max_vertices::Int
    max_faces::Int
    max_corners::Int
    max_face_corners::Int
    max_decoded_bytes::Int
    function MeshLimits(; max_bytes=64<<20, max_vertices=1_000_000, max_faces=1_000_000,
                        max_corners=3_000_000, max_face_corners=512, max_decoded_bytes=256<<20)
        limits = (max_bytes, max_vertices, max_faces, max_corners, max_face_corners, max_decoded_bytes)
        all(x -> x isa Integer && 0 <= x < typemax(Int), limits) ||
            throw(ArgumentError("mesh limits must be nonnegative integers smaller than typemax(Int)"))
        return new(limits...)
    end
end

"""Insert an asset using an explicitly selected 3D scene backend. Load Vellum and VellumScene3D to enable this operation."""
function addmesh! end

"""
    GLTFAsset(document, buffers, images, image_mimes)

An editable static glTF 2.0 document and its resolved binary resources. The
document keeps the file's zero-based mesh, material, node and scene references.
The corresponding Julia vectors use one-based indices. Pixels are retained as
encoded image bytes. Unrecognized GLB chunks are available in `extra_chunks`.
Read with `readmesh`, edit the document, and publish with `writemesh`. The writer
checks the edited document before replacing a file.
"""
struct GLTFAsset <: AbstractMeshAsset
    document::Dict{String,Any}
    buffers::Vector{Vector{UInt8}}
    images::Vector{Vector{UInt8}}
    image_mimes::Vector{String}
    extra_chunks::Vector{Pair{UInt32,Vector{UInt8}}}
end

GLTFAsset(document, buffers, images, image_mimes) =
    GLTFAsset(document, buffers, images, image_mimes, Pair{UInt32,Vector{UInt8}}[])

include("triangulate.jl")
include("obj.jl")
include("stl.jl")
include("ply.jl")
include("ply_geometry.jl")
include("gltf_accessors.jl")
include("gltf_container.jl")
include("gltf_encode.jl")
include("gltf_scene.jl")
include("threemf.jl")
include("io.jl")
include("tool.jl")

end
