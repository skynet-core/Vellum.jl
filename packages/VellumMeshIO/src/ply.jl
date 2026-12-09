const PLYColumn = Union{Vector{Int8},Vector{UInt8},Vector{Int16},Vector{UInt16},
                        Vector{Int32},Vector{UInt32},Vector{Float32},Vector{Float64}}
const PLY_TYPE_NAMES = (Int8=>"char", UInt8=>"uchar", Int16=>"short", UInt16=>"ushort",
                        Int32=>"int", UInt32=>"uint", Float32=>"float", Float64=>"double")
const PLY_TYPES = Dict(name => T for (T, name) in PLY_TYPE_NAMES)
for (T, _) in PLY_TYPE_NAMES
    PLY_TYPES[lowercase(string(T))] = T
end
const PLY_FORMATS = (:ply, :ply_little_endian, :ply_big_endian, :ply_ascii)
const PLY_AXES = ("x","y","z")
const PLY_NORMALS = ("nx","ny","nz")
const PLY_UVS = ("s","t")

"""
    PLYAsset(vertices, faces; metadata=String[])

Own an editable scan with named vertex columns in their original scalar types.
Read RGB(A) channels as `asset.vertices["red"]`, `"green"`, `"blue"` and optional
`"alpha"`. The same dictionary retains confidence, intensity and other scalar
measurements without normalization. Coordinates use the required x, y, z columns.
Polygons use one-based vertex indices. Empty faces represent a point cloud.
Metadata holds the original single-line PLY comment and obj_info directives.
"""
struct PLYAsset <: AbstractMeshAsset
    vertices::Dict{String,PLYColumn}
    faces::Vector{Vector{Int}}
    metadata::Vector{String}
end

function PLYAsset(vertices, faces; metadata=String[])
    columns = Dict{String,PLYColumn}()
    for (name, values) in pairs(vertices)
        column = collect(values)
        column isa PLYColumn || throw(ArgumentError("unsupported PLY scalar type $(eltype(column))"))
        columns[String(name)] = column
    end
    asset = PLYAsset(columns, [collect(Int, f) for f in faces], collect(String, metadata))
    return validate_ply(asset, MeshLimits())
end

ply_identifier(name) = !isempty(name) && all(c -> '!' <= c <= '~', name)
ply_type(name) = get(PLY_TYPES, name) do
    throw(ArgumentError("unsupported PLY scalar type $name"))
end
ply_typename(T) = last(only(pair for pair in PLY_TYPE_NAMES if first(pair) === T))

function ply_metadata(line)
    all(c -> c == '\t' || ' ' <= c <= '~', line) || return false
    directive = first(split(line; limit=2))
    return directive in ("comment", "obj_info")
end

"""Debit storage using division first so a hostile element count cannot overflow."""
function ply_charge(remaining, count, width)
    0 <= count <= div(remaining, width) || throw(ArgumentError("PLY decoded byte budget exceeded"))
    return remaining - count * width
end

function validate_ply(asset::PLYAsset, limits)
    all(k -> haskey(asset.vertices, k), PLY_AXES) || throw(ArgumentError("PLY needs x, y and z properties"))
    n = length(asset.vertices["x"])
    n <= limits.max_vertices && length(asset.faces) <= limits.max_faces || throw(ArgumentError("PLY element budget exceeded"))
    remaining = ply_charge(limits.max_decoded_bytes, length(asset.faces), sizeof(Int))
    for (name, column) in asset.vertices
        ply_identifier(name) || throw(ArgumentError("invalid PLY property name"))
        length(column) == n || throw(ArgumentError("PLY column $name has the wrong vertex count"))
        remaining = ply_charge(remaining, n, sizeof(eltype(column)))
        if name in PLY_AXES || name in PLY_NORMALS || name in PLY_UVS
            all(isfinite, column) || throw(ArgumentError("nonfinite PLY $name"))
        end
    end
    all(line -> !isempty(strip(line)) && ply_metadata(line), asset.metadata) ||
        throw(ArgumentError("invalid PLY header metadata"))
    corners = limits.max_corners
    for face in asset.faces
        count = length(face)
        3 <= count <= min(corners, limits.max_face_corners) || throw(ArgumentError("invalid PLY face size or corner budget"))
        remaining = ply_charge(remaining, count, sizeof(Int))
        corners -= count
        all(i -> 1 <= i <= n, face) || throw(ArgumentError("PLY vertex index out of bounds"))
    end
    return asset
end

