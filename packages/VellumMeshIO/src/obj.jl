"""Visit UTF-8 Wavefront records as (keyword, argument text, source location), joining continued lines."""
function obj_records(visit, data, source)
    isvalid(String, data) || throw(ArgumentError("$source is not valid UTF-8"))
    continuation = IOBuffer()
    start = 0
    for (number, raw) in enumerate(eachline(IOBuffer(data)))
        occursin('\0', raw) && throw(ArgumentError("$source line $number contains a NUL byte"))
        text = strip(first(eachsplit(raw, '#'; limit=2, keepempty=true)))
        if endswith(text, '\\')
            start == 0 && (start = number)
            print(continuation, chop(text), ' ')
            continue
        end
        first_line = start == 0 ? number : start
        if start != 0
            print(continuation, text)
            text = strip(String(take!(continuation)))
            start = 0
        end
        isempty(text) && continue
        delimiter = findfirst(isspace,text)
        keyword = isnothing(delimiter) ? text : SubString(text,1,prevind(text,delimiter))
        args = isnothing(delimiter) ? "" : lstrip(SubString(text,delimiter))
        visit(keyword,args,lazy"$source line $first_line")
    end
    start == 0 || throw(ArgumentError("$source line $start ends in an unfinished continuation"))
    return nothing
end

"""Read a finite Wavefront numeric tuple, rejecting missing and extra components."""
function obj_components(args, minimum, maximum, where)
    values = sizehint!(Float64[], maximum)
    for field in eachsplit(args)
        length(values) < maximum || throw(ArgumentError("$where expected $minimum to $maximum numeric components"))
        value = tryparse(Float64, field)
        !isnothing(value) && isfinite(value) || throw(ArgumentError("$where has an invalid number"))
        push!(values,value)
    end
    length(values) >= minimum || throw(ArgumentError("$where expected $minimum to $maximum numeric components"))
    return values
end

"""Read named RGB diffuse colors from one MTL stream. Conflicting definitions and richer material properties are rejected."""
function read_mtl!(materials, data, filename)
    current = nothing
    obj_records(data, filename) do key, args, where
        if key == "newmtl"
            isnothing(current) || haskey(materials, current) ||
                throw(ArgumentError("$where material '$current' has no diffuse Kd"))
            isempty(args) && throw(ArgumentError("$where missing material name"))
            haskey(materials, args) && throw(ArgumentError("$where duplicate material '$args'"))
            current = String(args)
        elseif key == "Kd"
            isnothing(current) && throw(ArgumentError("$where Kd precedes newmtl"))
            haskey(materials, current) && throw(ArgumentError("$where duplicate Kd for '$current'"))
            rgb = obj_components(args, 1, 3, where)
            all(x -> 0 <= x <= 1, rgb) || throw(ArgumentError("$where Kd outside [0, 1]"))
            materials[current] = ntuple(i -> i <= length(rgb) ? rgb[i] : rgb[1], 3)
        else
            throw(ArgumentError("$where unsupported MTL property '$key'"))
        end
    end
    isnothing(current) || haskey(materials, current) ||
        throw(ArgumentError("$filename material '$current' has no diffuse Kd"))
    return nothing
end

"""Resolve one file index in its own position, texture or normal pool at the current record."""
function obj_index(field, count, where)
    index = tryparse(Int, field)
    isnothing(index) && throw(ArgumentError("$where invalid OBJ index '$field'"))
    index < 0 && (index = count + index + 1)
    1 <= index <= count || throw(ArgumentError("$where OBJ index '$field' outside its vertex pool"))
    return index
end

"""Decode one of the four polygon corner forms into separate one-based indices."""
function obj_corner(field, positions, texcoords, normals, where)
    slash = findfirst('/',field)
    isnothing(slash) && return MeshCorner(obj_index(field,positions,where))
    vertex = obj_index(SubString(field,1,prevind(field,slash)),positions,where)
    rest = SubString(field,nextind(field,slash))
    boundary = findfirst('/',rest)
    isnothing(boundary) && return MeshCorner(vertex,obj_index(rest,texcoords,where))
    uv = SubString(rest,1,prevind(rest,boundary))
    normal = SubString(rest,nextind(rest,boundary))
    return MeshCorner(vertex,isempty(uv) ? 0 : obj_index(uv,texcoords,where),obj_index(normal,normals,where))
end

"""Normalize the smoothing setting to off or a positive group number."""
function obj_smoothing(args, where)
    (args == "off" || args == "0") && return "off"
    index = tryparse(Int, args)
    !isnothing(index) && index > 0 || throw(ArgumentError("$where invalid smoothing group"))
    return string(index)
end

