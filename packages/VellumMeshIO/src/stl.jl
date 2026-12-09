"""Read a facet vector of three little-endian IEEE binary32 values into asset coordinates."""
function stl_read_vector(io)
    point = ntuple(_ -> Float64(reinterpret(Float32, ltoh(read(io, UInt32)))), 3)
    all(isfinite, point) || throw(ArgumentError("nonfinite binary STL facet component"))
    return point
end

"""Check face and total corner budgets before reading the next STL facets."""
function stl_check_count(n, limits)
    n <= limits.max_faces && n <= limits.max_corners ÷ 3 && limits.max_face_corners >= 3 ||
        throw(ArgumentError("STL exceeds the face or corner limit"))
end

"""Find a facet component in an indexed pool, charging the limit only for new entries."""
function stl_index!(pool, indices, value, limit)
    return get!(indices, value) do
        length(pool) < limit || throw(ArgumentError("STL exceeds the indexed component limit"))
        push!(pool, value)
        length(pool)
    end
end

"""Read the next nonempty record of a text STL, returning an empty string at EOF."""
function stl_line(io)
    while !eof(io)
        line = strip(readline(io))
        isempty(line) || return line
    end
    return ""
end

"""Read a named text record and its three finite coordinates."""
function stl_vector(line, prefix)
    tokens = split(line; limit=length(prefix) + 4)
    length(tokens) == length(prefix) + 3 && all(tokens[i] == prefix[i] for i in eachindex(prefix)) ||
        throw(ArgumentError("expected an STL $(join(prefix, ' ')) record with three components"))
    return ntuple(3) do i
        v = tryparse(Float64, tokens[length(prefix) + i])
        !isnothing(v) && isfinite(v) || throw(ArgumentError("invalid ASCII STL coordinate"))
        v
    end
end

"""Check an ASCII STL delimiter, accepting horizontal whitespace between its tokens."""
function stl_expect(io, keywords)
    words = split(stl_line(io); limit=length(keywords)+1)
    length(words) == length(keywords) && all(words[i] == keywords[i] for i in eachindex(keywords)) ||
        throw(ArgumentError("expected STL $(join(keywords, ' '))"))
end

"""Read whitespace-delimited ASCII STL solids, preserving names, winding and explicit normals."""
function read_stl_text!(io, addfacet, limits)
    count = 0
    line = stl_line(io)
    isempty(line) && throw(ArgumentError("empty STL file"))
    while !isempty(line)
        header = split(line; limit=2)
        first(header) == "solid" || throw(ArgumentError("expected STL solid"))
        name = length(header) == 2 ? String(header[2]) : ""
        line = stl_line(io)
        while true
            isempty(line) && throw(ArgumentError("missing STL endsolid"))
            record = split(line; limit=2)
            if first(record) == "endsolid"
                length(record) == 1 || record[2] == name ||
                    throw(ArgumentError("STL endsolid name differs from solid name"))
                break
            end
            count += 1
            stl_check_count(count, limits)
            normal = stl_vector(line, ("facet", "normal"))
            stl_expect(io, ("outer", "loop"))
            points = ntuple(_ -> stl_vector(stl_line(io), ("vertex",)), 3)
            stl_expect(io, ("endloop",))
            stl_expect(io, ("endfacet",))
            addfacet(points, normal, name)
            line = stl_line(io)
        end
        line = stl_line(io)
    end
end

"""
    read_stl(data, limits)

Decode STL triangles into indexed geometry in the file's unitless coordinates.
The binary facet count and exact 50-byte record size identify binary files even
when the 80-byte header starts with `solid`. Nonstandard binary facet
attributes, malformed text, nonfinite components and exceeded limits raise
`ArgumentError`.
"""
function read_stl(data::Vector{UInt8}, limits)
    length(data) <= limits.max_bytes || throw(ArgumentError("STL exceeds the byte limit"))
    io = IOBuffer(data)
    positions = NTuple{3,Float64}[]
    normals = NTuple{3,Float64}[]
    point_indices = Dict{NTuple{3,Float64},Int}()
    normal_indices = Dict{NTuple{3,Float64},Int}()
    faces = MeshFace[]
    function addfacet(points, normal, name)
        n = stl_index!(normals, normal_indices, normal, limits.max_vertices)
        corners = MeshCorner[MeshCorner(stl_index!(positions, point_indices, p, limits.max_vertices), 0, n)
                             for p in points]
        push!(faces, MeshFace(corners; object=name))
    end
    if length(data) >= 84
        seek(io, 80)
        count = Int64(ltoh(read(io, UInt32)))
        if length(data) == 84 + 50count
            stl_check_count(count, limits)
            for _ in 1:count
                normal = stl_read_vector(io)
                points = ntuple(_ -> stl_read_vector(io), 3)
                read(io, UInt16) == 0 || throw(ArgumentError("unsupported binary STL facet attributes"))
                addfacet(points, normal, "")
            end
            return MeshAsset(positions, faces; normals)
        end
    end
    isvalid(String, data) && !(0x00 in data) ||
        throw(ArgumentError("invalid binary STL length or ASCII STL text"))
    seekstart(io)
    read_stl_text!(io, addfacet, limits)
    return MeshAsset(positions, faces; normals)