"""Read only the scalar-vertex and polygon-index profile. Reject unrepresentable elements at the header."""
function ply_header(io, limits)
    readline(io) == "ply" || throw(ArgumentError("invalid PLY magic"))
    encoding = split(readline(io))
    length(encoding) == 3 && encoding[1] == "format" && encoding[3] == "1.0" &&
        encoding[2] in ("ascii","binary_little_endian","binary_big_endian") || throw(ArgumentError("unsupported PLY format or version"))
    metadata = String[]
    elements = Pair{String,Int}[]
    properties = Pair{String,DataType}[]
    seen = Set{String}()
    face_types = nothing
    while !eof(io)
        line = readline(io)
        parts = split(line; limit=6)
        isempty(parts) && throw(ArgumentError("empty PLY header directive"))
        command = first(parts)
        if parts == ["end_header"]
            all(k -> k in seen, PLY_AXES) || throw(ArgumentError("PLY needs scalar x, y and z"))
            any(e -> first(e) == "face", elements) && isnothing(face_types) &&
                throw(ArgumentError("PLY face element needs a vertex index list"))
            return (; encoding=encoding[2], metadata, elements, properties, face_types)
        elseif command in ("comment","obj_info") && ply_metadata(line)
            push!(metadata, line)
        elseif command == "element" && length(parts) == 3
            name = parts[2]
            name in ("vertex","face") || throw(ArgumentError("unsupported PLY element $name"))
            any(e -> first(e) == name, elements) && throw(ArgumentError("duplicate PLY element $name"))
            count = tryparse(Int, parts[3])
            cap = name == "vertex" ? limits.max_vertices : limits.max_faces
            !isnothing(count) && 0 <= count <= cap || throw(ArgumentError("invalid or over-budget PLY $name count"))
            push!(elements, name=>count)
        elseif command == "property" && !isempty(elements)
            if first(last(elements)) == "vertex" && length(parts) == 3
                name = parts[3]
                ply_identifier(name) && !(name in seen) || throw(ArgumentError("invalid or duplicate PLY vertex property"))
                push!(seen, name)
                push!(properties, name=>ply_type(parts[2]))
            elseif first(last(elements)) == "face" && length(parts) == 5 && parts[2] == "list" &&
                    parts[5] in ("vertex_indices","vertex_index") && isnothing(face_types)
                count, index = ply_type(parts[3]), ply_type(parts[4])
                count <: Integer && index <: Integer || throw(ArgumentError("PLY face counts and indices must be integers"))
                face_types = (count, index)
            else
                throw(ArgumentError("unsupported PLY property in $(first(last(elements))) element"))
            end
        else
            throw(ArgumentError("unexpected PLY header directive $command"))
        end
    end
    throw(ArgumentError("missing PLY end_header"))
end

function ply_scalar(token::AbstractString, ::Type{T}, _) where {T}
    value = tryparse(T, token)
    isnothing(value) && throw(ArgumentError("invalid PLY $T scalar"))
    return value
end

function ply_scalar(io::IO, ::Type{T}, little) where {T}
    bytesavailable(io) >= sizeof(T) || throw(ArgumentError("truncated binary PLY record"))
    value = read(io, T)
    return little ? ltoh(value) : ntoh(value)
end

function ply_row(io, maxfields)
    eof(io) && throw(ArgumentError("truncated ASCII PLY record"))
    return split(readline(io); limit=maxfields == typemax(Int) ? maxfields : maxfields+1)
end

"""Read one typed vertex record directly into column storage."""
function ply_vertex!(columns, i, io, ascii, little)
    row = ascii ? ply_row(io, length(columns)) : nothing
    ascii && length(row) != length(columns) && throw(ArgumentError("invalid number of PLY vertex fields"))
    for (j, column) in enumerate(columns)
        column[i] = ply_scalar(ascii ? row[j] : io, eltype(column), little)
    end
end

"""Decode face indices at their declared scalar widths, validating each list before allocating it."""
function read_ply_faces!(faces, io, ascii, little, count_type::Type{C}, index_type::Type{I},
                         nvertices, limits, remaining) where {C,I}
    corners = limits.max_corners
    for i in eachindex(faces)
        row = ascii ? ply_row(io, min(limits.max_face_corners, corners)+1) : nothing
        ascii && isempty(row) && throw(ArgumentError("missing PLY face count"))
        n = ply_scalar(ascii ? row[1] : io, count_type, little)
        3 <= n <= min(corners, limits.max_face_corners) || throw(ArgumentError("invalid PLY polygon size or corner budget"))
        k = Int(n)
        remaining = ply_charge(remaining, k, sizeof(Int))
        if ascii
            length(row) == k+1 || throw(ArgumentError("wrong number of PLY face indices"))
        else
            k <= div(bytesavailable(io), sizeof(index_type)) || throw(ArgumentError("truncated binary PLY face"))
        end
        face = Vector{Int}(undef, k)
        for j in eachindex(face)
            index = ply_scalar(ascii ? row[j+1] : io, index_type, little)
            0 <= index < nvertices || throw(ArgumentError("PLY vertex index out of bounds"))
            face[j] = Int(index)+1
        end
        faces[i] = face
        corners -= k
    end
    return nothing
