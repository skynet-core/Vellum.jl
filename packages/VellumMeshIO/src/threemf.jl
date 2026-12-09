"""Canonical 3MF format symbol. The filename extension starts with a digit."""
const THREE_MF = Symbol("3mf")
const PRINT_UNITS = Dict(:micron=>0.001,:millimeter=>1.0,:centimeter=>10.0,:inch=>25.4,:foot=>304.8,:meter=>1000.0)
const PRINT_IDENTITY = (1.,0.,0., 0.,1.,0., 0.,0.,1., 0.,0.,0.)

"""Reference to an object. Transform entries use the file's twelve-number row-vector order.
`uuid` preserves an optional lowercase Production UUID for the instance."""
struct ThreeMFItem
    objectid::Int
    transform::NTuple{12,Float64}
    partnumber::String
    uuid::Union{Nothing,String}
end
ThreeMFItem(id,transform,partnumber) = ThreeMFItem(id,transform,partnumber,nothing)
ThreeMFItem(id::Integer;transform=PRINT_IDENTITY,partnumber="",uuid=nothing) = ThreeMFItem(id,Tuple(transform),partnumber,uuid)

"""A named 3MF mesh resource or component assembly. Triangle indices in Julia are one-based.
`uuid` optionally preserves a lowercase Production UUID for the object."""
struct ThreeMFObject
    id::Int
    name::String
    partnumber::String
    kind::Symbol
    vertices::Vector{NTuple{3,Float64}}
    triangles::Vector{NTuple{3,Int}}
    components::Vector{ThreeMFItem}
    uuid::Union{Nothing,String}
end
ThreeMFObject(id,name,partnumber,kind,vertices,triangles,components;uuid=nothing) =
    ThreeMFObject(id,name,partnumber,kind,vertices,triangles,components,uuid)

"""A Core 3MF geometry and build document. Local coordinates and translations use `unit`.
`build_uuid` optionally preserves the build's lowercase Production UUID. Only
single-model UUID attributes are supported; this is not full Production extension support."""
struct ThreeMFAsset <: AbstractMeshAsset
    unit::Symbol
    language::String
    metadata::Vector{Pair{String,String}}
    objects::Vector{ThreeMFObject}
    build::Vector{ThreeMFItem}
    build_uuid::Union{Nothing,String}
end
ThreeMFAsset(unit,language,metadata,objects,build;build_uuid=nothing) =
    ThreeMFAsset(unit,language,metadata,objects,build,build_uuid)

"""Create a print model from polygon geometry. Set `object_type=:surface` for an intentionally open surface."""
function ThreeMFAsset(mesh::MeshAsset;unit=:millimeter,object_type=:model,allow_loss=false,limits=MeshLimits())
    validate_asset(mesh)
    n = length(mesh.positions)
    n <= limits.max_vertices || throw(ArgumentError("3MF vertex budget exceeded"))
    allow_loss || (isempty(mesh.texcoords) && isempty(mesh.normals) && isempty(mesh.materials) &&
        all(f -> isempty(f.material) && isempty(f.object) && isempty(f.groups) && f.smoothing=="off",mesh.faces)) ||
        throw(ArgumentError("3MF geometry export drops corner attributes, materials or OBJ group metadata; pass allow_loss=true"))
    triangles = NTuple{3,Int}[]
    for face in mesh.faces
        count = length(face.corners)
        count <= limits.max_face_corners && length(triangles)+count-2 <= min(limits.max_faces,limits.max_corners÷3) ||
            throw(ArgumentError("3MF triangle budget exceeded"))
        for t in triangulate(mesh,face)
            push!(triangles,ntuple(i->face.corners[t[i]].position,3))
        end
    end
    obj = ThreeMFObject(1,"","",object_type,copy(mesh.positions),triangles,ThreeMFItem[])
    asset = ThreeMFAsset(unit,"en-US",Pair{String,String}[],[obj],[ThreeMFItem(1)])
    validate_print(asset,limits)
    return asset
end

"""Construct a conventional homogeneous column-vector transform from a 3MF matrix."""
function print_matrix(item)
    matrix = Matrix{Float64}(LinearAlgebra.I,4,4)
    matrix[1:3,:] = reshape(collect(item.transform),3,4)
    return matrix
end

