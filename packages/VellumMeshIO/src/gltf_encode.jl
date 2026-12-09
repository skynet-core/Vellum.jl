"""Convert an authored coordinate to the binary32 representation used by core glTF."""
function gltf_float(value, allow_loss)
    component = Float32(value)
    isfinite(component) || throw(ArgumentError("component exceeds the glTF Float32 range"))
    allow_loss || Float64(component) == value ||
        throw(ArgumentError("glTF rounds this component to Float32; pass allow_loss=true"))
    return component
end

"""Append aligned, tightly packed scalar or vector data and return a zero-based accessor index."""
function append_gltf_accessor!(document, binary, values, kind, target; bounds=false)
    position(binary) % 4 == 0 || error("unaligned glTF encoder buffer")
    start = position(binary)
    for row in values, component in row
        write(binary, htol(reinterpret(UInt32, component)))
    end
    views = document["bufferViews"]
    accessors = document["accessors"]
    push!(views, Dict("buffer"=>0, "byteOffset"=>start, "byteLength"=>position(binary)-start, "target"=>target))
    component_type = kind == "SCALAR" ? 5125 : 5126
    accessor = Dict{String,Any}("bufferView"=>length(views)-1, "componentType"=>component_type,
                                "type"=>kind, "count"=>length(values))
    if bounds
        width = length(first(values))
        accessor["min"] = [minimum(p -> p[i], values) for i in 1:width]
        accessor["max"] = [maximum(p -> p[i], values) for i in 1:width]
    end
    push!(accessors, accessor)
    return length(accessors)-1
end

"""Return the glTF attributes shared by every corner of this face."""
function gltf_face_attributes(asset, face, allow_loss)
    function complete(index)
        count_present = count(c -> index(c) != 0, face.corners)
        count_present in (0, length(face.corners)) || allow_loss ||
            throw(ArgumentError("glTF needs an attribute on every primitive vertex; pass allow_loss=true"))
        return count_present == length(face.corners)
    end
    normals = complete(c -> c.normal)
    if normals && any(c -> all(iszero, asset.normals[c.normal]), face.corners)
        allow_loss || throw(ArgumentError("zero normals cannot be encoded in glTF; pass allow_loss=true"))
        normals = false
    end
    return (uv=complete(c -> c.texcoord), normals=normals)
end

"""Encode a triangle primitive with one glTF vertex for each distinct source corner."""
function gltf_primitive!(document, binary, asset, faces, material_indices, attributes, allow_loss)
    vertices = Dict{MeshCorner,UInt32}()
    positions = NTuple{3,Float32}[]
    normals = NTuple{3,Float32}[]
    uvs = NTuple{2,Float32}[]
    indices = NTuple{1,UInt32}[]
    for face in faces
        triangles = length(face.corners) == 3 ? ((1,2,3),) : triangulate(asset, face)
        for triangle in triangles, i in triangle
            corner = face.corners[i]
            index = get!(vertices, corner) do
                push!(positions, map(x -> gltf_float(x, allow_loss), asset.positions[corner.position]))
                if attributes.uv
                    u,v = asset.texcoords[corner.texcoord]
                    push!(uvs, (gltf_float(u,allow_loss), gltf_float(1-v,allow_loss)))
                end
                if attributes.normals
                    normal = asset.normals[corner.normal]
                    magnitude = hypot(normal...)
                    if abs(magnitude-1) > 1e-6
                        allow_loss || throw(ArgumentError("glTF requires unit normals; pass allow_loss=true to normalize"))
                        normal = map(x -> x/magnitude, normal)
                    end
                    push!(normals, map(x -> gltf_float(x, allow_loss), normal))
                end
                return UInt32(length(positions)-1)
            end
            push!(indices, (index,))
        end
    end
    attrs = Dict("POSITION"=>append_gltf_accessor!(document,binary,positions,"VEC3",34962;bounds=true))
    attributes.uv && (attrs["TEXCOORD_0"] = append_gltf_accessor!(document,binary,uvs,"VEC2",34962))
    attributes.normals && (attrs["NORMAL"] = append_gltf_accessor!(document,binary,normals,"VEC3",34962))
    primitive = Dict{String,Any}("attributes"=>attrs,
        "indices"=>append_gltf_accessor!(document,binary,indices,"SCALAR",34963))
    name = first(faces).material
    isempty(name) || (primitive["material"] = material_indices[name])
    return primitive