end

"""Bound a PLY document's declared payload before allocating the typed vertex columns and polygon lists."""
function read_ply(data, limits)
    io = IOBuffer(data)
    header = ply_header(io, limits)
    ascii = header.encoding == "ascii"
    little = header.encoding == "binary_little_endian"
    counts = Dict(header.elements)
    nvertices, nfaces = counts["vertex"], get(counts, "face", 0)
    remaining = ply_charge(limits.max_decoded_bytes, nfaces, sizeof(Int))
    for (_, T) in header.properties
        remaining = ply_charge(remaining, nvertices, sizeof(T))
    end
    # Every ASCII scalar takes at least one byte. Check the source before allocating
    # declared column sizes, even when the caller granted a generous decoded budget.
    vertex_width = ascii ? length(header.properties) : sum(p -> sizeof(last(p)), header.properties)
    nvertices <= div(bytesavailable(io), vertex_width) || throw(ArgumentError("truncated PLY vertex data"))
    available = bytesavailable(io) - nvertices * vertex_width
    if nfaces > 0
        count_type, index_type = header.face_types
        face_width = ascii ? 4 : sizeof(count_type) + 3 * sizeof(index_type)
        nfaces <= div(available, face_width) || throw(ArgumentError("truncated PLY face data"))
    end
    columns = PLYColumn[Vector{T}(undef, nvertices) for (_, T) in header.properties]
    vertices = Dict{String,PLYColumn}(name=>column for ((name,_),column) in zip(header.properties,columns))
    faces = Vector{Vector{Int}}(undef, nfaces)
    for (name, count) in header.elements
        if name == "vertex"
            for i in 1:count
                ply_vertex!(columns, i, io, ascii, little)
            end
        else
            read_ply_faces!(faces, io, ascii, little, header.face_types..., nvertices, limits, remaining)
        end
    end
    while !eof(io)
        ascii && read(io, UInt8) in (0x09,0x0a,0x0b,0x0c,0x0d,0x20) || throw(ArgumentError("unexpected trailing PLY data"))
    end
    return validate_ply(PLYAsset(vertices, faces, header.metadata), limits)
end

function write_ply(io, asset::PLYAsset, format, limits)
    validate_ply(asset, limits)
    ascii = format === :ply_ascii
    little = format !== :ply_big_endian
    encoding = ascii ? "ascii" : little ? "binary_little_endian" : "binary_big_endian"
    # Property order in the header exactly matches the payload on each row.
    names = vcat(collect(PLY_AXES), sort!(setdiff(collect(keys(asset.vertices)), PLY_AXES)))
    columns = [asset.vertices[name] for name in names]
    println(io, "ply\nformat ", encoding, " 1.0")
    foreach(line -> println(io, line), asset.metadata)
    nvertices = length(first(columns))
    println(io, "element vertex ", nvertices)
    for (name, column) in zip(names, columns)
        println(io, "property ", ply_typename(eltype(column)), ' ', name)
    end
    largest = maximum(length, asset.faces; init=0)
    largest <= typemax(UInt32) && nvertices <= Int64(typemax(Int32))+1 ||
        throw(ArgumentError("PLY output exceeds supported face size or vertex index width"))
    count_type = largest <= typemax(UInt8) ? UInt8 : UInt32
    if !isempty(asset.faces)
        println(io, "element face ", length(asset.faces), "\nproperty list ", ply_typename(count_type), " int vertex_indices")
    end
    println(io, "end_header")
    for i in 1:nvertices
        for (j, column) in enumerate(columns)
            value = column[i]
            if ascii
                j == 1 || print(io, ' ')
                print(io, value)
            else
                write(io, little ? htol(value) : hton(value))
            end
        end
        ascii && println(io)
    end
    for face in asset.faces
        n = count_type(length(face))
        if ascii
            print(io, n)
            for index in face
                print(io, ' ', index-1)
            end
            println(io)
        else
            write(io, little ? htol(n) : hton(n))
            for index in face
                value = Int32(index-1)
                write(io, little ? htol(value) : hton(value))
            end
        end
    end
    return nothing
end
