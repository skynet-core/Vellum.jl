"""
    meshformats()

Return the mesh interchange profiles available in this process. STL input accepts
both encodings. Select `:stl_ascii` explicitly to write text.
"""
function meshformats()
    scene_features = (:triangles,:indices,:normals,:uv,:materials,:textures,:node_transforms,:shared_meshes,:scenes)
    profiles = (
        (format=:obj, read=true, write=true, features=(:polygons,:normals,:uv,:groups,:smoothing,:diffuse_mtl)),
        (format=:stl, read=true, write=true, features=(:triangles,:facet_normals,:binary,:ascii)),
        (format=:ply, read=true, write=true, features=(:polygons,:point_clouds,:vertex_colors,:scalar_attributes,:ascii,:binary_little_endian,:binary_big_endian)),
        (format=:gltf, read=true, write=true, features=scene_features),
        (format=:glb, read=true, write=true, features=scene_features),
    )
    isnothing(Base.get_extension(@__MODULE__,:Vellum3MFExt)) && return profiles
    return (profiles...,(format=THREE_MF,read=true,write=true,features=(:triangles,:units,:components,:build_transforms,:metadata)))
end

"""Read a stream incrementally, charging bytes to the whole document and its dependencies."""
function mesh_bytes(io::IO, remaining)
    data = UInt8[]
    scratch = Vector{UInt8}(undef, min(65536, remaining[] + 1))
    while !eof(io)
        n = readbytes!(io, scratch, min(length(scratch), remaining[] + 1))
        n <= remaining[] || throw(ArgumentError("mesh byte budget exceeded"))
        n > 0 || throw(EOFError())
        append!(data, view(scratch, 1:n))
        remaining[] -= n
    end
    return data
end

"""Charge a caller-resolved byte array against the shared document budget."""
function mesh_bytes(bytes::AbstractVector{UInt8}, remaining)
    length(bytes) <= remaining[] || throw(ArgumentError("mesh byte budget exceeded"))
    remaining[] -= length(bytes)
    return Vector{UInt8}(bytes)
end

"""Determine the default file encoding from a path's final suffix."""
mesh_suffix(path) = Symbol(lowercase(lstrip(last(splitext(path)), '.')))

"""Decode a document with an explicit sidecar loader that shares its remaining byte budget."""
function decode_mesh(io, format, limits, sidecar)
    if format === THREE_MF
        return print_provider().read_print(mesh_bytes(io,Ref(limits.max_bytes)),limits)
    end
    format in (:obj, :stl, :gltf, :glb, :ply) || throw(ArgumentError("unsupported mesh input format: $format"))
    remaining = Ref(limits.max_bytes)
    data = mesh_bytes(io, remaining)
    format === :stl && return read_stl(data, limits)
    format === :ply && return read_ply(data, limits)
    resolve(name) = sidecar(name, remaining)
    format === :obj && return read_obj(data, limits, resolve)
    return read_gltf(data, format, limits, resolve)
end

"""
    readmesh(io::IO; format, limits=MeshLimits(), resolver=nothing)
    readmesh(path; format, limits=MeshLimits(), resolver=nothing)

Read an OBJ or STL into a `MeshAsset`, a PLY scan into a `PLYAsset`, or a static glTF/GLB scene into a
`GLTFAsset`. Paths default to their extension. Companion files resolve relative to the asset directory.
For streams, pass `resolver=name -> bytes_or_io` when files are referenced.
The caller owns returned streams from its resolver. No graphics device is opened.
"""
function readmesh(io::IO; format::Symbol, limits::MeshLimits=MeshLimits(), resolver=nothing)
    function sidecar(name, remaining)
        isnothing(resolver) && throw(ArgumentError("a resolver is required for mesh sidecar $name"))
        return mesh_bytes(resolver(name), remaining)
    end
    return decode_mesh(io, format, limits, sidecar)
end

function readmesh(path::AbstractString; format::Symbol=mesh_suffix(path), limits::MeshLimits=MeshLimits(), resolver=nothing)
    open(path) do io
        !isnothing(resolver) && return readmesh(io; format, limits, resolver)
        directory = realpath(dirname(abspath(path)))
        function sidecar(name, remaining)
            isabspath(name) && throw(ArgumentError("expected a relative mesh sidecar path"))
            file = realpath(joinpath(directory, name))
            relative = relpath(file, directory)
            (isabspath(relative) || first(splitpath(relative)) == "..") &&
                throw(ArgumentError("mesh sidecar is outside the asset directory"))
            return open(stream -> mesh_bytes(stream, remaining), file)
        end
        return decode_mesh(io, format, limits, sidecar)
    end
end