"""Verify indices and the opposite pairing of each edge of a printable solid."""
function check_print_mesh(obj)
    all(v -> all(isfinite,v),obj.vertices) || throw(ArgumentError("nonfinite 3MF vertex"))
    solid = obj.kind in (:model,:solidsupport)
    solid && length(obj.triangles)<4 && throw(ArgumentError("a 3MF solid needs at least four triangles; use :surface for open geometry"))
    edges = Dict{Tuple{Int,Int},Tuple{Int,Int}}()
    for triangle in obj.triangles
        all(i->1<=i<=length(obj.vertices),triangle) || throw(ArgumentError("3MF triangle index outside vertex array"))
        a,b,c = triangle
        a!=b && b!=c && a!=c || throw(ArgumentError("3MF triangle repeats a vertex"))
        solid || continue
        for (i,j) in ((a,b),(b,c),(c,a))
            key = minmax(i,j)
            count,orientation = get(edges,key,(0,0))
            edges[key] = (count+1,orientation+(i<j ? 1 : -1))
        end
    end
    all(==((2,0)),values(edges)) || throw(ArgumentError("3MF solid has open, non-manifold or inconsistently wound edges; use :surface for open geometry"))
end

"""Validate an earlier object reference and a finite affine transformation."""
function check_print_item(item,objects)
    haskey(objects,item.objectid) || throw(ArgumentError("3MF item references an unknown or forward object $(item.objectid)"))
    all(isfinite,item.transform) || throw(ArgumentError("nonfinite 3MF transform"))
    matrix = print_matrix(item)
    d = LinearAlgebra.det(view(matrix,1:3,1:3))
    isfinite(d) && !iszero(d) || throw(ArgumentError("a 3MF transform must be finite and nonsingular"))
end

"""Validate stored resources without expanding their shared components."""
function validate_print(asset,limits)
    haskey(PRINT_UNITS,asset.unit) || throw(ArgumentError("unknown 3MF unit $(asset.unit)"))
    isempty(asset.build) && throw(ArgumentError("empty 3MF build"))
    objects = Dict{Int,ThreeMFObject}()
    uuids = Set{String}()
    function check_uuid(uuid)
        isnothing(uuid) && return
        occursin(r"\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z",uuid) ||
            throw(ArgumentError("invalid 3MF Production UUID"))
        uuid in uuids && throw(ArgumentError("duplicate 3MF Production UUID"))
        push!(uuids,uuid)
    end
    check_uuid(asset.build_uuid)
    vertices = faces = refs = 0
    isempty(asset.objects) && throw(ArgumentError("missing 3MF object resources"))
    for obj in asset.objects
        check_uuid(obj.uuid)
        1<=obj.id<=typemax(Int32) && !haskey(objects,obj.id) || throw(ArgumentError("invalid or duplicate 3MF object ID"))
        obj.kind in (:model,:surface,:support,:solidsupport,:other) || throw(ArgumentError("unsupported 3MF object type $(obj.kind)"))
        vertices += length(obj.vertices)
        faces += length(obj.triangles)
        refs += length(obj.components)
        vertices<=limits.max_vertices && faces<=min(limits.max_faces,limits.max_corners÷3) && refs<=limits.max_corners ||
            throw(ArgumentError("3MF resource geometry budget exceeded"))
        if isempty(obj.components)
            isempty(obj.triangles) && throw(ArgumentError("3MF mesh needs triangles"))
            check_print_mesh(obj)
        else
            isempty(obj.vertices) && isempty(obj.triangles) || throw(ArgumentError("3MF object contains both mesh and components"))
            for item in obj.components
                check_uuid(item.uuid)
                isempty(item.partnumber) || throw(ArgumentError("component references cannot have a part number"))
                check_print_item(item,objects)
            end
        end
        objects[obj.id] = obj
    end
    length(asset.build)<=limits.max_corners || throw(ArgumentError("3MF build item budget exceeded"))
    for item in asset.build
        check_uuid(item.uuid)
        check_print_item(item,objects)
    end
    return objects
end

