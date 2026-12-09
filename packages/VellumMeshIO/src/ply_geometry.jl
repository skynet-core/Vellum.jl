"""
    meshgeometry(asset::PLYAsset; allow_loss=false, limits=MeshLimits())

Convert scan positions, polygons, vertex normals (nx, ny, nz), and UVs (s, t)
to a polygon mesh. Other named measurements, vertex colors and header metadata
stay on the original scan. Pass `allow_loss=true` to omit them from the conversion.
"""
function meshgeometry(asset::PLYAsset; allow_loss::Bool=false, limits::MeshLimits=MeshLimits())
    validate_ply(asset, limits)
    columns = asset.vertices
    normals = all(k -> haskey(columns,k), PLY_NORMALS)
    uvs = all(k -> haskey(columns,k), PLY_UVS)
    if !allow_loss
        preserved(k) = k in PLY_AXES || (normals && k in PLY_NORMALS) || (uvs && k in PLY_UVS)
        all(preserved, keys(columns)) && isempty(asset.metadata) ||
            throw(ArgumentError("flat geometry omits PLY scan attributes or header metadata; pass allow_loss=true"))
    end
    positions = collect(zip((columns[k] for k in PLY_AXES)...))
    faces = [MeshFace([MeshCorner(i, uvs ? i : 0, normals ? i : 0) for i in face]) for face in asset.faces]
    return MeshAsset(positions, faces;
                     normals=normals ? zip((columns[k] for k in PLY_NORMALS)...) : (),
                     texcoords=uvs ? zip((columns[k] for k in PLY_UVS)...) : ())
end

"""Map an independent corner attribute to a single value per PLY vertex when the topology permits it."""
function ply_vertex_attribute(asset, attribute, values, allow_loss)
    isempty(values) && return nothing
    ids = zeros(Int, length(asset.positions))
    for face in asset.faces, corner in face.corners
        index = getproperty(corner, attribute)
        previous = ids[corner.position]
        if index == 0 || (previous != 0 && previous != index)
            allow_loss && return nothing
            throw(ArgumentError("PLY cannot preserve independent or missing $attribute indices; pass allow_loss=true"))
        end
        ids[corner.position] = index
    end
    # Preserve aligned attributes even on vertices outside all polygons.
    if length(values) == length(ids) && all(i -> ids[i] == 0 || ids[i] == i, eachindex(ids))
        return values
    end
    if any(iszero, ids) || length(Set(ids)) != length(values)
        allow_loss && return nothing
        throw(ArgumentError("PLY cannot map every $attribute to the original vertices; pass allow_loss=true"))
    end
    return values[ids]
end

function ply_from_mesh(asset::MeshAsset, allow_loss, limits)
    validate_asset(asset)
    length(asset.positions) <= limits.max_vertices && length(asset.faces) <= limits.max_faces ||
        throw(ArgumentError("PLY element budget exceeded"))
    if !allow_loss
        ordinary(f) = isempty(f.object) && isempty(f.groups) && isempty(f.material) && f.smoothing == "off"
        isempty(asset.materials) && all(ordinary, asset.faces) ||
            throw(ArgumentError("PLY cannot preserve object, group, smoothing or material data; pass allow_loss=true"))
    end
    columns = Dict{String,PLYColumn}()
    function add_group(names, values)
        isnothing(values) && return
        for (i, name) in enumerate(names)
            columns[name] = Float64[v[i] for v in values]
        end
    end
    add_group(PLY_AXES, asset.positions)
    add_group(PLY_NORMALS, ply_vertex_attribute(asset, :normal, asset.normals, allow_loss))
    add_group(PLY_UVS, ply_vertex_attribute(asset, :texcoord, asset.texcoords, allow_loss))
    return validate_ply(PLYAsset(columns, [[c.position for c in f.corners] for f in asset.faces], String[]), limits)
end

"""
    writemesh(io, asset::PLYAsset; format, allow_loss=false, limits=MeshLimits())
    writemesh(path, asset::PLYAsset; format=:ply, allow_loss=false, limits=MeshLimits())

Write an ASCII (`:ply_ascii`), little-endian (`:ply`, `:ply_little_endian`) or
big-endian (`:ply_big_endian`) PLY scan. Vertex channels retain their scalar
types. For polygon-only output, supply the desired format and consent to any
loss of scan attributes with `allow_loss=true`.
"""
function writemesh(io::IO, asset::PLYAsset; format::Symbol, allow_loss::Bool=false,
                   limits::MeshLimits=MeshLimits(), material_io=nothing, material_name::AbstractString="materials.mtl")
    format in PLY_FORMATS && return write_ply(io, asset, format, limits)
    mesh = meshgeometry(asset; allow_loss, limits)
    return writemesh(io, mesh; format, allow_loss, limits, material_io, material_name)
end

function writemesh(path::AbstractString, asset::PLYAsset; format::Symbol=mesh_suffix(path),
                   allow_loss::Bool=false, limits::MeshLimits=MeshLimits())
    publish_mesh_file(io -> writemesh(io, asset; format, allow_loss, limits), path)
    return path
end