end

"""Scale an edge direction for a winding-derived facet normal, avoiding overflow in extreme coordinates."""
function stl_edge(a, b)
    delta = ntuple(i -> b[i] - a[i], 3)
    if !all(isfinite, delta)
        delta = ntuple(i -> 0.5b[i] - 0.5a[i], 3)
    end
    scale = maximum(abs, delta)
    return iszero(scale) ? delta : ntuple(i -> delta[i] / scale, 3)
end

"""Return a unit facet normal from vertex winding or the zero vector for a degenerate triangle."""
function stl_normal(a, b, c)
    u, v = stl_edge(a, b), stl_edge(a, c)
    n = (u[2]*v[3]-u[3]*v[2], u[3]*v[1]-u[1]*v[3], u[1]*v[2]-u[2]*v[1])
    magnitude = hypot(n...)
    iszero(magnitude) && return (0.0, 0.0, 0.0)
    return ntuple(i -> iszero(n[i]) ? 0.0 : n[i] / magnitude, 3)
end

"""Write a vector of little-endian binary32 values, requiring permission for precision loss."""
function stl_write_vector(io, values, allow_loss)
    for v in values
        f = Float32(v)
        isfinite(f) || throw(ArgumentError("coordinate exceeds binary STL Float32 range"))
        allow_loss || Float64(f) == v ||
            throw(ArgumentError("binary STL rounds this component; use ASCII STL or allow_loss=true"))
        write(io, htol(reinterpret(UInt32, f)))
    end
end

"""
    write_stl(io, asset; binary, allow_loss)

Write unitless triangles, preserving vertex order and shared facet normals.
Missing normals are generated from the winding. ASCII solids retain names.
Use `allow_loss=true` for polygons, materials, groups, smoothing, UVs,
varying vertex normals or unrepresentable metadata. Binary STL also rounds
components to Float32 with permission. Nonfinite output is rejected.
"""
function write_stl(io, asset; binary::Bool, allow_loss::Bool)
    if !allow_loss && (!isempty(asset.materials) || !isempty(asset.texcoords))
        throw(ArgumentError("STL cannot store materials or texture coordinates; pass allow_loss=true"))
    end
    count = 0
    used_positions = allow_loss ? nothing : falses(length(asset.positions))
    used_normals = allow_loss ? nothing : falses(length(asset.normals))
    for face in asset.faces
        if !binary && (strip(face.object) != face.object || any(iscntrl, face.object))
            throw(ArgumentError("an ASCII STL solid name must fit one line without surrounding whitespace"))
        end
        if !allow_loss && (length(face.corners) != 3 || !isempty(face.groups) ||
                           !isempty(face.material) || face.smoothing != "off" ||
                           (binary && !isempty(face.object)))
            throw(ArgumentError("STL cannot preserve all face attributes; pass allow_loss=true"))
        end
        if !allow_loss
            for corner in face.corners
                used_positions[corner.position] = true
                corner.normal == 0 || (used_normals[corner.normal] = true)
            end
        end
        count = Base.Checked.checked_add(count, length(face.corners) - 2)
    end
    if !allow_loss && !(all(used_positions) && all(used_normals))
        throw(ArgumentError("STL cannot store unreferenced positions or normals; pass allow_loss=true"))
    end
    if binary
        count <= typemax(UInt32) || throw(ArgumentError("binary STL facet count exceeds UInt32"))
        write(io, zeros(UInt8, 80), htol(UInt32(count)))
    end
    name = nothing
    for face in asset.faces
        if !binary && name != face.object
            name === nothing || println(io, "endsolid ", name)
            name = face.object
            println(io, "solid ", name)
        end
        triangles = length(face.corners) == 3 ? ((1, 2, 3),) : triangulate(asset, face)
        for triangle in triangles
            corners = ntuple(i -> face.corners[triangle[i]], 3)
            points = ntuple(i -> asset.positions[corners[i].position], 3)
            ni = map(c -> c.normal, corners)
            facet_normal = all(!iszero, ni) && asset.normals[ni[1]] == asset.normals[ni[2]] == asset.normals[ni[3]]
            if !facet_normal && !all(iszero, ni) && !allow_loss
                throw(ArgumentError("STL cannot store per-corner normals; pass allow_loss=true"))
            end
            normal = facet_normal ? asset.normals[ni[1]] : stl_normal(points...)
            if binary
                stl_write_vector(io, normal, allow_loss || !facet_normal)
                for point in points
                    stl_write_vector(io, point, allow_loss)
                end
                write(io, UInt16(0))
            else
                println(io, "  facet normal ", join(normal, ' '))
                println(io, "    outer loop")
                for point in points
                    println(io, "      vertex ", join(point, ' '))
                end
                println(io, "    endloop\n  endfacet")
            end
        end
    end
    if !binary
        if name === nothing
            println(io, "solid")
        end
        println(io, "endsolid", isnothing(name) ? "" : " " * name)
    end
    return nothing
end
