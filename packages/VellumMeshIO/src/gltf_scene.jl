"""Read a glTF node's column-major affine transform, composing translation, rotation and scale."""
function gltf_node_transform(node)
    haskey(node,"matrix") && return reshape(Float64.(node["matrix"]),4,4)
    t = get(node,"translation",(0,0,0))
    scale = get(node,"scale",(1,1,1))
    rotation = Float64.(get(node,"rotation",(0,0,0,1)))
    x,y,z,w = rotation ./ hypot(rotation...)
    matrix = [1-2*(y*y+z*z)  2*(x*y-w*z)   2*(x*z+w*y)    Float64(t[1])
              2*(x*y+w*z)    1-2*(x*x+z*z) 2*(y*z-w*x)    Float64(t[2])
              2*(x*z-w*y)    2*(y*z+w*x)   1-2*(x*x+y*y)  Float64(t[3])
              0.             0.            0.             1.]
    for column in 1:3
        matrix[1:3,column] .*= scale[column]
    end
    return matrix
end

"""Apply three matrix columns to a direction without allocating a vector per vertex."""
gltf_direction(m,v) = ntuple(i -> m[i,1]*v[1]+m[i,2]*v[2]+m[i,3]*v[3],3)

"""Resolve the default glTF scene or a caller-selected, one-based scene index."""
function gltf_scene_roots(doc,selection)
    scenes = get(doc,"scenes",())
    isempty(scenes) && throw(ArgumentError("glTF asset has no scene to flatten"))
    if isnothing(selection)
        (haskey(doc,"scene") || length(scenes)==1) ||
            throw(ArgumentError("glTF has multiple scenes and no default; specify a one-based scene index"))
        selection = Int(get(doc,"scene",0))+1
    end
    selection isa Integer && !(selection isa Bool) && 1 <= selection <= length(scenes) ||
        throw(ArgumentError("glTF scene selection must be a one-based index in 1:$(length(scenes))"))
    return get(scenes[selection],"nodes",())
end

"""Project a static glTF material into the mesh's opaque sRGB diffuse color."""
function gltf_diffuse(doc,id,allow_loss,two_sided)
    if isnothing(id)
        allow_loss || throw(ArgumentError("the glTF default material is metallic; pass allow_loss=true to use its white base color"))
        return "gltf-default",(1.0,1.0,1.0)
    end
    material = doc["materials"][Int(id)+1]
    pbr = get(material,"pbrMetallicRoughness",nothing)
    rgba = isnothing(pbr) ? (1,1,1,1) : get(pbr,"baseColorFactor",(1,1,1,1))
    if !allow_loss
        unlit = haskey(material,"extensions") && haskey(material["extensions"],"KHR_materials_unlit")
        textured = !isnothing(pbr) && haskey(pbr,"baseColorTexture")
        alpha = get(material,"alphaMode","OPAQUE") != "OPAQUE" || rgba[4] != 1
        lighting = !unlit && (
            any(k -> haskey(material,k),("normalTexture","occlusionTexture","emissiveTexture")) ||
            any(!iszero,get(material,"emissiveFactor",(0,0,0))) ||
            isnothing(pbr) || haskey(pbr,"metallicRoughnessTexture") ||
            get(pbr,"metallicFactor",1) != 0 || get(pbr,"roughnessFactor",1) != 1)
        if get(material,"doubleSided",false) != two_sided
            reason = two_sided ? "the scene renderer draws both sides" : "mesh geometry cannot store the doubleSided material flag"
            throw(ArgumentError("glTF material $id: $reason; pass allow_loss=true"))
        end
        if textured || alpha || lighting
            throw(ArgumentError("glTF material $id has texture, alpha or lighting properties outside the diffuse profile; pass allow_loss=true"))
        end
    end
    srgb(v) = isone(v) ? 1.0 : v <= 0.0031308 ? 12.92*v : 1.055*v^(1/2.4)-0.055
    name = get(material,"name","")
    label = isempty(name) ? "material-$id" : "material-$id $name"
    return label,ntuple(i -> clamp(srgb(Float64(rgba[i])),0.0,1.0),3)
end