"""
    writemesh(io, asset; format, allow_loss=false, material_io=nothing, material_name="materials.mtl", limits=MeshLimits())

Write a mesh to caller-owned streams. Use `:obj`, `:stl` (binary), `:stl_ascii`, `:ply`
(little endian), `:ply_big_endian`, `:ply_ascii`, `:gltf`, or `:glb`.
For a material-bearing OBJ, supply a separate MTL stream and the filename under
which it will be available. An error can leave a caller-owned stream partially written.
For glTF output, `limits` bounds geometry and retained binary resource bytes. Base64
encoding and JSON text may increase the final document size.
"""
function writemesh(io::IO, asset::MeshAsset; format::Symbol, allow_loss::Bool=false,
                   material_io=nothing, material_name::AbstractString="materials.mtl", limits::MeshLimits=MeshLimits())
    validate_asset(asset)
    if format === :obj
        library = nothing
        if !isempty(asset.materials)
            isnothing(material_io) && throw(ArgumentError("OBJ materials require material_io or a path destination"))
            material_io === io && throw(ArgumentError("OBJ and MTL require distinct output streams"))
            (isempty(material_name) || any(c -> isspace(c) || c in ('#','\0'), material_name)) &&
                throw(ArgumentError("expected a material library filename without whitespace or comment characters"))
            write_mtl(material_io, asset.materials)
            library = String(material_name)
        end
        write_obj(io, asset, library)
    elseif format in (:stl, :stl_ascii)
        write_stl(io, asset; binary=format === :stl, allow_loss)
    elseif format === THREE_MF
        provider = print_provider()
        provider.write_print(io,ThreeMFAsset(asset;allow_loss,limits),limits)
    elseif format in PLY_FORMATS
        write_ply(io, ply_from_mesh(asset, allow_loss, limits), format, limits)
    elseif format in (:gltf, :glb)
        scene = gltf_from_mesh(asset, allow_loss)
        writemesh(io, scene; format, allow_loss, limits)
    else
        throw(ArgumentError("unsupported mesh output format: $format"))
    end
    return nothing
end

"""
    writemesh(io, asset::GLTFAsset; format, allow_loss=false, scene=nothing, limits=MeshLimits())
    writemesh(path, asset::GLTFAsset; format, allow_loss=false, scene=nothing, limits=MeshLimits())

Write a self-contained glTF or GLB, retaining the scene graph and shared resources.
OBJ or STL export bakes one scene into polygon geometry and requires `allow_loss=true`.
The optional one-based `scene` selects the scene to bake. For OBJ material streams,
supply `material_io` and `material_name` as for a `MeshAsset`. Paths publish atomically.
"""
function writemesh(io::IO, asset::GLTFAsset; format::Symbol, allow_loss::Bool=false,
                   scene=nothing, limits::MeshLimits=MeshLimits(), material_io=nothing,
                   material_name::AbstractString="materials.mtl")
    if format in (:gltf, :glb)
        isnothing(scene) || throw(ArgumentError("glTF interchange writes all scenes"))
        validate_gltf(asset, limits)
        write_gltf(io, asset, format; allow_loss, limits)
    else
        mesh = gltf_export_geometry(asset, format, allow_loss, scene, limits)
        writemesh(io, mesh; format, allow_loss, limits, material_io, material_name)
    end
    return nothing
end

"""Require an explicit choice before discarding the glTF scene and material model."""
function gltf_export_geometry(asset, format, allow_loss, scene, limits)
    (format in (:obj,:stl,:stl_ascii) || format in PLY_FORMATS) || throw(ArgumentError("unsupported mesh output format: $format"))
    allow_loss || throw(ArgumentError("export to $format flattens the glTF scene; pass allow_loss=true"))
    return meshgeometry(asset; scene, allow_loss, limits)
end

function writemesh(path::AbstractString, asset::GLTFAsset; format::Symbol=mesh_suffix(path),
                   allow_loss::Bool=false, scene=nothing, limits::MeshLimits=MeshLimits())
    if format in (:gltf,:glb,THREE_MF)
        publish_mesh_file(io -> writemesh(io, asset; format, allow_loss, scene, limits), path)
    else
        geometry = gltf_export_geometry(asset, format, allow_loss, scene, limits)
        writemesh(path, geometry; format, allow_loss, limits)
    end
    return path
end

"""Write a complete file in the destination directory and publish it with a rename."""
function publish_mesh_file(writer, destination)
    temporary, stream = mktemp(dirname(abspath(destination)))
    try
        writer(stream)
        close(stream)
        @static if VERSION >= v"1.12"
            Base.Filesystem.rename(temporary, destination)
        else
            # The older Julia wrapper can fall back to copying after a failed rename.
            result = ccall(:jl_fs_rename, Cint, (Cstring, Cstring), temporary, destination)
            result < 0 && Base.uv_error("rename mesh output", result)
        end
    finally
        close(stream)
        ispath(temporary) && rm(temporary; force=true)
    end
    return nothing
end

"""
    writemesh(path, asset; format, allow_loss=false)

Replace a path after the mesh has been encoded. A material-bearing OBJ refers to
a content-addressed MTL in the same directory, published before the OBJ. Existing
documents retain their original companion across retries and concurrent exports.
The returned value is the supplied path.
"""
function writemesh(path::AbstractString, asset::MeshAsset; format::Symbol=mesh_suffix(path), allow_loss::Bool=false,
                   limits::MeshLimits=MeshLimits())
    if format === :obj && !isempty(asset.materials)
        validate_asset(asset)
        mtl = IOBuffer()
        write_mtl(mtl, asset.materials)
        bytes = take!(mtl)
        name = "vellum-materials-" * bytes2hex(sha256(bytes)) * ".mtl"
        destination = joinpath(dirname(abspath(path)), name)
        destination == abspath(path) && throw(ArgumentError("OBJ and MTL need different paths"))
        publish_mesh_file(path) do io
            write_obj(io, asset, name)
            publish_mesh_file(stream -> write(stream, bytes), destination)
        end
    else
        publish_mesh_file(io -> writemesh(io, asset; format, allow_loss, limits), path)
    end
    return path
end