"""Bound expanded vertex, triangle and visit counts before materializing an instance DAG."""
function print_counts(asset,limits)
    counts = Dict{Int,NTuple{3,Int128}}()
    maximums = (Int128(limits.max_vertices),Int128(min(limits.max_faces,limits.max_corners÷3)),Int128(limits.max_corners)+1)
    function combined(items,start)
        total = start
        for item in items
            total = min.(total .+ counts[item.objectid],maximums .+ 1)
        end
        return total
    end
    for obj in asset.objects
        counts[obj.id] = combined(obj.components,Int128.((length(obj.vertices),length(obj.triangles),1)))
    end
    total = combined(asset.build,(Int128(0),Int128(0),Int128(0)))
    all(total .<= maximums) || throw(ArgumentError("expanded 3MF build exceeds mesh limits"))
    return Int(total[2])
end

"""
    meshgeometry(asset::ThreeMFAsset; unit=:millimeter, limits=MeshLimits())

Flatten only build items and their components in the chosen unit. Reflection reverses winding.
The original asset retains the transforms, part numbers, metadata and native units.
"""
function meshgeometry(asset::ThreeMFAsset;unit=:millimeter,allow_loss=false,limits=MeshLimits(),admit=identity)
    objects = validate_print(asset,limits)
    haskey(PRINT_UNITS,unit) || throw(ArgumentError("unknown output unit $unit"))
    admit(print_counts(asset,limits))
    factor = PRINT_UNITS[asset.unit]/PRINT_UNITS[unit]
    positions = NTuple{3,Float64}[]
    faces = MeshFace[]
    stack = [(item.objectid,print_matrix(item)) for item in Iterators.reverse(asset.build)]
    instance = 0
    while !isempty(stack)
        id,transform = pop!(stack)
        obj = objects[id]
        obj.kind === :other && throw(ArgumentError("a 3MF build cannot manufacture an object of type other"))
        for child in Iterators.reverse(obj.components)
            push!(stack,(child.objectid,transform*print_matrix(child)))
        end
        isempty(obj.components) || continue
        offset = length(positions)
        instance += 1
        for (x,y,z) in obj.vertices
            xyz = ntuple(i->factor*(transform[i,1]*x+transform[i,2]*y+transform[i,3]*z+transform[i,4]),3)
            all(isfinite,xyz) || throw(ArgumentError("3MF transformed position overflows"))
            push!(positions,xyz)
        end
        reflected = LinearAlgebra.det(view(transform,1:3,1:3))<0
        for (a,b,c) in obj.triangles
            ordered = reflected ? (a,c,b) : (a,b,c)
            push!(faces,MeshFace([MeshCorner(offset+i) for i in ordered];object=obj.name,groups=("instance_$instance",)))
        end
    end
    return MeshAsset(positions,faces)
end

"""Resolve optional ZIP and XML adapters before accessing a 3MF container."""
function print_provider()
    provider = Base.get_extension(@__MODULE__,:Vellum3MFExt)
    isnothing(provider) && throw(ArgumentError("3MF container support requires loading EzXML and ZipArchives alongside VellumMeshIO"))
    return provider
end

"""Convert a 3MF build to a unitless format in millimeters or to glTF in meters."""
function print_export_geometry(asset,format,allow_loss,limits)
    (format in (:obj,:stl,:stl_ascii,:gltf,:glb) || format in PLY_FORMATS) || throw(ArgumentError("unsupported 3MF output format $format"))
    allow_loss || throw(ArgumentError("export to $format flattens 3MF units, resources, metadata and build placements; pass allow_loss=true"))
    return meshgeometry(asset;unit=format in (:gltf,:glb) ? :meter : :millimeter,limits)
end

function writemesh(io::IO,asset::ThreeMFAsset;format::Symbol=THREE_MF,allow_loss::Bool=false,
                   limits::MeshLimits=MeshLimits(),material_io=nothing,material_name="materials.mtl")
    if format===THREE_MF
        print_provider().write_print(io,asset,limits)
    else
        geometry = print_export_geometry(asset,format,allow_loss,limits)
        writemesh(io,geometry;format,allow_loss,limits,material_io,material_name)
    end
    return nothing
end

function writemesh(path::AbstractString,asset::ThreeMFAsset;format::Symbol=mesh_suffix(path),allow_loss::Bool=false,limits::MeshLimits=MeshLimits())
    if format===THREE_MF
        publish_mesh_file(io->writemesh(io,asset;format,allow_loss,limits),path)
    else
        geometry = print_export_geometry(asset,format,allow_loss,limits)
        writemesh(path,geometry;format,allow_loss,limits)
    end
    return path
end