"""Expand one triangle primitive into world-space vertices and independently indexed corner attributes."""
function gltf_flat_primitive!(out,asset,primitive,world,object,groups,cache,limits,allow_loss,admit_faces,two_sided)
    attrs = primitive["attributes"]
    if !allow_loss && any(k -> !(k in ("POSITION","NORMAL","TEXCOORD_0")),keys(attrs))
        throw(ArgumentError("glTF primitive has additional vertex attributes; pass allow_loss=true to flatten it"))
    end
    accessors = asset.document["accessors"]
    n = Int(accessors[Int(attrs["POSITION"])+1]["count"])
    indexed = haskey(primitive,"indices")
    nc = indexed ? Int(accessors[Int(primitive["indices"])+1]["count"]) : n
    nf = nc ÷ 3
    nf <= limits.max_faces-length(out.faces) && nf <= limits.max_corners÷3-length(out.faces) &&
        limits.max_face_corners >= 3 || throw(ArgumentError("instantiated glTF exceeds the face or corner budget"))
    n <= limits.max_vertices-length(out.positions) || throw(ArgumentError("instantiated glTF exceeds the vertex budget"))
    admit_faces(length(out.faces)+nf)
    data(id) = get!(() -> gltf_accessor(asset,Int(id);limits),cache,Int(id))
    indices = indexed ? data(primitive["indices"]) : (0:n-1)
    start,uv_start,normal_start = length(out.positions),length(out.texcoords),length(out.normals)
    linear = world[1:3,1:3]
    # logabsdet gives the orientation even when the determinant over- or underflows.
    _,orientation = LinearAlgebra.logabsdet(linear)
    normals = haskey(attrs,"NORMAL")
    if normals && iszero(orientation)
        allow_loss || throw(ArgumentError("singular glTF transform cannot preserve normals; pass allow_loss=true to omit them"))
        normals = false
    end
    uv = haskey(attrs,"TEXCOORD_0")
    material_id = haskey(primitive,"material") ? Int(primitive["material"]) : nothing
    material,rgb = gltf_diffuse(asset.document,material_id,allow_loss,two_sided)
    out.materials[material] = rgb
    for pos in data(attrs["POSITION"])
        transformed = ntuple(i -> world[i,1]*pos[1]+world[i,2]*pos[2]+world[i,3]*pos[3]+world[i,4],3)
        push!(out.positions,transformed)
    end
    if normals
        normal_matrix = transpose(inv(linear))
        for normal in data(attrs["NORMAL"])
            v = gltf_direction(normal_matrix,normal)
            magnitude = hypot(v...)
            isfinite(magnitude) && magnitude > 0 || throw(ArgumentError("glTF normal cannot be transformed"))
            push!(out.normals,v ./ magnitude)
        end
    end
    if uv
        for (u,v) in data(attrs["TEXCOORD_0"])
            push!(out.texcoords,(u,1.0-v))
        end
    end
    order = orientation < 0 ? (0,2,1) : (0,1,2)
    for first in 1:3:nc
        corners = map(order) do offset
            vertex = Int(indices[first+offset])+1
            MeshCorner(start+vertex,uv ? uv_start+vertex : 0,normals ? normal_start+vertex : 0)
        end
        push!(out.faces,MeshFace(corners;object,groups,material))
    end
end

"""Flatten every reachable mesh instance in depth-first node and primitive order."""
function gltf_flatten(asset,selection,allow_loss,limits,admit_faces;two_sided=false)
    validate_gltf(asset,limits)
    doc = asset.document
    roots = gltf_scene_roots(doc,selection)
    if !allow_loss && any(!=("KHR_materials_unlit"),get(doc,"extensionsUsed",()))
        throw(ArgumentError("glTF uses extensions outside the diffuse geometry profile; pass allow_loss=true"))
    end
    out = (positions=NTuple{3,Float64}[],normals=NTuple{3,Float64}[],texcoords=NTuple{2,Float64}[],
           faces=MeshFace[],materials=Dict{String,NTuple{3,Float64}}())
    root_transform = Matrix{Float64}(LinearAlgebra.I,4,4)
    stack = Tuple{Int,Matrix{Float64}}[(id,root_transform) for id in Iterators.reverse(roots)]
    cache = Dict{Int,Any}()
    while !isempty(stack)
        id,parent = pop!(stack)
        node = doc["nodes"][id+1]
        world = parent * gltf_node_transform(node)
        all(isfinite,world) || throw(ArgumentError("glTF world transform exceeds finite coordinate range"))
        for child in Iterators.reverse(get(node,"children",()))
            push!(stack,(child,world))
        end
        haskey(node,"mesh") || continue
        mesh_id = Int(node["mesh"])
        mesh = doc["meshes"][mesh_id+1]
        object = haskey(node,"name") ? "node-$id " * node["name"] : "node-$id"
        for (p,primitive) in enumerate(mesh["primitives"])
            groups = ("mesh-$mesh_id","primitive-$(p-1)")
            gltf_flat_primitive!(out,asset,primitive,world,object,groups,cache,limits,allow_loss,admit_faces,two_sided)
        end
    end
    return MeshAsset(out.positions,out.faces;out.texcoords,out.normals,out.materials)
end

"""
    meshgeometry(asset::GLTFAsset; scene=nothing, allow_loss=false, limits=MeshLimits())

Flatten the selected scene into an editable `MeshAsset` in world-space metres.
`scene` is a one-based scene index. Omit it to select the authored default or
the document's sole scene. Nodes that reference the same mesh expand into distinct
objects. The original `GLTFAsset` retains its hierarchy, shared buffers and materials.

Positions and normals follow parent and child transforms. Mirrored transforms
reverse triangle winding. TEXCOORD_0 is converted to bottom-origin mesh UVs.
Flat colors use the opaque base-color factor, converted from linear RGB to sRGB.
Set `allow_loss=true` to omit texture bindings, alpha, PBR effects (including
glTF's default metallic material), extra vertex attributes or normals with a singular transform.
"""
function meshgeometry(asset::GLTFAsset;scene=nothing,allow_loss::Bool=false,limits::MeshLimits=MeshLimits())
    return gltf_flatten(asset,scene,allow_loss,limits,identity)
end