"""Read bounded polygonal geometry, group membership, smoothing and diffuse MTL references from OBJ bytes."""
function read_obj(data::Vector{UInt8}, limits, resolve)
    positions = NTuple{3,Float64}[]
    texcoords = NTuple{2,Float64}[]
    normals = NTuple{3,Float64}[]
    faces = MeshFace[]
    materials = Dict{String,NTuple{3,Float64}}()
    libraries = Set{String}()
    object = material = ""
    groups = ()
    smoothing = "off"
    total_corners = 0
    obj_records(data, "OBJ") do key, args, where
        if key == "v"
            length(positions) < limits.max_vertices || throw(ArgumentError("$where position budget exceeded"))
            xyz = obj_components(args, 3, 4, where)
            length(xyz) == 3 || xyz[4] == 1 || throw(ArgumentError("$where weighted positions are unsupported"))
            push!(positions, (xyz[1], xyz[2], xyz[3]))
        elseif key == "vt"
            length(texcoords) < limits.max_vertices || throw(ArgumentError("$where texture coordinate budget exceeded"))
            uvw = obj_components(args, 1, 3, where)
            length(uvw) < 3 || uvw[3] == 0 || throw(ArgumentError("$where 3D texture coordinates are unsupported"))
            push!(texcoords, (uvw[1], get(uvw, 2, 0.0)))
        elseif key == "vn"
            length(normals) < limits.max_vertices || throw(ArgumentError("$where normal budget exceeded"))
            push!(normals, Tuple(obj_components(args, 3, 3, where)))
        elseif key == "f"
            length(faces) < limits.max_faces || throw(ArgumentError("$where face budget exceeded"))
            corners = MeshCorner[]
            for token in eachsplit(args)
                length(corners) < limits.max_face_corners && total_corners < limits.max_corners ||
                    throw(ArgumentError("$where face corner budget exceeded"))
                push!(corners, obj_corner(token, length(positions), length(texcoords), length(normals), where))
                total_corners += 1
            end
            length(corners) >= 3 || throw(ArgumentError("$where expected at least three corners"))
            push!(faces, MeshFace(corners; object, groups, material, smoothing))
        elseif key == "o"
            object = String(args)
        elseif key == "g"
            groups = Tuple(String.(split(args)))
        elseif key == "s"
            smoothing = obj_smoothing(args, where)
        elseif key == "usemtl"
            isempty(args) && throw(ArgumentError("$where missing material name"))
            material = String(args)
        elseif key == "mtllib"
            isempty(args) && throw(ArgumentError("$where missing material library name"))
            for name in eachsplit(args)
                name in libraries && continue
                read_mtl!(materials, resolve(String(name)), name)
                push!(libraries, name)
            end
        else
            throw(ArgumentError("$where unsupported OBJ record '$key'"))
        end
    end
    for face in faces
        isempty(face.material) || haskey(materials, face.material) ||
            throw(ArgumentError("OBJ references undefined material '$(face.material)'"))
    end
    return MeshAsset(positions, faces; normals, texcoords, materials)
end

"""Check whether an object, group, file or material name can be emitted as one Wavefront record."""
function obj_name(name; single_word=false)
    name == strip(name) && !any(c -> c in ('#', '\n', '\r', '\0'), name) &&
        !endswith(name, '\\') && !(single_word && any(isspace, name)) ||
        throw(ArgumentError("Wavefront cannot preserve the name $(repr(name))"))
    return name
end

"""Write a diffuse-only MTL library, sorting names for reproducible exports."""
function write_mtl(io, materials)
    for name in sort!(collect(keys(materials)))
        isempty(name) && throw(ArgumentError("MTL requires a nonempty material name"))
        println(io, "newmtl ", obj_name(name))
        println(io, "Kd ", join(materials[name], ' '))
    end
    return nothing
end

"""Write indexed polygons without triangulating or joining independently indexed attributes."""
function write_obj(io, asset, mtlname)
    if !isempty(asset.materials)
        isnothing(mtlname) && throw(ArgumentError("OBJ materials require an MTL companion file"))
        println(io, "mtllib ", obj_name(mtlname; single_word=true))
    end
    for (keyword, values) in (("v",asset.positions), ("vt",asset.texcoords), ("vn",asset.normals))
        for value in values
            println(io, keyword, ' ', join(value, ' '))
        end
    end
    object = material = ""
    groups = ()
    smoothing = "off"
    for face in asset.faces
        if object != face.object
            object = obj_name(face.object)
            println(io, "o ", object)
        end
        if groups != face.groups
            groups = face.groups
            all(g -> !isempty(g), groups) || throw(ArgumentError("OBJ group names must be nonempty"))
            println(io, "g ", join((obj_name(g; single_word=true) for g in groups), ' '))
        end
        if smoothing != face.smoothing
            smoothing = obj_smoothing(face.smoothing, "OBJ export")
            println(io, "s ", smoothing)
        end
        if material != face.material
            material = obj_name(face.material)
            isempty(material) && throw(ArgumentError("OBJ cannot reset to an unnamed material after usemtl"))
            println(io, "usemtl ", material)
        end
        print(io, "f")
        for corner in face.corners
            print(io, ' ', corner.position)
            if corner.texcoord != 0 || corner.normal != 0
                print(io, '/')
                corner.texcoord != 0 && print(io, corner.texcoord)
                corner.normal != 0 && print(io, '/', corner.normal)
            end
        end
        println(io)
    end
    return nothing
end