end

"""Map one sRGB diffuse channel to glTF's linear base color factor."""
gltf_linear_channel(v) = v <= 0.04045 ? v / 12.92 : ((v + 0.055)/1.055)^2.4

"""Build a static glTF scene from an editable OBJ/STL mesh in metre coordinates."""
function gltf_from_mesh(asset::MeshAsset, allow_loss)
    objects = Dict{String,Vector{MeshFace}}()
    object_order = String[]
    used_positions = falses(length(asset.positions))
    used_uvs = falses(length(asset.texcoords))
    used_normals = falses(length(asset.normals))
    for face in asset.faces
        if !allow_loss && (length(face.corners) != 3 || !isempty(face.groups) || face.smoothing != "off")
            throw(ArgumentError("glTF triangle primitives discard polygon, group or smoothing metadata; pass allow_loss=true"))
        end
        for c in face.corners
            used_positions[c.position] = true
            c.texcoord == 0 || (used_uvs[c.texcoord] = true)
            c.normal == 0 || (used_normals[c.normal] = true)
        end
        if !haskey(objects,face.object)
            push!(object_order,face.object)
            objects[face.object] = MeshFace[]
        end
        push!(objects[face.object],face)
    end
    allow_loss || (all(used_positions) && all(used_uvs) && all(used_normals)) ||
        throw(ArgumentError("glTF export would discard unreferenced attributes; pass allow_loss=true"))
    scene = Dict{String,Any}()
    document = Dict{String,Any}("asset"=>Dict("version"=>"2.0"), "scene"=>0, "scenes"=>[scene])
    material_indices = Dict{String,Int}()
    if !isempty(asset.materials)
        document["materials"] = map(sort!(collect(keys(asset.materials)))) do name
            material_indices[name] = length(material_indices)
            rgb = gltf_linear_channel.(asset.materials[name])
            Dict("name"=>name,"pbrMetallicRoughness"=>Dict("baseColorFactor"=>[rgb...,1.0],
                 "metallicFactor"=>0,"roughnessFactor"=>1))
        end
    end
    buffers = Vector{UInt8}[]
    if !isempty(object_order)
        binary = IOBuffer()
        for key in ("nodes","meshes","accessors","bufferViews")
            document[key] = Dict{String,Any}[]
        end
        scene["nodes"] = collect(0:length(object_order)-1)
        for name in object_order
            faces = objects[name]
            primitives = Dict{String,Any}[]
            first_face = 1
            while first_face <= length(faces)
                face = faces[first_face]
                attributes = gltf_face_attributes(asset,face,allow_loss)
                last_face = first_face
                while last_face < length(faces) && faces[last_face+1].material == face.material &&
                      gltf_face_attributes(asset,faces[last_face+1],allow_loss) == attributes
                    last_face += 1
                end
                push!(primitives,gltf_primitive!(document,binary,asset,view(faces,first_face:last_face),
                                                 material_indices,attributes,allow_loss))
                first_face = last_face+1
            end
            mesh = Dict{String,Any}("primitives"=>primitives)
            node = Dict{String,Any}("mesh"=>length(document["meshes"]))
            if !isempty(name)
                mesh["name"] = name
                node["name"] = name
            end
            push!(document["meshes"],mesh)
            push!(document["nodes"],node)
        end
        push!(buffers,take!(binary))
        document["buffers"] = [Dict("byteLength"=>length(only(buffers)))]
    end
    return GLTFAsset(document,buffers,Vector{UInt8}[],String[])
end
